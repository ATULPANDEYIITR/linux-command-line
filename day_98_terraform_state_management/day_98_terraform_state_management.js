"use strict";

/*
 * Terraform State Management
 * Node.js 18+
 *
 * Event-driven state operations, asynchronous locking,
 * state revisions, backend abstractions, integrity checks,
 * collaboration simulation, and sensitive-value redaction.
 */

const fs = require("node:fs/promises");
const path = require("node:path");
const crypto = require("node:crypto");
const os = require("node:os");
const assert = require("node:assert/strict");

class StateError extends Error {}
class LockError extends StateError {}
class StateConflictError extends StateError {}
class IntegrityError extends StateError {}

const EventType = Object.freeze({
    LOCKED: "locked",
    UNLOCKED: "unlocked",
    UPDATED: "updated",
    CONFLICT: "conflict",
    RESOURCE_ADDED: "resource-added",
    RESOURCE_REMOVED: "resource-removed"
});

function clone(value) {
    return structuredClone(value);
}

function validateResource(resource) {
    if (!resource || typeof resource !== "object") {
        throw new TypeError("Resource must be an object.");
    }

    if (
        typeof resource.address !== "string" ||
        resource.address.trim() === ""
    ) {
        throw new TypeError("Resource address is required.");
    }

    if (
        typeof resource.type !== "string" ||
        resource.type.trim() === ""
    ) {
        throw new TypeError("Resource type is required.");
    }

    if (
        !resource.attributes ||
        typeof resource.attributes !== "object" ||
        Array.isArray(resource.attributes)
    ) {
        throw new TypeError("Resource attributes must be an object.");
    }

    const sensitive = resource.sensitiveAttributes ?? [];

    if (!Array.isArray(sensitive)) {
        throw new TypeError("Sensitive attributes must be an array.");
    }

    for (const key of sensitive) {
        if (!Object.hasOwn(resource.attributes, key)) {
            throw new TypeError(`Unknown sensitive attribute: ${key}`);
        }
    }

    return {
        address: resource.address,
        type: resource.type,
        attributes: clone(resource.attributes),
        sensitiveAttributes: [...sensitive]
    };
}

function createState() {
    return {
        lineage: crypto.randomUUID(),
        serial: 0,
        terraformVersion: "1.9.0",
        resources: {},
        outputs: {},
        updatedAt: new Date().toISOString()
    };
}

function validateState(state) {
    if (!state || typeof state !== "object") {
        throw new IntegrityError("State must be an object.");
    }

    if (!state.lineage || !Number.isSafeInteger(state.serial)) {
        throw new IntegrityError("Invalid state identity.");
    }

    if (state.serial < 0) {
        throw new IntegrityError("Negative state serial.");
    }

    if (
        !state.resources ||
        typeof state.resources !== "object" ||
        Array.isArray(state.resources)
    ) {
        throw new IntegrityError("Invalid resource collection.");
    }

    for (const [address, resource] of Object.entries(state.resources)) {
        if (address !== resource.address) {
            throw new IntegrityError("Resource address mismatch.");
        }

        validateResource(resource);
    }
}

function checksum(state) {
    return crypto
        .createHash("sha256")
        .update(JSON.stringify(state))
        .digest("hex");
}

function safeState(state) {
    const result = clone(state);

    for (const resource of Object.values(result.resources)) {
        for (const key of resource.sensitiveAttributes ?? []) {
            resource.attributes[key] = "***REDACTED***";
        }
    }

    return result;
}

/*
 * Promise-based mutex.
 * Each operation waits for the previous operation to finish.
 */
class AsyncMutex {
    constructor() {
        this.tail = Promise.resolve();
        this.locked = false;
    }

    async runExclusive(operation) {
        let release;

        const previous = this.tail;

        this.tail = new Promise(resolve => {
            release = resolve;
        });

        await previous;
        this.locked = true;

        try {
            return await operation();
        } finally {
            this.locked = false;
            release();
        }
    }
}

class EventBus {
    constructor() {
        this.listeners = new Map();
    }

    on(event, listener) {
        if (typeof listener !== "function") {
            throw new TypeError("Listener must be a function.");
        }

        if (!this.listeners.has(event)) {
            this.listeners.set(event, new Set());
        }

        this.listeners.get(event).add(listener);

        return () => this.listeners.get(event)?.delete(listener);
    }

    emit(event, payload) {
        for (const listener of this.listeners.get(event) ?? []) {
            try {
                listener(clone(payload));
            } catch (error) {
                console.error("Event listener failed:", error.message);
            }
        }
    }
}

class LocalBackend {
    constructor(filename) {
        this.filename = filename;
        this.mutex = new AsyncMutex();
    }

    async initialize() {
        await fs.mkdir(path.dirname(this.filename), {
            recursive: true
        });

        try {
            await fs.access(this.filename);
        } catch {
            await this.writeInitial(createState());
        }
    }

    async writeInitial(state) {
        const temporary = `${this.filename}.${crypto.randomUUID()}.tmp`;

        try {
            await fs.writeFile(
                temporary,
                JSON.stringify(state, null, 2),
                { flag: "wx", mode: 0o600 }
            );

            await fs.rename(temporary, this.filename);
        } finally {
            await fs.rm(temporary, { force: true });
        }
    }

    async read() {
        await this.initialize();

        try {
            const content = await fs.readFile(this.filename, "utf8");
            const state = JSON.parse(content);
            validateState(state);
            return clone(state);
        } catch (error) {
            if (error instanceof StateError) {
                throw error;
            }
            throw new IntegrityError(`Local read failed: ${error.message}`);
        }
    }

    async write(nextState, expectedSerial) {
        return this.mutex.runExclusive(async () => {
            const current = await this.read();

            validateState(nextState);

            if (current.serial !== expectedSerial) {
                throw new StateConflictError("Local serial mismatch.");
            }

            if (current.lineage !== nextState.lineage) {
                throw new StateConflictError("Lineage mismatch.");
            }

            if (nextState.serial !== expectedSerial + 1) {
                throw new StateConflictError("Invalid serial transition.");
            }

            await this.writeInitial(nextState);
        });
    }
}

class RemoteBackend {
    constructor() {
        this.state = createState();
        this.mutex = new AsyncMutex();
        this.revision = 0;
    }

    async read() {
        return this.mutex.runExclusive(() => clone(this.state));
    }

    async write(nextState, expectedSerial) {
        return this.mutex.runExclusive(() => {
            validateState(nextState);

            if (this.state.serial !== expectedSerial) {
                throw new StateConflictError("Remote serial mismatch.");
            }

            if (this.state.lineage !== nextState.lineage) {
                throw new StateConflictError("Remote lineage mismatch.");
            }

            if (nextState.serial !== expectedSerial + 1) {
                throw new StateConflictError("Invalid serial transition.");
            }

            this.state = clone(nextState);
            this.revision++;
        });
    }
}

class TerraformStateManager {
    constructor(backend, name) {
        this.backend = backend;
        this.name = name;
        this.lock = new AsyncMutex();
        this.events = new EventBus();
    }

    async transact(operation) {
        return this.lock.runExclusive(async () => {
            this.events.emit(EventType.LOCKED, {
                backend: this.name,
                timestamp: new Date().toISOString()
            });

            try {
                const current = await this.backend.read();
                const next = clone(current);

                await operation(next);

                validateState(next);

                next.serial = current.serial + 1;
                next.updatedAt = new Date().toISOString();

                await this.backend.write(next, current.serial);

                this.events.emit(EventType.UPDATED, {
                    backend: this.name,
                    serial: next.serial,
                    checksum: checksum(next)
                });

                return clone(next);
            } catch (error) {
                if (error instanceof StateConflictError) {
                    this.events.emit(EventType.CONFLICT, {
                        backend: this.name,
                        message: error.message
                    });
                }

                throw error;
            } finally {
                this.events.emit(EventType.UNLOCKED, {
                    backend: this.name
                });
            }
        });
    }

    async addResource(input) {
        const resource = validateResource(input);

        return this.transact(state => {
            if (Object.hasOwn(state.resources, resource.address)) {
                throw new StateError(
                    `Duplicate resource: ${resource.address}`
                );
            }

            state.resources[resource.address] = resource;

            this.events.emit(EventType.RESOURCE_ADDED, {
                address: resource.address
            });
        });
    }

    async removeResource(address) {
        return this.transact(state => {
            if (!Object.hasOwn(state.resources, address)) {
                throw new StateError(`Unknown resource: ${address}`);
            }

            delete state.resources[address];

            this.events.emit(EventType.RESOURCE_REMOVED, {
                address
            });
        });
    }

    async setOutput(name, value) {
        if (!name || typeof name !== "string") {
            throw new TypeError("Output name is required.");
        }

        return this.transact(state => {
            state.outputs[name] = value;
        });
    }

    async report() {
        const state = await this.backend.read();

        console.log(`\nBackend: ${this.name}`);
        console.log(`Serial: ${state.serial}`);
        console.log(`Lineage: ${state.lineage}`);
        console.log(`Checksum: ${checksum(state)}`);

        console.log(JSON.stringify(safeState(state), null, 2));
    }
}

async function runTests() {
    const backend = new RemoteBackend();
    const manager = new TerraformStateManager(backend, "test");

    await manager.addResource({
        address: "aws_vpc.main",
        type: "aws_vpc",
        attributes: { cidr_block: "10.0.0.0/16" }
    });

    assert.equal((await manager.backend.read()).serial, 1);

    await assert.rejects(
        manager.addResource({
            address: "aws_vpc.main",
            type: "aws_vpc",
            attributes: {}
        }),
        StateError
    );

    const invalid = createState();
    invalid.serial = -1;

    assert.throws(() => validateState(invalid), IntegrityError);

    await Promise.all([
        manager.addResource({
            address: "aws_instance.one",
            type: "aws_instance",
            attributes: { size: "small" }
        }),
        manager.addResource({
            address: "aws_instance.two",
            type: "aws_instance",
            attributes: { size: "medium" }
        })
    ]);

    const result = await manager.backend.read();

    assert.equal(result.serial, 3);
    assert.equal(Object.keys(result.resources).length, 3);

    console.log("\nAll JavaScript tests passed.");
}

async function main() {
    console.log("TERRAFORM STATE MANAGEMENT");
    console.log("==========================");

    const directory = await fs.mkdtemp(
        path.join(os.tmpdir(), "terraform-local-")
    );

    try {
        const localBackend = new LocalBackend(
            path.join(directory, "terraform.tfstate")
        );

        const localManager = new TerraformStateManager(
            localBackend,
            "local-development"
        );

        localManager.events.on(EventType.UPDATED, event => {
            console.log("State updated:", event.serial);
        });

        await localManager.addResource({
            address: "aws_s3_bucket.logs",
            type: "aws_s3_bucket",
            attributes: {
                bucket: "example-application-logs",
                region: "ap-south-1"
            }
        });

        await localManager.setOutput("bucket_name", "example-application-logs");
        await localManager.report();

        const remoteBackend = new RemoteBackend();

        const remoteManager = new TerraformStateManager(
            remoteBackend,
            "remote-production"
        );

        await remoteManager.addResource({
            address: "aws_db_instance.production",
            type: "aws_db_instance",
            attributes: {
                engine: "postgres",
                password: "example-secret"
            },
            sensitiveAttributes: ["password"]
        });

        await Promise.all([
            remoteManager.addResource({
                address: "aws_instance.app",
                type: "aws_instance",
                attributes: { size: "t3.small" }
            }),
            remoteManager.addResource({
                address: "aws_instance.worker",
                type: "aws_instance",
                attributes: { size: "t3.medium" }
            })
        ]);

        await remoteManager.report();

        await runTests();
    } finally {
        await fs.rm(directory, { recursive: true, force: true });
    }
}

main().catch(error => {
    console.error("Execution failed:", error.message);
    process.exitCode = 1;
});
