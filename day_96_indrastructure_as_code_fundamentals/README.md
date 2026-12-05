# Infrastructure as Code Fundamentals

## 1. Infrastructure as Code

Infrastructure as Code (IaC) is the practice of defining, provisioning, configuring, and managing computing infrastructure through machine-readable configuration files.

Traditional infrastructure management often depends on manual operations performed through administrative consoles or command-line interfaces. These operations can produce inconsistent configurations, undocumented changes, and deployment errors.

IaC represents infrastructure as version-controlled definitions that can be reviewed, validated, tested, and executed through repeatable workflows.

Infrastructure resources can include:

- Virtual networks and subnets
- Firewalls and security groups
- Virtual machines and compute instances
- Relational and non-relational databases
- Object storage
- Load balancers
- Monitoring services
- Identity and access configurations
- Cloud infrastructure services

The central principle is that infrastructure configuration should be explicitly defined rather than reconstructed from undocumented manual operations.

## 2. Declarative Infrastructure

Declarative infrastructure describes the required final state of a system rather than specifying every operation needed to produce it.

For example, a production infrastructure definition may specify:

| Resource | Required configuration |
|---|---|
| Network | CIDR range 10.60.0.0/16 |
| Firewall | HTTPS permitted, SSH restricted |
| Application server | Medium instance, private network |
| Database | PostgreSQL with encryption |
| Storage | Encryption and versioning enabled |

The configuration represents the desired state.

The infrastructure management system compares this definition with the current state and determines which operations are required.

### Declarative versus imperative approaches

| Characteristic | Declarative | Imperative |
|---|---|---|
| Main concern | Desired final state | Sequence of operations |
| Execution | Reconciliation | Explicit commands |
| Reproducibility | Based on configuration and state | Depends on command execution history |
| Change detection | Configuration comparison | Requires explicit operation tracking |
| Idempotency | Common design objective | Must be implemented carefully |
| Dependency management | Often represented explicitly | Usually encoded in execution logic |

An imperative workflow might instruct an operator to create a network, configure a firewall, create a server, and connect a database.

A declarative workflow specifies the required network, firewall, server, and database configurations. The execution engine determines the necessary operations.

Declarative configuration does not automatically guarantee correctness. Validation, state management, dependency resolution, and execution controls remain necessary.

## 3. Desired State and Actual State

IaC systems generally maintain two important representations.

**Desired state**

The configuration that the infrastructure definition declares should exist.

**Actual state**

The infrastructure currently observed in the managed environment.

The system compares these representations to determine whether changes are necessary.

Conceptually:

Desired configuration
        |
        v
Configuration validation
        |
        v
Dependency resolution
        |
        v
Infrastructure planning
        |
        v
Policy evaluation
        |
        v
Deployment authorization
        |
        v
Infrastructure execution
        |
        v
State verification
        |
        v
Drift detection

The difference between desired and actual state determines the reconciliation actions.

## 4. Resource Modeling

A resource is an individually managed infrastructure component.

Each resource has:

- A logical identifier
- A resource type
- Configuration properties
- Dependency relationships
- A configuration fingerprint

The implementations model five resource categories.

| Resource type | Purpose |
|---|---|
| Network | Provides network connectivity and addressing |
| Firewall | Controls permitted network traffic |
| Server | Provides application computing capacity |
| Database | Stores structured application data |
| Storage | Provides persistent object or file storage |

A logical resource identifier is distinct from the physical identifier assigned by a cloud provider.

For example, `application-server` is a logical resource name. The actual cloud instance identifier may be different.

This separation makes configuration portable across environments and prevents application logic from depending unnecessarily on provider-generated identifiers.

## 5. Infrastructure Dependencies

Infrastructure resources often depend on other resources.

For example:

Network
  |
  +---- Firewall
  |       |
  |       +---- Application Server
  |
  +---- Database

A resource should not be provisioned before its prerequisites are available.

The dependency graph is represented as a directed graph.

A dependency edge from resource A to resource B means that A requires B.

The implementations use topological sorting to determine a valid execution order.

### Kahn's algorithm

The dependency resolver:

1. Calculates the incoming dependency count for every resource.
2. Identifies resources without unresolved dependencies.
3. Adds eligible resources to a processing queue.
4. Processes each resource and reduces the dependency counts of its dependants.
5. Adds newly eligible resources to the queue.
6. Detects a cycle when not all resources can be processed.

Its time complexity is:

\[
O(V+E)
\]

Where:

- \(V\) represents the number of infrastructure resources.
- \(E\) represents the number of dependency relationships.

A circular dependency makes the configuration invalid because no valid provisioning order exists.

For deletion, the dependency order is reversed so that dependent resources are removed before their prerequisites.

## 6. Infrastructure Planning

An infrastructure plan describes the changes required to move from the current state to the desired state.

Four principal actions are modeled.

| Action | Meaning |
|---|---|
| CREATE | A desired resource does not exist in current state |
| UPDATE | An existing resource differs from its desired definition |
| DELETE | A managed resource is no longer present in the desired definition |
| NO_CHANGE | Existing and desired definitions match |

Example:

| Resource | Current state | Desired state | Planned action |
|---|---|---|---|
| Network | Missing | Defined | CREATE |
| Firewall | Missing | Defined | CREATE |
| Server | Missing | Defined | CREATE |
| Database | Missing | Defined | CREATE |
| Storage | Missing | Defined | CREATE |

A subsequent plan against the successfully reconciled configuration should contain only `NO_CHANGE` actions.

Planning is important because it separates the decision about what should change from the execution of those changes.

A production deployment should not automatically execute an unreviewed plan.

## 7. Infrastructure Automation

Automation allows infrastructure operations to be executed consistently through a defined workflow.

A typical automation pipeline includes:

| Stage | Responsibility |
|---|---|
| Source control | Stores infrastructure definitions |
| Validation | Checks configuration structure and syntax |
| Dependency analysis | Determines resource execution order |
| Security validation | Evaluates infrastructure policies |
| Planning | Calculates required changes |
| Approval | Authorizes sensitive changes |
| Deployment | Executes infrastructure operations |
| Verification | Confirms expected results |
| Monitoring | Observes infrastructure health |
| Drift detection | Identifies configuration divergence |

Automation reduces dependence on manual execution and improves repeatability.

It does not eliminate operational risk. Incorrect configuration can be deployed consistently through automation, which makes validation and approval particularly important.

## 8. Idempotency

Idempotency is the property that repeating an operation with the same intended input produces no additional unintended changes.

For infrastructure management:

\[
Apply(D, Apply(D,S)) = Apply(D,S)
\]

Where:

- \(D\) represents desired configuration.
- \(S\) represents the initial infrastructure state.
- \(Apply\) represents infrastructure reconciliation.

If a network, database, and server have already been created with the required properties, applying the same configuration again should not create duplicate resources.

The Python, JavaScript, C++, and Java implementations demonstrate this behavior by generating a second plan after successful deployment.

Idempotency is important for:

- Repeated automation execution
- Deployment retries
- Recovery after interrupted workflows
- Scheduled reconciliation
- Consistent environment provisioning

A configuration engine should distinguish between an operation that has already succeeded and an operation that partially executed before failure.

## 9. Infrastructure State Management

Infrastructure state records the relationship between declared resources and managed infrastructure.

A state representation can contain:

- Logical resource identifiers
- Physical resource identifiers
- Resource properties
- Provider information
- Resource dependencies
- Configuration fingerprints
- Deployment revisions
- Last successful operation information

The Python and JavaScript implementations use JSON-based state persistence.

The C++ implementation uses an in-memory state manager.

The Java implementation models state through a synchronized enterprise service.

The PostgreSQL implementation stores state in a relational table with a revision number and JSONB document.

### Why state is important

Without state management, an infrastructure engine may not reliably determine:

- Which resources it previously created
- Which physical resource corresponds to a logical resource
- Whether an update is required
- Whether a resource has been removed manually
- Whether another deployment modified the environment

State should be protected against accidental modification and unauthorized access.

It may contain sensitive information, so production state storage requires encryption, restricted access, secure backups, and controlled retention.

### State concurrency

Two deployment processes may attempt to update the same infrastructure simultaneously.

The implementations use expected revision values to detect stale deployment requests.

For example:

| Deployment | Expected revision | Current revision | Result |
|---|---:|---:|---|
| A | 0 | 0 | Accepted |
| B | 0 | 1 | Rejected |
| C | 1 | 1 | Accepted |

The PostgreSQL procedure uses row locking and revision comparison to protect state updates.

For distributed deployment systems, a database transaction alone is insufficient to coordinate external cloud API operations. Distributed locking, deployment leases, operation tracking, and recovery procedures are also required.

## 10. Infrastructure Version Control

Infrastructure definitions should be stored in a version-control repository.

Version control preserves the history of infrastructure changes and allows teams to inspect how a particular configuration evolved.

A repository can contain:

- Infrastructure definitions
- Environment-specific configuration
- Resource modules
- Policy definitions
- Deployment scripts
- Validation tests
- Documentation

A typical repository structure is:

    infrastructure-project/
    |
    +-- environments/
    |   +-- development/
    |   +-- testing/
    |   +-- production/
    |
    +-- modules/
    |   +-- networking/
    |   +-- compute/
    |   +-- database/
    |   +-- storage/
    |
    +-- policies/
    |
    +-- tests/
    |
    +-- scripts/
    |
    +-- README.md

### Configuration history

A configuration version represents a particular infrastructure definition.

A commit records a change to the repository.

A configuration fingerprint identifies the contents of a configuration independently of its filename.

The Python implementation uses SHA-256 for configuration fingerprints.

The JavaScript implementation uses Node.js cryptographic hashing.

The PostgreSQL schema stores configuration hashes and commit identifiers.

Version control makes it possible to identify the configuration associated with a particular deployment.

A previous configuration can be used to prepare a corrective deployment. It does not guarantee that reverting to an earlier configuration is safe because data migrations, resource dependencies, and irreversible external changes may have occurred.

## 11. Configuration Validation

Infrastructure configuration should be validated before provisioning.

Validation can be divided into several categories.

### Structural validation

Checks whether the resource definition contains the required fields and valid values.

Examples:

- Resource identifiers are valid.
- Resource types are supported.
- Properties have the correct data types.
- Dependencies refer to existing resources.

### Dependency validation

Checks that resource relationships are valid.

Examples:

- No resource depends on itself.
- No referenced resource is missing.
- Dependency cycles are rejected.
- Resource deletion follows dependency order.

### Security validation

Checks whether the configuration follows organizational security requirements.

Examples:

- Public database access is prohibited.
- Database encryption is mandatory.
- Public server addresses are restricted.
- Storage access must not be public.
- Monitoring must be enabled.

### Operational validation

Checks whether infrastructure can be operated safely.

Examples:

- Resource quotas are respected.
- Required monitoring is configured.
- Backups are enabled.
- Deployment concurrency is controlled.

Validation should fail before provisioning when a mandatory requirement is violated.

## 12. Infrastructure Security and Governance

IaC moves infrastructure configuration into software development workflows.

This creates the need for explicit governance.

Important controls include:

| Control | Purpose |
|---|---|
| Role-based access | Restricts who can change infrastructure |
| Configuration review | Evaluates proposed infrastructure changes |
| Approval requirements | Records authorization decisions |
| Automated checks | Verifies technical requirements |
| Protected branches | Restricts changes to important configuration branches |
| State protection | Prevents unauthorized state modification |
| Audit logging | Records administrative and deployment activity |
| Encryption | Protects sensitive configuration and infrastructure data |
| Secret management | Prevents credentials from being embedded in configuration files |

Three distinct governance concepts should be maintained.

- A configuration repository stores and versions the proposed infrastructure definitions.
- A deployment approval represents an authorization decision.
- Deployment enforcement determines whether the operation satisfies repository and operational policies.

An approved configuration is not automatically safe to execute. Automated checks and runtime authorization remain necessary.

Secrets should not be committed as plain-text configuration values. Production implementations should retrieve them through an appropriately secured secret-management mechanism.

## 13. Infrastructure Drift

Infrastructure drift occurs when actual infrastructure no longer matches the declared configuration.

Common causes include:

- Manual cloud-console changes
- Emergency administrative modifications
- Unauthorized API operations
- Incomplete deployments
- Provider-side changes
- Configuration updates that were not applied

Consider the following example:

| Property | Desired | Actual |
|---|---|---|
| Server size | Medium | Large |
| Public IP | Disabled | Disabled |
| Monitoring | Enabled | Disabled |

The infrastructure is no longer compliant with its declared configuration.

Drift detection identifies the differences.

The implementations recognize three principal drift categories.

| Category | Meaning |
|---|---|
| MISSING | A declared resource is absent |
| MODIFIED | A managed resource has different properties |
| UNMANAGED | An infrastructure resource exists without a corresponding desired definition |

Drift remediation requires an explicit decision.

Possible responses include:

- Reconcile actual infrastructure to the declared configuration.
- Update the declared configuration to reflect an authorized change.
- Remove an unauthorized unmanaged resource.
- Investigate the difference before taking action.

Automatic reconciliation should not be used blindly for stateful or production resources.

## 14. Deployment Failure and Recovery

Infrastructure operations can fail for several reasons.

| Failure | Possible response |
|---|---|
| Invalid configuration | Reject the configuration |
| Missing dependency | Correct the resource graph |
| Circular dependency | Redesign resource relationships |
| Security policy violation | Correct the configuration |
| Stale state revision | Refresh state and regenerate the plan |
| API failure | Retry only when the operation is safe |
| Resource creation failure | Record partial execution and reconcile |
| State persistence failure | Prevent the deployment from being reported as fully successful |
| Unauthorized deployment | Reject the operation and record the event |

The implementations use in-memory snapshots to demonstrate state restoration after failure.

This is a simplified transaction model.

Real infrastructure execution cannot generally be rolled back through a database transaction because cloud operations are external side effects.

Production systems require:

- Persistent operation records
- Retry policies
- Idempotency keys
- Resource-level execution status
- Compensating operations where possible
- State refresh
- Partial-deployment recovery
- Human intervention for destructive changes

A deployment should be reported as successful only after the required infrastructure operations and verification steps have completed.

## 15. Python Implementation

**File:** `infrastructure_iac.py`

The Python implementation provides a complete infrastructure workflow simulator.

| Component | Responsibility |
|---|---|
| `Resource` | Represents an infrastructure resource |
| `InfrastructureDefinition` | Stores desired configuration |
| `InfrastructurePolicy` | Enforces infrastructure security rules |
| `InfrastructureState` | Loads and saves state |
| `InfrastructurePlanner` | Calculates infrastructure changes |
| `InfrastructureEngine` | Executes deployment operations |
| `DriftDetector` | Identifies configuration differences |
| `ConfigurationRepository` | Records configuration versions |

### Important implementation decisions

Dataclasses represent resource definitions and deployment records.

Enums provide explicit resource types, deployment states, and infrastructure actions.

Dictionaries provide efficient resource lookup by logical identifier.

Sets and graph structures support dependency validation.

Topological sorting determines provisioning order.

SHA-256 fingerprints support configuration comparison.

JSON serialization provides persistent state storage.

Atomic file replacement reduces the risk of partially written state files.

The script demonstrates:

- Initial infrastructure creation
- Deployment planning
- Repeated deployment
- Drift detection
- Security policy rejection
- Circular dependency detection
- State restoration

The simulator does not call a real cloud provider. Its resource execution operations modify the local infrastructure model.

## 16. JavaScript Implementation

**File:** `infrastructure_iac.js`

The JavaScript implementation emphasizes event-driven infrastructure operations.

| Component | Responsibility |
|---|---|
| `InfrastructureDefinition` | Validates declarative resources |
| `SecurityPolicy` | Evaluates configuration rules |
| `PlanEngine` | Determines required changes |
| `StateRepository` | Persists infrastructure state |
| `DeploymentService` | Coordinates deployment |
| `EventEmitter` | Publishes deployment events |
| `detectDrift` | Identifies configuration differences |

### Event-driven behavior

The deployment service publishes events for:

- Deployment started
- Resource created
- Resource updated
- Resource deleted
- Deployment succeeded
- Deployment failed

Event listeners can respond independently to these events.

This design separates deployment execution from logging, notifications, monitoring, and audit processing.

Promises and asynchronous file operations allow state persistence without blocking the JavaScript event loop.

The implementation also includes:

- Configuration hashing
- Dependency ordering
- Policy evaluation
- Revision conflict detection
- Deployment failure handling
- Atomic state-file replacement
- Idempotency verification

The example uses a local state file and simulated infrastructure operations rather than external cloud APIs.

## 17. C++17 Implementation

**File:** `infrastructure_iac.cpp`

The C++ implementation focuses on a strongly structured infrastructure governance engine.

| Component | Responsibility |
|---|---|
| `Resource` | Models infrastructure properties |
| `DependencyGraph` | Manages resource dependencies |
| `GovernanceEngine` | Validates infrastructure policies |
| `Planner` | Calculates resource operations |
| `CheckEngine` | Evaluates automated checks |
| `DeploymentEligibility` | Determines deployment authorization |
| `InfrastructureManager` | Maintains infrastructure state |
| `DriftDetector` | Identifies configuration differences |

The dependency graph uses ordered STL containers to provide deterministic execution order.

The planner distinguishes creation, modification, deletion, and unchanged resources.

The governance engine validates server, database, and storage configurations.

The eligibility engine combines policy approval and automated check results.

The infrastructure manager applies operations to a candidate state before committing the new state.

This approach avoids partially modifying the managed in-memory state when an execution error occurs.

The implementation also demonstrates:

- State revision checking
- Protected deployment conditions
- Direct-deployment restrictions
- Configuration validation
- Drift identification
- Deterministic resource processing

The C++ program does not connect to a cloud provider or persist infrastructure state across executions.

## 18. Java 17 Implementation

**File:** `InfrastructureAsCode.java`

The Java implementation models an enterprise infrastructure governance service.

It emphasizes explicit domain types, immutable resource definitions, policy objects, and service boundaries.

| Component | Responsibility |
|---|---|
| `Resource` | Immutable resource record |
| `InfrastructureDefinition` | Validated configuration model |
| `ResourceRule` | Common policy interface |
| `ServerRule` | Server security validation |
| `DatabaseRule` | Database security validation |
| `StorageRule` | Storage access validation |
| `PolicyEngine` | Coordinates resource policies |
| `InfrastructurePlanner` | Generates deployment plans |
| `DeploymentAuthorization` | Evaluates deployment conditions |
| `DeploymentState` | Maintains infrastructure state |
| `DeploymentService` | Coordinates enterprise deployment |
| `AuditService` | Records deployment events |
| `DriftDetector` | Compares actual and desired state |

Java records represent immutable domain objects.

Interfaces allow individual policy rules to be implemented independently.

Collections represent resource definitions and state.

Streams support filtering, sorting, and report construction.

The deployment service separates:

1. Configuration validation
2. Security validation
3. Automated checks
4. Deployment authorization
5. Plan generation
6. State reconciliation
7. Audit recording

The implementation uses synchronization and an atomic execution flag to protect the in-memory deployment workflow.

It is an enterprise-oriented simulation rather than a distributed production deployment service.

## 19. PostgreSQL Implementation

**File:** `infrastructure_iac.sql`

The PostgreSQL implementation provides a relational model for managing infrastructure definitions and deployment governance.

The `iac` schema separates infrastructure management records from unrelated application data.

### Database entities

| Table | Responsibility |
|---|---|
| `users` | Organizational users and roles |
| `repositories` | Infrastructure configuration repositories |
| `branches` | Configuration branches |
| `commits` | Immutable configuration history |
| `configurations` | Versioned declarative documents |
| `resources` | Individual infrastructure definitions |
| `resource_dependencies` | Resource dependency relationships |
| `branch_protection` | Repository-level deployment governance |
| `required_checks` | Mandatory validation requirements |
| `deployments` | Deployment requests and lifecycle |
| `deployment_plan` | Proposed infrastructure operations |
| `deployment_reviews` | Human approval decisions |
| `status_checks` | Automated validation results |
| `infrastructure_state` | Current managed state |
| `drift_records` | Infrastructure drift observations |
| `audit_events` | Deployment and administrative history |

### Relational integrity

Primary keys uniquely identify database records.

Foreign keys maintain relationships between repositories, configurations, resources, and deployments.

Unique constraints prevent duplicate repository names, configuration versions, and reviewer decisions.

Check constraints restrict invalid values and enforce basic data integrity.

Indexes support frequently used deployment, review, dependency, and drift queries.

### JSONB configuration

The `configuration_document`, `properties`, `state_document`, and `event_details` columns use JSONB.

This supports structured configuration storage while retaining relational integrity for important relationships.

Relational columns are used for frequently queried identifiers, statuses, ownership, and relationships.

### Stored functions

The database provides:

- `is_eligible_reviewer`: Validates reviewer eligibility.
- `validate_deployment_review`: Rejects invalid reviewer decisions.
- `prevent_commit_mutation`: Protects committed configuration records.
- `check_deployment_eligibility`: Evaluates deployment requirements.
- `detect_dependency_cycle`: Identifies circular resource dependencies.

### Deployment procedure

`process_deployment` performs the database-side deployment workflow.

It:

1. Locks the deployment record.
2. Validates its current status.
3. Locks and reads infrastructure state.
4. Checks the expected state revision.
5. Validates dependency relationships.
6. Evaluates deployment eligibility.
7. Advances the deployment lifecycle.
8. Updates the state revision.
9. Records an audit event.

The procedure executes within the caller's database transaction.

The SQL implementation deliberately separates database state management from actual cloud provisioning. A deployment worker must perform cloud API operations and report verified results before a deployment is considered successfully applied in a production environment.

## 20. Four Different Concepts in Infrastructure Governance

The following concepts are related but should not be treated as interchangeable.

| Concept | Main responsibility |
|---|---|
| Infrastructure repository | Stores declarative infrastructure definitions |
| Configuration review | Evaluates proposed infrastructure changes |
| Deployment approval | Records authorization for a proposed deployment |
| Branch protection | Enforces repository-level change restrictions |

Their relationship is:

Infrastructure repository
        |
        v
Version-controlled configuration
        |
        v
Configuration review
        |
        v
Deployment approval
        |
        v
Automated validation
        |
        v
Deployment policy enforcement
        |
        v
Infrastructure execution

A configuration review is not equivalent to an approval decision.

An approval decision does not independently guarantee deployment eligibility.

Branch protection governs repository operations. Deployment authorization governs whether a particular infrastructure operation may proceed.

These controls should work together without replacing one another.

## 21. Reproducibility

Reproducibility means that the same infrastructure definition, execution conditions, and required dependencies can produce a consistent infrastructure configuration.

A reproducible deployment depends on several factors:

- Version-controlled configuration
- Explicit resource dependencies
- Controlled provider versions
- Consistent variable values
- Stable resource identifiers
- Predictable deployment operations
- Managed infrastructure state
- Controlled external dependencies

A configuration file alone does not guarantee reproducibility.

For example, using an unspecified provider version or an unpinned external module may cause two deployments to behave differently.

Production configurations should explicitly manage provider versions, module versions, environment variables, and external dependencies.

Sensitive values should be supplied through secure mechanisms rather than committed to source control.

## 22. Performance and Scalability

Infrastructure management systems must account for both configuration complexity and infrastructure execution time.

| Operation | Expected complexity |
|---|---|
| Resource lookup using a hash map | Average O(1) |
| Resource lookup using an ordered map | O(log V) |
| Dependency sorting | O(V + E) |
| Configuration comparison | Depends on configuration size |
| Drift detection | O(V + A) with indexed lookups |
| Plan generation | O(V + A) with indexed lookups |

Here:

- \(V\) is the number of desired resources.
- \(E\) is the number of dependency relationships.
- \(A\) is the number of resources in actual state.

For larger deployments, useful optimizations include:

- Parallel execution of independent resources
- Incremental configuration analysis
- Cached configuration fingerprints
- Indexed state lookups
- Resource-level execution tracking
- Bounded API concurrency
- Batched state operations

Parallel execution must preserve dependency constraints.

Resources that depend on one another cannot be provisioned concurrently without an explicit mechanism to ensure their prerequisites are available.

## 23. Operational Limitations

These implementations are educational infrastructure-management models, not complete cloud provisioning products.

| Capability | Implementation status |
|---|---|
| Declarative resource modeling | Implemented |
| Dependency validation | Implemented |
| Dependency ordering | Implemented |
| Infrastructure planning | Implemented |
| Configuration fingerprinting | Implemented |
| Security policy evaluation | Implemented |
| Deployment approval modeling | Implemented |
| Idempotency demonstration | Implemented |
| Drift detection | Implemented |
| Local state persistence | Python and JavaScript |
| Relational state modeling | PostgreSQL |
| Cloud API integration | Not implemented |
| Distributed state locking | Not implemented |
| Production secret management | Not implemented |
| Real infrastructure rollback | Not implemented |
| Provider-specific resource provisioning | Not implemented |

The models simplify several production concerns.

Real cloud providers have different resource lifecycle rules, asynchronous operations, API rate limits, eventual consistency behavior, and resource-specific deletion constraints.

A production implementation must account for those differences.

## 24. Execution Requirements

| Deliverable | Runtime | Dependencies |
|---|---|---|
| Python | Python 3.10 or later | Standard library |
| JavaScript | Node.js 18 or later | Node.js standard library |
| C++17 | C++17 compiler | C++ standard library |
| Java | Java 17 | Java standard library |
| PostgreSQL | PostgreSQL 14 or later | PostgreSQL server |

The five implementations demonstrate different engineering perspectives on the same infrastructure-management problem.

Python emphasizes workflow simulation and local state management.

JavaScript emphasizes asynchronous operations and event-driven deployment.

C++ emphasizes deterministic resource processing and governance evaluation.

Java emphasizes enterprise domain modeling and service boundaries.

PostgreSQL emphasizes relational integrity, deployment records, policy evaluation, and transactional state management.
