'use strict';

/**
 * Persistent Storage Policy and Lifecycle Engine.
 *
 * Node.js 18+
 *
 * Demonstrates:
 * - StorageClass provisioning policy
 * - PV/PVC binding
 * - Asynchronous provisioning
 * - StatefulSet ordinal identity
 * - PVC retention
 * - Capacity expansion
 * - Event-driven storage operations
 * - Failure handling and audit events
 */

const { EventEmitter } = require('node:events');
const crypto = require('node:crypto');
const assert = require('node:assert/strict');

const PVState = Object.freeze({
    AVAILABLE: 'Available',
    BOUND: 'Bound',
    RELEASED: 'Released',
    FAILED: 'Failed'
});

const PVCState = Object.freeze({
    PENDING: 'Pending',
    BOUND: 'Bound',
    LOST: 'Lost'
});

const ReclaimPolicy = Object.freeze({
    RETAIN: 'Retain',
    DELETE: 'Delete'
});

const BindingMode = Object.freeze({
    IMMEDIATE: 'Immediate',
    WAIT: 'WaitForFirstConsumer'
});

const AccessMode = Object.freeze({
    RWO: 'ReadWriteOnce',
    RWX: 'ReadWriteMany',
    ROX: 'ReadOnlyMany',
    RWOP: 'ReadWriteOncePod'
});

class StorageError extends Error {
    constructor(message, code = 'STORAGE_ERROR') {
        super(message);
        this.name = 'StorageError';
        this.code = code;
    }
}

function validateName(value, field = 'name') {
    if (
        typeof value !== 'string' ||
        value.length > 63 ||
        !/^[a-z0-9](?:[-a-z0-9]*[a-z0-9])?$/.test(value)
    ) {
        throw new StorageError(
            `Invalid ${field}`,
            'INVALID_NAME'
        );
    }
}

function validateCapacity(value) {
    if (!Number.isSafeInteger(value) || value <= 0) {
        throw new StorageError(
            'Capacity must be a positive safe integer',
            'INVALID_CAPACITY'
        );
    }
}

function deepFreeze(object) {
    Object.freeze(object);

    for (const value of Object.values(object)) {
        if (
            value &&
            typeof value === 'object' &&
            !Object.isFrozen(value)
        ) {
            deepFreeze(value);
        }
    }

    return object;
}

class StorageClass {
    constructor({
        name,
        provisioner,
        reclaimPolicy = ReclaimPolicy.DELETE,
        bindingMode = BindingMode.IMMEDIATE,
        allowExpansion = false,
        parameters = {}
    }) {
        validateName(name);

        if (!provisioner || typeof provisioner !== 'string') {
            throw new StorageError('Invalid provisioner');
        }

        if (!Object.values(ReclaimPolicy).includes(reclaimPolicy)) {
            throw new StorageError('Invalid reclaim policy');
        }

        if (!Object.values(BindingMode).includes(bindingMode)) {
            throw new StorageError('Invalid binding mode');
        }

        this.name = name;
        this.provisioner = provisioner;
        this.reclaimPolicy = reclaimPolicy;
        this.bindingMode = bindingMode;
        this.allowExpansion = Boolean(allowExpansion);
        this.parameters = deepFreeze({ ...parameters });
    }
}

class PersistentVolume {
    constructor({
        name,
        capacityGiB,
        storageClass,
        accessModes,
        reclaimPolicy = ReclaimPolicy.RETAIN,
        nodeAffinity = null
    }) {
        validateName(name);
        validateCapacity(capacityGiB);

        if (!Array.isArray(accessModes) || accessModes.length === 0) {
            throw new StorageError('Access modes are required');
        }

        this.name = name;
        this.capacityGiB = capacityGiB;
        this.storageClass = storageClass;
        this.accessModes = new Set(accessModes);
        this.reclaimPolicy = reclaimPolicy;
        this.nodeAffinity = nodeAffinity;
        this.state = PVState.AVAILABLE;
        this.claimId = null;
        this.uid = crypto.randomUUID();
    }
}

class PersistentVolumeClaim {
    constructor({
        name,
        namespace,
        requestedGiB,
        storageClass,
        accessModes,
        volumeMode = 'Filesystem'
    }) {
        validateName(name);
        validateName(namespace, 'namespace');
        validateCapacity(requestedGiB);

        if (!Array.isArray(accessModes) || accessModes.length === 0) {
            throw new StorageError('Access modes are required');
        }

        this.name = name;
        this.namespace = namespace;
        this.requestedGiB = requestedGiB;
        this.storageClass = storageClass;
        this.accessModes = new Set(accessModes);
        this.volumeMode = volumeMode;
        this.state = PVCState.PENDING;
        this.volumeName = null;
        this.uid = crypto.randomUUID();
    }

    get key() {
        return `${this.namespace}/${this.name}`;
    }
}

class StatefulSet {
    constructor({
        name,
        namespace,
        replicas,
        serviceName,
        claimTemplate,
        storageClass,
        capacityGiB,
        accessModes = [AccessMode.RWO]
    }) {
        validateName(name);
        validateName(namespace, 'namespace');
        validateName(serviceName, 'serviceName');
        validateName(claimTemplate, 'claimTemplate');

        if (!Number.isInteger(replicas) || replicas < 0 || replicas > 100) {
            throw new StorageError('Invalid replica count');
        }

        this.name = name;
        this.namespace = namespace;
        this.replicas = 0;
        this.serviceName = serviceName;
        this.claimTemplate = claimTemplate;
        this.storageClass = storageClass;
        this.capacityGiB = capacityGiB;
        this.accessModes = accessModes;
        this.pods = new Map();
    }

    get key() {
        return `${this.namespace}/${this.name}`;
    }
}

class StorageEngine extends EventEmitter {
    constructor() {
        super();

        this.storageClasses = new Map();
        this.volumes = new Map();
        this.claims = new Map();
        this.statefulSets = new Map();
        this.auditLog = [];
        this.provisioningLocks = new Set();
    }

    audit(event, details = {}) {
        const record = Object.freeze({
            id: crypto.randomUUID(),
            timestamp: new Date().toISOString(),
            event,
            details: Object.freeze({ ...details })
        });

        this.auditLog.push(record);
        this.emit('storage-event', record);
    }

    addStorageClass(storageClass) {
        if (this.storageClasses.has(storageClass.name)) {
            throw new StorageError('StorageClass already exists');
        }

        this.storageClasses.set(storageClass.name, storageClass);

        this.audit('STORAGE_CLASS_CREATED', {
            name: storageClass.name,
            provisioner: storageClass.provisioner
        });
    }

    addVolume(volume) {
        if (this.volumes.has(volume.name)) {
            throw new StorageError('PersistentVolume already exists');
        }

        if (!this.storageClasses.has(volume.storageClass)) {
            throw new StorageError('Unknown StorageClass');
        }

        this.volumes.set(volume.name, volume);
        this.audit('PV_CREATED', { name: volume.name });
    }

    addClaim(claim) {
        if (this.claims.has(claim.key)) {
            throw new StorageError('PVC already exists');
        }

        if (
            claim.storageClass &&
            !this.storageClasses.has(claim.storageClass)
        ) {
            throw new StorageError('Unknown StorageClass');
        }

        this.claims.set(claim.key, claim);
        this.audit('PVC_CREATED', { key: claim.key });
    }

    findMatchingVolume(claim, node = null) {
        const candidates = [...this.volumes.values()]
            .filter(volume => {
                if (volume.state !== PVState.AVAILABLE) return false;
                if (volume.capacityGiB < claim.requestedGiB) return false;
                if (volume.storageClass !== claim.storageClass) return false;
                if (volume.nodeAffinity && node &&
                    volume.nodeAffinity !== node) return false;

                return [...claim.accessModes].every(
                    mode => volume.accessModes.has(mode)
                );
            })
            .sort((a, b) =>
                a.capacityGiB - b.capacityGiB ||
                a.name.localeCompare(b.name)
            );

        return candidates[0] || null;
    }

    async provision(claim, storageClass, node) {
        // Provisioning is asynchronous to represent an external CSI driver.
        await new Promise(resolve => setImmediate(resolve));

        if (!storageClass.provisioner) {
            throw new StorageError('Provisioner unavailable');
        }

        const volume = new PersistentVolume({
            name: `dynamic-${crypto.randomUUID().slice(0, 12)}`,
            capacityGiB: claim.requestedGiB,
            storageClass: storageClass.name,
            accessModes: [...claim.accessModes],
            reclaimPolicy: storageClass.reclaimPolicy,
            nodeAffinity: node
        });

        volume.state = PVState.BOUND;
        volume.claimId = claim.uid;

        this.volumes.set(volume.name, volume);
        claim.volumeName = volume.name;
        claim.state = PVCState.BOUND;

        this.audit('DYNAMIC_PROVISIONING_SUCCEEDED', {
            pvc: claim.key,
            pv: volume.name
        });

        return volume;
    }

    async bind(claim, node = null) {
        if (claim.state !== PVCState.PENDING) {
            throw new StorageError('PVC is not Pending');
        }

        const lockKey = claim.key;

        if (this.provisioningLocks.has(lockKey)) {
            throw new StorageError('Concurrent binding operation');
        }

        this.provisioningLocks.add(lockKey);

        try {
            const storageClass = this.storageClasses.get(
                claim.storageClass
            );

            if (
                storageClass &&
                storageClass.bindingMode === BindingMode.WAIT &&
                !node
            ) {
                throw new StorageError(
                    'Consumer scheduling context is required'
                );
            }

            const volume = this.findMatchingVolume(claim, node);

            if (volume) {
                volume.state = PVState.BOUND;
                volume.claimId = claim.uid;
                claim.volumeName = volume.name;
                claim.state = PVCState.BOUND;

                this.audit('PVC_BOUND', {
                    pvc: claim.key,
                    pv: volume.name
                });

                return volume;
            }

            if (!storageClass) {
                throw new StorageError(
                    'No matching PV and no dynamic provisioner'
                );
            }

            return await this.provision(
                claim,
                storageClass,
                node
            );
        } catch (error) {
            this.audit('BINDING_FAILED', {
                pvc: claim.key,
                error: error.message
            });

            throw error;
        } finally {
            this.provisioningLocks.delete(lockKey);
        }
    }

    async createClaimAndBind(claim, node = null) {
        this.addClaim(claim);

        try {
            return await this.bind(claim, node);
        } catch (error) {
            this.claims.delete(claim.key);
            throw error;
        }
    }

    expandClaim(claim, newCapacityGiB) {
        validateCapacity(newCapacityGiB);

        if (claim.state !== PVCState.BOUND) {
            throw new StorageError('PVC must be Bound');
        }

        const storageClass = this.storageClasses.get(
            claim.storageClass
        );

        if (!storageClass?.allowExpansion) {
            throw new StorageError('Expansion is not permitted');
        }

        if (newCapacityGiB < claim.requestedGiB) {
            throw new StorageError('Shrinking is not supported');
        }

        const volume = this.volumes.get(claim.volumeName);

        if (!volume) {
            claim.state = PVCState.LOST;
            throw new StorageError('Backing volume is missing');
        }

        volume.capacityGiB = newCapacityGiB;
        claim.requestedGiB = newCapacityGiB;

        this.audit('PVC_EXPANDED', {
            pvc: claim.key,
            capacityGiB: newCapacityGiB
        });
    }

    deleteClaim(claim) {
        const current = this.claims.get(claim.key);

        if (current !== claim) {
            throw new StorageError('PVC identity mismatch');
        }

        if (claim.state === PVCState.BOUND) {
            const volume = this.volumes.get(claim.volumeName);

            if (volume) {
                volume.claimId = null;
                volume.state = PVState.RELEASED;

                if (volume.reclaimPolicy === ReclaimPolicy.DELETE) {
                    volume.state = PVState.FAILED;
                    this.volumes.delete(volume.name);
                }
            }
        }

        this.claims.delete(claim.key);

        this.audit('PVC_DELETED', {
            pvc: claim.key,
            volume: claim.volumeName
        });
    }

    async scaleStatefulSet(statefulSet, desiredReplicas, node = null) {
        if (
            !Number.isInteger(desiredReplicas) ||
            desiredReplicas < 0 ||
            desiredReplicas > 100
        ) {
            throw new StorageError('Invalid desired replica count');
        }

        const oldReplicas = statefulSet.replicas;

        if (desiredReplicas > oldReplicas) {
            const created = [];

            try {
                // Ordered creation: ordinal n starts after ordinal n-1.
                for (
                    let ordinal = oldReplicas;
                    ordinal < desiredReplicas;
                    ordinal++
                ) {
                    const podName = `${statefulSet.name}-${ordinal}`;

                    const claim = new PersistentVolumeClaim({
                        name: `${statefulSet.claimTemplate}-${podName}`,
                        namespace: statefulSet.namespace,
                        requestedGiB: statefulSet.capacityGiB,
                        storageClass: statefulSet.storageClass,
                        accessModes: statefulSet.accessModes
                    });

                    await this.createClaimAndBind(claim, node);

                    created.push(claim);

                    statefulSet.pods.set(ordinal, {
                        name: podName,
                        claimName: claim.name,
                        phase: 'Running'
                    });

                    this.audit('STATEFUL_POD_STARTED', {
                        pod: podName,
                        pvc: claim.key
                    });
                }

                statefulSet.replicas = desiredReplicas;
            } catch (error) {
                // Roll back newly created resources from this operation.
                for (const claim of created.reverse()) {
                    this.deleteClaim(claim);
                }

                for (
                    let ordinal = oldReplicas;
                    ordinal < desiredReplicas;
                    ordinal++
                ) {
                    statefulSet.pods.delete(ordinal);
                }

                throw error;
            }
        } else if (desiredReplicas < oldReplicas) {
            // PVCs are deliberately retained during scale-down.
            for (
                let ordinal = oldReplicas - 1;
                ordinal >= desiredReplicas;
                ordinal--
            ) {
                statefulSet.pods.delete(ordinal);
            }

            statefulSet.replicas = desiredReplicas;
        }

        this.audit('STATEFUL_SET_SCALED', {
            name: statefulSet.name,
            replicas: desiredReplicas
        });
    }

    report() {
        const states = Object.values(PVState);

        return {
            storageClasses: this.storageClasses.size,
            persistentVolumes: this.volumes.size,
            persistentVolumeClaims: this.claims.size,
            statefulSets: this.statefulSets.size,
            volumeStates: Object.fromEntries(
                states.map(state => [
                    state,
                    [...this.volumes.values()].filter(
                        volume => volume.state === state
                    ).length
                ])
            ),
            auditEvents: this.auditLog.length
        };
    }
}

async function runTests() {
    const engine = new StorageEngine();

    engine.addStorageClass(new StorageClass({
        name: 'fast-ssd',
        provisioner: 'csi.example.com',
        reclaimPolicy: ReclaimPolicy.RETAIN,
        bindingMode: BindingMode.WAIT,
        allowExpansion: true,
        parameters: {
            encrypted: 'true',
            tier: 'premium'
        }
    }));

    const events = [];
    engine.on('storage-event', event => events.push(event));

    const claim = new PersistentVolumeClaim({
        name: 'database-data',
        namespace: 'production',
        requestedGiB: 100,
        storageClass: 'fast-ssd',
        accessModes: [AccessMode.RWO]
    });

    await assert.rejects(
        engine.bind(claim),
        /Consumer scheduling context/
    );

    const volume = await engine.createClaimAndBind(
        claim,
        'worker-1'
    );

    assert.equal(claim.state, PVCState.BOUND);
    assert.equal(volume.state, PVState.BOUND);

    engine.expandClaim(claim, 200);
    assert.equal(volume.capacityGiB, 200);

    const statefulSet = new StatefulSet({
        name: 'postgres',
        namespace: 'production',
        replicas: 0,
        serviceName: 'postgres-headless',
        claimTemplate: 'data',
        storageClass: 'fast-ssd',
        capacityGiB: 20
    });

    engine.statefulSets.set(statefulSet.key, statefulSet);

    await engine.scaleStatefulSet(statefulSet, 3, 'worker-1');

    assert.equal(statefulSet.pods.size, 3);
    assert.equal(statefulSet.pods.get(0).name, 'postgres-0');

    await engine.scaleStatefulSet(statefulSet, 1);

    assert.equal(statefulSet.pods.size, 1);

    assert.ok(
        engine.claims.has('production/data-postgres-2')
    );

    engine.deleteClaim(claim);

    assert.equal(volume.state, PVState.RELEASED);
    assert.ok(events.length > 0);

    console.log('All JavaScript storage tests passed.');
    console.log(JSON.stringify(engine.report(), null, 2));
}

async function main() {
    const engine = new StorageEngine();

    engine.on('storage-event', event => {
        console.log(`[EVENT] ${event.event}`);
    });

    engine.addStorageClass(new StorageClass({
        name: 'fast-ssd',
        provisioner: 'csi.example.com',
        reclaimPolicy: ReclaimPolicy.RETAIN,
        bindingMode: BindingMode.WAIT,
        allowExpansion: true
    }));

    const statefulSet = new StatefulSet({
        name: 'redis',
        namespace: 'production',
        replicas: 0,
        serviceName: 'redis-headless',
        claimTemplate: 'data',
        storageClass: 'fast-ssd',
        capacityGiB: 25
    });

    engine.statefulSets.set(statefulSet.key, statefulSet);

    await engine.scaleStatefulSet(statefulSet, 3, 'worker-1');

    console.log('\nPersistent storage report:');
    console.log(JSON.stringify(engine.report(), null, 2));

    await runTests();
}

main().catch(error => {
    console.error('Storage operation failed:', error.message);
    process.exitCode = 1;
});
