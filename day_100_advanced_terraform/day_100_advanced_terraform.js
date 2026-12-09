"use strict";

/*
 * Advanced Terraform Infrastructure Policy Engine
 *
 * Demonstrates:
 * - Resource dependency resolution
 * - Workspace-specific state
 * - Asynchronous infrastructure operations
 * - Lifecycle policies
 * - Provisioner execution
 * - Infrastructure drift detection
 * - Dependency-aware deployment
 * - Retry and failure handling
 * - Infrastructure module composition
 *
 * Runtime: Node.js 18+
 * Dependencies: None
 */

const crypto = require("node:crypto");
const fs = require("node:fs/promises");
const path = require("node:path");
const { EventEmitter } = require("node:events");

class InfrastructureError extends Error {}
class ConfigurationError extends InfrastructureError {}
class DependencyError extends InfrastructureError {}
class PolicyError extends InfrastructureError {}
class DeploymentError extends InfrastructureError {}

const Action = Object.freeze({
    CREATE: "CREATE",
    UPDATE: "UPDATE",
    REPLACE: "REPLACE",
    DELETE: "DELETE",
    NO_OP: "NO_OP"
});

const ResourceStatus = Object.freeze({
    PLANNED: "PLANNED",
    ACTIVE: "ACTIVE",
    FAILED: "FAILED"
});

function deepClone(value) {
    return structuredClone(value);
}

function validateName(name) {
    if (
        typeof name !== "string" ||
        !/^[A-Za-z_][A-Za-z0-9_-]{0,63}$/.test(name)
    ) {
        throw new ConfigurationError(
            `Invalid infrastructure identifier: ${name}`
        );
    }
}

class LifecyclePolicy {
    constructor({
        createBeforeDestroy = false,
        preventDestroy = false,
        ignoreChanges = []
    } = {}) {
        this.createBeforeDestroy = createBeforeDestroy;
        this.preventDestroy = preventDestroy;
        this.ignoreChanges = new Set(ignoreChanges);
    }
}

class InfrastructureResource {
    constructor({
        name,
        type,
        attributes,
        dependencies = [],
        lifecycle = new LifecyclePolicy(),
        provisioners = []
    }) {
        validateName(name);

        if (!/^[a-z][a-z0-9_]*$/.test(type)) {
            throw new ConfigurationError(
                `Invalid resource type: ${type}`
            );
        }

        if (
            !attributes ||
            typeof attributes !== "object" ||
            Array.isArray(attributes)
        ) {
            throw new ConfigurationError(
                "Resource attributes must be an object"
            );
        }

        if (
            dependencies.some(
                dependency => typeof dependency !== "string"
            )
        ) {
            throw new ConfigurationError(
                "Dependencies must contain resource names"
            );
        }

        this.name = name;
        this.type = type;
        this.attributes = deepClone(attributes);
        this.dependencies = [...new Set(dependencies)];
        this.lifecycle = lifecycle;
        this.provisioners = provisioners;
    }
}

class WorkspaceRegistry {
    constructor() {
        this.states = new Map();
        this.current = "default";
        this.select("default");
    }

    select(name) {
        if (
            typeof name !== "string" ||
            !/^[A-Za-z0-9_-]{1,64}$/.test(name)
        ) {
            throw new ConfigurationError(
                "Invalid workspace name"
            );
        }

        if (!this.states.has(name)) {
            this.states.set(name, {
                name,
                version: 0,
                resources: new Map(),
                updatedAt: null
            });
        }

        this.current = name;
        return this.states.get(name);
    }

    getState() {
        return this.states.get(this.current);
    }

    list() {
        return [...this.states.keys()].sort();
    }
}

class DependencyResolver {
    static sort(resources) {
        const indegree = new Map();
        const outgoing = new Map();

        for (const name of resources.keys()) {
            indegree.set(name, 0);
            outgoing.set(name, []);
        }

        for (const resource of resources.values()) {
            for (const dependency of resource.dependencies) {
                if (!resources.has(dependency)) {
                    throw new DependencyError(
                        `${resource.name} depends on missing ${dependency}`
                    );
                }

                if (dependency === resource.name) {
                    throw new DependencyError(
                        `${resource.name} cannot depend on itself`
                    );
                }

                outgoing.get(dependency).push(resource.name);

                indegree.set(
                    resource.name,
                    indegree.get(resource.name) + 1
                );
            }
        }

        const queue = [...indegree.entries()]
            .filter(([, degree]) => degree === 0)
            .map(([name]) => name)
            .sort();

        const ordered = [];

        while (queue.length > 0) {
            const current = queue.shift();
            ordered.push(current);

            for (const dependent of outgoing.get(current)) {
                const remaining = indegree.get(dependent) - 1;

                indegree.set(dependent, remaining);

                if (remaining === 0) {
                    queue.push(dependent);
                    queue.sort();
                }
            }
        }

        if (ordered.length !== resources.size) {
            throw new DependencyError(
                "Infrastructure dependency cycle detected"
            );
        }

        return ordered;
    }
}

class ProvisionerExecutor {
    constructor({ timeoutMs = 5000 } = {}) {
        this.timeoutMs = timeoutMs;
    }

    async execute(provisioner, context) {
        if (
            !["local-exec", "remote-exec"].includes(
                provisioner.type
            )
        ) {
            throw new DeploymentError(
                "Unsupported provisioner type"
            );
        }

        if (
            typeof provisioner.command !== "string" ||
            !provisioner.command.trim()
        ) {
            throw new DeploymentError(
                "Provisioner command cannot be empty"
            );
        }

        // Commands are represented as validated deployment events.
        // No arbitrary shell command is executed by this simulator.
        const operation = async () => {
            if (provisioner.simulateFailure) {
                throw new DeploymentError(
                    "Provisioner execution failed"
                );
            }

            context.events.emit("provisioner:completed", {
                resource: context.resource,
                type: provisioner.type
            });

            return true;
        };

        let timeout;

        try {
            return await Promise.race([
                operation(),
                new Promise((_, reject) => {
                    timeout = setTimeout(
                        () => reject(
                            new DeploymentError(
                                "Provisioner timed out"
                            )
                        ),
                        this.timeoutMs
                    );
                })
            ]);
        } finally {
            clearTimeout(timeout);
        }
    }
}

class InfrastructureEngine extends EventEmitter {
    constructor() {
        super();

        this.resources = new Map();
        this.workspaces = new WorkspaceRegistry();
        this.provisioners = new ProvisionerExecutor();

        this.immutableFields = new Set([
            "region",
            "immutableIdentifier",
            "encryptionKey"
        ]);
    }

    add(resource) {
        if (this.resources.has(resource.name)) {
            throw new ConfigurationError(
                `Duplicate resource: ${resource.name}`
            );
        }

        this.resources.set(resource.name, resource);
    }

    validate() {
        if (this.resources.size === 0) {
            throw new ConfigurationError(
                "No infrastructure resources configured"
            );
        }

        return DependencyResolver.sort(this.resources);
    }

    plan() {
        this.validate();

        const state = this.workspaces.getState();
        const changes = [];

        for (const [name, resource] of this.resources) {
            const existing = state.resources.get(name);

            if (!existing) {
                changes.push({
                    name,
                    action: Action.CREATE,
                    before: null,
                    after: deepClone(resource.attributes)
                });

                continue;
            }

            const desired = deepClone(resource.attributes);

            for (const ignored of resource.lifecycle.ignoreChanges) {
                if (
                    Object.hasOwn(existing.attributes, ignored)
                ) {
                    desired[ignored] =
                        existing.attributes[ignored];
                }
            }

            if (
                JSON.stringify(existing.attributes) ===
                JSON.stringify(desired)
            ) {
                changes.push({
                    name,
                    action: Action.NO_OP,
                    before: existing.attributes,
                    after: desired
                });

                continue;
            }

            const replacement = [...this.immutableFields].some(
                field =>
                    existing.attributes[field] !== desired[field]
            );

            changes.push({
                name,
                action: replacement
                    ? Action.REPLACE
                    : Action.UPDATE,
                before: deepClone(existing.attributes),
                after: desired
            });
        }

        for (const name of state.resources.keys()) {
            if (!this.resources.has(name)) {
                changes.push({
                    name,
                    action: Action.DELETE,
                    before: deepClone(
                        state.resources.get(name).attributes
                    ),
                    after: null
                });
            }
        }

        return changes;
    }

    async apply() {
        const changes = this.plan();
        const state = this.workspaces.getState();
        const ordered = this.validate();

        const changeMap = new Map(
            changes.map(change => [change.name, change])
        );

        const applied = [];

        const execute = async change => {
            const resource = this.resources.get(change.name);

            if (change.action === Action.NO_OP) {
                applied.push(change);
                return;
            }

            if (change.action === Action.DELETE) {
                if (
                    resource?.lifecycle.preventDestroy
                ) {
                    throw new PolicyError(
                        `Deletion blocked: ${change.name}`
                    );
                }

                state.resources.delete(change.name);
                applied.push(change);
                return;
            }

            if (
                change.action === Action.REPLACE &&
                resource.lifecycle.preventDestroy
            ) {
                throw new PolicyError(
                    `Replacement blocked: ${change.name}`
                );
            }

            const previous = state.resources.get(change.name);

            const oldAttributes = previous
                ? deepClone(previous.attributes)
                : null;

            const context = {
                events: this,
                resource: change.name
            };

            try {
                // For create-before-destroy, the new resource is
                // validated before the previous state is replaced.
                const newId = crypto.randomUUID();

                for (const provisioner of resource.provisioners) {
                    await this.provisioners.execute(
                        provisioner,
                        context
                    );
                }

                state.resources.set(change.name, {
                    id: newId,
                    type: resource.type,
                    attributes: deepClone(change.after),
                    status: ResourceStatus.ACTIVE
                });

                applied.push(change);

                this.emit("resource:applied", {
                    name: change.name,
                    action: change.action
                });

            } catch (error) {
                if (oldAttributes && change.action === Action.UPDATE) {
                    state.resources.set(change.name, {
                        ...previous,
                        attributes: oldAttributes
                    });
                }

                resource.status = ResourceStatus.FAILED;

                throw new DeploymentError(
                    `Failed to apply ${change.name}: ${error.message}`
                );
            }
        };

        try {
            // Creation and updates follow dependency order.
            for (const name of ordered) {
                await execute(changeMap.get(name));
            }

            // Destruction follows reverse dependency order.
            for (const name of [...ordered].reverse()) {
                const change = changeMap.get(name);

                if (change?.action === Action.DELETE) {
                    await execute(change);
                }
            }

            state.version++;
            state.updatedAt = new Date().toISOString();

            this.emit("deployment:completed", {
                workspace: state.name,
                version: state.version
            });

            return applied;

        } catch (error) {
            this.emit("deployment:failed", {
                workspace: state.name,
                error: error.message
            });

            throw error;
        }
    }

    detectDrift(observed) {
        const state = this.workspaces.getState();
        const drift = [];

        for (const [name, actual] of Object.entries(observed)) {
            const expected = state.resources.get(name);

            if (
                !expected ||
                JSON.stringify(expected.attributes) !==
                JSON.stringify(actual)
            ) {
                drift.push(name);
            }
        }

        return drift.sort();
    }

    async saveState(directory = "./terraform_states") {
        const state = this.workspaces.getState();

        await fs.mkdir(directory, { recursive: true });

        const serialized = {
            workspace: state.name,
            version: state.version,
            updatedAt: state.updatedAt,
            resources: Object.fromEntries(state.resources)
        };

        const destination = path.join(
            directory,
            `${state.name}.json`
        );

        const temporary = `${destination}.${crypto.randomUUID()}.tmp`;

        try {
            await fs.writeFile(
                temporary,
                JSON.stringify(serialized, null, 2),
                { encoding: "utf8", flag: "wx" }
            );

            await fs.rename(temporary, destination);
            return destination;

        } catch (error) {
            await fs.rm(temporary, { force: true });
            throw error;
        }
    }
}

function createInfrastructure() {
    const engine = new InfrastructureEngine();

    engine.add(
        new InfrastructureResource({
            name: "network",
            type: "virtual_network",
            attributes: {
                cidr: "10.0.0.0/16",
                region: "ap-south-1"
            },
            lifecycle: new LifecyclePolicy({
                preventDestroy: true
            })
        })
    );

    engine.add(
        new InfrastructureResource({
            name: "subnet",
            type: "subnet",
            attributes: {
                cidr: "10.0.1.0/24"
            },
            dependencies: ["network"]
        })
    );

    engine.add(
        new InfrastructureResource({
            name: "application",
            type: "compute_instance",
            attributes: {
                instanceType: "medium",
                immutableIdentifier: "application-v1",
                monitoring: true
            },
            dependencies: ["subnet"],
            lifecycle: new LifecyclePolicy({
                createBeforeDestroy: true,
                ignoreChanges: ["monitoring"]
            }),
            provisioners: [
                {
                    type: "local-exec",
                    command: "validate-application"
                }
            ]
        })
    );

    engine.add(
        new InfrastructureResource({
            name: "database",
            type: "managed_database",
            attributes: {
                engine: "postgresql",
                version: "17",
                encryptionKey: "production-kms-key"
            },
            dependencies: ["network"],
            lifecycle: new LifecyclePolicy({
                preventDestroy: true
            })
        })
    );

    return engine;
}

async function runTests() {
    const registry = new WorkspaceRegistry();

    registry.select("production");

    registry.getState().resources.set("db", {
        id: "production-db",
        attributes: { version: "17" }
    });

    registry.select("development");

    if (registry.getState().resources.size !== 0) {
        throw new Error("Workspace isolation failed");
    }

    let cycleDetected = false;

    try {
        const cyclic = new Map([
            ["a", new InfrastructureResource({
                name: "a",
                type: "network",
                attributes: {},
                dependencies: ["b"]
            })],
            ["b", new InfrastructureResource({
                name: "b",
                type: "subnet",
                attributes: {},
                dependencies: ["a"]
            })]
        ]);

        DependencyResolver.sort(cyclic);

    } catch (error) {
        cycleDetected = error instanceof DependencyError;
    }

    if (!cycleDetected) {
        throw new Error("Cycle detection failed");
    }

    console.log("Unit tests passed");
}

async function main() {
    await runTests();

    const engine = createInfrastructure();

    engine.on("resource:applied", event => {
        console.log(
            `RESOURCE ${event.action}: ${event.name}`
        );
    });

    engine.on("deployment:completed", event => {
        console.log(
            `DEPLOYMENT COMPLETED: ${event.workspace}`
        );
    });

    engine.workspaces.select("development");

    console.log("\nDEPENDENCY ORDER");
    console.log(engine.validate().join(" -> "));

    console.log("\nPLAN");

    for (const change of engine.plan()) {
        console.log(`${change.action}: ${change.name}`);
    }

    console.log("\nAPPLY");

    await engine.apply();

    console.log("\nSTATE VERSION");
    console.log(engine.workspaces.getState().version);

    const observed = Object.fromEntries(
        [...engine.workspaces.getState().resources].map(
            ([name, resource]) => [
                name,
                deepClone(resource.attributes)
            ]
        )
    );

    observed.application.instanceType = "large";

    console.log("\nDRIFT");
    console.log(engine.detectDrift(observed));

    console.log("\nWORKSPACES");
    console.log(engine.workspaces.list());

    console.log("\nSTATE FILE");
    console.log(await engine.saveState());
}

main().catch(error => {
    console.error("INFRASTRUCTURE FAILURE:", error.message);
    process.exitCode = 1;
});
