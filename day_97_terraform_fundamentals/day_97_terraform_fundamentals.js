"use strict";

/*
 * Terraform Fundamentals
 *
 * Event-driven infrastructure execution model.
 *
 * Demonstrates:
 * - Provider registration and validation
 * - Typed variable definitions
 * - Resource dependency graph
 * - Plan generation
 * - Asynchronous resource execution
 * - State snapshots and persistence
 * - Outputs
 * - Drift detection
 * - Destroy operations
 *
 * Runtime: Node.js 18+
 * Dependencies: None
 */

const fs = require("node:fs/promises");
const path = require("node:path");
const crypto = require("node:crypto");
const EventEmitter = require("node:events");

class TerraformError extends Error {}
class ValidationError extends TerraformError {}
class ExecutionError extends TerraformError {}

const Action = Object.freeze({
    CREATE: "create",
    UPDATE: "update",
    DELETE: "delete",
    NO_CHANGE: "no_change"
});

const Status = Object.freeze({
    INITIALIZED: "initialized",
    PLANNED: "planned",
    APPLYING: "applying",
    APPLIED: "applied",
    DESTROYED: "destroyed",
    FAILED: "failed"
});

function clone(value) {
    return structuredClone(value);
}

function validateIdentifier(value, label) {
    if (
        typeof value !== "string" ||
        !/^[a-zA-Z_][a-zA-Z0-9_-]*$/.test(value)
    ) {
        throw new ValidationError(`Invalid ${label}: ${value}`);
    }
}

class ProviderRegistry {
    constructor() {
        this.providers = new Map();
    }

    register(provider) {
        validateIdentifier(provider.name, "provider name");

        if (!provider.region || !provider.version) {
            throw new ValidationError(
                "Provider region and version are required."
            );
        }

        if (this.providers.has(provider.name)) {
            throw new ValidationError(
                `Provider already registered: ${provider.name}`
            );
        }

        this.providers.set(provider.name, Object.freeze({
            ...provider
        }));
    }

    get(name) {
        const provider = this.providers.get(name);

        if (!provider) {
            throw new ValidationError(
                `Provider is not registered: ${name}`
            );
        }

        return provider;
    }
}

class VariableStore {
    constructor() {
        this.variables = new Map();
    }

    define(name, value, validator, description = "") {
        validateIdentifier(name, "variable name");

        if (typeof validator !== "function") {
            throw new ValidationError(
                `A validator is required for ${name}`
            );
        }

        if (!validator(value)) {
            throw new ValidationError(
                `Variable validation failed: ${name}`
            );
        }

        if (this.variables.has(name)) {
            throw new ValidationError(
                `Duplicate variable: ${name}`
            );
        }

        this.variables.set(name, Object.freeze({
            value: clone(value),
            description
        }));
    }

    get(name) {
        const variable = this.variables.get(name);

        if (!variable) {
            throw new ValidationError(`Unknown variable: ${name}`);
        }

        return clone(variable.value);
    }
}

class ResourceGraph {
    constructor() {
        this.resources = new Map();
    }

    add(resource) {
        validateIdentifier(resource.name, "resource name");
        validateIdentifier(resource.type, "resource type");

        const address = `${resource.type}.${resource.name}`;

        if (this.resources.has(address)) {
            throw new ValidationError(
                `Duplicate resource: ${address}`
            );
        }

        if (
            !resource.attributes ||
            typeof resource.attributes !== "object" ||
            Array.isArray(resource.attributes)
        ) {
            throw new ValidationError(
                `Invalid attributes for ${address}`
            );
        }

        this.resources.set(address, {
            ...clone(resource),
            address,
            dependencies: [...(resource.dependencies || [])]
        });
    }

    ordered() {
        const visited = new Set();
        const active = new Set();
        const order = [];

        const visit = address => {
            if (active.has(address)) {
                throw new ValidationError(
                    `Dependency cycle: ${address}`
                );
            }

            if (visited.has(address)) {
                return;
            }

            const resource = this.resources.get(address);

            if (!resource) {
                throw new ValidationError(
                    `Missing resource: ${address}`
                );
            }

            active.add(address);

            for (const dependency of resource.dependencies) {
                visit(dependency);
            }

            active.delete(address);
            visited.add(address);
            order.push(address);
        };

        for (const address of this.resources.keys()) {
            visit(address);
        }

        return order;
    }
}

class StateManager {
    constructor(filePath) {
        this.filePath = filePath;
        this.lineage = crypto.randomUUID();
        this.serial = 0;
        this.resources = new Map();
    }

    snapshot() {
        return {
            formatVersion: 1,
            lineage: this.lineage,
            serial: this.serial,
            resources: Object.fromEntries(
                [...this.resources.entries()].map(
                    ([key, value]) => [key, clone(value)]
                )
            )
        };
    }

    async load() {
        try {
            const content = await fs.readFile(
                this.filePath,
                "utf8"
            );

            const data = JSON.parse(content);

            if (
                data.formatVersion !== 1 ||
                typeof data.lineage !== "string" ||
                !Number.isInteger(data.serial) ||
                !data.resources ||
                typeof data.resources !== "object" ||
                Array.isArray(data.resources)
            ) {
                throw new ExecutionError("Invalid state file.");
            }

            this.lineage = data.lineage;
            this.serial = data.serial;
            this.resources = new Map(
                Object.entries(data.resources)
            );

        } catch (error) {
            if (error.code === "ENOENT") {
                return;
            }

            throw new ExecutionError(
                `State loading failed: ${error.message}`
            );
        }
    }

    async save() {
        const directory = path.dirname(this.filePath);

        await fs.mkdir(directory, { recursive: true });

        const temporary = `${this.filePath}.${crypto.randomUUID()}.tmp`;

        const nextSerial = this.serial + 1;
        const data = this.snapshot();
        data.serial = nextSerial;

        try {
            await fs.writeFile(
                temporary,
                JSON.stringify(data, null, 2),
                { encoding: "utf8", flag: "wx", mode: 0o600 }
            );

            await fs.rename(temporary, this.filePath);
            this.serial = nextSerial;

        } catch (error) {
            await fs.rm(temporary, { force: true });
            throw new ExecutionError(
                `State persistence failed: ${error.message}`
            );
        }
    }

    set(address, attributes) {
        this.resources.set(address, clone(attributes));
    }

    delete(address) {
        this.resources.delete(address);
    }
}

class ProviderSimulator {
    constructor() {
        this.infrastructure = new Map();
        this.failNextOperation = false;
    }

    async execute(action, address, attributes) {
        // Simulates asynchronous provider API operations.
        await new Promise(resolve => setImmediate(resolve));

        if (this.failNextOperation) {
            this.failNextOperation = false;
            throw new ExecutionError(
                `Provider operation failed: ${address}`
            );
        }

        if (action === Action.CREATE) {
            if (this.infrastructure.has(address)) {
                throw new ExecutionError(
                    `Resource already exists: ${address}`
                );
            }

            this.infrastructure.set(address, clone(attributes));

        } else if (action === Action.UPDATE) {
            if (!this.infrastructure.has(address)) {
                throw new ExecutionError(
                    `Resource does not exist: ${address}`
                );
            }

            this.infrastructure.set(address, clone(attributes));

        } else if (action === Action.DELETE) {
            if (!this.infrastructure.has(address)) {
                throw new ExecutionError(
                    `Resource does not exist: ${address}`
                );
            }

            this.infrastructure.delete(address);
        }
    }
}

class TerraformEngine extends EventEmitter {
    constructor(providerRegistry, variables, graph, state, provider) {
        super();

        this.providerRegistry = providerRegistry;
        this.variables = variables;
        this.graph = graph;
        this.state = state;
        this.provider = provider;
        this.executor = new ProviderSimulator();
        this.status = Status.INITIALIZED;
    }

    initialize() {
        this.providerRegistry.get(this.provider);
        this.graph.ordered();

        this.emit("initialized", {
            provider: this.provider,
            resourceCount: this.graph.resources.size
        });
    }

    plan() {
        const changes = [];
        const desired = this.graph.resources;

        for (const address of this.graph.ordered()) {
            const resource = desired.get(address);
            const before = this.state.resources.get(address);
            const after = resource.attributes;

            let action = Action.CREATE;

            if (before !== undefined) {
                action = JSON.stringify(before) === JSON.stringify(after)
                    ? Action.NO_CHANGE
                    : Action.UPDATE;
            }

            changes.push({
                address,
                action,
                before: before === undefined ? null : clone(before),
                after: clone(after)
            });
        }

        for (const [address, before] of this.state.resources) {
            if (!desired.has(address)) {
                changes.push({
                    address,
                    action: Action.DELETE,
                    before: clone(before),
                    after: null
                });
            }
        }

        this.status = Status.PLANNED;
        this.emit("planned", changes);

        return changes;
    }

    async apply(changes) {
        if (this.status !== Status.PLANNED) {
            throw new ExecutionError(
                "Plan must be generated before apply."
            );
        }

        const previousState = clone(
            this.state.snapshot()
        );

        const previousInfrastructure = clone(
            Object.fromEntries(this.executor.infrastructure)
        );

        this.status = Status.APPLYING;

        try {
            for (const change of changes) {
                if (change.action === Action.NO_CHANGE) {
                    continue;
                }

                await this.executor.execute(
                    change.action,
                    change.address,
                    change.after
                );

                if (change.action === Action.DELETE) {
                    this.state.delete(change.address);
                } else {
                    this.state.set(
                        change.address,
                        change.after
                    );
                }

                this.emit("resource", {
                    address: change.address,
                    action: change.action
                });
            }

            await this.state.save();

            this.status = Status.APPLIED;
            this.emit("applied", this.status);

        } catch (error) {
            // A real remote provider cannot be rolled back by restoring
            // local memory. The simulator restores both snapshots.
            this.state.lineage = previousState.lineage;
            this.state.serial = previousState.serial;
            this.state.resources = new Map(
                Object.entries(previousState.resources)
            );

            this.executor.infrastructure = new Map(
                Object.entries(previousInfrastructure)
            );

            this.status = Status.FAILED;
            this.emit("failed", error.message);

            throw error;
        }
    }

    outputs() {
        const result = {};

        for (const [address, attributes] of this.state.resources) {
            if (attributes.public_ip) {
                result[`${address}_public_ip`] =
                    attributes.public_ip;
            }
        }

        this.emit("outputs", result);
        return result;
    }

    detectDrift() {
        const differences = [];

        for (const [address, recorded] of this.state.resources) {
            const actual = this.executor.infrastructure.get(address);

            if (!actual) {
                differences.push({
                    address,
                    type: "missing"
                });
            } else if (
                JSON.stringify(recorded) !== JSON.stringify(actual)
            ) {
                differences.push({
                    address,
                    type: "changed"
                });
            }
        }

        return differences;
    }

    async destroy() {
        const order = this.graph.ordered().reverse();

        for (const address of order) {
            if (!this.state.resources.has(address)) {
                continue;
            }

            await this.executor.execute(
                Action.DELETE,
                address,
                null
            );

            this.state.delete(address);
        }

        await this.state.save();
        this.status = Status.DESTROYED;
        this.emit("destroyed");
    }
}

async function main() {
    const registry = new ProviderRegistry();

    registry.register({
        name: "aws",
        region: "ap-south-1",
        version: "5.80.0"
    });

    const variables = new VariableStore();

    variables.define(
        "environment",
        "development",
        value => ["development", "staging", "production"]
            .includes(value),
        "Deployment environment"
    );

    variables.define(
        "instance_type",
        "t3.micro",
        value => ["t3.micro", "t3.small", "t3.medium"]
            .includes(value),
        "Compute instance type"
    );

    variables.define(
        "instance_count",
        2,
        value => Number.isInteger(value) &&
            value >= 1 && value <= 10,
        "Number of instances"
    );

    const graph = new ResourceGraph();

    graph.add({
        type: "aws_vpc",
        name: "main",
        attributes: {
            cidr_block: "10.0.0.0/16"
        }
    });

    graph.add({
        type: "aws_subnet",
        name: "public",
        dependencies: ["aws_vpc.main"],
        attributes: {
            cidr_block: "10.0.1.0/24"
        }
    });

    graph.add({
        type: "aws_instance",
        name: "web",
        dependencies: ["aws_subnet.public"],
        attributes: {
            instance_type: variables.get("instance_type"),
            instance_count: variables.get("instance_count"),
            public_ip: "203.0.113.20"
        }
    });

    const statePath = path.join(
        process.cwd(),
        ".terraform-fundamentals-state",
        "terraform.tfstate"
    );

    const state = new StateManager(statePath);
    await state.load();

    const engine = new TerraformEngine(
        registry,
        variables,
        graph,
        state,
        "aws"
    );

    engine.on("initialized", event => {
        console.log("Initialized:", event);
    });

    engine.on("planned", changes => {
        console.log("\nPlan:");

        for (const change of changes) {
            console.log(
                `${change.action.padEnd(10)} ${change.address}`
            );
        }
    });

    engine.on("resource", event => {
        console.log("Resource operation:", event);
    });

    engine.on("failed", message => {
        console.error("Execution failure:", message);
    });

    engine.initialize();

    const changes = engine.plan();
    await engine.apply(changes);

    console.log("\nOutputs:");
    console.log(engine.outputs());

    // Simulate an external infrastructure change.
    engine.executor.infrastructure.get(
        "aws_instance.web"
    ).instance_type = "t3.small";

    console.log("\nDrift:");
    console.log(engine.detectDrift());

    console.log("\nDestroying managed resources...");
    await engine.destroy();

    console.log("Final status:", engine.status);
}

async function testValidation() {
    const variables = new VariableStore();

    variables.define(
        "environment",
        "production",
        value => value === "production"
    );

    let rejected = false;

    try {
        variables.define(
            "invalid",
            -1,
            value => value > 0
        );
    } catch (error) {
        rejected = error instanceof ValidationError;
    }

    if (!rejected) {
        throw new Error("Invalid variable was accepted.");
    }

    const graph = new ResourceGraph();

    graph.add({
        type: "aws_vpc",
        name: "main",
        attributes: {},
        dependencies: ["aws_vpc.missing"]
    });

    rejected = false;

    try {
        graph.ordered();
    } catch (error) {
        rejected = error instanceof ValidationError;
    }

    if (!rejected) {
        throw new Error("Missing dependency was accepted.");
    }

    console.log("JavaScript validation tests passed.");
}

(async () => {
    await testValidation();
    await main();
})().catch(error => {
    console.error("Terraform execution stopped:", error.message);
    process.exitCode = 1;
});
