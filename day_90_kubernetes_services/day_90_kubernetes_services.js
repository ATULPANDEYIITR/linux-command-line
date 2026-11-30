"use strict";

/*
 * Kubernetes Services: Event-driven networking and service discovery.
 *
 * Node.js 18+
 *
 * Models:
 * - Pod registration and readiness events
 * - Service selectors
 * - Endpoint reconciliation
 * - ClusterIP
 * - NodePort
 * - LoadBalancer
 * - DNS resolution
 * - Round-robin traffic distribution
 * - Session affinity
 * - Network policy evaluation
 * - Service lifecycle
 * - Asynchronous health checks
 * - Failure handling
 */

const { EventEmitter } = require("node:events");
const assert = require("node:assert/strict");

const ServiceType = Object.freeze({
    CLUSTER_IP: "ClusterIP",
    NODE_PORT: "NodePort",
    LOAD_BALANCER: "LoadBalancer"
});

const PodState = Object.freeze({
    RUNNING: "Running",
    PENDING: "Pending",
    TERMINATING: "Terminating",
    FAILED: "Failed"
});

class KubernetesError extends Error {
    constructor(message, code = "KUBERNETES_ERROR") {
        super(message);
        this.name = "KubernetesError";
        this.code = code;
    }
}

class Pod {
    constructor({
        name,
        namespace = "default",
        labels = {},
        ip,
        ports,
        ready = true
    }) {
        if (!name || !namespace) {
            throw new KubernetesError("Pod identity is required");
        }

        if (!netIsIPv4(ip)) {
            throw new KubernetesError("Invalid pod IPv4 address");
        }

        if (!ports || typeof ports !== "object") {
            throw new KubernetesError("Container ports are required");
        }

        for (const [portName, port] of Object.entries(ports)) {
            if (!portName || !Number.isInteger(port) ||
                port < 1 || port > 65535) {
                throw new KubernetesError("Invalid container port");
            }
        }

        this.name = name;
        this.namespace = namespace;
        this.labels = Object.freeze({ ...labels });
        this.ip = ip;
        this.ports = Object.freeze({ ...ports });
        this.ready = Boolean(ready);
        this.state = PodState.RUNNING;
    }
}

function netIsIPv4(ip) {
    if (typeof ip !== "string") return false;

    const parts = ip.split(".");
    return parts.length === 4 &&
        parts.every(p =>
            /^\d+$/.test(p) &&
            Number(p) >= 0 &&
            Number(p) <= 255 &&
            String(Number(p)) === p
        );
}

function matchesSelector(labels, selector) {
    return Object.entries(selector).every(
        ([key, value]) => labels[key] === value
    );
}

class Service {
    constructor(config) {
        const {
            name,
            namespace = "default",
            type = ServiceType.CLUSTER_IP,
            selector,
            port,
            targetPort,
            nodePort = null,
            clusterIP = null,
            externalIP = null,
            sessionAffinity = false
        } = config;

        if (!name || !namespace) {
            throw new KubernetesError("Service identity is required");
        }

        if (!Object.values(ServiceType).includes(type)) {
            throw new KubernetesError("Unsupported service type");
        }

        if (!selector || typeof selector !== "object" ||
            Object.keys(selector).length === 0) {
            throw new KubernetesError("A non-empty selector is required");
        }

        for (const p of [port, targetPort]) {
            if (!Number.isInteger(p) || p < 1 || p > 65535) {
                throw new KubernetesError("Invalid service port");
            }
        }

        if (type === ServiceType.NODE_PORT ||
            type === ServiceType.LOAD_BALANCER) {
            if (!Number.isInteger(nodePort) ||
                nodePort < 30000 || nodePort > 32767) {
                throw new KubernetesError("Invalid NodePort");
            }
        }

        if (type === ServiceType.LOAD_BALANCER && !externalIP) {
            throw new KubernetesError(
                "LoadBalancer requires an external IP"
            );
        }

        if (clusterIP && !netIsIPv4(clusterIP)) {
            throw new KubernetesError("Invalid ClusterIP");
        }

        if (externalIP && !netIsIPv4(externalIP)) {
            throw new KubernetesError("Invalid external IP");
        }

        this.name = name;
        this.namespace = namespace;
        this.type = type;
        this.selector = Object.freeze({ ...selector });
        this.port = port;
        this.targetPort = targetPort;
        this.nodePort = nodePort;
        this.clusterIP = clusterIP;
        this.externalIP = externalIP;
        this.sessionAffinity = sessionAffinity;
        this.endpoints = [];
        this.affinity = new Map();
        this.cursor = 0;
        this.state = "Active";
    }

    get key() {
        return `${this.namespace}/${this.name}`;
    }
}

class NetworkPolicyEngine {
    constructor() {
        this.denials = [];
    }

    deny(source, destination, port) {
        this.denials.push({
            source,
            destination,
            port
        });
    }

    allows(source, destination, port) {
        return !this.denials.some(rule =>
            rule.source === source &&
            rule.destination === destination &&
            rule.port === port
        );
    }
}

class KubernetesCluster extends EventEmitter {
    constructor(name) {
        super();

        this.name = name;
        this.pods = new Map();
        this.services = new Map();
        this.nodes = new Map();
        this.clusterIPs = new Set();
        this.nodePorts = new Set();
        this.externalIPs = new Set();
        this.networkPolicies = new NetworkPolicyEngine();

        this.on("podAdded", pod => {
            this.reconcileNamespace(pod.namespace);
        });

        this.on("podReadinessChanged", pod => {
            this.reconcileNamespace(pod.namespace);
        });

        this.on("podRemoved", pod => {
            this.reconcileNamespace(pod.namespace);
        });
    }

    addNode(name, ip) {
        if (!name || !netIsIPv4(ip)) {
            throw new KubernetesError("Invalid node configuration");
        }

        if (this.nodes.has(name)) {
            throw new KubernetesError("Node already exists");
        }

        this.nodes.set(name, { name, ip });
    }

    addPod(config) {
        const pod = new Pod(config);

        if (this.pods.has(pod.name)) {
            throw new KubernetesError("Pod already exists");
        }

        if ([...this.pods.values()].some(p => p.ip === pod.ip)) {
            throw new KubernetesError("Duplicate pod IP");
        }

        this.pods.set(pod.name, pod);
        this.emit("podAdded", pod);

        return pod;
    }

    addService(config) {
        const service = new Service(config);

        if (this.services.has(service.key)) {
            throw new KubernetesError("Service already exists");
        }

        if (service.clusterIP &&
            this.clusterIPs.has(service.clusterIP)) {
            throw new KubernetesError("ClusterIP conflict");
        }

        if (service.nodePort &&
            this.nodePorts.has(service.nodePort)) {
            throw new KubernetesError("NodePort conflict");
        }

        if (service.externalIP &&
            this.externalIPs.has(service.externalIP)) {
            throw new KubernetesError("External IP conflict");
        }

        if (service.clusterIP) {
            this.clusterIPs.add(service.clusterIP);
        }

        if (service.nodePort) {
            this.nodePorts.add(service.nodePort);
        }

        if (service.externalIP) {
            this.externalIPs.add(service.externalIP);
        }

        this.services.set(service.key, service);
        this.reconcile(service);

        this.emit("serviceAdded", service);
        return service;
    }

    reconcile(service) {
        const endpoints = [];

        for (const pod of this.pods.values()) {
            if (pod.namespace !== service.namespace) continue;

            if (pod.state !== PodState.RUNNING) continue;

            if (!matchesSelector(pod.labels, service.selector)) {
                continue;
            }

            const hasPort = Object.values(pod.ports).includes(
                service.targetPort
            );

            if (!hasPort) continue;

            endpoints.push(Object.freeze({
                podName: pod.name,
                ip: pod.ip,
                port: service.targetPort,
                ready: pod.ready
            }));
        }

        service.endpoints = endpoints;
        service.cursor = 0;

        this.emit("endpointsUpdated", {
            service: service.key,
            count: endpoints.length
        });
    }

    reconcileNamespace(namespace) {
        for (const service of this.services.values()) {
            if (service.namespace === namespace) {
                this.reconcile(service);
            }
        }
    }

    setPodReadiness(name, ready) {
        const pod = this.pods.get(name);

        if (!pod) {
            throw new KubernetesError("Pod not found");
        }

        pod.ready = Boolean(ready);
        this.emit("podReadinessChanged", pod);
    }

    removePod(name) {
        const pod = this.pods.get(name);

        if (!pod) {
            throw new KubernetesError("Pod not found");
        }

        pod.state = PodState.TERMINATING;
        this.pods.delete(name);
        this.emit("podRemoved", pod);
    }

    resolveDNS(name, namespace = "default") {
        const service = this.services.get(`${namespace}/${name}`);

        if (!service) {
            throw new KubernetesError(
                "DNS resolution failed",
                "DNS_NOT_FOUND"
            );
        }

        return {
            hostname:
                `${name}.${namespace}.svc.cluster.local`,
            address: service.clusterIP
        };
    }

    selectEndpoint(service, clientIP = null) {
        const ready = service.endpoints.filter(ep => ep.ready);

        if (ready.length === 0) {
            throw new KubernetesError(
                "No ready endpoints",
                "NO_READY_ENDPOINTS"
            );
        }

        if (service.sessionAffinity && clientIP) {
            const previous = service.affinity.get(clientIP);

            const existing = ready.find(
                ep => ep.podName === previous
            );

            if (existing) return existing;
        }

        // Round-robin distribution avoids repeatedly choosing
        // the same endpoint when traffic volume is low.
        const selected = ready[service.cursor % ready.length];
        service.cursor = (service.cursor + 1) % ready.length;

        if (service.sessionAffinity && clientIP) {
            service.affinity.set(clientIP, selected.podName);
        }

        return selected;
    }

    route({
        serviceName,
        namespace = "default",
        sourceNamespace = "default",
        entry = ServiceType.CLUSTER_IP,
        nodeName = null,
        clientIP = null
    }) {
        const service = this.services.get(
            `${namespace}/${serviceName}`
        );

        if (!service) {
            throw new KubernetesError("Service not found");
        }

        if (service.type === ServiceType.CLUSTER_IP &&
            entry !== ServiceType.CLUSTER_IP) {
            throw new KubernetesError("Invalid ClusterIP entry");
        }

        if (service.type === ServiceType.NODE_PORT &&
            entry !== ServiceType.NODE_PORT) {
            throw new KubernetesError("NodePort entry required");
        }

        if (service.type === ServiceType.LOAD_BALANCER &&
            entry !== ServiceType.LOAD_BALANCER &&
            entry !== ServiceType.NODE_PORT) {
            throw new KubernetesError("Invalid LoadBalancer entry");
        }

        if (entry === ServiceType.NODE_PORT &&
            !this.nodes.has(nodeName)) {
            throw new KubernetesError("Unknown worker node");
        }

        if (!this.networkPolicies.allows(
            sourceNamespace,
            namespace,
            service.port
        )) {
            throw new KubernetesError(
                "Traffic denied by network policy",
                "POLICY_DENIED"
            );
        }

        const endpoint = this.selectEndpoint(service, clientIP);

        return {
            service: service.key,
            serviceType: service.type,
            servicePort: service.port,
            endpoint,
            destination: `${endpoint.ip}:${endpoint.port}`
        };
    }

    async healthCheck(serviceName, namespace = "default") {
        const service = this.services.get(
            `${namespace}/${serviceName}`
        );

        if (!service) {
            throw new KubernetesError("Service not found");
        }

        // Promise-based health check represents asynchronous
        // monitoring or an external endpoint probe.
        return Promise.resolve({
            service: service.key,
            healthy: service.endpoints.some(ep => ep.ready),
            readyEndpoints: service.endpoints.filter(
                ep => ep.ready
            ).length
        });
    }

    report() {
        return [...this.services.values()].map(service => ({
            service: service.key,
            type: service.type,
            clusterIP: service.clusterIP,
            nodePort: service.nodePort,
            externalIP: service.externalIP,
            endpoints: service.endpoints.length,
            ready: service.endpoints.filter(ep => ep.ready).length
        }));
    }
}

async function main() {
    const cluster = new KubernetesCluster("production");

    cluster.addNode("worker-1", "192.168.1.11");
    cluster.addNode("worker-2", "192.168.1.12");

    cluster.addPod({
        name: "api-1",
        namespace: "production",
        labels: { app: "api", version: "v1" },
        ip: "10.244.1.10",
        ports: { http: 8080 }
    });

    cluster.addPod({
        name: "api-2",
        namespace: "production",
        labels: { app: "api", version: "v1" },
        ip: "10.244.2.10",
        ports: { http: 8080 }
    });

    cluster.addPod({
        name: "api-3",
        namespace: "production",
        labels: { app: "api", version: "v2" },
        ip: "10.244.3.10",
        ports: { http: 8080 }
    });

    cluster.addService({
        name: "api",
        namespace: "production",
        type: ServiceType.CLUSTER_IP,
        selector: { app: "api" },
        port: 80,
        targetPort: 8080,
        clusterIP: "10.96.0.10",
        sessionAffinity: true
    });

    cluster.addService({
        name: "api-nodeport",
        namespace: "production",
        type: ServiceType.NODE_PORT,
        selector: { app: "api" },
        port: 80,
        targetPort: 8080,
        nodePort: 30080,
        clusterIP: "10.96.0.11"
    });

    cluster.addService({
        name: "api-public",
        namespace: "production",
        type: ServiceType.LOAD_BALANCER,
        selector: { app: "api", version: "v1" },
        port: 443,
        targetPort: 8080,
        nodePort: 30443,
        clusterIP: "10.96.0.12",
        externalIP: "203.0.113.20"
    });

    cluster.on("endpointsUpdated", event => {
        console.log("Endpoint reconciliation:", event);
    });

    console.log("\nService report:");
    console.table(cluster.report());

    console.log("\nDNS:");
    console.log(cluster.resolveDNS("api", "production"));

    console.log("\nClusterIP routing:");
    console.log(cluster.route({
        serviceName: "api",
        namespace: "production",
        clientIP: "10.0.0.5"
    }));

    console.log("\nNodePort routing:");
    console.log(cluster.route({
        serviceName: "api-nodeport",
        namespace: "production",
        entry: ServiceType.NODE_PORT,
        nodeName: "worker-1"
    }));

    console.log("\nLoadBalancer routing:");
    console.log(cluster.route({
        serviceName: "api-public",
        namespace: "production",
        entry: ServiceType.LOAD_BALANCER
    }));

    console.log("\nAsynchronous health check:");
    console.log(await cluster.healthCheck("api", "production"));

    cluster.setPodReadiness("api-1", false);

    console.log("\nAfter readiness change:");
    console.log(await cluster.healthCheck("api", "production"));

    // Verify selector isolation and endpoint removal.
    assert.equal(
        cluster.services.get("production/api-public")
            .endpoints.length,
        2
    );

    // Verify network policy enforcement.
    cluster.networkPolicies.deny("frontend", "production", 80);

    assert.throws(
        () => cluster.route({
            serviceName: "api",
            namespace: "production",
            sourceNamespace: "frontend"
        }),
        error => error.code === "POLICY_DENIED"
    );

    console.log("\nAll assertions passed.");
}

main().catch(error => {
    console.error("Cluster execution failed:", error.message);
    process.exitCode = 1;
});
