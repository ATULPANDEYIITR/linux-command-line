"use strict";

/*
 * ConfigMaps and Secrets Management
 *
 * Node.js implementation featuring:
 * - Asynchronous configuration loading
 * - ConfigMap and Secret separation
 * - Environment-specific resolution
 * - Event-driven configuration changes
 * - Immutable resource support
 * - Optimistic version checks
 * - Secret redaction
 * - Configuration validation
 * - Deployment snapshots
 * - Rollback
 * - Audit events
 *
 * Runtime: Node.js 18+
 */

const crypto = require("node:crypto");
const EventEmitter = require("node:events");

class ConfigurationError extends Error {}
class ValidationError extends ConfigurationError {}
class NotFoundError extends ConfigurationError {}
class ConflictError extends ConfigurationError {}
class ImmutableError extends ConfigurationError {}

const ResourceType = Object.freeze({
    CONFIG_MAP: "ConfigMap",
    SECRET: "Secret"
});

const Environment = Object.freeze({
    DEVELOPMENT: "development",
    TESTING: "testing",
    STAGING: "staging",
    PRODUCTION: "production"
});

function validateName(name) {
    if (
        typeof name !== "string" ||
        !/^[a-z0-9](?:[a-z0-9.-]{0,251}[a-z0-9])?$/.test(name)
    ) {
        throw new ValidationError(`Invalid resource name: ${name}`);
    }
}

function validateData(data) {
    if (
        data === null ||
        typeof data !== "object" ||
        Array.isArray(data)
    ) {
        throw new ValidationError("Resource data must be an object.");
    }

    for (const [key, value] of Object.entries(data)) {
        if (!key || typeof value !== "string") {
            throw new ValidationError(
                `Invalid configuration entry: ${key}`
            );
        }

        if (value.includes("\0")) {
            throw new ValidationError("Null characters are prohibited.");
        }
    }
}

function validateApplicationConfig(config) {
    const required = [
        "APP_NAME",
        "APP_PORT",
        "LOG_LEVEL",
        "DATABASE_HOST"
    ];

    for (const key of required) {
        if (!config[key]) {
            throw new ValidationError(
                `Missing required configuration: ${key}`
            );
        }
    }

    const port = Number(config.APP_PORT);

    if (
        !Number.isInteger(port) ||
        port < 1 ||
        port > 65535
    ) {
        throw new ValidationError("Invalid application port.");
    }

    const validLevels = new Set([
        "DEBUG",
        "INFO",
        "WARNING",
        "ERROR",
        "CRITICAL"
    ]);

    if (!validLevels.has(config.LOG_LEVEL)) {
        throw new ValidationError("Invalid log level.");
    }

    if (!config.DATABASE_HOST.trim()) {
        throw new ValidationError("Database host cannot be empty.");
    }
}

function deepCopy(object) {
    return structuredClone(object);
}

function calculateChecksum(data) {
    return crypto
        .createHash("sha256")
        .update(JSON.stringify(
            Object.fromEntries(
                Object.entries(data).sort(([a], [b]) =>
                    a.localeCompare(b)
                )
            )
        ))
        .digest("hex");
}

class ConfigurationResource {
    constructor({
        name,
        type,
        namespace = "default",
        data,
        immutable = false
    }) {
        validateName(name);
        validateName(namespace);
        validateData(data);

        if (!Object.values(ResourceType).includes(type)) {
            throw new ValidationError("Unsupported resource type.");
        }

        this.name = name;
        this.type = type;
        this.namespace = namespace;
        this.data = deepCopy(data);
        this.immutable = Boolean(immutable);
        this.version = 1;
        this.createdAt = new Date().toISOString();
    }

    get id() {
        return `${this.namespace}/${this.type}/${this.name}`;
    }

    get checksum() {
        return calculateChecksum(this.data);
    }

    publicView() {
        const output = {};

        for (const key of Object.keys(this.data)) {
            output[key] = this.type === ResourceType.SECRET
                ? "[REDACTED]"
                : this.data[key];
        }

        return {
            id: this.id,
            version: this.version,
            immutable: this.immutable,
            checksum: this.checksum,
            data: output
        };
    }
}

class ConfigurationStore extends EventEmitter {
    #resources = new Map();
    #history = new Map();
    #audit = [];

    #key(namespace, type, name) {
        return `${namespace}/${type}/${name}`;
    }

    #record(action, resource, actor) {
        this.#audit.push({
            action,
            resource: resource.id,
            actor,
            version: resource.version,
            timestamp: new Date().toISOString()
        });
    }

    async create(resource, actor = "system") {
        await Promise.resolve();

        if (this.#resources.has(resource.id)) {
            throw new ConflictError(
                `Resource already exists: ${resource.id}`
            );
        }

        this.#resources.set(resource.id, deepCopy(resource));
        this.#history.set(resource.id, [
            deepCopy(resource)
        ]);

        this.#record("CREATE", resource, actor);

        this.emit("resource:created", resource.publicView());

        return deepCopy(resource);
    }

    async get(name, type, namespace = "default") {
        await Promise.resolve();

        const key = this.#key(namespace, type, name);
        const resource = this.#resources.get(key);

        if (!resource) {
            throw new NotFoundError(`Resource not found: ${key}`);
        }

        return deepCopy(resource);
    }

    async update({
        name,
        type,
        namespace = "default",
        data,
        expectedVersion,
        actor = "system"
    }) {
        await Promise.resolve();

        validateData(data);

        const current = await this.get(name, type, namespace);

        if (current.immutable) {
            throw new ImmutableError(
                `${current.id} cannot be modified.`
            );
        }

        if (
            expectedVersion !== undefined &&
            current.version !== expectedVersion
        ) {
            throw new ConflictError(
                "Version mismatch. Reload before updating."
            );
        }

        const updated = new ConfigurationResource({
            name,
            type,
            namespace,
            data
        });

        updated.version = current.version + 1;

        this.#resources.set(updated.id, deepCopy(updated));
        this.#history.get(updated.id).push(deepCopy(updated));

        this.#record("UPDATE", updated, actor);

        this.emit("resource:updated", updated.publicView());

        return updated;
    }

    async rollback({
        name,
        type,
        namespace = "default",
        targetVersion,
        actor = "system"
    }) {
        const current = await this.get(name, type, namespace);

        if (current.immutable) {
            throw new ImmutableError("Resource is immutable.");
        }

        const history = this.#history.get(current.id);

        const previous = history.find(
            resource => resource.version === targetVersion
        );

        if (!previous) {
            throw new NotFoundError(
                `Version ${targetVersion} does not exist.`
            );
        }

        return this.update({
            name,
            type,
            namespace,
            data: previous.data,
            expectedVersion: current.version,
            actor
        });
    }

    async remove(name, type, namespace = "default", actor = "system") {
        const resource = await this.get(name, type, namespace);

        if (resource.immutable) {
            throw new ImmutableError("Cannot remove immutable resource.");
        }

        this.#resources.delete(resource.id);
        this.#record("DELETE", resource, actor);

        this.emit("resource:deleted", resource.publicView());
    }

    inventory() {
        return Array.from(this.#resources.values())
            .map(resource => resource.publicView());
    }

    audit() {
        return deepCopy(this.#audit);
    }
}

class ConfigurationResolver {
    constructor(store) {
        this.store = store;
    }

    async resolve({
        configMapName,
        secretName,
        namespace = "default",
        environment = Environment.DEVELOPMENT,
        overrides = {}
    }) {
        const [configMap, secret] = await Promise.all([
            this.store.get(
                configMapName,
                ResourceType.CONFIG_MAP,
                namespace
            ),
            this.store.get(
                secretName,
                ResourceType.SECRET,
                namespace
            )
        ]);

        if (
            configMap.namespace !== secret.namespace
        ) {
            throw new ValidationError(
                "Configuration resources must share a namespace."
            );
        }

        const duplicateKeys = Object.keys(configMap.data)
            .filter(key => Object.hasOwn(secret.data, key));

        if (duplicateKeys.length) {
            throw new ValidationError(
                `Duplicate keys: ${duplicateKeys.join(", ")}`
            );
        }

        if (!Object.values(Environment).includes(environment)) {
            throw new ValidationError("Unknown environment.");
        }

        validateData(overrides);

        const resolved = {
            ...configMap.data,
            ...secret.data,
            APP_ENV: environment,
            ...overrides
        };

        validateApplicationConfig(resolved);

        return Object.freeze(resolved);
    }

    static redact(config) {
        const sensitive = /PASSWORD|SECRET|TOKEN|API_KEY|PRIVATE_KEY|CREDENTIAL/i;

        return Object.fromEntries(
            Object.entries(config).map(([key, value]) => [
                key,
                sensitive.test(key) ? "[REDACTED]" : value
            ])
        );
    }
}

class DeploymentManager extends EventEmitter {
    #active = new Map();

    async deploy(application, configuration) {
        validateApplicationConfig(configuration);

        const previous = this.#active.get(application);

        const snapshot = Object.freeze({
            application,
            configuration: Object.freeze(deepCopy(configuration)),
            deployedAt: new Date().toISOString(),
            previousDeployment: previous?.deployedAt ?? null
        });

        this.#active.set(application, snapshot);

        this.emit("deployment:completed", {
            application,
            deployedAt: snapshot.deployedAt
        });

        return snapshot;
    }

    current(application) {
        return this.#active.get(application) ?? null;
    }
}

async function main() {
    const store = new ConfigurationStore();

    store.on("resource:created", event => {
        console.log("Created:", event.id);
    });

    store.on("resource:updated", event => {
        console.log("Updated:", event.id, "Version:", event.version);
    });

    store.on("resource:deleted", event => {
        console.log("Deleted:", event.id);
    });

    const configMap = new ConfigurationResource({
        name: "payment-config",
        type: ResourceType.CONFIG_MAP,
        namespace: "production",
        data: {
            APP_NAME: "payment-service",
            APP_PORT: "8080",
            LOG_LEVEL: "INFO",
            DATABASE_HOST: "postgres.internal",
            CACHE_HOST: "redis.internal"
        }
    });

    const secret = new ConfigurationResource({
        name: "payment-secret",
        type: ResourceType.SECRET,
        namespace: "production",
        data: {
            DATABASE_USERNAME: "payment_user",
            DATABASE_PASSWORD: "example-password",
            API_TOKEN: "example-api-token"
        }
    });

    await store.create(configMap, "configuration-admin");
    await store.create(secret, "security-admin");

    const resolver = new ConfigurationResolver(store);

    const configuration = await resolver.resolve({
        configMapName: "payment-config",
        secretName: "payment-secret",
        namespace: "production",
        environment: Environment.PRODUCTION,
        overrides: {
            APP_PORT: "8081"
        }
    });

    console.log("\nResolved configuration:");
    console.log(
        ConfigurationResolver.redact(configuration)
    );

    const deploymentManager = new DeploymentManager();

    deploymentManager.on("deployment:completed", event => {
        console.log("Deployment event:", event);
    });

    const deployment = await deploymentManager.deploy(
        "payment-service",
        configuration
    );

    console.log("\nDeployment snapshot:");
    console.log({
        application: deployment.application,
        deployedAt: deployment.deployedAt
    });

    const updated = await store.update({
        name: "payment-config",
        type: ResourceType.CONFIG_MAP,
        namespace: "production",
        expectedVersion: 1,
        actor: "configuration-admin",
        data: {
            ...configMap.data,
            LOG_LEVEL: "WARNING"
        }
    });

    console.log("Updated version:", updated.version);

    const restored = await store.rollback({
        name: "payment-config",
        type: ResourceType.CONFIG_MAP,
        namespace: "production",
        targetVersion: 1,
        actor: "configuration-admin"
    });

    console.log("Rollback version:", restored.version);

    try {
        await store.update({
            name: "payment-config",
            type: ResourceType.CONFIG_MAP,
            namespace: "production",
            expectedVersion: 1,
            data: configMap.data
        });
    } catch (error) {
        console.log("Expected concurrency failure:", error.message);
    }

    try {
        await resolver.resolve({
            configMapName: "payment-config",
            secretName: "payment-secret",
            namespace: "production",
            overrides: {
                APP_PORT: "99999"
            }
        });
    } catch (error) {
        console.log("Expected validation failure:", error.message);
    }

    console.log("\nResource inventory:");
    console.log(store.inventory());

    console.log("\nAudit records:");
    console.log(store.audit());

    if (configuration.APP_PORT !== "8081") {
        throw new Error("Environment override test failed.");
    }

    if (
        secret.publicView().data.DATABASE_PASSWORD !== "[REDACTED]"
    ) {
        throw new Error("Secret redaction test failed.");
    }

    if (restored.data.LOG_LEVEL !== "INFO") {
        throw new Error("Rollback test failed.");
    }

    console.log("\nAll tests passed.");
}

main().catch(error => {
    console.error("Configuration management failure:", error.message);
    process.exitCode = 1;
});
