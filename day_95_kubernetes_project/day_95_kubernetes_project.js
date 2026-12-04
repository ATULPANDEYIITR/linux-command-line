"use strict";

/*
 * Kubernetes Multi-Service Application Controller
 *
 * Node.js 18+
 * Standard library only.
 *
 * Demonstrates:
 * - Event-driven deployment orchestration
 * - Asynchronous service initialization
 * - Dependency management
 * - Replica scaling
 * - Health monitoring
 * - Rolling updates
 * - Failure recovery
 * - Deployment policy evaluation
 * - Structured deployment reporting
 */

const EventEmitter = require("node:events");
const crypto = require("node:crypto");

const DeploymentState = Object.freeze({
    CREATED: "CREATED",
    DEPLOYING: "DEPLOYING",
    AVAILABLE: "AVAILABLE",
    DEGRADED: "DEGRADED",
    FAILED: "FAILED"
});

const PodState = Object.freeze({
    PENDING: "PENDING",
    RUNNING: "RUNNING",
    READY: "READY",
    FAILED: "FAILED",
    TERMINATING: "TERMINATING"
});

class DeploymentError extends Error {
    constructor(message) {
        super(message);
        this.name = "DeploymentError";
    }
}

class ConfigurationError extends Error {
    constructor(message) {
        super(message);
        this.name = "ConfigurationError";
    }
}

function validateServiceDefinition(service) {
    if (!/^[a-z0-9]([-a-z0-9]*[a-z0-9])?$/.test(service.name)) {
        throw new ConfigurationError(
            `Invalid service name: ${service.name}`
        );
    }

    if (!Number.isInteger(service.port) ||
        service.port < 1 ||
        service.port > 65535) {
        throw new ConfigurationError(
            `Invalid port for ${service.name}`
        );
    }

    if (!Number.isInteger(service.replicas) ||
        service.replicas < 1 ||
        service.replicas > 100) {
        throw new ConfigurationError(
            `Invalid replica count for ${service.name}`
        );
    }

    if (typeof service.image !== "string" ||
        !service.image.trim() ||
        /\s/.test(service.image)) {
        throw new ConfigurationError(
            `Invalid image for ${service.name}`
        );
    }

    if (!Array.isArray(service.dependencies)) {
        throw new ConfigurationError(
            "Dependencies must be an array"
        );
    }
}

class Pod {
    constructor(serviceName, index, image) {
        this.id = crypto.randomUUID();
        this.name = `${serviceName}-${index}`;
        this.serviceName = serviceName;
        this.image = image;
        this.state = PodState.PENDING;
        this.ready = false;
        this.restartCount = 0;
    }

    async start() {
        if (this.state === PodState.FAILED) {
            this.restartCount++;
        }

        this.state = PodState.RUNNING;

        // Simulates container initialization.
        await Promise.resolve();

        this.state = PodState.READY;
        this.ready = true;

        return this;
    }

    fail() {
        this.state = PodState.FAILED;
        this.ready = false;
    }

    terminate() {
        this.state = PodState.TERMINATING;
        this.ready = false;
    }
}

class ServiceDeployment {
    constructor(definition) {
        validateServiceDefinition(definition);

        this.definition = {
            ...definition,
            dependencies: [...definition.dependencies]
        };

        this.pods = [];
        this.state = DeploymentState.CREATED;
        this.generation = 1;
        this.events = [];
    }

    recordEvent(type, details = {}) {
        this.events.push({
            timestamp: new Date().toISOString(),
            type,
            details
        });
    }

    async deploy() {
        this.state = DeploymentState.DEPLOYING;

        try {
            const newPods = [];

            for (let i = 0; i < this.definition.replicas; i++) {
                const pod = new Pod(
                    this.definition.name,
                    i,
                    this.definition.image
                );

                await pod.start();
                newPods.push(pod);
            }

            this.pods = newPods;
            this.state = DeploymentState.AVAILABLE;

            this.recordEvent("DEPLOYMENT_AVAILABLE", {
                replicas: this.pods.length
            });

        } catch (error) {
            this.state = DeploymentState.FAILED;
            this.recordEvent("DEPLOYMENT_FAILED", {
                message: error.message
            });

            throw error;
        }
    }

    async scale(targetReplicas) {
        if (!Number.isInteger(targetReplicas) ||
            targetReplicas < 1 ||
            targetReplicas > 100) {
            throw new ConfigurationError(
                "Replicas must be between 1 and 100"
            );
        }

        const current = this.pods.length;

        if (targetReplicas > current) {
            const additions = [];

            for (let i = current; i < targetReplicas; i++) {
                additions.push(
                    new Pod(
                        this.definition.name,
                        i,
                        this.definition.image
                    )
                );
            }

            // Independent replicas can initialize concurrently.
            await Promise.all(
                additions.map(pod => pod.start())
            );

            this.pods.push(...additions);

        } else if (targetReplicas < current) {
            const removed = this.pods.splice(targetReplicas);

            removed.forEach(pod => pod.terminate());
        }

        this.definition.replicas = targetReplicas;
        this.generation++;

        this.refreshState();

        this.recordEvent("SCALED", {
            replicas: targetReplicas
        });
    }

    refreshState() {
        const ready = this.pods.filter(
            pod => pod.ready
        ).length;

        if (ready === this.pods.length && ready > 0) {
            this.state = DeploymentState.AVAILABLE;
        } else if (ready > 0) {
            this.state = DeploymentState.DEGRADED;
        } else {
            this.state = DeploymentState.FAILED;
        }
    }

    async rollingUpdate(newImage) {
        if (typeof newImage !== "string" ||
            !newImage.trim() ||
            /\s/.test(newImage)) {
            throw new ConfigurationError("Invalid image reference");
        }

        const oldImage = this.definition.image;

        const previousPods = this.pods.map(pod => ({
            name: pod.name,
            image: pod.image
        }));

        try {
            for (let index = 0; index < this.pods.length; index++) {
                const readyCount = this.pods.filter(
                    pod => pod.ready
                ).length;

                if (readyCount <= 1) {
                    throw new DeploymentError(
                        "Rolling update cannot continue without a spare ready replica"
                    );
                }

                const oldPod = this.pods[index];

                oldPod.terminate();

                const replacement = new Pod(
                    this.definition.name,
                    index,
                    newImage
                );

                await replacement.start();

                this.pods[index] = replacement;
            }

            this.definition.image = newImage;
            this.generation++;

            this.refreshState();

            this.recordEvent("ROLLING_UPDATE_COMPLETED", {
                image: newImage
            });

        } catch (error) {
            this.definition.image = oldImage;

            this.pods = previousPods.map((previous, index) => {
                const pod = new Pod(
                    this.definition.name,
                    index,
                    previous.image
                );

                pod.state = PodState.READY;
                pod.ready = true;

                return pod;
            });

            this.refreshState();

            this.recordEvent("ROLLING_UPDATE_ROLLED_BACK", {
                reason: error.message
            });

            throw error;
        }
    }

    report() {
        return {
            name: this.definition.name,
            image: this.definition.image,
            state: this.state,
            desiredReplicas: this.definition.replicas,
            availableReplicas: this.pods.filter(
                pod => pod.ready
            ).length,
            generation: this.generation,
            pods: this.pods.map(pod => ({
                name: pod.name,
                state: pod.state,
                image: pod.image,
                restartCount: pod.restartCount
            }))
        };
    }
}

class DeploymentPolicy {
    constructor(options = {}) {
        this.minimumReadyReplicas =
            options.minimumReadyReplicas ?? 1;

        this.requireHealthyDependencies =
            options.requireHealthyDependencies ?? true;

        this.requireResourceLimits =
            options.requireResourceLimits ?? true;
    }

    evaluate(deployment, allDeployments) {
        const reasons = [];

        const ready = deployment.pods.filter(
            pod => pod.ready
        ).length;

        if (ready < this.minimumReadyReplicas) {
            reasons.push("Minimum ready replicas not satisfied");
        }

        if (this.requireResourceLimits &&
            !deployment.definition.resources?.limits) {
            reasons.push("Container resource limits are missing");
        }

        if (this.requireHealthyDependencies) {
            for (const dependency of deployment.definition.dependencies) {
                const target = allDeployments.get(dependency);

                if (!target ||
                    target.state !== DeploymentState.AVAILABLE) {
                    reasons.push(
                        `Dependency unavailable: ${dependency}`
                    );
                }
            }
        }

        return {
            allowed: reasons.length === 0,
            reasons
        };
    }
}

class ApplicationController extends EventEmitter {
    constructor(namespace, policy) {
        super();

        this.namespace = namespace;
        this.policy = policy;
        this.deployments = new Map();
        this.order = [];
    }

    register(definition) {
        if (this.deployments.has(definition.name)) {
            throw new DeploymentError(
                `Duplicate deployment: ${definition.name}`
            );
        }

        const deployment = new ServiceDeployment(definition);

        this.deployments.set(definition.name, deployment);
        this.order.push(definition.name);

        this.emit("registered", {
            service: definition.name
        });
    }

    validateDependencies() {
        for (const deployment of this.deployments.values()) {
            for (const dependency of deployment.definition.dependencies) {
                if (!this.deployments.has(dependency)) {
                    throw new ConfigurationError(
                        `Unknown dependency ${dependency}`
                    );
                }
            }
        }

        // Detect circular dependencies using depth-first traversal.
        const visiting = new Set();
        const visited = new Set();

        const visit = name => {
            if (visiting.has(name)) {
                throw new ConfigurationError(
                    `Circular dependency detected at ${name}`
                );
            }

            if (visited.has(name)) {
                return;
            }

            visiting.add(name);

            const deployment = this.deployments.get(name);

            for (const dependency of deployment.definition.dependencies) {
                visit(dependency);
            }

            visiting.delete(name);
            visited.add(name);
        };

        for (const name of this.order) {
            visit(name);
        }
    }

    topologicalOrder() {
        this.validateDependencies();

        const visited = new Set();
        const result = [];

        const visit = name => {
            if (visited.has(name)) {
                return;
            }

            const deployment = this.deployments.get(name);

            for (const dependency of deployment.definition.dependencies) {
                visit(dependency);
            }

            visited.add(name);
            result.push(name);
        };

        for (const name of this.order) {
            visit(name);
        }

        return result;
    }

    async deployAll() {
        const ordered = this.topologicalOrder();

        for (const name of ordered) {
            const deployment = this.deployments.get(name);

            const decision = this.policy.evaluate(
                deployment,
                this.deployments
            );

            // Dependencies must be ready before deployment begins.
            for (const dependency of deployment.definition.dependencies) {
                const dependencyDeployment =
                    this.deployments.get(dependency);

                if (dependencyDeployment.state !== DeploymentState.AVAILABLE) {
                    throw new DeploymentError(
                        `Dependency ${dependency} is not available`
                    );
                }
            }

            await deployment.deploy();

            if (deployment.state !== DeploymentState.AVAILABLE) {
                throw new DeploymentError(
                    `Deployment failed: ${name}`
                );
            }

            this.emit("deployed", deployment.report());
        }
    }

    async scale(name, replicas) {
        const deployment = this.get(name);

        await deployment.scale(replicas);

        this.emit("scaled", deployment.report());
    }

    async update(name, image) {
        const deployment = this.get(name);

        await deployment.rollingUpdate(image);

        this.emit("updated", deployment.report());
    }

    get(name) {
        const deployment = this.deployments.get(name);

        if (!deployment) {
            throw new DeploymentError(
                `Unknown deployment: ${name}`
            );
        }

        return deployment;
    }

    report() {
        return {
            namespace: this.namespace,
            deployments: Array.from(
                this.deployments.values(),
                deployment => deployment.report()
            )
        };
    }
}

function createDefinitions() {
    return [
        {
            name: "postgres",
            image: "postgres:17",
            port: 5432,
            replicas: 1,
            dependencies: [],
            resources: {
                limits: {
                    cpu: "1",
                    memory: "1Gi"
                }
            }
        },
        {
            name: "redis",
            image: "redis:7.4",
            port: 6379,
            replicas: 1,
            dependencies: [],
            resources: {
                limits: {
                    cpu: "500m",
                    memory: "512Mi"
                }
            }
        },
        {
            name: "user-service",
            image: "nginx:1.27",
            port: 8001,
            replicas: 2,
            dependencies: ["postgres"],
            resources: {
                limits: {
                    cpu: "500m",
                    memory: "512Mi"
                }
            }
        },
        {
            name: "product-service",
            image: "nginx:1.27",
            port: 8002,
            replicas: 2,
            dependencies: ["postgres", "redis"],
            resources: {
                limits: {
                    cpu: "500m",
                    memory: "512Mi"
                }
            }
        },
        {
            name: "order-service",
            image: "nginx:1.27",
            port: 8003,
            replicas: 2,
            dependencies: ["postgres", "redis"],
            resources: {
                limits: {
                    cpu: "500m",
                    memory: "512Mi"
                }
            }
        },
        {
            name: "api-gateway",
            image: "nginx:1.27",
            port: 8080,
            replicas: 3,
            dependencies: [
                "user-service",
                "product-service",
                "order-service"
            ],
            resources: {
                limits: {
                    cpu: "1",
                    memory: "512Mi"
                }
            }
        }
    ];
}

async function runTests() {
    const deployment = new ServiceDeployment({
        name: "test-service",
        image: "nginx:1.27",
        port: 8080,
        replicas: 2,
        dependencies: [],
        resources: {
            limits: {
                cpu: "500m",
                memory: "512Mi"
            }
        }
    });

    await deployment.deploy();

    if (deployment.report().availableReplicas !== 2) {
        throw new Error("Initial deployment test failed");
    }

    await deployment.scale(4);

    if (deployment.pods.length !== 4) {
        throw new Error("Scaling test failed");
    }

    await deployment.scale(2);
    await deployment.rollingUpdate("nginx:1.28");

    if (deployment.definition.image !== "nginx:1.28") {
        throw new Error("Rolling update test failed");
    }

    try {
        await deployment.scale(0);
        throw new Error("Invalid scaling was accepted");
    } catch (error) {
        if (!(error instanceof ConfigurationError)) {
            throw error;
        }
    }

    console.log("All JavaScript tests passed");
}

async function main() {
    try {
        await runTests();

        const policy = new DeploymentPolicy({
            minimumReadyReplicas: 1,
            requireHealthyDependencies: true,
            requireResourceLimits: true
        });

        const controller = new ApplicationController(
            "application",
            policy
        );

        controller.on("deployed", event => {
            console.log(`Available: ${event.name}`);
        });

        controller.on("scaled", event => {
            console.log(
                `Scaled ${event.name} to ${event.desiredReplicas}`
            );
        });

        controller.on("updated", event => {
            console.log(`Updated: ${event.name}`);
        });

        for (const definition of createDefinitions()) {
            controller.register(definition);
        }

        await controller.deployAll();

        await controller.scale("user-service", 4);

        await controller.update(
            "product-service",
            "nginx:1.28"
        );

        console.log("\nAPPLICATION REPORT");

        console.log(
            JSON.stringify(controller.report(), null, 2)
        );

    } catch (error) {
        console.error("Controller failure:", error.message);
        process.exitCode = 1;
    }
}

if (require.main === module) {
    main();
}

module.exports = {
    Pod,
    ServiceDeployment,
    DeploymentPolicy,
    ApplicationController,
    validateServiceDefinition
};
