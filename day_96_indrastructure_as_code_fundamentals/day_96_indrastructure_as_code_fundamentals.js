'use strict';

/**
 * Infrastructure as Code: Event-Driven Policy and Deployment Engine
 *
 * Runtime: Node.js 18+
 * Dependencies: Node.js standard library only.
 *
 * Demonstrates:
 * - Declarative resource definitions
 * - Event-driven deployment workflows
 * - Dependency-aware execution
 * - Policy evaluation
 * - Configuration hashing
 * - Infrastructure drift
 * - State persistence
 * - Idempotent operations
 * - Deployment failure recovery
 */

const crypto = require('node:crypto');
const fs = require('node:fs/promises');
const path = require('node:path');
const EventEmitter = require('node:events');


// ============================================================
// 1. Errors and constants
// ============================================================

class IaCError extends Error {}
class ValidationError extends IaCError {}
class PolicyViolation extends IaCError {}
class DependencyError extends IaCError {}
class StateConflict extends IaCError {}

const ResourceType = Object.freeze({
    NETWORK: 'network',
    SERVER: 'server',
    DATABASE: 'database',
    STORAGE: 'storage',
    FIREWALL: 'firewall'
});

const Action = Object.freeze({
    CREATE: 'CREATE',
    UPDATE: 'UPDATE',
    DELETE: 'DELETE',
    NO_CHANGE: 'NO_CHANGE'
});

const DeploymentStatus = Object.freeze({
    PENDING: 'PENDING',
    RUNNING: 'RUNNING',
    SUCCEEDED: 'SUCCEEDED',
    FAILED: 'FAILED'
});


// ============================================================
// 2. Configuration normalization
// ============================================================

function stableStringify(value) {
    if (Array.isArray(value)) {
        return `[${value.map(stableStringify).join(',')}]`;
    }

    if (value && typeof value === 'object') {
        return `{${Object.keys(value)
            .sort()
            .map(key => (
                `${JSON.stringify(key)}:${stableStringify(value[key])}`
            ))
            .join(',')}}`;
    }

    return JSON.stringify(value);
}

function fingerprint(resource) {
    return crypto
        .createHash('sha256')
        .update(stableStringify(resource))
        .digest('hex');
}

function validateResource(resource) {
    if (!resource || typeof resource !== 'object') {
        throw new ValidationError('Resource must be an object.');
    }

    if (
        typeof resource.id !== 'string' ||
        !/^[a-z][a-z0-9-]{2,62}$/.test(resource.id)
    ) {
        throw new ValidationError('Invalid resource identifier.');
    }

    if (!Object.values(ResourceType).includes(resource.type)) {
        throw new ValidationError('Unsupported resource type.');
    }

    if (
        !resource.properties ||
        typeof resource.properties !== 'object' ||
        Array.isArray(resource.properties)
    ) {
        throw new ValidationError('Properties must be an object.');
    }

    if (!Array.isArray(resource.dependsOn)) {
        throw new ValidationError('dependsOn must be an array.');
    }

    if (resource.dependsOn.includes(resource.id)) {
        throw new DependencyError('Self-dependency is prohibited.');
    }

    if (new Set(resource.dependsOn).size !== resource.dependsOn.length) {
        throw new ValidationError('Duplicate dependencies detected.');
    }

    return Object.freeze({
        id: resource.id,
        type: resource.type,
        properties: structuredClone(resource.properties),
        dependsOn: Object.freeze([...resource.dependsOn])
    });
}


// ============================================================
// 3. Declarative infrastructure definition
// ============================================================

class InfrastructureDefinition {

    constructor(resources) {
        if (!Array.isArray(resources) || resources.length === 0) {
            throw new ValidationError(
                'Infrastructure must contain resources.'
            );
        }

        this.resources = new Map();

        for (const input of resources) {
            const resource = validateResource(input);

            if (this.resources.has(resource.id)) {
                throw new ValidationError(
                    `Duplicate resource: ${resource.id}`
                );
            }

            this.resources.set(resource.id, resource);
        }

        this.validateDependencies();
    }

    validateDependencies() {
        for (const resource of this.resources.values()) {
            for (const dependency of resource.dependsOn) {
                if (!this.resources.has(dependency)) {
                    throw new DependencyError(
                        `${resource.id} requires missing ${dependency}`
                    );
                }
            }
        }
    }

    topologicalOrder() {
        const indegree = new Map();
        const children = new Map();

        for (const id of this.resources.keys()) {
            indegree.set(id, 0);
            children.set(id, []);
        }

        for (const resource of this.resources.values()) {
            for (const dependency of resource.dependsOn) {
                indegree.set(
                    resource.id,
                    indegree.get(resource.id) + 1
                );

                children.get(dependency).push(resource.id);
            }
        }

        const queue = [...indegree.entries()]
            .filter(([, degree]) => degree === 0)
            .map(([id]) => id)
            .sort();

        const result = [];

        while (queue.length > 0) {
            const id = queue.shift();
            result.push(id);

            for (const child of children.get(id).sort()) {
                indegree.set(child, indegree.get(child) - 1);

                if (indegree.get(child) === 0) {
                    queue.push(child);
                    queue.sort();
                }
            }
        }

        if (result.length !== this.resources.size) {
            throw new DependencyError(
                'Circular dependency detected.'
            );
        }

        return result;
    }

    hash() {
        const values = [...this.resources.values()]
            .sort((a, b) => a.id.localeCompare(b.id));

        return fingerprint(values);
    }
}


// ============================================================
// 4. Policy engine
// ============================================================

class SecurityPolicy {

    constructor() {
        this.allowedRegions = new Set([
            'ap-south-1',
            'eu-west-1',
            'us-east-1'
        ]);

        this.maximumServers = 10;
    }

    evaluate(definition) {
        const violations = [];

        let serverCount = 0;

        for (const resource of definition.resources.values()) {
            const p = resource.properties;

            if (p.region && !this.allowedRegions.has(p.region)) {
                violations.push(
                    `${resource.id}: Region is not approved.`
                );
            }

            if (resource.type === ResourceType.SERVER) {
                serverCount++;

                if (!['small', 'medium', 'large'].includes(p.size)) {
                    violations.push(
                        `${resource.id}: Invalid server size.`
                    );
                }

                if (p.publicIp === true) {
                    violations.push(
                        `${resource.id}: Public IP is prohibited.`
                    );
                }
            }

            if (resource.type === ResourceType.DATABASE) {
                if (p.encryption !== true) {
                    violations.push(
                        `${resource.id}: Encryption is required.`
                    );
                }

                if (p.publicAccess === true) {
                    violations.push(
                        `${resource.id}: Public database access prohibited.`
                    );
                }
            }

            if (resource.type === ResourceType.STORAGE) {
                if (p.publicAccess === true) {
                    violations.push(
                        `${resource.id}: Public storage prohibited.`
                    );
                }
            }
        }

        if (serverCount > this.maximumServers) {
            violations.push('Server quota exceeded.');
        }

        return {
            allowed: violations.length === 0,
            violations
        };
    }
}


// ============================================================
// 5. Planning engine
// ============================================================

class PlanEngine {

    static generate(desired, current) {
        const plan = [];

        const ids = new Set([
            ...desired.resources.keys(),
            ...current.keys()
        ]);

        for (const id of [...ids].sort()) {
            const target = desired.resources.get(id);
            const existing = current.get(id);

            let action;

            if (target && !existing) {
                action = Action.CREATE;
            } else if (!target && existing) {
                action = Action.DELETE;
            } else if (
                fingerprint(target) !== fingerprint(existing)
            ) {
                action = Action.UPDATE;
            } else {
                action = Action.NO_CHANGE;
            }

            plan.push({
                id,
                action,
                target: target ?? null,
                existing: existing ?? null
            });
        }

        return plan;
    }
}


// ============================================================
// 6. State repository
// ============================================================

class StateRepository {

    constructor(filePath) {
        this.filePath = filePath;
        this.resources = new Map();
        this.revision = 0;
    }

    async load() {
        try {
            const raw = await fs.readFile(
                this.filePath,
                'utf8'
            );

            const data = JSON.parse(raw);

            if (
                !Number.isSafeInteger(data.revision) ||
                data.revision < 0 ||
                !Array.isArray(data.resources)
            ) {
                throw new StateConflict('Invalid state document.');
            }

            const restored = new Map();

            for (const item of data.resources) {
                const resource = validateResource(item);

                if (restored.has(resource.id)) {
                    throw new StateConflict('Duplicate state resource.');
                }

                restored.set(resource.id, resource);
            }

            this.resources = restored;
            this.revision = data.revision;

        } catch (error) {
            if (error.code === 'ENOENT') {
                return;
            }

            throw error;
        }
    }

    async save() {
        const directory = path.dirname(this.filePath);

        await fs.mkdir(directory, { recursive: true });

        const data = {
            revision: this.revision,
            resources: [...this.resources.values()]
                .sort((a, b) => a.id.localeCompare(b.id))
        };

        const temporary = `${this.filePath}.${crypto.randomUUID()}.tmp`;

        try {
            await fs.writeFile(
                temporary,
                JSON.stringify(data, null, 2),
                { encoding: 'utf8', flag: 'wx', mode: 0o600 }
            );

            await fs.rename(temporary, this.filePath);

        } catch (error) {
            await fs.rm(temporary, { force: true });
            throw error;
        }
    }
}


// ============================================================
// 7. Event-driven deployment service
// ============================================================

class DeploymentService extends EventEmitter {

    constructor(state, policy) {
        super();

        this.state = state;
        this.policy = policy;
        this.running = false;
    }

    async deploy(definition, options = {}) {
        if (this.running) {
            throw new StateConflict(
                'Another deployment is already running.'
            );
        }

        const expectedRevision = options.expectedRevision;

        if (
            expectedRevision !== undefined &&
            expectedRevision !== this.state.revision
        ) {
            throw new StateConflict(
                'State revision conflict. Refresh the deployment plan.'
            );
        }

        const evaluation = this.policy.evaluate(definition);

        if (!evaluation.allowed) {
            throw new PolicyViolation(
                evaluation.violations.join('\n')
            );
        }

        const order = definition.topologicalOrder();

        const plan = PlanEngine.generate(
            definition,
            this.state.resources
        );

        if (options.dryRun === true) {
            return {
                status: DeploymentStatus.SUCCEEDED,
                dryRun: true,
                plan
            };
        }

        this.running = true;

        const snapshot = new Map(this.state.resources);

        const result = {
            deploymentId: crypto.randomUUID(),
            status: DeploymentStatus.RUNNING,
            created: 0,
            updated: 0,
            deleted: 0,
            unchanged: 0,
            errors: []
        };

        this.emit('deploymentStarted', result);

        try {
            const byId = new Map(
                plan.map(entry => [entry.id, entry])
            );

            for (const id of order) {
                const entry = byId.get(id);

                switch (entry.action) {
                    case Action.CREATE:
                        await this.applyCreate(entry.target);
                        result.created++;
                        break;

                    case Action.UPDATE:
                        await this.applyUpdate(entry.target);
                        result.updated++;
                        break;

                    case Action.NO_CHANGE:
                        result.unchanged++;
                        break;
                }
            }

            for (const id of [...order].reverse()) {
                const entry = byId.get(id);

                if (entry.action === Action.DELETE) {
                    await this.applyDelete(id);
                    result.deleted++;
                }
            }

            this.state.revision++;
            await this.state.save();

            result.status = DeploymentStatus.SUCCEEDED;

            this.emit('deploymentSucceeded', result);

        } catch (error) {
            this.state.resources = snapshot;

            result.status = DeploymentStatus.FAILED;
            result.errors.push(error.message);

            this.emit('deploymentFailed', result);

        } finally {
            this.running = false;
        }

        return result;
    }

    async applyCreate(resource) {
        if (this.state.resources.has(resource.id)) {
            throw new StateConflict('Duplicate resource creation.');
        }

        this.state.resources.set(resource.id, resource);

        this.emit('resourceCreated', {
            resourceId: resource.id
        });

        await Promise.resolve();
    }

    async applyUpdate(resource) {
        if (!this.state.resources.has(resource.id)) {
            throw new StateConflict('Cannot update missing resource.');
        }

        this.state.resources.set(resource.id, resource);

        this.emit('resourceUpdated', {
            resourceId: resource.id
        });

        await Promise.resolve();
    }

    async applyDelete(id) {
        if (!this.state.resources.delete(id)) {
            throw new StateConflict('Cannot delete missing resource.');
        }

        this.emit('resourceDeleted', {
            resourceId: id
        });

        await Promise.resolve();
    }
}


// ============================================================
// 8. Drift analysis
// ============================================================

function detectDrift(definition, actual) {
    const differences = [];

    for (const [id, expected] of definition.resources) {
        const current = actual.get(id);

        if (!current) {
            differences.push({
                id,
                type: 'MISSING'
            });

        } else if (
            fingerprint(expected) !== fingerprint(current)
        ) {
            differences.push({
                id,
                type: 'MODIFIED'
            });
        }
    }

    for (const id of actual.keys()) {
        if (!definition.resources.has(id)) {
            differences.push({
                id,
                type: 'UNMANAGED'
            });
        }
    }

    return differences;
}


// ============================================================
// 9. Example configuration
// ============================================================

function productionConfiguration() {
    return new InfrastructureDefinition([
        {
            id: 'production-network',
            type: ResourceType.NETWORK,
            properties: {
                cidr: '10.30.0.0/16',
                region: 'ap-south-1'
            },
            dependsOn: []
        },
        {
            id: 'production-firewall',
            type: ResourceType.FIREWALL,
            properties: {
                httpsOnly: true,
                sshRestricted: true
            },
            dependsOn: ['production-network']
        },
        {
            id: 'production-server',
            type: ResourceType.SERVER,
            properties: {
                size: 'medium',
                publicIp: false,
                region: 'ap-south-1'
            },
            dependsOn: [
                'production-network',
                'production-firewall'
            ]
        },
        {
            id: 'production-database',
            type: ResourceType.DATABASE,
            properties: {
                engine: 'postgresql',
                encryption: true,
                publicAccess: false,
                region: 'ap-south-1'
            },
            dependsOn: ['production-network']
        },
        {
            id: 'production-storage',
            type: ResourceType.STORAGE,
            properties: {
                encryption: true,
                versioning: true,
                publicAccess: false
            },
            dependsOn: []
        }
    ]);
}


// ============================================================
// 10. Application execution
// ============================================================

async function main() {
    const directory = await fs.mkdtemp(
        path.join(require('node:os').tmpdir(), 'iac-demo-')
    );

    try {
        const state = new StateRepository(
            path.join(directory, 'state.json')
        );

        await state.load();

        const service = new DeploymentService(
            state,
            new SecurityPolicy()
        );

        service.on('deploymentStarted', event => {
            console.log('Deployment started:', event.deploymentId);
        });

        service.on('resourceCreated', event => {
            console.log('Created:', event.resourceId);
        });

        service.on('resourceUpdated', event => {
            console.log('Updated:', event.resourceId);
        });

        service.on('resourceDeleted', event => {
            console.log('Deleted:', event.resourceId);
        });

        service.on('deploymentSucceeded', () => {
            console.log('Deployment completed successfully.');
        });

        service.on('deploymentFailed', event => {
            console.error('Deployment failed:', event.errors);
        });

        const definition = productionConfiguration();

        console.log('\n1. Configuration fingerprint');
        console.log(definition.hash());

        console.log('\n2. Dependency order');
        console.log(definition.topologicalOrder());

        console.log('\n3. Policy evaluation');
        console.log(new SecurityPolicy().evaluate(definition));

        console.log('\n4. Deployment preview');

        const preview = await service.deploy(
            definition,
            {
                expectedRevision: 0,
                dryRun: true
            }
        );

        console.log(
            preview.plan.map(item => ({
                resource: item.id,
                action: item.action
            }))
        );

        console.log('\n5. Deployment execution');

        const deployment = await service.deploy(
            definition,
            { expectedRevision: 0 }
        );

        console.log(deployment);

        if (deployment.status !== DeploymentStatus.SUCCEEDED) {
            throw new IaCError('Initial deployment failed.');
        }

        console.log('\n6. Idempotency');

        const repeated = await service.deploy(
            definition,
            { expectedRevision: 1 }
        );

        console.log(repeated);

        if (repeated.created !== 0 || repeated.updated !== 0) {
            throw new IaCError('Idempotency verification failed.');
        }

        console.log('\n7. Drift detection');

        const actual = new Map(state.resources);

        actual.set(
            'production-server',
            validateResource({
                id: 'production-server',
                type: ResourceType.SERVER,
                properties: {
                    size: 'large',
                    publicIp: false,
                    region: 'ap-south-1'
                },
                dependsOn: [
                    'production-network',
                    'production-firewall'
                ]
            })
        );

        console.log(detectDrift(definition, actual));

        console.log('\n8. Policy rejection');

        const unsafe = new InfrastructureDefinition([
            {
                id: 'unsafe-database',
                type: ResourceType.DATABASE,
                properties: {
                    encryption: false,
                    publicAccess: true
                },
                dependsOn: []
            }
        ]);

        const rejection = new SecurityPolicy().evaluate(unsafe);
        console.log(rejection);

        console.log('\n9. State persistence');

        const restored = new StateRepository(state.filePath);
        await restored.load();

        console.log({
            revision: restored.revision,
            resources: restored.resources.size
        });

        if (restored.resources.size !== 5) {
            throw new StateConflict('State verification failed.');
        }

    } finally {
        await fs.rm(directory, {
            recursive: true,
            force: true
        });
    }
}

main().catch(error => {
    console.error('Fatal infrastructure error:', error.message);
    process.exitCode = 1;
});
