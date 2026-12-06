# Terraform Fundamentals

## 1. Infrastructure as Code

Terraform is an infrastructure-as-code tool used to define, provision, update, and manage infrastructure through declarative configuration.

Instead of manually creating infrastructure through cloud consoles, an engineer describes the required infrastructure in configuration files. Terraform compares the declared configuration with its recorded state and the available infrastructure information to determine the operations required.

Terraform uses HashiCorp Configuration Language (HCL) for its configuration files.

A typical Terraform project contains:

| File | Purpose |
|---|---|
| `main.tf` | Provider and resource declarations |
| `variables.tf` | Input variable declarations |
| `outputs.tf` | Output declarations |
| `terraform.tfvars` | Variable values |
| `versions.tf` | Terraform and provider version constraints |
| `terraform.tfstate` | Recorded infrastructure state |
| `.terraform.lock.hcl` | Selected provider dependency versions |

The Python, JavaScript, C++17, Java 17, and PostgreSQL implementations in this project model the central Terraform execution concepts.

They are educational workflow implementations rather than replacements for the Terraform CLI or its native state engine.

## 2. Terraform Architecture

Terraform configuration is organized around providers, resources, variables, outputs, dependencies, and state.

### Providers

A provider is a plugin that allows Terraform to communicate with an infrastructure platform or service.

Examples include:

- AWS
- Microsoft Azure
- Google Cloud
- Kubernetes
- GitHub

A provider defines the resource types and data sources that Terraform can manage.

An AWS provider configuration may specify a region and version constraint.

The provider is responsible for translating Terraform operations into requests to the underlying infrastructure API.

Provider configuration does not itself create infrastructure.

### Resources

A resource represents an infrastructure object managed through a provider.

Examples include:

- Virtual private clouds
- Subnets
- Virtual machines
- Storage buckets
- Databases
- Security groups

Each resource has a resource type, a local name, and configuration attributes.

A resource declaration expresses the desired configuration, not necessarily the current state of the infrastructure.

Terraform determines whether the resource needs to be created, updated, replaced, or destroyed.

### Variables

Input variables make configuration reusable.

Common variable types include:

| Type | Example |
|---|---|
| String | `"development"` |
| Number | `2` |
| Boolean | `true` |
| List | `["web", "database"]` |
| Map | `{ environment = "production" } |
| Object | Structured configuration |

Variables can have:

- Default values
- Descriptions
- Type constraints
- Validation conditions
- Sensitive-value declarations

The implementations validate environment names, instance types, and instance counts.

A variable's sensitive declaration controls how Terraform handles its presentation. It does not automatically encrypt every copy of that value in state files or logs.

### Outputs

Outputs expose selected values from managed infrastructure.

Examples include:

- Public IP addresses
- Resource identifiers
- Database endpoints
- Storage bucket names
- Network identifiers

Outputs are useful when one Terraform configuration needs to expose information to another configuration or to an operator.

Sensitive outputs require careful handling because output values can also be recorded in state.

## 3. Terraform Configuration Workflow

The central execution sequence is:

Configuration
    |
    v
Initialization
    |
    v
Validation
    |
    v
Planning
    |
    v
Approval of the plan
    |
    v
Application
    |
    v
State update
    |
    v
Outputs and verification

### Initialization

The `terraform init` command initializes a working directory.

It performs operations such as:

- Installing required providers
- Resolving provider dependencies
- Preparing the backend
- Creating the `.terraform` working directory
- Creating or updating the provider lock file

Initialization does not normally provision the declared infrastructure.

The provider lock file records selected provider versions and checksums. It helps maintain consistent provider installation across environments.

### Validation

The `terraform validate` command checks whether the configuration is syntactically valid and internally consistent.

It can detect:

- Invalid configuration syntax
- Incorrect argument types
- Unsupported resource arguments
- Invalid references
- Configuration structure errors

Validation does not establish that cloud infrastructure can successfully be created.

A configuration can pass validation but fail during planning or application because of permissions, unavailable services, quotas, or invalid remote configuration.

### Planning

The `terraform plan` command compares configuration with the information available from the state and provider refresh process.

It produces a proposed set of infrastructure operations.

Common actions include:

| Symbol | Meaning |
|---|---|
| `+` | Create |
| `~` | Update |
| `-` | Destroy |
| `-/+` | Destroy and recreate |
| No action | No change |

Planning is important because it allows infrastructure changes to be examined before execution.

A saved plan can be created with `terraform plan -out=deployment.tfplan`.

Saved plans can contain sensitive information and must be protected.

### Applying

The `terraform apply` command executes the proposed operations.

For a saved plan, the corresponding plan file can be supplied to apply the reviewed changes.

Terraform coordinates resource operations according to their dependencies.

If a resource depends on another resource, Terraform normally creates the dependency first.

For example:

VPC
 |
 v
Subnet
 |
 v
Compute Instance

When destroying resources, dependent resources must generally be destroyed before their dependencies.

Application can fail because of:

- Invalid cloud credentials
- Insufficient permissions
- Resource quotas
- Network failures
- Provider API errors
- Configuration conflicts
- Resource dependencies

A failed apply does not guarantee that the remote infrastructure has returned to its previous condition. Successfully completed remote operations can remain in place.

The state must therefore be inspected before another execution.

### Destruction

The `terraform destroy` command removes managed resources according to the configuration and state.

Destruction is a potentially irreversible operation.

Resources with lifecycle protection, such as `prevent_destroy`, can be protected against planned deletion.

Protection settings must be reviewed carefully because they are not a substitute for backups, authorization controls, or recovery procedures.

## 4. Resource Dependencies

Terraform uses a dependency graph to determine resource execution order.

Dependencies can be established through references between resource attributes or through explicit `depends_on` declarations.

Consider a web application:

1. A virtual private cloud provides the network.
2. A subnet belongs to the virtual private cloud.
3. A virtual machine is connected to the subnet.
4. An output exposes the virtual machine's public IP address.

The dependency graph is:

VPC
 |
 v
Subnet
 |
 v
Web Instance
 |
 v
Public IP Output

Terraform can execute independent operations concurrently when dependencies permit it.

The dependency graph is therefore more important than the order in which resource declarations appear in a configuration file.

The Python, C++17, and Java 17 implementations use topological sorting to determine a valid execution order.

The JavaScript implementation uses a `Map` for resource lookup and a depth-first traversal with `Set` collections for cycle detection.

All implementations reject missing dependencies and circular references.

## 5. Terraform State Management

State is one of the most important components of Terraform.

Terraform state records the relationship between configuration resources and the infrastructure objects Terraform manages.

It allows Terraform to determine which infrastructure objects correspond to declared resources.

State supports:

- Resource identification
- Attribute tracking
- Dependency information
- Planning
- Change detection
- Output evaluation
- Resource lifecycle management

### Local state

By default, Terraform can maintain state in a local `terraform.tfstate` file.

Local state is useful for individual experiments and small learning projects.

It introduces risks when multiple people or automation processes operate on the same infrastructure.

### Remote state

For shared infrastructure, a remote backend is generally preferable.

Remote state can provide:

- Centralized state storage
- Access control
- State locking, where supported
- Collaboration
- Recovery mechanisms
- Version history, depending on the backend

The remote backend must be configured and secured separately from the infrastructure resources it manages.

### State serial and lineage

Terraform state contains metadata used to identify state history and versions.

Two important concepts are:

- Lineage: Identifies the history of a state.
- Serial: Tracks successive state versions.

These mechanisms help distinguish different state histories and prevent certain incorrect state operations.

### State security

State files can contain sensitive values even when configuration variables and outputs are marked sensitive.

Important controls include:

- Restricting access to state storage
- Encrypting state at rest
- Protecting network transfers
- Avoiding state files in public repositories
- Limiting access to saved plan files
- Maintaining recovery copies
- Using appropriate backend permissions

The demonstration state implementations use simplified JSON or text representations. They do not implement Terraform's complete native state format.

## 6. Terraform Execution Commands

| Command | Function |
|---|---|
| `terraform version` | Displays the installed Terraform version |
| `terraform init` | Initializes the working directory |
| `terraform fmt` | Formats configuration files |
| `terraform validate` | Validates configuration |
| `terraform providers` | Displays provider requirements |
| `terraform plan` | Generates a proposed execution plan |
| `terraform apply` | Executes infrastructure changes |
| `terraform show` | Displays state or plan information |
| `terraform output` | Displays declared outputs |
| `terraform state list` | Lists resources recorded in state |
| `terraform state show` | Displays details of a state resource |
| `terraform refresh` | Not a standalone command in current Terraform workflows; use planning and refresh options to update state information |
| `terraform destroy` | Destroys managed infrastructure |

Terraform commands have distinct purposes.

Initialization prepares the working environment. Validation checks configuration. Planning calculates proposed changes. Application performs the operations. State commands inspect or manage recorded infrastructure information.

## 7. Python Implementation

The Python program implements a repository-independent Terraform workflow simulator.

### Main components

| Component | Responsibility |
|---|---|
| `Provider` | Stores provider configuration |
| `Variable` | Stores and validates input values |
| `Resource` | Represents an infrastructure resource |
| `ResourceGraph` logic | Determines resource dependencies |
| `TerraformState` | Loads and saves state |
| `Infrastructure` | Simulates remote resources |
| `TerraformProject` | Coordinates execution |

### Dependency ordering

The dependency ordering algorithm uses depth-first traversal.

It maintains:

- A visited set
- An active recursion set
- An ordered resource list

The active set detects cycles.

The resulting order ensures that dependencies are processed before dependent resources.

For VPC, subnet, and web instance resources, the resulting order is:

1. `aws_vpc.main`
2. `aws_subnet.public`
3. `aws_instance.web`

### State persistence

The state manager stores resource attributes in JSON.

It writes a temporary file before replacing the existing state file.

This reduces the risk of leaving a partially written state file after a local write failure.

The simulator does not implement remote locking or the complete Terraform state protocol.

### Drift detection

The `refresh()` method compares recorded state with the simulated infrastructure.

It distinguishes:

- Resources missing from infrastructure
- Resources with changed attributes

The demonstration externally modifies the instance type and then identifies the difference.

## 8. JavaScript Implementation

The JavaScript program models an event-driven execution system using Node.js.

### Main components

| Component | Responsibility |
|---|---|
| `ProviderRegistry` | Registers provider configurations |
| `VariableStore` | Validates and stores variables |
| `ResourceGraph` | Maintains resource dependencies |
| `StateManager` | Persists state |
| `ProviderSimulator` | Simulates asynchronous provider operations |
| `TerraformEngine` | Coordinates execution |

### Event-driven execution

The engine extends Node.js `EventEmitter`.

It emits events for:

- Initialization
- Planning
- Resource execution
- Successful application
- Execution failures
- Outputs
- Destruction

This design separates infrastructure operations from monitoring and reporting.

### Asynchronous operations

The provider simulator uses asynchronous execution.

This represents the fact that real infrastructure providers communicate with remote APIs, where requests can have variable response times.

The state manager uses Node.js filesystem promises.

The implementation uses atomic file replacement for local state persistence.

### Failure handling

The engine records snapshots before executing a plan.

The simulator restores its in-memory state after a simulated failure.

This is a simulation feature. It must not be interpreted as a guarantee that remote cloud resources can be rolled back automatically.

## 9. C++17 Implementation

The C++17 program focuses on dependency processing and infrastructure governance.

### Domain model

The implementation uses:

- `Provider`
- `Variable`
- `Resource`
- `Change`
- `ResourceGraph`
- `StateStore`
- `Infrastructure`
- `TerraformEngine`

STL maps provide efficient resource and attribute lookup.

Sets track dependency traversal.

Vectors maintain execution ordering and plan changes.

### Planning algorithm

The planning engine compares desired resource attributes against recorded state.

It produces four possible operations:

- Create
- Update
- Delete
- No change

The program separately tracks simulated infrastructure and recorded state.

This distinction is essential because the desired configuration, actual infrastructure, and recorded state are not identical concepts.

### Destruction protection

The resource model includes `preventDestroy`.

The engine rejects deletion when the resource is protected.

This demonstrates how a lifecycle rule can prevent an otherwise valid destruction operation.

### State persistence

The implementation writes a simplified state representation to a local file.

It uses a temporary file followed by a rename operation.

This is not compatible with Terraform's native state format and is intended only for the demonstration.

## 10. Java 17 Implementation

The Java implementation represents an enterprise-oriented infrastructure management service.

It uses Java records, interfaces, generics, collections, and service classes.

### Enterprise components

| Component | Responsibility |
|---|---|
| `ProviderRegistry` | Provider registration |
| `VariableCatalog` | Variable validation |
| `DependencyGraph` | Resource dependency management |
| `ResourceExecutor` | Infrastructure execution contract |
| `InfrastructureSimulator` | Provider execution simulation |
| `StateRepository` | State storage |
| `PlanService` | Change calculation |
| `GovernanceService` | Execution coordination |

### Immutable domain objects

Java records represent provider configuration, variables, resource specifications, planned changes, and drift results.

Immutable attribute and dependency collections reduce unintended modification of resource definitions.

### State locking

The governance service uses a local lock file to prevent overlapping operations within the same working environment.

This is a simplified concurrency mechanism.

Production deployments require backend-supported state locking and appropriate coordination across multiple workers.

### Execution boundaries

The implementation separates planning, execution, state management, and governance.

This separation allows provider implementations and state repositories to be replaced without requiring the entire workflow to be rewritten.

## 11. PostgreSQL Implementation

The PostgreSQL script models infrastructure configuration and execution as relational data.

It creates the `terraform_lab` schema.

### Relational model

The main relationships are:

Providers
    |
    v
Projects
    |
    +---- Project Variables
    |
    +---- Resource Definitions
    |           |
    |           +---- Resource Dependencies
    |           |
    |           +---- Resource State
    |           |
    |           +---- Drift Events
    |
    +---- Execution Runs
    |           |
    |           +---- Plan Changes
    |
    +---- Infrastructure Outputs

### Database tables

| Table | Purpose |
|---|---|
| `providers` | Provider registration |
| `projects` | Infrastructure projects |
| `project_variables` | Input variables |
| `resource_definitions` | Desired infrastructure |
| `resource_dependencies` | Resource relationships |
| `execution_runs` | Execution history |
| `plan_changes` | Proposed operations |
| `resource_state` | Recorded infrastructure state |
| `infrastructure_outputs` | Exposed values |
| `drift_events` | Detected infrastructure differences |

### Constraints

Primary keys identify individual records.

Foreign keys enforce relationships between projects, providers, resources, and execution runs.

Unique constraints prevent duplicate provider names, project names, and resource addresses within a project.

Check constraints restrict valid environments, execution statuses, variable types, and infrastructure actions.

Triggers enforce selected lifecycle and dependency rules.

### Functions

`calculate_resource_count()` returns the number of resources configured for a project.

`generate_execution_plan()` compares desired attributes with recorded state and inserts the proposed changes.

`record_resource_change()` applies a resource operation to the demonstration state model.

### Procedures

`apply_execution_run()` executes the planned database state changes within a transaction.

`destroy_project_resources()` demonstrates project-level destruction protection.

The destruction procedure uses reverse resource identifier ordering for demonstration. A production implementation must calculate reverse topological dependency order.

### Views

`v_resource_state` combines desired resource configuration with recorded state.

`v_run_summary` provides execution reporting and aggregates create, update, and delete operations.

### Transaction handling

The SQL implementation uses database transactions to maintain consistency between execution records and state records.

The database transaction does not make actual remote cloud operations transactional. A production system needs an execution journal, retries, reconciliation, and recovery procedures for partial provider failures.

## 12. Terraform State, Desired Configuration, and Actual Infrastructure

Three separate representations must be understood.

| Representation | Meaning |
|---|---|
| Configuration | Infrastructure that should exist |
| State | Infrastructure information recorded by Terraform |
| Actual infrastructure | Resources currently existing in the provider |

Consider a compute instance configured with `t3.micro`.

The recorded state also contains `t3.micro`.

An administrator manually changes the remote instance to `t3.small`.

The resulting condition is:

| Representation | Instance type |
|---|---|
| Configuration | `t3.micro` |
| Recorded state | `t3.micro` |
| Actual infrastructure | `t3.small` |

This is infrastructure drift.

Terraform can detect differences during planning and refresh operations.

The resulting plan depends on the resource provider's behavior, configuration, and lifecycle rules.

A normal corrective plan may propose returning the infrastructure to the declared configuration.

Not every external change requires replacement. Some resource attributes can be updated in place, while others require replacement.

## 13. Practical Infrastructure Scenario

Consider a development web application deployed in an AWS region.

The application requires:

- One virtual private cloud
- One public subnet
- Two compute instances
- A storage bucket for audit records

The Terraform configuration defines the desired resources.

The AWS provider manages the remote infrastructure.

Input variables control the environment, instance type, and instance count.

Resource references establish dependencies.

Terraform initializes the provider, validates configuration, calculates the plan, and applies the proposed operations.

After successful execution, outputs expose relevant infrastructure identifiers.

The state records the managed resources.

If an administrator changes an instance manually, the next planning operation can identify the drift.

If the configuration changes from two instances to three, Terraform calculates the required infrastructure changes.

When the environment is no longer required, a destruction plan identifies the managed resources that can be removed.

The audit storage resource can be protected with `prevent_destroy`.

## 14. Important Engineering Limitations

The five source implementations are simplified workflow simulators.

They deliberately model Terraform concepts without implementing the full Terraform runtime.

The following differences are important:

| Feature | Demonstration | Production Terraform |
|---|---|---|
| Configuration | Programmatic resource definitions | HCL configuration |
| Provider | Simulated registry | Installed provider plugins |
| API calls | Local simulation | Actual provider API requests |
| Planning | Attribute comparison | Terraform planning engine |
| State | Simplified JSON or text | Native Terraform state format |
| Backend | Local files or database | Configured Terraform backend |
| Locking | Simplified local mechanisms | Backend-supported locking |
| Dependency graph | Explicit graph algorithms | Terraform dependency graph |
| Drift | Simulated external changes | Provider refresh and planning |
| Recovery | In-memory snapshots | State recovery and infrastructure reconciliation |

The PostgreSQL schema is an operational record model, not a replacement for Terraform state.

The C++ and Java state formats are also educational representations rather than compatible Terraform state files.

The JavaScript and Python simulators use simplified execution semantics.

These limitations matter when moving from infrastructure learning exercises to real cloud deployments.

## 15. Security and Operational Controls

Infrastructure management requires strict access controls.

Important security considerations include:

- Use least-privilege provider credentials.
- Avoid embedding cloud credentials in source files.
- Store secrets in an appropriate secret-management system.
- Restrict access to state files and saved plans.
- Encrypt remote state storage.
- Use state locking for shared environments.
- Pin and review provider versions.
- Review plans before applying production changes.
- Protect critical resources against accidental destruction.
- Keep execution logs and audit records.
- Separate development, staging, and production environments.
- Avoid exposing sensitive outputs.
- Validate infrastructure changes through automated checks.

A successful Terraform apply indicates that the requested operations completed according to the Terraform execution result. It does not independently establish that the deployed application is secure, available, or functioning correctly.

The infrastructure lifecycle must therefore include post-deployment verification and operational monitoring.
