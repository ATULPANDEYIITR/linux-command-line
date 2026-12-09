# Advanced Terraform: Infrastructure Dependencies, Workspaces, Lifecycle Management, Provisioners and Infrastructure Patterns

## 1. Technical Scope

Terraform is an infrastructure-as-code tool that uses declarative configuration to describe infrastructure and manage its lifecycle through providers.

A Terraform configuration describes the desired infrastructure state. Terraform compares that configuration with its recorded state and the infrastructure observed through providers to determine the operations required.

The central execution workflow is:

Configuration
    |
    v
Provider and Module Resolution
    |
    v
Dependency Graph Construction
    |
    v
State Refresh and Planning
    |
    v
Execution Plan
    |
    v
Approval and Policy Validation
    |
    v
Infrastructure Apply
    |
    v
State Update
    |
    v
Monitoring and Drift Detection

The five implementations demonstrate different aspects of this workflow:

| Implementation | Engineering perspective |
|---|---|
| Python | Infrastructure simulation, dependency graphs and state management |
| JavaScript | Asynchronous infrastructure operations and event-driven deployment |
| C++17 | Resource governance and dependency-aware execution |
| Java 17 | Enterprise infrastructure policies and transactional deployment modeling |
| PostgreSQL | Persistent infrastructure inventory, state history, audit and governance |

These programs are infrastructure workflow models. They do not implement the Terraform CLI, provider protocol, HCL parser, or actual cloud provisioning API.

---

## 2. Terraform Configuration Fundamentals

Terraform configurations are primarily written in HashiCorp Configuration Language (HCL).

A typical configuration contains:

- Terraform configuration blocks.
- Provider configurations.
- Resource declarations.
- Data sources.
- Input variables.
- Local values.
- Outputs.
- Module declarations.

A resource declaration identifies an infrastructure object managed by a provider.

A provider is responsible for communicating with an infrastructure platform or service.

Examples include:

| Provider | Infrastructure domain |
|---|---|
| AWS | Compute, networking, storage and databases |
| Azure | Cloud resources and services |
| Google Cloud | Compute, networking and managed services |
| Kubernetes | Cluster resources and workloads |
| Cloudflare | DNS, networking and security services |

Provider versions should be constrained and committed through the dependency lock file.

### 2.1 Resource addressing

Terraform identifies resources using addresses.

Examples:

- `aws_vpc.main`
- `aws_instance.application`
- `aws_db_instance.primary`
- `module.network.aws_subnet.private[0]`

Resource addresses are important because state records associate configuration objects with real infrastructure objects.

A resource address is not necessarily the same as the cloud provider's external resource identifier.

---

## 3. Dependency Management

### 3.1 Dependency graph

Terraform constructs a directed graph representing relationships between infrastructure objects.

For example:

VPC
 |
 +----> Subnet
 |        |
 |        +----> Application Server
 |
 +----> Database

The graph determines the order in which Terraform can safely perform operations.

If resource B requires resource A, A must be available before B can be created.

The reverse relationship applies during destruction: dependent resources must be destroyed before their dependencies.

### 3.2 Implicit dependencies

An implicit dependency is established through references between configuration objects.

For example, an application instance can reference a subnet identifier. Terraform recognizes that the subnet must exist before the instance can use it.

Implicit dependencies are generally preferred because they express the actual infrastructure relationship.

### 3.3 Explicit dependencies

The `depends_on` argument declares a dependency that cannot be established through a normal expression reference.

Example:

    resource "aws_instance" "application" {
      depends_on = [
        aws_iam_role_policy.application
      ]
    }

Explicit dependencies are useful when an operation relies on an external prerequisite whose relationship is not directly represented through an attribute reference.

Excessive use of `depends_on` can make dependency graphs unnecessarily restrictive.

### 3.4 Dependency graph algorithms

The Python, JavaScript, C++17 and Java 17 programs implement topological sorting.

The algorithm uses:

- An indegree counter for each resource.
- An adjacency list for dependent resources.
- A queue containing resources with no remaining dependencies.
- Cycle detection when the number of processed resources differs from the total resource count.

Complexity:

| Operation | Complexity |
|---|---|
| Graph construction | O(V + E) |
| Topological sorting | O(V + E), excluding queue ordering costs |
| Cycle detection | O(V + E) |
| Resource lookup | O(1) average with hash-based structures |

Here, V represents resources and E represents dependency relationships.

A circular dependency makes the graph impossible to execute in the required order.

---

## 4. Terraform Modules and Reusable Infrastructure

A module is a collection of Terraform configuration files that manages a logically related group of resources.

The root module is the configuration's working directory. Child modules provide reusable infrastructure components.

A typical architecture is:

Root Module
    |
    +---- Network Module
    |        |
    |        +---- VPC
    |        +---- Subnets
    |        +---- Routing
    |
    +---- Compute Module
    |        |
    |        +---- Instances
    |        +---- Security Groups
    |
    +---- Database Module
             |
             +---- Database
             +---- Backups
             +---- Encryption

### 4.1 Module inputs

Input variables provide configuration values to modules.

Typical inputs include:

- Region.
- CIDR ranges.
- Instance types.
- Database engine versions.
- Encryption requirements.
- Availability zones.

Input variables should use appropriate types and validation conditions.

### 4.2 Module outputs

Outputs expose selected information from a module.

Typical outputs include:

- Network identifiers.
- Subnet identifiers.
- Database endpoints.
- Security group identifiers.

Sensitive outputs should be marked appropriately. Marking an output sensitive controls normal display but does not encrypt the underlying Terraform state.

### 4.3 Module versioning

Reusable modules should use controlled versions.

A production environment should not automatically consume an unreviewed module update.

The PostgreSQL implementation stores module names, source locations, versions and workspace-specific module inputs.

Its `workspace_modules` table models the relationship between a workspace and reusable infrastructure components.

### 4.4 Module design considerations

Good module boundaries generally represent independently understandable infrastructure responsibilities.

Examples:

| Module | Responsibility |
|---|---|
| Network | VPC, subnets and routes |
| Compute | Instances and compute configuration |
| Database | Database provisioning and backup settings |
| Security | IAM and network security controls |
| Monitoring | Logs, metrics and alert configuration |

Modules should expose necessary configuration without exposing every internal implementation detail.

---

## 5. Terraform Workspaces and State Isolation

A Terraform workspace represents a separate state instance associated with the same configuration.

Typical workspace names include:

- `default`
- `development`
- `testing`
- `staging`
- `production`

Each workspace maintains its own resource state.

For example:

Configuration
    |
    +---- Development Workspace
    |        |
    |        +---- Development VPC
    |        +---- Development Server
    |
    +---- Production Workspace
             |
             +---- Production VPC
             +---- Production Server

### 5.1 Workspace operations

Common Terraform commands include:

| Command | Purpose |
|---|---|
| `terraform workspace list` | Display available workspaces |
| `terraform workspace show` | Display the current workspace |
| `terraform workspace new development` | Create a workspace |
| `terraform workspace select production` | Select an existing workspace |
| `terraform workspace delete testing` | Delete a workspace |

Workspace selection changes which state instance Terraform operates against.

It does not automatically create a separate infrastructure configuration.

### 5.2 State isolation versus environment isolation

These concepts must be distinguished.

Workspace isolation separates state instances.

Environment isolation may require additional controls:

- Separate cloud accounts or subscriptions.
- Separate IAM roles.
- Separate backend storage.
- Different credentials.
- Network segmentation.
- Separate deployment permissions.
- Independent encryption keys.

Using different workspaces alone does not guarantee complete production isolation.

### 5.3 State management

Terraform state records the relationship between configuration resources and real infrastructure.

State contains resource identifiers, attributes and dependency-related information.

Important state-management practices include:

- Use remote state storage for collaborative deployments.
- Enable encryption at rest.
- Restrict state access.
- Use state locking where supported.
- Enable backend versioning and recovery.
- Avoid exposing state files through public repositories.
- Never commit credentials or sensitive state data to Git.

The JavaScript and Python implementations maintain independent workspace state maps.

The Java and C++ programs demonstrate similar isolation through domain-specific structures.

The PostgreSQL implementation stores workspace metadata, resource records and state history.

### 5.4 Remote backend

A backend determines where Terraform stores state and how state operations are coordinated.

A remote backend is generally appropriate for shared infrastructure workflows.

Backend design should address:

- Authentication.
- Encryption.
- Access control.
- State locking.
- Backup and recovery.
- Concurrency.
- Environment separation.

State locking prevents multiple cooperating Terraform operations from modifying the same state simultaneously.

It is not a substitute for cloud-side resource locking or authorization.

---

## 6. Terraform Lifecycle Management

Terraform lifecycle management controls how resources are created, updated, replaced and destroyed.

The lifecycle block supports important resource-management rules.

### 6.1 Create before destroy

`create_before_destroy` changes replacement behavior.

Without this setting:

1. Existing resource is destroyed.
2. Replacement resource is created.

With this setting:

1. Replacement resource is created.
2. Replacement resource is validated through the applicable operations.
3. The existing resource is destroyed.

This can reduce service interruption.

It requires infrastructure designs that permit temporary coexistence.

For example, creating a replacement resource may fail if the cloud platform requires a globally unique identifier already occupied by the original resource.

The Python, JavaScript, C++17 and Java implementations model this policy.

### 6.2 Prevent destroy

`prevent_destroy` blocks Terraform from planning destruction of a protected resource while the lifecycle rule remains configured.

Common examples include:

- Production databases.
- Critical storage resources.
- Shared networking infrastructure.
- Encryption infrastructure.

This control is not a complete deletion-security mechanism.

Removing the resource configuration or changing the lifecycle rule can alter the protection.

Additional cloud IAM policies, backups and organizational approval controls remain necessary.

### 6.3 Ignore changes

`ignore_changes` instructs Terraform to ignore changes to selected resource attributes when calculating updates.

It is useful when an external system legitimately manages particular attributes.

Example:

    lifecycle {
      ignore_changes = [
        tags["managed_by_external_system"]
      ]
    }

The ignored attributes must be selected carefully.

Excessive use can hide infrastructure drift and prevent Terraform from correcting unintended configuration changes.

### 6.4 Replacement versus update

Not every configuration change can be applied as an in-place update.

Some provider-managed attributes require resource replacement.

The implementations use immutable attribute sets to simulate this distinction.

For example:

| Attribute | Simulated behavior |
|---|---|
| Instance size | Update |
| Monitoring setting | Update or ignored change |
| Region | Replacement |
| Immutable identifier | Replacement |
| Encryption key | Replacement |

Actual replacement behavior depends on the resource provider schema and the attribute's lifecycle rules.

The simulator's replacement classification is illustrative rather than a universal Terraform rule.

---

## 7. Provisioners

Provisioners execute commands during infrastructure lifecycle operations.

Terraform supports:

- `local-exec`
- `remote-exec`
- `file`

### 7.1 Local-exec

`local-exec` executes a command on the machine running Terraform.

Typical uses include:

- Local deployment validation.
- Generating configuration artifacts.
- Triggering controlled external workflows.

### 7.2 Remote-exec

`remote-exec` executes commands on a remote machine.

It generally requires connection information and suitable authentication.

### 7.3 File provisioner

The `file` provisioner transfers files to a remote resource.

### 7.4 Provisioner failure handling

Provisioner operations can fail because of:

- Authentication problems.
- Network failures.
- Invalid commands.
- Remote host unavailability.
- Missing dependencies.
- Application configuration errors.
- Execution timeouts.

Provisioners should be used selectively.

Cloud-init, image-building systems, configuration-management tools and provider-native mechanisms are often better options for repeatable resource initialization.

Provisioners are not equivalent to normal declarative resource management.

### 7.5 Failure and retry considerations

Provisioner execution can produce side effects outside Terraform's state-management transaction.

A failed apply does not guarantee that every external operation is automatically reversed.

The JavaScript implementation demonstrates asynchronous provisioner execution, event emission and timeout handling.

The Java implementation models enterprise provisioner validation and failure states.

The Python and C++ programs model provisioner validation without executing arbitrary shell commands.

---

## 8. Terraform Planning and Apply Operations

Terraform separates infrastructure planning from infrastructure application.

### 8.1 Initialization

`terraform init` initializes the working directory.

It handles:

- Backend initialization.
- Provider installation.
- Module initialization.
- Dependency lock-file management.

### 8.2 Validation

`terraform validate` checks the syntax and internal consistency of Terraform configuration.

It does not guarantee that the infrastructure can successfully deploy.

### 8.3 Planning

`terraform plan` evaluates the requested configuration changes and produces an execution plan.

Typical actions include:

| Action | Meaning |
|---|---|
| Create | Provision a new resource |
| Update | Modify an existing resource |
| Replace | Destroy and recreate a resource |
| Destroy | Remove a managed resource |
| No-op | No configuration change required |

A saved execution plan can be reviewed and applied separately.

### 8.4 Applying

`terraform apply` executes the approved infrastructure plan.

It interacts with providers, performs resource operations and updates state.

### 8.5 Destroying

`terraform destroy` removes managed resources according to the applicable configuration and lifecycle restrictions.

Destruction must be controlled carefully in production.

### 8.6 Refresh and drift

Infrastructure drift occurs when actual infrastructure differs from the configuration or state Terraform expects.

Examples:

- An instance is resized manually.
- A security group rule is changed outside Terraform.
- An encryption setting is modified.
- A resource is deleted directly through a cloud console.

`terraform plan -refresh-only` can be used to review state changes based on observed infrastructure.

A normal plan also refreshes relevant resource information according to provider behavior and refresh settings.

The implementations provide a simplified drift-detection mechanism by comparing expected and observed resource attributes.

---

## 9. Infrastructure Patterns

### 9.1 Multi-environment infrastructure

A common architecture separates development, testing, staging and production.

Each environment should have appropriate:

- Credentials.
- Resource sizing.
- Networking.
- Security policies.
- State storage.
- Monitoring.
- Deployment permissions.

Workspaces can support this pattern, but separate configurations or root modules may be preferable when environments have significantly different architectures or governance requirements.

### 9.2 Reusable module pattern

A module provides a standardized implementation that can be consumed by multiple environments.

The module's inputs define configuration boundaries, while outputs expose selected resource information.

Version constraints reduce the risk of uncontrolled changes.

### 9.3 Immutable infrastructure pattern

Immutable infrastructure replaces existing resources rather than modifying them in place.

This can provide predictable deployments and simpler rollback strategies.

It requires careful handling of:

- Traffic switching.
- Temporary resource duplication.
- Database compatibility.
- Persistent storage.
- Application readiness.
- Resource naming constraints.

### 9.4 Blue-green deployment pattern

Blue-green deployment maintains two application environments.

Blue represents the active environment, while green represents the replacement environment.

Traffic switches after the replacement passes validation.

Blue environment
      |
      | Active traffic
      v
   Load Balancer

Green environment
      |
      | Validation
      v
   Readiness checks

Traffic can be redirected to green after validation.

Infrastructure provisioning and traffic switching are separate operations and should be governed independently.

### 9.5 Multi-account infrastructure

A multi-account architecture separates infrastructure boundaries.

Examples include:

- Development account.
- Testing account.
- Production account.
- Security account.
- Logging account.

Provider aliases and role assumption can support controlled cross-account infrastructure management.

Account boundaries should be enforced through cloud IAM and organizational controls rather than relying exclusively on workspace names.

---

## 10. Implementation Architecture

### 10.1 Python: Repository-style infrastructure simulation

The Python program implements:

- `Resource` and `Lifecycle` dataclasses.
- Resource validation.
- Dependency graph construction.
- Topological sorting.
- Workspace state isolation.
- Infrastructure plan generation.
- Create, update, replace and destroy actions.
- Provisioner validation.
- Drift detection.
- JSON state persistence.
- Automated assertions.

`TerraformEngine` coordinates configuration, planning and state transitions.

`DependencyGraph` calculates execution order.

`WorkspaceManager` maintains independent state dictionaries.

The implementation uses atomic file replacement for its JSON state output.

This does not provide the locking, encryption, consistency guarantees or distributed concurrency controls required by a production Terraform backend.

### 10.2 JavaScript: Event-driven infrastructure operations

The JavaScript program focuses on asynchronous deployment behavior.

Its main components are:

| Component | Responsibility |
|---|---|
| `InfrastructureResource` | Resource definitions |
| `LifecyclePolicy` | Resource lifecycle controls |
| `WorkspaceRegistry` | Workspace state isolation |
| `DependencyResolver` | Execution order |
| `ProvisionerExecutor` | Asynchronous provisioner simulation |
| `InfrastructureEngine` | Planning and application |

The event-driven design exposes:

- `resource:applied`
- `provisioner:completed`
- `deployment:completed`
- `deployment:failed`

Promises and asynchronous operations represent infrastructure execution that may take time or fail.

The simulator deliberately does not execute shell commands.

Its JSON comparison approach is appropriate for its simple structured examples but should be replaced by canonical deep comparison for complex production objects.

### 10.3 C++17: Governance and execution engine

The C++ implementation focuses on domain modeling and deterministic resource processing.

Its principal structures include:

- `Resource`
- `Lifecycle`
- `StateResource`
- `Change`
- `WorkspaceManager`
- `DependencyGraph`
- `TerraformEngine`

STL containers provide resource and state storage.

The dependency engine uses a priority queue for deterministic topological sorting.

The resource engine identifies immutable attribute changes and calculates replacement requirements.

Exceptions represent invalid configuration, dependency errors and lifecycle violations.

The implementation avoids external dependencies.

Its resource identifiers are simulated rather than generated by a cloud provider.

### 10.4 Java 17: Enterprise infrastructure governance

The Java implementation uses records, enums, immutable collections and service classes.

The domain model separates:

- Resource definitions.
- Resource state.
- Lifecycle policies.
- Provisioner operations.
- Workspace management.
- Infrastructure planning.
- Deployment execution.

`PolicyService` evaluates lifecycle requirements.

`DependencyService` validates dependency ordering.

`ProvisionerService` evaluates provisioning operations.

`InfrastructureService` coordinates deployment and restores its in-memory state snapshot when an operation fails.

This rollback models an application-level transaction. It cannot reverse external cloud operations that have already succeeded.

### 10.5 PostgreSQL: Persistent infrastructure governance

The database implementation establishes a relational model for infrastructure management.

Its principal relationships are:

Projects
    |
    +---- Workspaces
    |        |
    |        +---- Infrastructure Resources
    |        |         |
    |        |         +---- Resource Dependencies
    |        |         |
    |        |         +---- State History
    |        |         |
    |        |         +---- Provisioner Executions
    |        |         |
    |        |         +---- Drift Records
    |        |
    |        +---- Infrastructure Plans
    |        |         |
    |        |         +---- Plan Changes
    |        |
    |        +---- Workspace Modules
    |
    +---- Modules

The database contains:

- Referential integrity.
- Unique resource addresses per workspace.
- JSONB resource attributes.
- Lifecycle constraints.
- Dependency validation triggers.
- State-history triggers.
- Workspace locking functions.
- Plan eligibility evaluation.
- Transaction-controlled plan processing.
- Reporting views.
- Audit records.

The dependency table ensures that dependency relationships remain within the same workspace.

The database procedure serializes plan application using row locks.

The database's plan application procedure records a governed plan transition. Actual cloud resource operations remain the responsibility of an infrastructure execution service.

---

## 11. Database Integrity and Performance

### 11.1 Primary and foreign keys

Primary keys identify records uniquely.

Foreign keys enforce relationships between projects, workspaces, modules, resources and plans.

Cascading deletion is restricted to appropriate dependent records, such as dependency relationships and plan changes.

### 11.2 Check constraints

Check constraints enforce local business rules.

Examples include:

- Valid workspace names.
- Valid resource attributes.
- Nonnegative state versions.
- Valid resource lifecycle values.
- Valid provisioner completion states.

### 11.3 JSONB

PostgreSQL JSONB stores structured infrastructure attributes.

This allows different resource types to have different attribute structures without requiring a separate table for every cloud resource type.

The GIN index supports selected JSONB containment and key-oriented searches.

Frequently queried attributes may benefit from dedicated expression indexes or normalized columns.

### 11.4 State history

The `resource_state_history` table records changes to resource attributes and status.

This provides an audit-oriented historical record.

A production implementation should also define retention, immutable audit permissions and appropriate actor identity propagation.

### 11.5 Concurrency

The database uses `SELECT ... FOR UPDATE` to serialize operations on a workspace or plan during application.

A real distributed Terraform deployment also requires coordination through the selected backend's locking mechanism.

A relational database lock in this model is not automatically equivalent to Terraform backend locking.

---

## 12. Security and Reliability

Infrastructure automation has direct access to critical computing resources.

Security controls must apply to configuration, state, providers, modules and execution identities.

| Risk | Control |
|---|---|
| State file exposure | Encryption and restricted access |
| Credential leakage | Secret management and short-lived credentials |
| Unreviewed infrastructure changes | Saved plans and approval workflows |
| Unauthorized production deployments | IAM and role-based access |
| Malicious module updates | Source verification and version pinning |
| Destructive resource replacement | Lifecycle protection and policy evaluation |
| Concurrent state modifications | Backend locking |
| Infrastructure drift | Refresh and periodic monitoring |
| Provisioner command injection | Avoid arbitrary command construction |
| Supply-chain compromise | Provider and module verification |

### 12.1 Sensitive values

Sensitive information can appear in:

- Input variables.
- Resource attributes.
- Outputs.
- Provider configuration.
- State files.
- Provisioner arguments.
- Deployment logs.

Marking a Terraform value sensitive does not automatically remove it from state.

Access control and backend encryption remain necessary.

### 12.2 Least privilege

Terraform execution identities should receive only the permissions necessary for their deployment responsibilities.

Production and development identities should be separated where practical.

### 12.3 Provider and module integrity

Provider version constraints and `.terraform.lock.hcl` help control provider installation.

Module version constraints should also be maintained.

Unreviewed provider or module changes can alter infrastructure behavior.

### 12.4 Failure recovery

Infrastructure failures can leave external systems in partially modified states.

Reliable recovery requires:

- State backups.
- Provider-aware recovery procedures.
- Idempotent operations.
- Deployment logs.
- Resource reconciliation.
- Controlled retries.
- Independent backups of persistent data.

An in-memory rollback in a simulator does not reverse external infrastructure operations.

---

## 13. Edge Cases and Operational Limitations

| Condition | Expected handling |
|---|---|
| Missing dependency | Reject configuration |
| Circular dependency | Reject dependency graph |
| Duplicate resource name | Reject registration |
| Invalid workspace name | Reject selection |
| Immutable attribute change | Plan replacement |
| Protected resource deletion | Reject destructive operation |
| Ignored attribute change | Exclude from modeled change |
| Provisioner failure | Mark failure and stop execution |
| Workspace state mismatch | Require plan re-evaluation |
| External infrastructure modification | Report drift |
| Missing resource in state | Plan creation |
| Resource removed from configuration | Consider destruction |
| Cross-workspace dependency | Reject relational dependency |
| Stale plan | Reject when base state version differs |

The implementations intentionally use simplified in-memory infrastructure models.

They do not reproduce every Terraform feature, including:

- Full HCL evaluation.
- Provider schemas.
- Dynamic blocks.
- Data source refresh semantics.
- Count and for_each expansion.
- Moved and imported resource blocks.
- Provider-specific replacement rules.
- Terraform remote backend protocols.
- Distributed state locking.
- Real cloud API operations.
- Terraform's complete dependency graph implementation.

These limitations distinguish an educational infrastructure governance model from the actual Terraform execution engine.

---

## 14. Execution and Verification

### Python

Requirements:

- Python 3.10 or later.
- Standard library only.

Execution:

`python terraform_engine.py`

Expected behavior:

- Dependency validation.
- Development workspace selection.
- Infrastructure planning.
- Resource creation.
- State persistence.
- Drift detection.
- Workspace listing.
- Automated assertions.

### JavaScript

Requirements:

- Node.js 18 or later.
- Standard library only.

Execution:

`node terraform_engine.js`

Expected behavior:

- Asynchronous infrastructure planning.
- Event-driven resource operations.
- Provisioner simulation.
- Workspace management.
- Drift reporting.
- JSON state persistence.

### C++17

Requirements:

- C++17-compatible compiler.

Compilation:

`g++ -std=c++17 -O2 -Wall -Wextra -pedantic terraform_engine.cpp -o terraform_engine`

Execution:

`./terraform_engine`

On Windows:

`terraform_engine.exe`

Expected behavior:

- Dependency sorting.
- Resource lifecycle evaluation.
- State isolation.
- Infrastructure application.
- Protected-resource handling.
- Drift detection.

### Java 17

Requirements:

- JDK 17 or later.

Compilation:

`javac TerraformEnterprise.java`

Execution:

`java TerraformEnterprise`

Expected behavior:

- Enterprise domain validation.
- Workspace isolation.
- Immutable resource definitions.
- Lifecycle policy evaluation.
- Provisioner validation.
- Deployment state management.
- Failure rollback simulation.

### PostgreSQL

Requirements:

- PostgreSQL 15 or later.
- Permission to create schemas, tables, functions, procedures and triggers.
- Availability of `gen_random_uuid()`.

Execution:

`psql -U postgres -d postgres -f terraform_governance.sql`

The script creates the `terraform_governance` schema, populates sample development and production infrastructure records, evaluates plans and produces inventory, dependency, drift and audit reports.

The sample transaction performs a database-modeled plan application. It does not provision real cloud resources.

---

## 15. Cross-Language Concept Mapping

| Terraform concept | Python | JavaScript | C++17 | Java 17 | PostgreSQL |
|---|---|---|---|---|---|
| Resource configuration | Resource | InfrastructureResource | Resource | ResourceDefinition | infrastructure_resources |
| Dependency graph | DependencyGraph | DependencyResolver | DependencyGraph | DependencyService | resource_dependencies |
| Workspace | WorkspaceManager | WorkspaceRegistry | WorkspaceManager | WorkspaceRegistry | workspaces |
| Lifecycle | Lifecycle | LifecyclePolicy | Lifecycle | LifecyclePolicy | Lifecycle columns |
| Provisioner | Provisioner | ProvisionerExecutor | Provisioner | ProvisionerService | provisioner_executions |
| Plan | Change | Change object | Change | Change record | infrastructure_plans |
| Resource state | TerraformState | Workspace state | StateResource | StateResource | infrastructure_resources |
| Drift | detect_drift | detectDrift | detectDrift | detectDrift | infrastructure_drift |
| Audit | Logging | EventEmitter | Output and exceptions | DeploymentResult | infrastructure_audit |
| Dependency validation | Topological sort | Topological sort | Topological sort | Topological sort | Recursive CTE |

---

## 16. Important Terminology

| Term | Meaning |
|---|---|
| Infrastructure as Code | Managing infrastructure through machine-readable configuration |
| HCL | HashiCorp Configuration Language |
| Provider | Integration responsible for managing an infrastructure platform |
| Resource | Infrastructure object managed through configuration |
| Data source | Read-only information retrieved from an external system |
| Module | Reusable collection of Terraform configuration |
| Root module | Module in the active working directory |
| Child module | Module called by another module |
| Backend | Mechanism for storing and managing Terraform state |
| State | Recorded relationship between configuration and infrastructure |
| Workspace | Independent Terraform state instance |
| Dependency graph | Directed representation of infrastructure dependencies |
| Implicit dependency | Dependency derived from configuration references |
| Explicit dependency | Dependency declared through `depends_on` |
| Lifecycle | Resource creation, modification, replacement and destruction behavior |
| Provisioner | Mechanism for executing commands or transferring files during resource operations |
| Plan | Proposed set of infrastructure changes |
| Apply | Execution of an infrastructure plan |
| Drift | Difference between expected and observed infrastructure |
| State locking | Protection against concurrent state modification |
| Immutable infrastructure | Infrastructure managed through replacement rather than in-place modification |
| Remote backend | Backend that stores Terraform state outside the local working directory |

The implementations distinguish configuration, dependency ordering, desired state, recorded state, observed infrastructure and resource lifecycle decisions as separate parts of infrastructure management.
