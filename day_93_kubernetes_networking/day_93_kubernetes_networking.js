"use strict";

/*
 * Kubernetes Networking
 *
 * Event-driven networking control-plane simulation.
 *
 * Covers:
 * - CNI IP allocation
 * - Pod networking
 * - Service discovery
 * - Endpoint selection
 * - NetworkPolicy evaluation
 * - Ingress routing
 * - Asynchronous health checks
 *
 * Runtime: Node.js 18+
 */

const { EventEmitter } = require("node:events");
const net = require("node:net");
const crypto = require("node:crypto");

// ============================================================
// 1. ERRORS AND CONSTANTS
// ============================================================

class NetworkError extends Error {}
class ValidationError extends NetworkError {}
class ConnectivityError extends NetworkError {}

const PodPhase = Object.freeze({
    PENDING: "Pending",
    RUNNING: "Running",
    FAILED: "Failed",
    TERMINATED: "Terminated"
});

const Protocol = Object.freeze({
    TCP: "TCP",
    UDP: "UDP"
});

const PolicyDirection = Object.freeze({
    INGRESS: "Ingress",
    EGRESS: "Egress"
});

const MAX_PORT = 65535;

// ============================================================
// 2. VALIDATION
// ============================================================

function validateName(value, field = "name") {
    if (
        typeof value !== "string" ||
        !/^[a-z0-9]([-a-z0-9]*[a-z0-9])?$/.test(value) ||
        value.length > 63
    ) {
        throw new ValidationError(`Invalid ${field}: ${value}`);
    }
}

function validateIPv4(address) {
    if (net.isIP(address) !== 4) {
        throw new ValidationError(`Invalid IPv4 address: ${address}`);
    }
}

function validatePort(port) {
    if (!Number.isInteger(port) || port < 1 || port > MAX_PORT) {
        throw new ValidationError(`Invalid port: ${port}`);
    }
}

function matchesLabels(selector, labels) {
    return Object.entries(selector).every(
        ([key, value]) => labels[key] === value
    );
}

function deepFreeze(object) {
    Object.freeze(object);

    Object.values(object).forEach(value => {
        if (value && typeof value === "object" && !Object.isFrozen(value)) {
            deepFreeze(value);
        }
    });

    return object;
}

// ============================================================
// 3. CIDR AND CNI
// ============================================================

function ipv4ToNumber(address) {
    validateIPv4(address);

    return address.split(".").reduce(
        (result, octet) => ((result << 8) | Number(octet)) >>> 0,
        0
    );
}

function numberToIPv4(number) {
    return [
        (number >>> 24) & 255,
        (number >>> 16) & 255,
        (number >>> 8) & 255,
        number & 255
    ].join(".");
}

class CIDRPool {
    constructor(cidr) {
        const match = cidr.match(
            /^(\d{1,3}(?:\.\d{1,3}){3})\/(\d{1,2})$/
        );

        if (!match) {
            throw new ValidationError("Invalid CIDR notation.");
        }

        const [, address, prefixText] = match;
        const prefix = Number(prefixText);

        if (prefix < 16 || prefix > 30) {
            throw new ValidationError(
                "Supported prefix range is /16 through /30."
            );
        }

        const addressNumber = ipv4ToNumber(address);
        const mask = (0xFFFFFFFF << (32 - prefix)) >>> 0;

        if ((addressNumber & mask) !== addressNumber) {
            throw new ValidationError("CIDR contains host bits.");
        }

        this.cidr = cidr;
        this.network = addressNumber;
        this.broadcast = (addressNumber | (~mask >>> 0)) >>> 0;
        this.next = this.network + 1;
        this.allocated = new Set();
        this.released = [];
    }

    allocate() {
        if (this.released.length > 0) {
            const reused = this.released.pop();
            this.allocated.add(reused);
            return reused;
        }

        while (this.next < this.broadcast) {
            const address = numberToIPv4(this.next++);

            if (!this.allocated.has(address)) {
                this.allocated.add(address);
                return address;
            }
        }

        throw new NetworkError(`CIDR exhausted: ${this.cidr}`);
    }

    release(address) {
        if (!this.allocated.has(address)) {
            throw new NetworkError(`IP not allocated: ${address}`);
        }

        this.allocated.delete(address);
        this.released.push(address);
    }
}

class CNIPlugin extends EventEmitter {
    constructor(name, cidr) {
        super();
        validateName(name);
        this.name = name;
        this.pool = new CIDRPool(cidr);
    }

    setupPod(pod) {
        const address = this.pool.allocate();

        pod.ip = address;
        pod.phase = PodPhase.RUNNING;

        this.emit("pod:network-ready", {
            pod: pod.name,
            ip: address,
            plugin: this.name
        });

        return address;
    }

    teardownPod(pod) {
        if (!pod.ip) {
            throw new NetworkError("Pod has no allocated address.");
        }

        this.pool.release(pod.ip);
        pod.ip = null;
        pod.phase = PodPhase.TERMINATED;

        this.emit("pod:network-removed", pod.name);
    }
}

// ============================================================
// 4. POD AND NODE DOMAIN
// ============================================================

class Node {
    constructor(name, cidr, internalIP, cni) {
        validateName(name);
        validateIPv4(internalIP);

        this.name = name;
        this.cidr = cidr;
        this.internalIP = internalIP;
        this.cni = cni;
    }
}

class Pod {
    constructor({ name, namespace, node, labels, ports = {} }) {
        validateName(name);
        validateName(namespace);

        if (!(node instanceof Node)) {
            throw new ValidationError("A valid Node is required.");
        }

        this.id = crypto.randomUUID();
        this.name = name;
        this.namespace = namespace;
        this.node = node;
        this.labels = Object.freeze({ ...labels });
        this.ports = Object.freeze({ ...ports });
        this.ip = null;
        this.phase = PodPhase.PENDING;

        Object.values(this.ports).forEach(validatePort);
    }
}

// ============================================================
// 5. NETWORK POLICY
// ============================================================

class NetworkPolicy {
    constructor({
        name,
        namespace,
        selector,
        policyTypes = ["Ingress"],
        ingress = [],
        egress = []
    }) {
        validateName(name);
        validateName(namespace);

        if (!policyTypes.every(
            direction => ["Ingress", "Egress"].includes(direction)
        )) {
            throw new ValidationError("Invalid policy type.");
        }

        this.name = name;
        this.namespace = namespace;
        this.selector = deepFreeze({ ...selector });
        this.policyTypes = new Set(policyTypes);

        this.rules = {
            Ingress: ingress.map(rule => deepFreeze({ ...rule })),
            Egress: egress.map(rule => deepFreeze({ ...rule }))
        };
    }
}

class PolicyEvaluator {
    constructor() {
        this.policies = new Map();
    }

    add(policy) {
        const key = `${policy.namespace}/${policy.name}`;

        if (this.policies.has(key)) {
            throw new ValidationError("Duplicate network policy.");
        }

        this.policies.set(key, policy);
    }

    matchingPolicies(pod, direction) {
        return [...this.policies.values()].filter(policy =>
            policy.namespace === pod.namespace &&
            policy.policyTypes.has(direction) &&
            matchesLabels(policy.selector, pod.labels)
        );
    }

    evaluateRule(rule, peer, protocol, port) {
        if (rule.protocol !== protocol) return false;

        if (rule.port !== undefined && rule.port !== port) {
            return false;
        }

        if (
            rule.namespace !== undefined &&
            rule.namespace !== peer.namespace
        ) {
            return false;
        }

        if (
            rule.podSelector &&
            !matchesLabels(rule.podSelector, peer.labels)
        ) {
            return false;
        }

        return true;
    }

    allows(source, destination, protocol, port) {
        validatePort(port);

        if (!Object.values(Protocol).includes(protocol)) {
            throw new ValidationError("Unsupported protocol.");
        }

        const directions = [
            {
                selectedPod: destination,
                peer: source,
                direction: PolicyDirection.INGRESS
            },
            {
                selectedPod: source,
                peer: destination,
                direction: PolicyDirection.EGRESS
            }
        ];

        for (const item of directions) {
            const policies = this.matchingPolicies(
                item.selectedPod,
                item.direction
            );

            if (policies.length === 0) continue;

            const permitted = policies.some(policy =>
                policy.rules[item.direction].some(rule =>
                    this.evaluateRule(
                        rule,
                        item.peer,
                        protocol,
                        port
                    )
                )
            );

            if (!permitted) return false;
        }

        return true;
    }
}

// ============================================================
// 6. SERVICE DISCOVERY
// ============================================================

class Service {
    constructor({
        name,
        namespace,
        selector,
        port,
        targetPort,
        protocol = Protocol.TCP
    }) {
        validateName(name);
        validateName(namespace);
        validatePort(port);
        validatePort(targetPort);

        this.name = name;
        this.namespace = namespace;
        this.selector = Object.freeze({ ...selector });
        this.port = port;
        this.targetPort = targetPort;
        this.protocol = protocol;
        this.clusterIP = null;
    }
}

class ServiceController extends EventEmitter {
    constructor() {
        super();
        this.services = new Map();
        this.pods = new Map();
        this.nextClusterIP = ipv4ToNumber("10.96.0.1");
    }

    registerPod(pod) {
        this.pods.set(pod.id, pod);
        this.emit("pod:registered", pod);
    }

    registerService(service) {
        const key = `${service.namespace}/${service.name}`;

        if (this.services.has(key)) {
            throw new ValidationError("Duplicate service.");
        }

        service.clusterIP = numberToIPv4(this.nextClusterIP++);
        this.services.set(key, service);

        this.emit("service:created", service);

        return service;
    }

    endpoints(service) {
        return [...this.pods.values()]
            .filter(pod =>
                pod.namespace === service.namespace &&
                pod.phase === PodPhase.RUNNING &&
                matchesLabels(service.selector, pod.labels)
            )
            .sort((a, b) => a.id.localeCompare(b.id));
    }

    resolve(namespace, serviceName) {
        const service = this.services.get(
            `${namespace}/${serviceName}`
        );

        if (!service) {
            throw new ValidationError("Service does not exist.");
        }

        return `${service.name}.${namespace}.svc.cluster.local`;
    }

    async selectEndpoint(namespace, serviceName) {
        const service = this.services.get(
            `${namespace}/${serviceName}`
        );

        if (!service) {
            throw new ValidationError("Unknown service.");
        }

        // Endpoint lookup is asynchronous to model controller work.
        await new Promise(resolve => setImmediate(resolve));

        const available = this.endpoints(service);

        if (available.length === 0) {
            throw new ConnectivityError("No available service endpoints.");
        }

        const index = crypto.randomInt(0, available.length);
        return available[index];
    }
}

// ============================================================
// 7. INGRESS CONTROLLER
// ============================================================

class IngressController {
    constructor(serviceController) {
        this.serviceController = serviceController;
        this.routes = [];
    }

    addRoute({ host, path, namespace, service, port, tls = false }) {
        if (
            typeof host !== "string" ||
            !/^[a-z0-9.-]+$/.test(host)
        ) {
            throw new ValidationError("Invalid ingress hostname.");
        }

        if (!path.startsWith("/")) {
            throw new ValidationError("Ingress path must start with /.");
        }

        validatePort(port);

        const duplicate = this.routes.some(route =>
            route.host === host && route.path === path
        );

        if (duplicate) {
            throw new ValidationError("Duplicate ingress route.");
        }

        this.routes.push(Object.freeze({
            host,
            path,
            namespace,
            service,
            port,
            tls
        }));
    }

    async routeRequest(host, path, protocol = "https") {
        if (!["http", "https"].includes(protocol)) {
            throw new ValidationError("Invalid HTTP protocol.");
        }

        const matches = this.routes
            .filter(route =>
                route.host === host &&
                path.startsWith(route.path)
            )
            .sort((a, b) => b.path.length - a.path.length);

        if (matches.length === 0) {
            throw new ConnectivityError("No ingress route found.");
        }

        const selected = matches[0];

        if (protocol === "https" && !selected.tls) {
            throw new ConnectivityError("TLS route is not configured.");
        }

        const endpoint = await this.serviceController.selectEndpoint(
            selected.namespace,
            selected.service
        );

        return {
            host,
            path,
            endpoint: endpoint.ip,
            backendPort: selected.port,
            tls: selected.tls
        };
    }
}

// ============================================================
// 8. CLUSTER NETWORK ORCHESTRATOR
// ============================================================

class KubernetesNetwork extends EventEmitter {
    constructor() {
        super();

        this.nodes = new Map();
        this.pods = new Map();
        this.policyEvaluator = new PolicyEvaluator();
        this.serviceController = new ServiceController();
        this.ingressController = new IngressController(
            this.serviceController
        );

        this.metrics = {
            podsCreated: 0,
            podsDeleted: 0,
            connectionsAllowed: 0,
            connectionsDenied: 0
        };
    }

    addNode(node) {
        if (this.nodes.has(node.name)) {
            throw new ValidationError("Node already registered.");
        }

        this.nodes.set(node.name, node);
    }

    createPod(configuration) {
        const node = this.nodes.get(configuration.node);

        if (!node) {
            throw new ValidationError("Unknown worker node.");
        }

        const pod = new Pod({
            ...configuration,
            node
        });

        node.cni.setupPod(pod);

        this.pods.set(pod.id, pod);
        this.serviceController.registerPod(pod);

        this.metrics.podsCreated++;
        this.emit("pod:running", pod);

        return pod;
    }

    deletePod(id) {
        const pod = this.pods.get(id);

        if (!pod) {
            throw new ValidationError("Pod does not exist.");
        }

        pod.node.cni.teardownPod(pod);
        this.pods.delete(id);

        this.metrics.podsDeleted++;
        this.emit("pod:deleted", id);
    }

    async connect(source, destination, protocol, port) {
        if (
            source.phase !== PodPhase.RUNNING ||
            destination.phase !== PodPhase.RUNNING
        ) {
            throw new ConnectivityError("Pod is not running.");
        }

        const allowed = this.policyEvaluator.allows(
            source,
            destination,
            protocol,
            port
        );

        if (allowed) {
            this.metrics.connectionsAllowed++;
        } else {
            this.metrics.connectionsDenied++;
        }

        this.emit("connection:evaluated", {
            source: source.name,
            destination: destination.name,
            port,
            allowed
        });

        return allowed;
    }

    getMetrics() {
        return {
            ...this.metrics,
            activePods: this.pods.size,
            services: this.serviceController.services.size,
            policies: this.policyEvaluator.policies.size
        };
    }
}

// ============================================================
// 9. ASYNCHRONOUS HEALTH MONITOR
// ============================================================

async function healthCheck(cluster, service, attempts = 3) {
    if (!Number.isInteger(attempts) || attempts < 1) {
        throw new ValidationError("Attempts must be positive.");
    }

    const results = [];

    for (let attempt = 1; attempt <= attempts; attempt++) {
        try {
            const endpoint = await cluster.serviceController.selectEndpoint(
                service.namespace,
                service.name
            );

            results.push({
                attempt,
                healthy: endpoint.phase === PodPhase.RUNNING,
                endpoint: endpoint.ip
            });
        } catch (error) {
            results.push({
                attempt,
                healthy: false,
                error: error.message
            });
        }
    }

    return results;
}

// ============================================================
// 10. EXECUTION
// ============================================================

async function main() {
    const cluster = new KubernetesNetwork();

    cluster.on("connection:evaluated", event => {
        console.log(
            `[NETWORK] ${event.source} -> ${event.destination}:`,
            event.allowed ? "ALLOWED" : "DENIED"
        );
    });

    const cni1 = new CNIPlugin("bridge-cni", "10.244.1.0/24");
    const cni2 = new CNIPlugin("bridge-cni", "10.244.2.0/24");

    cluster.addNode(new Node(
        "worker-1",
        "10.244.1.0/24",
        "192.168.1.10",
        cni1
    ));

    cluster.addNode(new Node(
        "worker-2",
        "10.244.2.0/24",
        "192.168.1.11",
        cni2
    ));

    const frontend = cluster.createPod({
        name: "frontend",
        namespace: "production",
        node: "worker-1",
        labels: { app: "frontend" },
        ports: { http: 8080 }
    });

    const backend = cluster.createPod({
        name: "backend",
        namespace: "production",
        node: "worker-2",
        labels: { app: "backend" },
        ports: { http: 8080 }
    });

    const database = cluster.createPod({
        name: "database",
        namespace: "production",
        node: "worker-2",
        labels: { app: "database" },
        ports: { postgres: 5432 }
    });

    const service = cluster.serviceController.registerService(
        new Service({
            name: "backend",
            namespace: "production",
            selector: { app: "backend" },
            port: 80,
            targetPort: 8080
        })
    );

    cluster.policyEvaluator.add(new NetworkPolicy({
        name: "database-ingress",
        namespace: "production",
        selector: { app: "database" },
        policyTypes: ["Ingress"],
        ingress: [{
            namespace: "production",
            podSelector: { app: "backend" },
            protocol: Protocol.TCP,
            port: 5432
        }]
    }));

    const connections = {
        frontendToBackend: await cluster.connect(
            frontend, backend, Protocol.TCP, 8080
        ),
        backendToDatabase: await cluster.connect(
            backend, database, Protocol.TCP, 5432
        ),
        frontendToDatabase: await cluster.connect(
            frontend, database, Protocol.TCP, 5432
        )
    };

    cluster.ingressController.addRoute({
        host: "api.example.internal",
        path: "/api",
        namespace: "production",
        service: "backend",
        port: 80,
        tls: true
    });

    const ingressResult = await cluster.ingressController.routeRequest(
        "api.example.internal",
        "/api/orders",
        "https"
    );

    const health = await healthCheck(cluster, service);

    const report = {
        pods: [...cluster.pods.values()].map(pod => ({
            name: pod.name,
            namespace: pod.namespace,
            node: pod.node.name,
            ip: pod.ip,
            phase: pod.phase
        })),
        service: {
            dns: cluster.serviceController.resolve(
                "production", "backend"
            ),
            clusterIP: service.clusterIP,
            endpoints: cluster.serviceController
                .endpoints(service)
                .map(pod => pod.ip)
        },
        connections,
        ingressResult,
        health,
        metrics: cluster.getMetrics()
    };

    console.log(JSON.stringify(report, null, 2));

    if (
        !connections.frontendToBackend ||
        !connections.backendToDatabase ||
        connections.frontendToDatabase
    ) {
        throw new Error("Networking verification failed.");
    }

    // Demonstrate endpoint failure after pod termination.
    cluster.deletePod(backend.id);

    try {
        await cluster.serviceController.selectEndpoint(
            "production", "backend"
        );
    } catch (error) {
        console.log("Expected endpoint failure:", error.message);
    }
}

main().catch(error => {
    console.error("Cluster execution failed:", error.message);
    process.exitCode = 1;
});
