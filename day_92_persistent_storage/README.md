# Kubernetes Persistent Storage Management

## 1. Domain Overview

Kubernetes persistent storage separates application workloads from the lifecycle of the storage resources that hold their data.

Containers are replaceable. A container's writable filesystem is generally not an appropriate location for application data that must survive container replacement, Pod recreation, or workload rescheduling.

Kubernetes provides a storage abstraction through four principal resources:

| Resource | Responsibility |
|---|---|
| PersistentVolume (PV) | Represents provisioned storage available to the cluster |
| PersistentVolumeClaim (PVC) | Requests storage for an application |
| StorageClass | Defines storage provisioning and lifecycle policies |
| StatefulSet | Manages workloads requiring stable identities and persistent storage |

The resources have different responsibilities. A StatefulSet does not itself provide physical storage. A PVC does not represent a physical disk. A StorageClass defines provisioning behavior, while a PV represents an actual provisioned storage resource from the cluster's perspective.

## 2. PersistentVolume

A PersistentVolume is a cluster-scoped storage resource.

It represents storage provisioned either manually by an administrator or dynamically through a StorageClass and its provisioner.

A PV describes:

- Storage capacity.
- Supported access modes.
- StorageClass association.
- Volume mode.
- Reclaim policy.
- Optional node affinity.
- Current lifecycle state.

### PV lifecycle

| State | Meaning |
|---|---|
| Available | Volume is available for a claim |
| Bound | Volume is associated with a PVC |
| Released | Previous claim has been deleted |
| Failed | Volume is unavailable or has encountered a failure |

A PV normally transitions through the following lifecycle:

Available → Bound → Released

A Released volume is not automatically equivalent to an Available volume. Its previous claim may have stored sensitive information, and its contents may require inspection or sanitization before reuse.

The Python, C++, and Java implementations model these transitions. The JavaScript implementation records transitions in an audit event stream. The PostgreSQL implementation stores the states using an enumerated database type.

### Access modes

| Access mode | Meaning |
|---|---|
| ReadWriteOnce (RWO) | Read-write mounting by a single node |
| ReadOnlyMany (ROX) | Read-only mounting by multiple nodes |
| ReadWriteMany (RWX) | Read-write mounting by multiple nodes |
| ReadWriteOncePod (RWOP) | Read-write mounting by a single Pod |

Access modes describe supported mounting and access behavior. They do not automatically provide application-level coordination or database consistency.

The actual access capabilities depend on the storage backend and its CSI driver.

### Volume modes

Kubernetes supports two principal volume modes:

- Filesystem: Storage is presented as a filesystem.
- Block: Storage is presented as a raw block device.

A filesystem volume is suitable for conventional database data directories and application files. Block volumes are appropriate when an application manages raw block storage itself.

## 3. PersistentVolumeClaim

A PersistentVolumeClaim is a namespaced request for persistent storage.

It specifies:

- Requested capacity.
- Access modes.
- StorageClass.
- Volume mode.

A PVC is the application's storage request. It does not directly allocate a physical disk.

### PVC lifecycle

Pending → Bound

A claim remains Pending when suitable storage has not been assigned or provisioned.

A claim becomes Bound when a compatible PV has been associated with it.

A claim can become Lost when its previously associated storage is no longer available.

### Binding conditions

A compatible PV must satisfy the claim's requirements.

The principal matching conditions are:

1. The storage class must match.
2. Available capacity must be sufficient.
3. Access modes must be compatible.
4. Volume modes must match.
5. Any applicable topology restrictions must be satisfied.

A claim requesting 80 GiB can bind to a 100 GiB volume. The volume's advertised capacity does not become 80 GiB simply because the claim requests less.

The implementations use best-fit selection when several static volumes are eligible. This minimizes unused capacity in the simplified simulation.

## 4. StorageClass

A StorageClass defines a category of dynamically provisioned storage.

It connects a PVC request to a storage provisioner, commonly implemented through a Container Storage Interface (CSI) driver.

Important StorageClass attributes include:

| Attribute | Function |
|---|---|
| Provisioner | Identifies the storage provisioning implementation |
| Parameters | Specifies backend-specific configuration |
| Reclaim policy | Determines the behavior of dynamically provisioned volumes after claim deletion |
| Volume binding mode | Determines when provisioning and binding occur |
| AllowVolumeExpansion | Controls whether claims can request increased capacity |

### Static provisioning

In static provisioning, an administrator creates a PV before an application requests storage.

The PVC is subsequently matched against the available PV resources.

Workflow:

Administrator → PV creation → PVC creation → Matching → Binding

The implementations demonstrate this approach using `database-pv-01`.

### Dynamic provisioning

Dynamic provisioning creates storage in response to a PVC request.

Workflow:

PVC → StorageClass → Provisioner → PV → PVC binding

A CSI provisioner interacts with the underlying storage infrastructure to create the volume.

The Python, JavaScript, C++, and Java implementations simulate dynamic provisioning using in-memory resource management.

The PostgreSQL implementation provides an executable provisioning function that creates corresponding relational records.

The simulation does not communicate with an actual CSI driver or create cloud disks.

### Binding modes

**Immediate**

Provisioning and binding begin as soon as the PVC is created.

**WaitForFirstConsumer**

Provisioning and binding are delayed until a consuming Pod provides scheduling context.

This mode is important for topology-aware storage.

For example, a disk available only in a particular availability zone must be compatible with the node on which the consuming Pod is scheduled.

The implementations require a node context before binding a claim that uses WaitForFirstConsumer.

## 5. Reclaim Policies

A reclaim policy determines how a PV is handled after its associated PVC is deleted.

| Policy | Behavior |
|---|---|
| Retain | Preserves the underlying storage for administrative recovery or reuse |
| Delete | Requests deletion of the associated storage resource |

### Retain

The PV becomes Released after claim deletion.

The underlying data is not automatically erased.

An administrator must assess whether the data should be recovered, sanitized, or otherwise managed before reuse.

The implementations require explicit sanitization confirmation before making a retained volume Available again.

### Delete

The storage resource is deleted according to the provisioner's capabilities.

The simulations remove the corresponding volume record when the Delete policy is applied.

In an actual Kubernetes cluster, the CSI driver and underlying infrastructure perform the relevant deletion operations.

A database record or an in-memory simulation cannot prove that physical data has been securely erased.

## 6. Volume Expansion

Some StorageClasses permit expansion through `allowVolumeExpansion`.

A typical expansion workflow is:

PVC capacity request increases → Storage backend expansion → Filesystem expansion where supported

Expansion is not the same as resizing a container's writable layer.

The implementations enforce the following rules:

- The PVC must be Bound.
- The StorageClass must permit expansion.
- The requested capacity must be positive.
- The new capacity cannot be smaller than the existing request.
- The associated PV must exist.

Kubernetes generally supports volume expansion but not volume shrinking through the standard PVC expansion workflow.

Actual filesystem expansion depends on the storage driver and filesystem capabilities.

## 7. StatefulSets

A StatefulSet manages applications requiring stable Pod identities and persistent storage relationships.

Typical workloads include:

- PostgreSQL clusters.
- Redis deployments requiring persistent data.
- Distributed databases.
- Message brokers.
- Stateful coordination services.

Unlike a conventional Deployment, a StatefulSet provides stable ordinal identities.

For a StatefulSet named `postgres` with three replicas, the Pods are:

- `postgres-0`
- `postgres-1`
- `postgres-2`

Each ordinal identifies a stable workload instance.

### Headless Services

StatefulSets commonly use a headless Service to provide stable network identities.

For example:

`postgres-0.postgres-headless.production.svc.cluster.local`

`postgres-1.postgres-headless.production.svc.cluster.local`

The Service provides stable DNS discovery for the Pods.

A StatefulSet's `serviceName` identifies the governing Service.

### VolumeClaimTemplates

A StatefulSet can define a `volumeClaimTemplates` specification.

Kubernetes creates a separate PVC for each Pod ordinal.

Example relationships:

| Pod | PVC |
|---|---|
| postgres-0 | data-postgres-0 |
| postgres-1 | data-postgres-1 |
| postgres-2 | data-postgres-2 |

This separation is essential for databases that maintain independent data directories.

A database replica should not automatically share a writable data directory with another database instance.

### StatefulSet scaling

Scaling from one replica to three generally creates the missing ordinal instances in order.

Scaling down from three replicas to one terminates higher ordinal Pods first.

By default, deleting a StatefulSet or scaling it down does not automatically delete the associated PVCs.

This behavior helps preserve application data.

The actual retention behavior can also be influenced by StatefulSet PVC retention policies and the applicable PV reclaim policies.

The implementations demonstrate the default retention behavior by retaining claims when Pods are removed.

## 8. Relationship Between the Four Resources

The resource relationship is:

StatefulSet
  |
  +-- Pod 0
  |     |
  |     +-- PVC 0
  |            |
  |            +-- StorageClass
  |            |
  |            +-- PV 0
  |
  +-- Pod 1
  |     |
  |     +-- PVC 1
  |            |
  |            +-- StorageClass
  |            |
  |            +-- PV 1
  |
  +-- Pod 2
        |
        +-- PVC 2
               |
               +-- StorageClass
               |
               +-- PV 2

The relationship is not a simple one-to-one relationship between all four resources.

A StorageClass can serve many PVCs. A StatefulSet can create multiple PVCs from one template. Each PVC normally binds to one PV.

The underlying storage backend is responsible for providing the actual persistent storage.

## 9. Implementation Architecture

The five source files approach the same storage domain from different engineering perspectives.

| Implementation | Primary engineering focus |
|---|---|
| Python | Storage lifecycle simulation and automated validation |
| JavaScript | Asynchronous provisioning and event-driven auditing |
| C++17 | Explicit resource state management and governance |
| Java 17 | Enterprise domain modeling and service boundaries |
| PostgreSQL | Relational integrity, transactional operations, and reporting |

### Python implementation

The Python program uses dataclasses and enumerations to represent storage resources.

`PersistentStorageCluster` manages:

- StorageClass registration.
- PV registration.
- PVC creation.
- Static binding.
- Dynamic provisioning.
- Volume expansion.
- Claim deletion.
- Retained volume reclamation.
- StatefulSet scaling.

Dictionaries provide indexed resource lookup.

The implementation uses a best-fit selection algorithm for static volume matching.

The automated tests validate delayed binding, capacity expansion, reclaim behavior, and StatefulSet scaling.

Run with Python 3.10 or later.

### JavaScript implementation

The JavaScript implementation emphasizes asynchronous resource operations.

`StorageEngine` extends Node.js `EventEmitter`.

It publishes events for:

- StorageClass creation.
- PVC creation.
- PV binding.
- Dynamic provisioning.
- Expansion.
- Deletion.
- StatefulSet scaling.

Provisioning uses asynchronous execution to represent interaction with an external storage service.

A per-claim lock prevents overlapping binding operations within the engine instance.

The audit stream provides a record of resource transitions.

The implementation also demonstrates rollback of resources created during an unsuccessful StatefulSet scale-up operation.

Run with Node.js 18 or later.

### C++17 implementation

The C++ implementation uses explicit structures and a resource-management class.

`PersistentStorageEngine` provides:

- Resource validation.
- StorageClass registration.
- Static and dynamic provisioning.
- Best-fit volume selection.
- Binding.
- Expansion.
- Deletion.
- Reclamation.

`StatefulSetController` handles ordinal identity and storage allocation.

STL maps provide logarithmic resource lookup, while sorting selects the most suitable available volume.

Exceptions represent invalid transitions and provisioning failures.

Compile with a C++17-compatible compiler.

### Java 17 implementation

The Java implementation uses explicit enterprise-oriented domain types.

Important components include:

| Component | Responsibility |
|---|---|
| StorageClassPolicy | Provisioning and lifecycle policy |
| PersistentVolume | Provisioned storage state |
| PersistentVolumeClaim | Application storage request |
| StatefulSetPolicy | Stable workload identity |
| StorageService | Storage lifecycle operations |
| AuditEvent | Immutable operational event |
| StatefulPod | Stateful workload identity |

Records are used for immutable data structures.

The storage service centralizes validation, provisioning, binding, and lifecycle operations.

The implementation uses Java collections and streams for resource lookup and reporting.

Run with Java 17.

### PostgreSQL implementation

The PostgreSQL script uses a dedicated `persistent_storage` schema.

The relational model includes:

- `storage_classes`
- `persistent_volumes`
- `pv_access_modes`
- `persistent_volume_claims`
- `pvc_access_modes`
- `stateful_sets`
- `stateful_pods`
- `storage_operations`

The model separates access modes into relational tables instead of storing multiple modes in a single text column.

Foreign keys enforce resource relationships.

Unique constraints prevent duplicate names and duplicate PV bindings.

Check constraints validate capacities, names, and binding consistency.

Triggers synchronize PV state with PVC binding changes.

Functions implement provisioning, expansion, and retained-volume reclamation.

Procedures implement StatefulSet Pod creation and scale-down.

The reporting views provide storage capacity and claim-binding information.

## 10. Database Transaction Design

Storage operations often require multiple changes to remain consistent.

For example, dynamic provisioning involves:

1. Locating and locking the PVC.
2. Validating the StorageClass.
3. Creating a PV.
4. Copying the requested access modes.
5. Binding the PVC.
6. Recording the provisioning operation.

These actions should be executed in a transaction.

If any operation fails, the transaction should roll back rather than leave an orphaned PV or an incorrectly bound claim.

The SQL implementation uses transactions and row-level locking to demonstrate this principle.

`FOR UPDATE SKIP LOCKED` is used in static volume selection to reduce contention between concurrent allocation transactions.

Production implementations should also define transaction isolation, retry handling, and idempotency rules appropriate to the storage driver and workload.

## 11. Validation and Failure Conditions

| Failure condition | Expected behavior |
|---|---|
| Invalid resource name | Reject resource creation |
| Zero or negative capacity | Reject request |
| Unknown StorageClass | Reject claim or provisioning |
| Insufficient PV capacity | Continue matching or provisioning |
| Incompatible access modes | Reject binding |
| Incompatible volume modes | Reject binding |
| WaitForFirstConsumer without scheduling context | Delay or reject binding attempt |
| Missing provisioner | Report provisioning failure |
| Expansion disabled | Reject expansion |
| Attempted shrinking | Reject operation |
| Missing backing volume | Report lost or inconsistent storage |
| Reuse of Released volume without sanitization | Reject reclamation |

Failure handling should preserve the distinction between the desired state and the actual state.

A Pending PVC does not prove that a storage backend is unavailable. It can indicate that no compatible PV has been found, scheduling context is missing, or provisioning has not completed.

## 12. Performance Considerations

Storage allocation can become expensive when a cluster contains many PVs and PVCs.

The implementations use different approaches to reduce lookup costs.

| Implementation | Resource lookup |
|---|---|
| Python | Dictionary lookup |
| JavaScript | Map lookup |
| C++17 | Ordered map lookup |
| Java 17 | HashMap lookup |
| PostgreSQL | Indexed relational lookup |

The simplified matching algorithms examine available resources and select a suitable candidate.

A typical in-memory scan has linear complexity in the number of PVs. Sorting eligible candidates adds approximately \(O(k \log k)\), where \(k\) is the number of matching volumes.

The PostgreSQL implementation includes indexes for:

- Available PVs by StorageClass and capacity.
- PV lifecycle states.
- PVC namespace and status.
- StatefulSet Pod ordinals.
- Storage operation timestamps.

Production clusters should also consider:

- CSI driver provisioning latency.
- Storage backend IOPS.
- Throughput and latency requirements.
- Volume topology.
- Snapshot and backup overhead.
- Filesystem expansion time.
- API-server and controller reconciliation load.

## 13. Security and Data Protection

Persistent storage introduces security requirements beyond ordinary Pod security.

Important controls include:

- Encryption at rest.
- Encryption in transit where supported.
- Storage backend access controls.
- Kubernetes RBAC.
- Namespace isolation.
- CSI driver permissions.
- Secret management for storage credentials.
- Backup and restore validation.
- Secure deletion and sanitization.
- Audit logging.
- Restricted access to volume snapshots.

The StorageClass parameters in the examples include an encryption attribute to represent backend configuration.

A configuration parameter alone does not establish that encryption is actually enabled. The CSI driver and storage backend must enforce and verify the setting.

The Retain policy requires special attention because deleting a PVC does not necessarily delete the data stored in its PV.

## 14. StatefulSet Operational Considerations

StatefulSets provide stable workload identity, but they do not automatically provide database replication, leader election, consistency, or disaster recovery.

These responsibilities belong to the application and its operational architecture.

For a three-replica database StatefulSet, the following properties must be considered separately:

| Property | Responsible mechanism |
|---|---|
| Stable Pod identity | StatefulSet |
| Stable network identity | Headless Service |
| Persistent data allocation | PVC and PV |
| Dynamic storage creation | StorageClass and CSI provisioner |
| Database replication | Database software |
| Database consistency | Database protocol |
| Data recovery | Backup and restore mechanisms |
| Node-level storage placement | Storage topology and scheduling |

A Pod restarting with the same ordinal does not mean its application data is automatically consistent or recoverable.

Storage durability, database consistency, and disaster recovery are separate operational properties.

## 15. Practical Workflows Implemented

### Workflow A: Static provisioning

1. Register a StorageClass.
2. Create an Available PV.
3. Define its access modes.
4. Create a PVC.
5. Find a compatible PV.
6. Bind the PVC.
7. Record the operation.

### Workflow B: Dynamic provisioning

1. Register a StorageClass.
2. Create a Pending PVC.
3. Evaluate the binding mode.
4. Obtain scheduling context when required.
5. Invoke the provisioner simulation.
6. Create a PV.
7. Bind the PVC.
8. Record the provisioning result.

### Workflow C: StatefulSet deployment

1. Register a StatefulSet.
2. Define its service identity.
3. Define a PVC template.
4. Create ordinal-specific Pods.
5. Create a separate PVC for each Pod.
6. Provision and bind storage.
7. Record Pod and storage relationships.

### Workflow D: Expansion

1. Locate the PVC.
2. Verify that it is Bound.
3. Verify that expansion is enabled.
4. Reject a smaller capacity request.
5. Update the volume capacity.
6. Update the claim request.
7. Record the operation.

### Workflow E: Retained storage recovery

1. Delete the PVC.
2. Move its PV to Released.
3. Inspect the retained data.
4. Perform the required sanitization or recovery operation.
5. Confirm sanitization.
6. Make the PV Available again.

## 16. Implementation Limitations

The source files provide executable storage lifecycle models rather than complete Kubernetes replacements.

| Capability | Implementation status |
|---|---|
| PV and PVC resource modeling | Implemented |
| Static provisioning | Implemented |
| Dynamic provisioning simulation | Implemented |
| Binding-mode validation | Implemented |
| Access-mode compatibility | Implemented |
| StatefulSet ordinal modeling | Implemented |
| PVC retention on scale-down | Implemented |
| Capacity expansion simulation | Implemented |
| Reclaim policy modeling | Implemented |
| Operational audit events | Implemented |
| Actual CSI driver communication | Not implemented |
| Physical disk creation | Not implemented |
| Filesystem mounting | Not implemented |
| Kubernetes API integration | Not implemented |
| Real distributed scheduling | Not implemented |
| Actual database replication | Not implemented |
| Physical secure erasure verification | Not implemented |

The SQL implementation models storage relationships and operational workflows within PostgreSQL. It is not a replacement for Kubernetes controllers or CSI provisioning infrastructure.

The Python, JavaScript, C++17, and Java 17 programs use in-memory resource stores. Their state is lost when the programs terminate.

The examples use simplified provisioning and scheduling behavior. Actual Kubernetes reconciliation, volume attachment, topology constraints, CSI capabilities, and workload scheduling involve additional control-plane and infrastructure components.
