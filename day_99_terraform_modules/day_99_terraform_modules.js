"use strict";

const EventEmitter = require("node:events");
const crypto = require("node:crypto");

class InfrastructureError extends Error {}
class ModuleValidationError extends InfrastructureError {}
class DependencyError extends InfrastructureError {}
class PolicyError extends InfrastructureError {}
class DeploymentError extends InfrastructureError {}

const ResourceAction = Object.freeze({
    CREATE: "CREATE",
    UPDATE: "UPDATE",
    REPLACE: "REPLACE",
    DELETE: "DELETE",
    NO_CHANGE: "NO_CHANGE"
});

function assertName(value, field) {
    if (
        typeof value !== "string" ||
        !/^[a-zA-Z][a-zA-Z0-9_-]{0,62}$/.test(value)
    ) {
        throw new ModuleValidationError(
            `Invalid ${field}: ${String(value)}`
        );
    }
}

function parseVersion(version) {
    const match = /^(\d+)\.(\d+)\.(\d+)$/.exec(version);

    if (!match) {
        throw new ModuleValidationError(
            `Invalid semantic version: ${version}`
        );
    }

    return match.slice(1).map(Number);
}

function compareVersions(a, b) {
    const left = parseVersion(a);
    const right = parseVersion(b);

    for (let i = 0; i < 3; i++) {
        if (left[i] !== right[i]) {
            return left[i] - right[i];
        }
    }

    return 0;
}

function matchesConstraint(version, constraint) {
    const normalized = constraint.trim();

    if (normalized.startsWith(">=")) {
        return compareVersions(
            version,
            normalized.slice(2).trim()
        ) >= 0;
    }

    if (normalized.startsWith("=")) {
        return compareVersions(
            version,
            normalized.slice(1).trim()
        ) === 0;
    }

    if (normalized.startsWith("~>")) {
        const requested = parseVersion(normalized.slice(2).trim());
        const actual = parseVersion(version);

        return (
            compareVersions(version, normalized.slice(2).trim()) >= 0 &&
            actual[0] === requested[0] &&
            actual[1] === requested[1]
        );
    }

    throw new ModuleValidationError(
        `Unsupported version constraint: ${constraint}`
    );
}

class ModuleDefinition {
    constructor({
        name,
        version,
        description,
        inputs = {},
        outputs = {},
        resources = [],
        dependencies = []
    }) {
        assertName(name, "module name");
        parseVersion(version);

        this.name = name;
        this.version = version;
        this.description = description;
        this.inputs = new Map(Object.entries(inputs));
        this.outputs = new Map(Object.entries(outputs));
        this.resources = resources.map(resource => ({
            ...resource,
            configuration: structuredClone(
                resource.configuration || {}
            ),
            immutableFields: [
                ...(resource.immutableFields || [])
            ]
        }));
        this.dependencies = [...new Set(dependencies)];

        for (const resource of this.resources) {
            assertName(resource.name, "resource name");
        }

        Object.freeze(this.resources);
        Object.freeze(this.dependencies);
    }

    validateInputs(supplied) {
        if (
            supplied === null ||
            typeof supplied !== "object" ||
            Array.isArray(supplied)
        ) {
            throw new ModuleValidationError(
                "Module inputs must be an object."
            );
        }

        const validated = {};

        for (const name of Object.keys(supplied)) {
            if (!this.inputs.has(name)) {
                throw new ModuleValidationError(
                    `Unknown input '${name}' in ${this.name}.`
                );
            }
        }

        for (const [name, specification] of this.inputs) {
            const exists = Object.hasOwn(supplied, name);
            const value = exists
                ? supplied[name]
                : specification.default;

            if (value === undefined || value === null) {
                if (specification.required !== false) {
                    throw new ModuleValidationError(
                        `Required input '${name}' is missing.`
                    );
                }

                validated[name] = null;
                continue;
            }

            const valid = this.validateType(
                value,
                specification.type
            );

            if (!valid) {
                throw new ModuleValidationError(
                    `Invalid type for '${name}'. Expected ${specification.type}.`
                );
            }

            if (
                specification.allowedValues &&
                !specification.allowedValues.includes(value)
            ) {
                throw new ModuleValidationError(
                    `Unsupported value for '${name}'.`
                );
            }

            if (
                typeof value === "string" &&
                !value.trim()
            ) {
                throw new ModuleValidationError(
                    `Input '${name}' cannot be empty.`
                );
            }

            validated[name] = value;
        }

        return validated;
    }

    validateType(value, type) {
        switch (type) {
            case "string":
                return typeof value === "string";
            case "number":
                return typeof value === "number" &&
                    Number.isFinite(value);
            case "integer":
                return Number.isSafeInteger(value);
            case "boolean":
                return typeof value === "boolean";
            case "array":
                return Array.isArray(value);
            case "object":
                return (
                    typeof value === "object" &&
                    value !== null &&
                    !Array.isArray(value)
                );
            default:
                throw new ModuleValidationError(
                    `Unsupported input type: ${type}`
                );
        }
    }
}

class ModuleRegistry {
    #definitions = new Map();

    register(definition) {
        const key = `${definition.name}@${definition.version}`;

        if (this.#definitions.has(key)) {
            throw new ModuleValidationError(
                `Module version already registered: ${key}`
            );
        }

        this.#definitions.set(key, definition);
    }

    get(name, versionConstraint = ">=0.0.0") {
        const candidates = [...this.#definitions.values()]
            .filter(module => module.name === name)
            .filter(module =>
                matchesConstraint(module.version, versionConstraint)
            )
            .sort((a, b) =>
                compareVersions(b.version, a.version)
            );

        if (candidates.length === 0) {
            throw new ModuleValidationError(
                `No matching module version for ${name}.`
            );
        }

        return candidates[0];
    }

    list() {
        return [...this.#definitions.values()].map(module => ({
            name: module.name,
            version: module.version
        }));
    }
}

class ModuleInstance {
    constructor({
        name,
        moduleName,
        versionConstraint = ">=0.0.0",
        inputs = {},
        dependsOn = []
    }) {
        assertName(name, "instance name");

        this.name = name;
        this.moduleName = moduleName;
        this.versionConstraint = versionConstraint;
        this.inputs = structuredClone(inputs);
        this.dependsOn = [...new Set(dependsOn)];
    }
}

class InfrastructurePlanner {
    constructor(registry) {
        this.registry = registry;
        this.instances = new Map();
        this.currentState = new Map();
        this.events = new EventEmitter();
        this.events.setMaxListeners(100);
    }

    addInstance(instance) {
        if (this.instances.has(instance.name)) {
            throw new ModuleValidationError(
                `Duplicate instance: ${instance.name}`
            );
        }

        this.instances.set(instance.name, instance);
        this.events.emit("module:registered", {
            instance: instance.name,
            module: instance.moduleName
        });
    }

    resolveModules() {
        const resolved = new Map();

        for (const instance of this.instances.values()) {
            resolved.set(
                instance.name,
                this.registry.get(
                    instance.moduleName,
                    instance.versionConstraint
                )
            );
        }

        return resolved;
    }

    topologicalOrder() {
        const indegree = new Map();
        const dependents = new Map();

        for (const name of this.instances.keys()) {
            indegree.set(name, 0);
            dependents.set(name, []);
        }

        for (const instance of this.instances.values()) {
            for (const dependency of instance.dependsOn) {
                if (!this.instances.has(dependency)) {
                    throw new DependencyError(
                        `${instance.name} depends on missing instance ${dependency}.`
                    );
                }

                dependents.get(dependency).push(instance.name);
                indegree.set(
                    instance.name,
                    indegree.get(instance.name) + 1
                );
            }
        }

        const ready = [...indegree.entries()]
            .filter(([, degree]) => degree === 0)
            .map(([name]) => name)
            .sort();

        const result = [];

        while (ready.length) {
            const name = ready.shift();
            result.push(name);

            for (const dependent of dependents.get(name).sort()) {
                const remaining = indegree.get(dependent) - 1;
                indegree.set(dependent, remaining);

                if (remaining === 0) {
                    ready.push(dependent);
                    ready.sort();
                }
            }
        }

        if (result.length !== this.instances.size) {
            throw new DependencyError(
                "Circular module dependency detected."
            );
        }

        return result;
    }

    buildDesiredState() {
        const resolved = this.resolveModules();
        const desired = new Map();

        for (const instanceName of this.topologicalOrder()) {
            const instance = this.instances.get(instanceName);
            const definition = resolved.get(instanceName);
            const inputs = definition.validateInputs(instance.inputs);

            for (const resource of definition.resources) {
                const address = `${instanceName}.${resource.name}`;

                if (desired.has(address)) {
                    throw new ModuleValidationError(
                        `Duplicate resource address: ${address}`
                    );
                }

                desired.set(address, {
                    type: resource.type,
                    configuration: {
                        ...structuredClone(resource.configuration),
                        moduleInputs: inputs
                    },
                    immutableFields: resource.immutableFields,
                    fingerprint: crypto
                        .createHash("sha256")
                        .update(JSON.stringify({
                            type: resource.type,
                            configuration: {
                                ...resource.configuration,
                                moduleInputs: inputs
                            }
                        }))
                        .digest("hex")
                });
            }
        }

        return desired;
    }

    createPlan() {
        const desired = this.buildDesiredState();
        const plan = [];

        for (const [address, after] of desired) {
            const before = this.currentState.get(address);

            if (!before) {
                plan.push({
                    address,
                    action: ResourceAction.CREATE
                });
                continue;
            }

            if (before.fingerprint === after.fingerprint) {
                plan.push({
                    address,
                    action: ResourceAction.NO_CHANGE
                });
                continue;
            }

            const immutableChanged = after.immutableFields.some(
                field =>
                    JSON.stringify(
                        before.configuration[field]
                    ) !== JSON.stringify(
                        after.configuration[field]
                    )
            );

            plan.push({
                address,
                action: immutableChanged
                    ? ResourceAction.REPLACE
                    : ResourceAction.UPDATE
            });
        }

        for (const address of this.currentState.keys()) {
            if (!desired.has(address)) {
                plan.push({
                    address,
                    action: ResourceAction.DELETE
                });
            }
        }

        this.events.emit("plan:created", {
            count: plan.length,
            changes: structuredClone(plan)
        });

        return plan;
    }

    async apply({
        approved = false,
        maxChanges = 100,
        failAt = null
    } = {}) {
        if (!approved) {
            throw new PolicyError(
                "Infrastructure deployment requires explicit approval."
            );
        }

        const plan = this.createPlan();

        if (plan.length > maxChanges) {
            throw new PolicyError(
                "Plan exceeds the permitted change limit."
            );
        }

        if (plan.some(change => change.action === ResourceAction.DELETE)) {
            throw new PolicyError(
                "Deletion requires a separate deployment policy."
            );
        }

        const desired = this.buildDesiredState();
        const nextState = new Map(this.currentState);

        try {
            for (let index = 0; index < plan.length; index++) {
                const change = plan[index];

                if (failAt === index) {
                    throw new DeploymentError(
                        `Simulated provider failure at ${change.address}.`
                    );
                }

                if (change.action === ResourceAction.DELETE) {
                    nextState.delete(change.address);
                } else if (
                    change.action !== ResourceAction.NO_CHANGE
                ) {
                    nextState.set(
                        change.address,
                        structuredClone(desired.get(change.address))
                    );
                }

                await Promise.resolve();

                this.events.emit("resource:processed", {
                    address: change.address,
                    action: change.action
                });
            }
        } catch (error) {
            this.events.emit("deployment:failed", {
                message: error.message
            });
            throw error;
        }

        this.currentState = nextState;

        this.events.emit("deployment:completed", {
            resourceCount: nextState.size
        });

        return plan;
    }
}

function createExample() {
    const registry = new ModuleRegistry();

    registry.register(new ModuleDefinition({
        name: "network",
        version: "1.2.0",
        description: "Network infrastructure module",
        inputs: {
            cidr: {
                type: "string",
                required: true
            },
            environment: {
                type: "string",
                required: true,
                allowedValues: [
                    "dev",
                    "staging",
                    "production"
                ]
            }
        },
        outputs: {
            network_id: {
                type: "string"
            }
        },
        resources: [
            {
                name: "vpc",
                type: "aws_vpc",
                configuration: {
                    enableDnsSupport: true
                },
                immutableFields: ["cidr"]
            }
        ]
    }));

    registry.register(new ModuleDefinition({
        name: "compute",
        version: "2.1.0",
        description: "Compute infrastructure module",
        inputs: {
            instanceType: {
                type: "string",
                required: true,
                allowedValues: [
                    "t3.micro",
                    "t3.small",
                    "t3.medium"
                ]
            },
            count: {
                type: "integer",
                required: false,
                default: 1
            }
        },
        outputs: {
            instanceIds: {
                type: "array"
            }
        },
        resources: [
            {
                name: "server",
                type: "aws_instance",
                configuration: {
                    monitoring: true
                },
                immutableFields: ["ami"]
            }
        ]
    }));

    return registry;
}

async function main() {
    const registry = createExample();
    const planner = new InfrastructurePlanner(registry);

    planner.events.on("module:registered", event => {
        console.log("Registered:", event);
    });

    planner.events.on("plan:created", event => {
        console.log("Plan generated:", event.count);
    });

    planner.events.on("resource:processed", event => {
        console.log("Processed:", event);
    });

    planner.events.on("deployment:completed", event => {
        console.log("Deployment completed:", event);
    });

    planner.addInstance(new ModuleInstance({
        name: "main_network",
        moduleName: "network",
        versionConstraint: "~> 1.2.0",
        inputs: {
            cidr: "10.0.0.0/16",
            environment: "production"
        }
    }));

    planner.addInstance(new ModuleInstance({
        name: "application_compute",
        moduleName: "compute",
        versionConstraint: ">=2.0.0",
        inputs: {
            instanceType: "t3.small",
            count: 2
        },
        dependsOn: ["main_network"]
    }));

    console.log("\nDEPENDENCY ORDER");
    console.log(planner.topologicalOrder());

    console.log("\nINITIAL PLAN");
    console.table(planner.createPlan());

    console.log("\nAPPROVED DEPLOYMENT");
    await planner.apply({
        approved: true,
        maxChanges: 20
    });

    console.log("\nSECOND PLAN");
    console.table(planner.createPlan());

    console.log("\nVERSION POLICY");
    console.log(
        matchesConstraint("1.2.5", "~> 1.2.0")
    );

    console.log("\nFAILURE HANDLING");

    const failedPlanner = new InfrastructurePlanner(registry);

    failedPlanner.addInstance(new ModuleInstance({
        name: "test_network",
        moduleName: "network",
        inputs: {
            cidr: "172.16.0.0/16",
            environment: "dev"
        }
    }));

    try {
        await failedPlanner.apply({ approved: false });
    } catch (error) {
        console.log(error.name, error.message);
    }

    console.log("\nAll demonstrations completed.");
}

main().catch(error => {
    console.error("Execution failed:", error.message);
    process.exitCode = 1;
});
