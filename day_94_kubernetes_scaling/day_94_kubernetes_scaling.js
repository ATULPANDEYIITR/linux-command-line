'use strict';

/*
 * Kubernetes Scaling and Resource Governance
 *
 * Event-driven Node.js implementation.
 *
 * Covers:
 * - Horizontal Pod Autoscaling
 * - Vertical resource recommendations
 * - Cluster Autoscaling
 * - CPU throttling and memory limits
 * - Asynchronous metric collection
 * - Reconciliation events
 * - Policy validation
 *
 * Runtime: Node.js 18+
 * Dependencies: None
 */

const { EventEmitter } = require('node:events');
const { randomUUID } = require('node:crypto');

class ScalingError extends Error {}
class ValidationError extends ScalingError {}
class CapacityError extends ScalingError {}

const PodPhase = Object.freeze({
    PENDING: 'Pending',
    RUNNING: 'Running',
    TERMINATED: 'Terminated'
});

function assertPositive(value, name) {
    if (
        typeof value !== 'number' ||
        !Number.isFinite(value) ||
        value <= 0
    ) {
        throw new ValidationError(`${name} must be positive and finite`);
    }
}

function createResourceSpec({
    cpuRequest,
    memoryRequest,
    cpuLimit,
    memoryLimit
}) {
    for (const [name, value] of Object.entries({
        cpuRequest,
        memoryRequest,
        cpuLimit,
        memoryLimit
    })) {
        assertPositive(value, name);
    }

    if (cpuRequest > cpuLimit) {
        throw new ValidationError('CPU request exceeds CPU limit');
    }

    if (memoryRequest > memoryLimit) {
        throw new ValidationError('Memory request exceeds memory limit');
    }

    return Object.freeze({
        cpuRequest,
        memoryRequest,
        cpuLimit,
        memoryLimit
    });
}

class Pod {
    constructor(deploymentName, resources) {
        this.id = randomUUID();
        this.deploymentName = deploymentName;
        this.resources = resources;
        this.phase = PodPhase.PENDING;
        this.ready = false;
        this.cpuUsage = 0;
        this.memoryUsage = 0;
        this.restartCount = 0;
    }

    activate() {
        if (this.phase === PodPhase.TERMINATED) {
            throw new ScalingError('Cannot activate terminated pod');
        }

        this.phase = PodPhase.RUNNING;
        this.ready = true;
    }

    updateMetrics({ cpu, memory }) {
        if (
            !Number.isFinite(cpu) ||
            !Number.isFinite(memory) ||
            cpu < 0 ||
            memory < 0
        ) {
            throw new ValidationError('Invalid pod metrics');
        }

        if (this.phase !== PodPhase.RUNNING) {
            throw new ScalingError('Metrics received for non-running pod');
        }

        if (memory > this.resources.memoryLimit) {
            this.phase = PodPhase.TERMINATED;
            this.ready = false;
            this.restartCount++;
            return {
                terminated: true,
                reason: 'OOMKilled'
            };
        }

        const throttled = cpu > this.resources.cpuLimit;

        this.cpuUsage = Math.min(
            cpu,
            this.resources.cpuLimit
        );

        this.memoryUsage = memory;

        return {
            terminated: false,
            throttled
        };
    }

    utilization() {
        return {
            cpu: this.cpuUsage / this.resources.cpuRequest * 100,
            memory: this.memoryUsage / this.resources.memoryRequest * 100
        };
    }
}

class Deployment {
    constructor(name, resources, policy) {
        if (!/^[a-z][a-z0-9-]{0,62}$/.test(name)) {
            throw new ValidationError('Invalid deployment name');
        }

        this.name = name;
        this.resources = resources;
        this.policy = Object.freeze({ ...policy });
        this.pods = [];
        this.generation = 0;

        const {
            minReplicas,
            maxReplicas,
            initialReplicas,
            targetCPU
        } = policy;

        if (
            !Number.isInteger(minReplicas) ||
            !Number.isInteger(maxReplicas) ||
            minReplicas < 1 ||
            maxReplicas < minReplicas ||
            initialReplicas < minReplicas ||
            initialReplicas > maxReplicas ||
            !Number.isFinite(targetCPU) ||
            targetCPU <= 0 ||
            targetCPU > 100
        ) {
            throw new ValidationError('Invalid deployment scaling policy');
        }

        this.scale(initialReplicas);
    }

    scale(count) {
        if (
            !Number.isInteger(count) ||
            count < this.policy.minReplicas ||
            count > this.policy.maxReplicas
        ) {
            throw new ValidationError('Replica count outside policy bounds');
        }

        while (this.pods.length < count) {
            this.pods.push(
                new Pod(this.name, this.resources)
            );
        }

        while (this.pods.length > count) {
            const pod = this.pods.pop();
            pod.phase = PodPhase.TERMINATED;
            pod.ready = false;
        }

        this.generation++;
    }

    get runningPods() {
        return this.pods.filter(
            pod => pod.phase === PodPhase.RUNNING && pod.ready
        );
    }

    get pendingPods() {
        return this.pods.filter(
            pod => pod.phase === PodPhase.PENDING
        );
    }

    averageMetrics() {
        const running = this.runningPods;

        if (!running.length) {
            return null;
        }

        return {
            cpu: running.reduce(
                (sum, pod) => sum + pod.utilization().cpu, 0
            ) / running.length,

            memory: running.reduce(
                (sum, pod) => sum + pod.utilization().memory, 0
            ) / running.length
        };
    }
}

class MetricCollector {
    async collect(deployment) {
        // Represents an asynchronous metrics-provider operation.
        await new Promise(resolve => setImmediate(resolve));

        const metrics = deployment.averageMetrics();

        if (metrics === null) {
            throw new ScalingError('No ready pods available for metrics');
        }

        return Object.freeze({
            timestamp: new Date().toISOString(),
            deployment: deployment.name,
            ...metrics
        });
    }
}

class HorizontalAutoscaler extends EventEmitter {
    constructor(deployment, metricCollector) {
        super();

        this.deployment = deployment;
        this.collector = metricCollector;
        this.busy = false;
    }

    async reconcile() {
        if (this.busy) {
            return {
                status: 'skipped',
                reason: 'Reconciliation already running'
            };
        }

        this.busy = true;

        try {
            const metrics = await this.collector.collect(
                this.deployment
            );

            const current = this.deployment.pods.length;
            const policy = this.deployment.policy;

            const cpuRatio = metrics.cpu / policy.targetCPU;

            let desired = Math.ceil(current * cpuRatio);

            const tolerance = policy.tolerance ?? 0.10;

            if (Math.abs(cpuRatio - 1) <= tolerance) {
                desired = current;
            }

            const maxScaleUp = policy.maxScaleUp ?? 4;
            const maxScaleDown = policy.maxScaleDown ?? 2;

            if (desired > current) {
                desired = Math.min(
                    desired,
                    current + maxScaleUp
                );
            } else if (desired < current) {
                desired = Math.max(
                    desired,
                    current - maxScaleDown
                );
            }

            desired = Math.max(
                policy.minReplicas,
                Math.min(desired, policy.maxReplicas)
            );

            this.deployment.scale(desired);

            const result = {
                status: desired > current
                    ? 'scaled_up'
                    : desired < current
                        ? 'scaled_down'
                        : 'stable',
                current,
                desired,
                metrics
            };

            this.emit('reconciled', result);

            return result;
        } finally {
            this.busy = false;
        }
    }
}

class VerticalAutoscaler {
    recommend(samples, resources) {
        if (!Array.isArray(samples) || samples.length === 0) {
            throw new ValidationError('VPA samples cannot be empty');
        }

        for (const sample of samples) {
            if (
                !Number.isFinite(sample.cpu) ||
                !Number.isFinite(sample.memory) ||
                sample.cpu < 0 ||
                sample.memory < 0
            ) {
                throw new ValidationError('Invalid VPA sample');
            }
        }

        const percentile = (values, p) => {
            const sorted = [...values].sort((a, b) => a - b);
            return sorted[
                Math.max(0, Math.ceil(sorted.length * p) - 1)
            ];
        };

        return Object.freeze({
            cpuRequest: Math.min(
                resources.cpuLimit,
                Math.max(
                    0.05,
                    percentile(samples.map(s => s.cpu), 0.90) * 1.20
                )
            ),

            memoryRequest: Math.min(
                resources.memoryLimit,
                Math.max(
                    32,
                    percentile(samples.map(s => s.memory), 0.90) * 1.20
                )
            ),

            mode: 'RecommendationOnly'
        });
    }
}

class ClusterNode {
    constructor(id, cpuCapacity, memoryCapacity) {
        assertPositive(cpuCapacity, 'node CPU capacity');
        assertPositive(memoryCapacity, 'node memory capacity');

        this.id = id;
        this.cpuCapacity = cpuCapacity;
        this.memoryCapacity = memoryCapacity;
        this.pods = new Map();
    }

    get allocatedCPU() {
        return [...this.pods.values()].reduce(
            (sum, pod) => sum + pod.resources.cpuRequest, 0
        );
    }

    get allocatedMemory() {
        return [...this.pods.values()].reduce(
            (sum, pod) => sum + pod.resources.memoryRequest, 0
        );
    }

    canFit(pod) {
        return (
            this.allocatedCPU + pod.resources.cpuRequest <= this.cpuCapacity &&
            this.allocatedMemory + pod.resources.memoryRequest <= this.memoryCapacity
        );
    }

    schedule(pod) {
        if (!this.canFit(pod)) return false;

        this.pods.set(pod.id, pod);
        pod.activate();

        return true;
    }
}

class ClusterAutoscaler extends EventEmitter {
    constructor({
        nodes,
        maxNodes,
        nodeCPU,
        nodeMemory
    }) {
        super();

        if (
            !Number.isInteger(maxNodes) ||
            maxNodes < nodes.length
        ) {
            throw new ValidationError('Invalid maximum node count');
        }

        this.nodes = [...nodes];
        this.maxNodes = maxNodes;
        this.nodeCPU = nodeCPU;
        this.nodeMemory = nodeMemory;
        this.sequence = nodes.length;
    }

    schedule(deployments) {
        const pending = deployments.flatMap(
            deployment => deployment.pendingPods
        );

        const unscheduled = [];

        for (const pod of pending) {
            const node = this.nodes.find(n => n.canFit(pod));

            if (node) {
                node.schedule(pod);
            } else {
                unscheduled.push(pod);
            }
        }

        while (unscheduled.length && this.nodes.length < this.maxNodes) {
            const node = new ClusterNode(
                `node-${++this.sequence}`,
                this.nodeCPU,
                this.nodeMemory
            );

            this.nodes.push(node);

            for (let i = unscheduled.length - 1; i >= 0; i--) {
                if (node.schedule(unscheduled[i])) {
                    unscheduled.splice(i, 1);
                }
            }

            this.emit('nodeAdded', node);
        }

        if (unscheduled.length) {
            this.emit('capacityFailure', {
                unscheduled: unscheduled.length
            });

            throw new CapacityError(
                `${unscheduled.length} pods cannot be scheduled`
            );
        }

        return this.nodes.length;
    }
}

async function main() {
    console.log('KUBERNETES SCALING ENGINE');
    console.log('='.repeat(45));

    const resources = createResourceSpec({
        cpuRequest: 0.5,
        memoryRequest: 256,
        cpuLimit: 1,
        memoryLimit: 512
    });

    const deployment = new Deployment(
        'inventory-api',
        resources,
        {
            minReplicas: 2,
            maxReplicas: 10,
            initialReplicas: 2,
            targetCPU: 70,
            tolerance: 0.10,
            maxScaleUp: 4,
            maxScaleDown: 2
        }
    );

    const cluster = new ClusterAutoscaler({
        nodes: [
            new ClusterNode('node-1', 4, 2048)
        ],
        maxNodes: 5,
        nodeCPU: 4,
        nodeMemory: 2048
    });

    cluster.on('nodeAdded', node => {
        console.log(`Cluster event: added ${node.id}`);
    });

    cluster.on('capacityFailure', event => {
        console.error('Cluster capacity failure:', event);
    });

    cluster.schedule([deployment]);

    const collector = new MetricCollector();
    const hpa = new HorizontalAutoscaler(
        deployment,
        collector
    );

    hpa.on('reconciled', result => {
        console.log('HPA event:', result.status);
    });

    const loads = [
        { cpu: 0.25, memory: 100 },
        { cpu: 0.35, memory: 150 },
        { cpu: 0.55, memory: 200 },
        { cpu: 0.80, memory: 300 },
        { cpu: 0.95, memory: 350 },
        { cpu: 0.30, memory: 160 }
    ];

    for (const load of loads) {
        for (const pod of deployment.runningPods) {
            pod.updateMetrics(load);
        }

        const result = await hpa.reconcile();

        cluster.schedule([deployment]);

        console.log({
            result: result.status,
            replicas: deployment.pods.length,
            ready: deployment.runningPods.length,
            nodes: cluster.nodes.length,
            cpuUtilization: result.metrics.cpu.toFixed(2)
        });
    }

    const samples = [
        { cpu: 0.30, memory: 120 },
        { cpu: 0.40, memory: 170 },
        { cpu: 0.55, memory: 210 },
        { cpu: 0.65, memory: 250 },
        { cpu: 0.80, memory: 320 }
    ];

    const vpa = new VerticalAutoscaler();

    console.log('\nVPA recommendation:');
    console.log(vpa.recommend(samples, resources));

    console.log('\nCluster allocation:');

    for (const node of cluster.nodes) {
        console.log({
            node: node.id,
            cpu: node.allocatedCPU,
            memory: node.allocatedMemory,
            pods: node.pods.size
        });
    }

    console.log('\nExecution completed.');
}

async function runTests() {
    const resources = createResourceSpec({
        cpuRequest: 0.5,
        memoryRequest: 256,
        cpuLimit: 1,
        memoryLimit: 512
    });

    const deployment = new Deployment('test-api', resources, {
        minReplicas: 2,
        maxReplicas: 8,
        initialReplicas: 2,
        targetCPU: 70
    });

    for (const pod of deployment.pods) {
        pod.activate();
        pod.updateMetrics({ cpu: 0.9, memory: 200 });
    }

    const hpa = new HorizontalAutoscaler(
        deployment,
        new MetricCollector()
    );

    const result = await hpa.reconcile();

    if (result.desired <= 2) {
        throw new Error('HPA scale-up test failed');
    }

    const vpa = new VerticalAutoscaler();

    const recommendation = vpa.recommend(
        [
            { cpu: 0.3, memory: 120 },
            { cpu: 0.5, memory: 180 },
            { cpu: 0.8, memory: 250 }
        ],
        resources
    );

    if (recommendation.cpuRequest <= 0) {
        throw new Error('VPA recommendation test failed');
    }

    const invalidPod = new Pod('test-api', resources);
    invalidPod.activate();

    const outcome = invalidPod.updateMetrics({
        cpu: 0.5,
        memory: 600
    });

    if (!outcome.terminated) {
        throw new Error('Memory-limit test failed');
    }

    console.log('All JavaScript tests passed.');
}

main().catch(error => {
    console.error('Execution failed:', error.message);
    process.exitCode = 1;
}).then(() => runTests()).catch(error => {
    console.error('Test failure:', error.message);
    process.exitCode = 1;
});
