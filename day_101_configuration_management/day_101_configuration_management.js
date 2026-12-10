"use strict";

/*
 * Configuration Management and Server Automation
 *
 * Node.js 18+
 * Standard library only.
 *
 * Implements:
 * - Event-driven configuration orchestration
 * - Server inventory
 * - Desired-state policies
 * - Resource dependency resolution
 * - Configuration plans
 * - Drift detection
 * - Idempotent application
 * - Concurrent execution protection
 * - Audit events
 * - Rollback
 */

const crypto = require("node:crypto");
const fs = require("node:fs/promises");
const EventEmitter = require("node:events");

class ConfigurationError extends Error {}
class ValidationError extends ConfigurationError {}
class ConflictError extends ConfigurationError {}

const ResourceType = Object.freeze({
    PACKAGE: "package",
    SERVICE: "service",
    FILE: "file",
    FIREWALL: "firewall",
    USER: "user"
});

const AllowedServices = new Set([
    "nginx",
    "postgresql",
    "ssh",
    "docker",
    "redis"
]);

function stableStringify(value) {
    if (Array.isArray(value)) {
        return `[${value.map(stableStringify).join(",")}]`;
    }

    if (value && typeof value === "object") {
        return `{${Object.keys(value)
            .sort()
            .map(key => `${JSON.stringify(key)}:${stableStringify(value[key])}`)
            .join(",")}}`;
    }

    return JSON.stringify(value);
}

function clone(value) {
    return structuredClone(value);
}

function fingerprint(value) {
    return crypto
        .createHash("sha256")
        .update(stableStringify(value))
        .digest("hex");
}

function validateResource(resource) {
    if (!resource || typeof resource !== "object") {
        throw new ValidationError("Resource must be an object");
    }

    if (!/^[a-zA-Z0-9_.-]{1,100}$/.test(resource.name)) {
        throw new ValidationError("Invalid resource name");
    }

    if (!Object.values(ResourceType).includes(resource.type)) {
        throw new ValidationError("Unsupported resource type");
    }

    const state = resource.state;

    if (!state || typeof state !== "object" || Array.isArray(state)) {
        throw new ValidationError("Desired state must be an object");
    }

    switch (resource.type) {
        case ResourceType.PACKAGE:
            if (
                typeof state.name !== "string" ||
                typeof state.installed !== "boolean"
            ) {
                throw new ValidationError("Invalid package configuration");
            }
            break;

        case ResourceType.SERVICE:
            if (
                !AllowedServices.has(state.name) ||
                typeof state.enabled !== "boolean" ||
                typeof state.running !== "boolean"
            ) {
                throw new ValidationError("Invalid service configuration");
            }
            break;

        case ResourceType.FILE:
            if (
                typeof state.path !== "string" ||
                !state.path.startsWith("/etc/") ||
                state.path.split("/").includes("..") ||
                typeof state.content !== "string"
            ) {
                throw new ValidationError("Invalid configuration file");
            }

            if (
                state.mode !== undefined &&
                !/^0[0-7]{3}$/.test(state.mode)
            ) {
                throw new ValidationError("Invalid file permissions");
            }

            if (["0777", "0666"].includes(state.mode)) {
                throw new ValidationError("Insecure file permissions");
            }
            break;

        case ResourceType.FIREWALL:
            if (
                !Number.isInteger(state.port) ||
                state.port < 1 ||
                state.port > 65535 ||
                !["tcp", "udp"].includes(state.protocol) ||
                typeof state.allowed !== "boolean"
            ) {
                throw new ValidationError("Invalid firewall configuration");
            }
            break;

        case ResourceType.USER:
            if (
                typeof state.username !== "string" ||
                !/^[a-z_][a-z0-9_-]{0,31}$/.test(state.username)
            ) {
                throw new ValidationError("Invalid system username");
            }

            if (state.sudo === true && state.approved !== true) {
                throw new ValidationError("Sudo access requires approval");
            }
            break;
    }
}

class Server {
    constructor(id, hostname, environment, operatingSystem) {
        if (!id || !hostname || !environment || !operatingSystem) {
            throw new ValidationError("Incomplete server identity");
        }

        this.id = id;
        this.hostname = hostname;
        this.environment = environment;
        this.operatingSystem = operatingSystem;
        this.resources = new Map();
        this.version = 0;
        this.maintenanceMode = false;
        this.busy = false;
    }
}

class ConfigurationEngine extends EventEmitter {
    constructor() {
        super();
        this.servers = new Map();
        this.resources = new Map();
        this.history = new Map();
        this.auditLog = [];
    }

    registerServer(server) {
        if (this.servers.has(server.id)) {
            throw new ConflictError("Server already registered");
        }

        this.servers.set(server.id, server);
        this.history.set(server.id, []);
        this.emit("server:registered", { serverId: server.id });
    }

    defineResource(resource) {
        validateResource(resource);

        const normalized = {
            ...clone(resource),
            dependencies: [...(resource.dependencies || [])]
        };

        if (normalized.dependencies.includes(normalized.name)) {
            throw new ValidationError("Self-dependency is prohibited");
        }

        this.resources.set(normalized.name, normalized);
        this.emit("resource:defined", { name: normalized.name });
    }

    resolveDependencies() {
        const ordered = [];
        const visiting = new Set();
        const visited = new Set();

        const visit = name => {
            if (visited.has(name)) return;

            if (visiting.has(name)) {
                throw new ValidationError(
                    `Dependency cycle detected: ${name}`
                );
            }

            const resource = this.resources.get(name);

            if (!resource) {
                throw new ValidationError(
                    `Unknown dependency: ${name}`
                );
            }

            visiting.add(name);

            for (const dependency of resource.dependencies) {
                visit(dependency);
            }

            visiting.delete(name);
            visited.add(name);
            ordered.push(resource);
        };

        for (const name of [...this.resources.keys()].sort()) {
            visit(name);
        }

        return ordered;
    }

    getPlan(serverId) {
        const server = this.getServer(serverId);

        return this.resolveDependencies().map(resource => {
            const current = server.resources.get(resource.name);
            const desired = resource.state;

            let operation;

            if (!current) operation = "create";
            else if (fingerprint(current) !== fingerprint(desired)) {
                operation = "update";
            } else {
                operation = "no_change";
            }

            return {
                resource: resource.name,
                operation,
                previous: current ? clone(current) : null,
                desired: clone(desired)
            };
        });
    }

    async apply(serverId, actor, options = {}) {
        const server = this.getServer(serverId);

        if (!actor || typeof actor !== "string" || actor.length > 100) {
            throw new ValidationError("Invalid actor");
        }

        if (server.maintenanceMode) {
            throw new ConfigurationError("Server is under maintenance");
        }

        if (server.busy) {
            throw new ConflictError("Another configuration operation is active");
        }

        const plan = this.getPlan(serverId);

        if (options.dryRun === true) {
            return plan;
        }

        server.busy = true;

        const snapshot = new Map(
            [...server.resources.entries()].map(([key, value]) => [
                key,
                clone(value)
            ])
        );

        const previousVersion = server.version;

        try {
            for (const item of plan) {
                if (item.operation === "no_change") continue;

                const resource = this.resources.get(item.resource);
                validateResource(resource);

                // A real deployment adapter must apply the resource
                // through an authenticated and controlled infrastructure API.
                server.resources.set(
                    item.resource,
                    clone(item.desired)
                );

                this.emit("resource:applied", {
                    serverId,
                    resource: item.resource,
                    operation: item.operation
                });
            }

            if (plan.some(p => p.operation !== "no_change")) {
                server.version++;
            }

            this.history.get(serverId).push(snapshot);

            this.recordAudit({
                serverId,
                actor,
                action: "configuration_applied",
                version: server.version
            });

            this.emit("configuration:completed", {
                serverId,
                version: server.version
            });

            return this.getPlan(serverId);

        } catch (error) {
            server.resources = snapshot;
            server.version = previousVersion;

            this.recordAudit({
                serverId,
                actor,
                action: "configuration_failed",
                error: error.message
            });

            this.emit("configuration:failed", {
                serverId,
                error: error.message
            });

            throw new ConfigurationError(
                `Application failed; in-memory state restored: ${error.message}`
            );

        } finally {
            server.busy = false;
        }
    }

    detectDrift(serverId) {
        const server = this.getServer(serverId);

        const expected = new Map(
            [...this.resources.entries()].map(([name, resource]) => [
                name,
                resource.state
            ])
        );

        const missing = [];
        const modified = [];
        const unexpected = [];

        for (const [name, desired] of expected) {
            if (!server.resources.has(name)) {
                missing.push(name);
            } else if (
                fingerprint(server.resources.get(name)) !== fingerprint(desired)
            ) {
                modified.push(name);
            }
        }

        for (const name of server.resources.keys()) {
            if (!expected.has(name)) unexpected.push(name);
        }

        return {
            serverId,
            missing,
            modified,
            unexpected,
            driftDetected: Boolean(
                missing.length || modified.length || unexpected.length
            )
        };
    }

    rollback(serverId, actor) {
        const server = this.getServer(serverId);
        const snapshots = this.history.get(serverId);

        if (server.busy) {
            throw new ConflictError("Server is busy");
        }

        if (!snapshots.length) {
            throw new ConfigurationError("No rollback snapshot exists");
        }

        server.resources = snapshots.pop();
        server.version++;

        this.recordAudit({
            serverId,
            actor,
            action: "rollback",
            version: server.version
        });

        this.emit("configuration:rolled_back", {
            serverId,
            version: server.version
        });
    }

    getServer(id) {
        const server = this.servers.get(id);

        if (!server) {
            throw new ConfigurationError(`Unknown server: ${id}`);
        }

        return server;
    }

    recordAudit(event) {
        const entry = Object.freeze({
            timestamp: new Date().toISOString(),
            ...event
        });

        this.auditLog.push(entry);
    }

    async exportAudit(filePath) {
        await fs.writeFile(
            filePath,
            this.auditLog.map(JSON.stringify).join("\n") + "\n",
            { encoding: "utf8", mode: 0o600 }
        );
    }
}

async function main() {
    const engine = new ConfigurationEngine();

    engine.on("configuration:completed", event => {
        console.log("Configuration completed:", event);
    });

    engine.on("configuration:failed", event => {
        console.error("Configuration failed:", event);
    });

    const server = new Server(
        "SRV-001",
        "web-01.internal",
        "production",
        "Ubuntu 24.04"
    );

    engine.registerServer(server);

    engine.defineResource({
        name: "nginx-package",
        type: ResourceType.PACKAGE,
        state: {
            name: "nginx",
            installed: true,
            version: "1.24"
        }
    });

    engine.defineResource({
        name: "nginx-service",
        type: ResourceType.SERVICE,
        dependencies: ["nginx-package"],
        state: {
            name: "nginx",
            enabled: true,
            running: true
        }
    });

    engine.defineResource({
        name: "nginx-config",
        type: ResourceType.FILE,
        dependencies: ["nginx-package"],
        state: {
            path: "/etc/nginx/nginx.conf",
            content: "worker_processes auto;",
            mode: "0644"
        }
    });

    engine.defineResource({
        name: "ssh-firewall",
        type: ResourceType.FIREWALL,
        state: {
            port: 22,
            protocol: "tcp",
            allowed: true
        }
    });

    console.log("\n1. Dependency-resolved plan");
    console.table(engine.getPlan("SRV-001"));

    console.log("\n2. Dry run");
    await engine.apply("SRV-001", "admin", { dryRun: true });
    console.log("Server version:", server.version);

    console.log("\n3. Apply desired configuration");
    await engine.apply("SRV-001", "admin");
    console.log("Server version:", server.version);

    console.log("\n4. Idempotency test");
    const secondPlan = engine.getPlan("SRV-001");
    console.log(
        "Pending changes:",
        secondPlan.filter(p => p.operation !== "no_change").length
    );

    console.log("\n5. Simulated drift");
    server.resources.get("nginx-service").running = false;
    console.log(engine.detectDrift("SRV-001"));

    console.log("\n6. Reconciliation");
    await engine.apply("SRV-001", "admin");
    console.log(engine.detectDrift("SRV-001"));

    console.log("\n7. Rollback");
    engine.rollback("SRV-001", "admin");
    console.log("Version:", server.version);

    console.log("\n8. Audit events");
    console.table(engine.auditLog);
}

main().catch(error => {
    console.error("Fatal error:", error.message);
    process.exitCode = 1;
});
