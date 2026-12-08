# Terraform Modules: Reusable Infrastructure and Module Composition

## 1. Infrastructure as Code and Terraform Modules

Terraform is an Infrastructure as Code (IaC) tool that describes infrastructure through declarative configuration.

Instead of manually creating infrastructure through cloud-provider interfaces, engineers describe the desired infrastructure state. Terraform compares that configuration with its recorded state and determines which operations are required.

A Terraform module is a collection of Terraform configuration files grouped together to represent a reusable infrastructure component.

A module can contain:

- Resource definitions.
- Input variables.
- Output values.
- Local values.
- Data sources.
- Child module declarations.
- Provider configuration requirements.
- Validation rules.
- Lifecycle configuration.

Every Terraform configuration has a root module. Additional modules can be called by the root module or by other modules.

### Root module

The root module is the working directory from which Terraform commands are executed.

It coordinates the infrastructure components required by an environment.

### Child module

A child module is called from another module using a module block.

It encapsulates a particular infrastructure responsibility, such as:

- Virtual private networks.
- Subnets.
- Compute instances.
- Database services.
- Storage infrastructure.
- Kubernetes clusters.
- Monitoring infrastructure.

A root module can compose several child modules without duplicating their internal resource definitions.

## 2. Module Directory Structure

A reusable module generally uses the following structure:

    terraform-project/
    |
    +-- main.tf
    +-- variables.tf
    +-- outputs.tf
    +-- providers.tf
    +-- versions.tf
    |
    +-- modules/
    |   |
    |   +-- network/
    |   |   +-- main.tf
    |   |   +-- variables.tf
    |   |   +-- outputs.tf
    |   |   +-- versions.tf
    |   |
    |   +-- compute/
    |       +-- main.tf
    |       +-- variables.tf
    |       +-- outputs.tf
    |       +-- versions.tf
    |
    +-- environments/
        |
        +-- development/
        +-- staging/
        +-- production/

The separation of configuration files is a convention rather than a Terraform requirement.

Terraform loads all applicable `.tf` files in a module directory as one configuration.

| File | Responsibility |
|---|---|
| `main.tf` | Main resources and module composition |
| `variables.tf` | Input definitions and validation |
| `outputs.tf` | Values exported to calling modules |
| `providers.tf` | Provider configuration and aliases |
| `versions.tf` | Terraform and provider requirements |

The root module should control composition and environment-specific settings. Child modules should implement focused infrastructure responsibilities.

## 3. Module Inputs

Input variables define the interface through which a module receives configuration.

For example, a network module may require:

- Network CIDR.
- Environment name.
- Availability zones.
- Public subnet configuration.
- Private subnet configuration.
- Resource naming prefixes.

Variables support explicit types, defaults, descriptions, sensitivity settings, and validation.

Common Terraform variable types include:

| Type | Purpose |
|---|---|
| `string` | Text values |
| `number` | Numeric values |
| `bool` | Boolean values |
| `list(string)` | Ordered collection of strings |
| `set(string)` | Unique collection of strings |
| `map(string)` | Key-value collection |
| `object({...})` | Structured data with defined attributes |
| `tuple([...])` | Ordered collection with defined element types |
| `any` | Flexible type constraint |

A good module interface exposes only the configuration that callers genuinely need.

Unnecessary inputs increase complexity and make modules harder to maintain.

### Input validation

Validation prevents invalid configuration from reaching infrastructure resources.

Typical validation rules include:

- CIDR values must follow valid network-address rules.
- Instance counts must remain within permitted limits.
- Environment names must belong to an approved set.
- Required names must not be empty.
- Security-related configuration must satisfy organizational policy.

Type constraints and validation conditions should be used together.

### Sensitive inputs

Passwords, tokens, private keys, and other confidential values require special handling.

Marking a variable as sensitive reduces its exposure in Terraform's normal output, but it does not automatically encrypt all copies of the value.

State files and deployment logs require appropriate access controls and encryption.

Where possible, use references to an external secrets-management system instead of embedding secret values in module configuration.

## 4. Module Outputs

Outputs expose selected values from a module.

A network module might expose:

- VPC identifier.
- Subnet identifiers.
- Network CIDR.
- Route-table identifiers.

A compute module might expose:

- Instance identifiers.
- Private IP addresses.
- Availability-zone information.

Outputs allow modules to communicate without requiring callers to inspect internal resources.

The distinction between an input and an output is important:

| Input | Output |
|---|---|
| Received from the caller | Returned to the caller |
| Controls module configuration | Exposes selected results |
| Defined through variables | Defined through output blocks |
| Validated before use | Evaluated from module configuration |

A child module's outputs can be accessed through its module instance in the calling module.

Sensitive outputs should be marked appropriately. Their values still require secure state and access management.

## 5. Module Composition

Module composition means constructing a larger infrastructure system by combining smaller modules.

Consider a production application requiring:

1. A network.
2. Public and private subnets.
3. Compute infrastructure.
4. A database.
5. Monitoring.

Instead of defining every resource in the root module, the root module calls reusable child modules.

The conceptual relationship is:

    Root Module
        |
        +-- Network Module
        |       |
        |       +-- VPC
        |       +-- Subnets
        |       +-- Routing
        |
        +-- Compute Module
        |       |
        |       +-- Instances
        |       +-- Security Groups
        |
        +-- Database Module
        |       |
        |       +-- Database
        |       +-- Storage
        |
        +-- Monitoring Module
                |
                +-- Metrics
                +-- Alerts

The root module coordinates the components.

Each child module retains responsibility for its own resources.

### Dependency relationships

Some infrastructure components require values produced by other components.

For example:

- Compute infrastructure requires subnet identifiers.
- A database requires network configuration.
- Monitoring requires resource identifiers.
- Application infrastructure may require database connection information.

These relationships create a dependency graph.

Terraform determines resource operation order through references and dependencies.

Acyclic dependency graphs can be processed in a valid execution order.

Circular dependencies prevent Terraform from constructing a valid dependency graph.

The Python, JavaScript, C++, and Java implementations use topological sorting to identify dependency order and detect cycles.

The SQL implementation uses recursive dependency traversal to identify circular module relationships.

### Implicit and explicit dependencies

An implicit dependency exists when one resource or module references an output from another.

An explicit dependency can be declared using `depends_on` when the relationship is not adequately represented through direct references.

Implicit dependencies are generally preferable because they describe the actual data relationship.

Explicit dependencies should be reserved for operational ordering requirements that Terraform cannot infer from expressions.

## 6. Module Abstraction

Abstraction hides implementation details behind a controlled interface.

A network module should expose network configuration and useful outputs without requiring every caller to understand its internal resource definitions.

A compute module should expose compute requirements without forcing callers to manage every internal resource attribute.

Good module abstraction has four properties:

**Encapsulation**

Internal resource definitions remain inside the module.

**Interface clarity**

Inputs and outputs represent the module's public contract.

**Low coupling**

A module should avoid unnecessary dependencies on unrelated infrastructure components.

**Focused responsibility**

A module should implement a coherent infrastructure capability.

Excessively large modules are difficult to reuse because they combine unrelated responsibilities.

Excessively small modules can also create unnecessary complexity through too many interfaces and dependencies.

The appropriate module boundary follows the infrastructure responsibility and its expected reuse.

## 7. Module Versioning

Reusable modules require version management because changes to their interfaces or infrastructure behavior can affect multiple environments.

Semantic versioning uses three numerical components:

    MAJOR.MINOR.PATCH

| Version component | Typical meaning |
|---|---|
| Major | Breaking interface or behavior changes |
| Minor | Backward-compatible functionality |
| Patch | Backward-compatible corrections |

For example:

- `1.2.0`: Initial implementation of a minor feature.
- `1.2.1`: Compatible correction.
- `2.0.0`: Breaking interface change.

Terraform supports module version constraints for modules obtained from supported registries and versioned sources.

Common constraint operators include:

| Operator | Meaning |
|---|---|
| `=` | Exact version |
| `>=` | Minimum version |
| `<=` | Maximum version |
| `~>` | Pessimistic version constraint |

The pessimistic constraint limits acceptable upgrades according to the specified version precision.

Version constraints should be selected according to compatibility requirements.

Production infrastructure should use controlled, reviewed module upgrades rather than accepting untested changes automatically.

A published module version should be treated as immutable. Changes should be released under a new version.

## 8. Terraform Module Sources

Terraform modules can be obtained from different sources.

| Source | Usage |
|---|---|
| Local directory | Internal reusable modules |
| Terraform Registry | Published public or private modules |
| Git repository | Version-controlled modules |
| Cloud storage | Supported remote module packages |

Local modules are useful during development and for repositories containing several closely related components.

Registry modules provide a reusable distribution mechanism.

Git-based modules support version selection and repository-based ownership.

Remote module sources require controlled access, version management, and supply-chain validation.

The source of a module should be explicit and reproducible.

## 9. Module Lifecycle

A reusable infrastructure module generally passes through these stages:

    Design
      |
      v
    Define Inputs and Outputs
      |
      v
    Implement Resources
      |
      v
    Validate Configuration
      |
      v
    Test Module
      |
      v
    Version and Publish
      |
      v
    Consume from Root Module
      |
      v
    Generate Infrastructure Plan
      |
      v
    Review and Approve
      |
      v
    Apply Infrastructure Changes
      |
      v
    Monitor and Maintain

The lifecycle distinguishes module development from infrastructure deployment.

Publishing a module makes a reusable implementation available. It does not itself create infrastructure.

Calling a module includes it in a Terraform configuration.

Planning determines the proposed infrastructure changes.

Applying executes the approved configuration changes through the relevant provider.

## 10. Terraform Plan and State

Terraform uses a state file to maintain its understanding of managed infrastructure.

State associates Terraform resource addresses with real infrastructure objects and their recorded attributes.

A module resource address commonly includes the module instance name.

For example:

    module.network.aws_vpc.main

A nested module address may contain several module components.

State supports comparison between the recorded infrastructure and the desired configuration.

A plan identifies operations such as:

| Action | Meaning |
|---|---|
| Create | Create a resource |
| Update | Modify an existing resource |
| Replace | Destroy and recreate a resource |
| Delete | Remove a managed resource |
| No change | Existing configuration matches the desired configuration |

A module change does not necessarily mean every resource inside that module will be recreated.

Terraform evaluates individual resources and their attributes.

Some attribute changes can be performed in place. Others require replacement, depending on the resource provider's behavior.

The sample programs model these differences using mutable and immutable fields.

These simplified models demonstrate planning concepts but do not reproduce Terraform's complete provider-specific lifecycle engine.

### State management

Production state requires:

- Controlled access.
- Encryption at rest.
- Secure state storage.
- State locking where supported.
- Backup and recovery.
- Restricted access to sensitive outputs.
- Controlled handling of state migrations.

State should not be manually edited as an ordinary configuration file.

## 11. Python Implementation

The Python program models a reusable infrastructure registry and module-composition workflow.

### Domain classes

| Class | Responsibility |
|---|---|
| `Variable` | Defines and validates module inputs |
| `Output` | Describes exported module values |
| `Resource` | Represents infrastructure resources |
| `Module` | Defines a reusable module |
| `ModuleInstance` | Represents a configured module call |
| `ModuleRegistry` | Stores reusable module definitions |
| `InfrastructureProject` | Coordinates module composition and deployment |
| `VersionConstraint` | Evaluates semantic version constraints |

### Execution workflow

The program:

1. Registers network and compute modules.
2. Creates a network module instance.
3. Creates a compute module instance.
4. Establishes their dependency.
5. Resolves execution order.
6. Validates inputs.
7. Builds the desired resource configuration.
8. Generates resource changes.
9. Applies an approved plan.
10. Generates a second plan to verify the resulting state.

The second plan should contain no changes.

### Important design decisions

Dataclasses provide explicit domain structures.

Enums prevent inconsistent action names.

Dictionaries provide efficient module and resource lookup.

Sets identify unknown variables and compare immutable fields.

A queue-based topological sort provides dependency ordering.

The implementation rejects missing dependencies and circular relationships.

The `apply` method requires explicit approval before modifying its simulated state.

Sensitive output definitions are redacted.

The implementation uses an in-memory state model rather than communicating with a cloud provider.

## 12. JavaScript Implementation

The JavaScript implementation emphasizes event-driven infrastructure planning.

### Main components

| Component | Responsibility |
|---|---|
| `ModuleDefinition` | Defines module interfaces and resources |
| `ModuleRegistry` | Resolves compatible module versions |
| `ModuleInstance` | Stores module-specific configuration |
| `InfrastructurePlanner` | Builds dependency order and resource plans |
| `EventEmitter` | Publishes infrastructure lifecycle events |

### Event-driven behavior

The planner emits events for:

- Module registration.
- Plan creation.
- Resource processing.
- Deployment failure.
- Deployment completion.

Consumers can subscribe to these events to integrate planning with monitoring, reporting, or deployment orchestration.

The implementation uses asynchronous execution to model resource processing.

A deployment constructs a separate state map and publishes it only after successful processing.

A simulated failure does not publish the partially constructed state.

This illustrates an important state-management principle: an incomplete operation should not be reported as a completed deployment.

### Version resolution

The module registry selects the highest compatible registered version.

Version comparisons operate on semantic version components rather than lexical string ordering.

The implementation supports exact, minimum-version, and pessimistic constraints.

### Security and validation

The implementation validates:

- Module names.
- Input types.
- Required variables.
- Allowed values.
- Dependency existence.
- Resource addresses.
- Deployment approval.
- Change limits.
- Deletion restrictions.

SHA-256 fingerprints are used to compare desired resource configurations with recorded configurations.

These fingerprints are configuration identifiers, not proof that a cloud resource has the expected real-world state.

## 13. C++17 Implementation

The C++17 program implements a repository-oriented infrastructure governance engine.

### Domain structures

The implementation uses:

- `Variable` for typed input definitions.
- `Resource` for infrastructure resource descriptions.
- `Module` for reusable module definitions.
- `ModuleInstance` for module calls.
- `ResourceState` for recorded infrastructure state.
- `Change` for planned infrastructure operations.

The `ModuleRegistry` provides controlled access to registered modules.

The `GovernanceEngine` manages dependency resolution, input validation, desired-state generation, planning, and application.

### Dependency algorithm

The implementation uses Kahn's topological sorting algorithm.

Its complexity is:

- Time: \(O(V+E)\).
- Space: \(O(V+E)\).

Here, \(V\) represents module instances and \(E\) represents dependency relationships.

A priority queue provides deterministic ordering among independent modules.

### Resource comparison

The engine compares desired resources against current state.

A missing resource produces a creation operation.

An unchanged resource produces a no-change operation.

A changed mutable attribute produces an update.

A changed immutable attribute produces a replacement.

Resources removed from the desired configuration produce deletion operations.

The sample governance policy rejects deletions.

### State management

The engine constructs a separate desired state and validates the complete plan before publishing it.

This prevents validation failures from producing partially updated simulated state.

The implementation uses standard-library containers and does not require external dependencies.

## 14. Java 17 Implementation

The Java program presents an enterprise-oriented module management model.

### Domain modeling

Java records represent immutable data structures:

- `InputDefinition`.
- `OutputDefinition`.
- `ResourceDefinition`.
- `ModuleInstance`.
- `ResourceState`.
- `PlannedChange`.
- `DeploymentRecord`.

The implementation uses separate classes for the module repository, repository configuration, merge policy, and infrastructure service.

### Module repository

The repository supports multiple versions of a logical module.

It resolves a compatible module version based on a minimum version requirement.

Version comparisons use numerical semantic-version components.

### Policy evaluation

The `MergePolicy` class evaluates:

- Deployment approval.
- Environment authorization.
- Maximum permitted changes.
- Resource deletion restrictions.

Policy evaluation is separated from resource planning.

This separation allows deployment rules to change without rewriting module definitions.

### Deployment state transitions

The deployment model distinguishes:

- Planned.
- Approved.
- Applying.
- Completed.
- Failed.
- Rejected.

The sample deployment service records approved and completed states.

It builds a replacement state before publishing the deployment result.

### Sensitive output handling

The output inventory identifies sensitive outputs and redacts their displayed values.

The sample does not retrieve or expose actual cloud credentials.

## 15. PostgreSQL Implementation

The SQL script models a relational infrastructure module registry and deployment workflow.

### Database entities

| Table | Purpose |
|---|---|
| `modules` | Logical module definitions |
| `module_versions` | Version-specific module implementations |
| `module_inputs` | Input variable definitions |
| `module_outputs` | Exported module values |
| `module_dependencies` | Relationships between module versions |
| `repositories` | Infrastructure repositories |
| `branches` | Repository branches |
| `environments` | Deployment environments and policies |
| `module_instances` | Configured module calls |
| `instance_inputs` | Input values for module instances |
| `deployments` | Deployment execution records |
| `resource_changes` | Planned resource operations |

The schema separates logical module identity from version-specific definitions.

This supports multiple published versions without treating them as different logical modules.

### Relational integrity

Primary keys identify records.

Foreign keys enforce relationships between modules, versions, dependencies, repositories, environments, and deployments.

Unique constraints prevent duplicate module versions and duplicate module instances within the same repository branch.

Check constraints enforce basic naming, version, checksum, and deployment-state requirements.

Indexes support common retrieval operations, particularly module version resolution, dependency lookup, deployment reporting, and resource-change retrieval.

### Input validation

The `validate_module_input` function checks JSONB values against the declared data type and allowed-value rules.

The `validate_instance_inputs` function checks whether required inputs are present and whether supplied values satisfy their definitions.

Sensitive inputs are represented through external secret references instead of plaintext values.

The SQL validation mechanism demonstrates type and allowed-value checking. A complete production implementation would also require stronger domain-specific validation, such as CIDR parsing and numeric boundary enforcement.

### Dependency validation

The `validate_dependency_graph` function uses a recursive common table expression.

It tracks visited module versions and detects a repeated node in the dependency path.

The dependency trigger invokes this validation when dependency relationships are inserted or updated.

This prevents new dependency relationships from introducing cycles.

### Deployment governance

The deployment workflow separates:

1. Planning.
2. Approval.
3. Eligibility evaluation.
4. Processing.
5. Completion.

The `approve_deployment` procedure records approval.

The `check_deployment_eligibility` function checks approval, change limits, deletion policy, and deployment state.

The `process_deployment` procedure performs the workflow transition.

The database records the deployment decision and resource changes. Actual infrastructure provisioning must be performed by an external provider integration or execution service.

### Reporting

The `module_catalog` view provides module-version metadata and interface counts.

The `deployment_report` view aggregates deployment activity and resource actions.

Additional queries demonstrate:

- Dependency retrieval.
- Input validation.
- Deployment eligibility.
- Resource-action aggregation.
- Module reuse measurement.
- Sensitive output inventory.

## 16. Module Testing and Quality Controls

Reusable infrastructure modules require validation before publication and deployment.

Testing should cover the module interface, resource configuration, dependency relationships, and actual infrastructure behavior.

| Testing category | Objective |
|---|---|
| Syntax validation | Detect invalid Terraform configuration |
| Formatting | Maintain consistent configuration structure |
| Input validation | Reject unsupported values |
| Static analysis | Identify configuration risks |
| Module testing | Verify module behavior |
| Integration testing | Verify interactions between modules |
| Plan review | Inspect proposed infrastructure changes |
| Deployment testing | Verify actual provider behavior |

Module interfaces should be tested with:

- Valid input values.
- Missing required values.
- Invalid data types.
- Boundary values.
- Unsupported environment names.
- Invalid dependency relationships.
- Incompatible module versions.

Integration tests should verify that outputs from one module can be used correctly by dependent modules.

Production deployment should use an approved plan and a controlled execution process.

## 17. Security Considerations

Module reuse can improve consistency, but a reusable module can also distribute an insecure configuration across many environments.

Important controls include:

**Source integrity**

Use trusted module sources and controlled version references.

**Access management**

Restrict who can publish, modify, and consume private modules.

**Secret handling**

Avoid embedding credentials in configuration, source repositories, outputs, or unprotected state.

**Provider permissions**

Grant providers only the permissions needed to manage their intended resources.

**Network security**

Apply explicit security-group, routing, and access-control requirements.

**Version governance**

Review module changes before upgrading production environments.

**State protection**

Use encrypted remote state, access controls, and locking where supported.

**Supply-chain controls**

Inspect external module dependencies and their provider requirements.

**Deployment approval**

Require appropriate authorization for sensitive environments.

Module abstraction should not conceal security-critical configuration from reviewers.

## 18. Performance and Scalability

Module architecture affects configuration complexity and operational maintainability.

Performance depends on more than the number of modules.

Relevant factors include:

- Number of managed resources.
- Dependency graph depth.
- Provider API latency.
- Resource parallelism.
- Data-source evaluation.
- State size.
- Remote state access.
- Provider rate limits.

A deeply nested module architecture can make debugging difficult.

Large modules can increase the scope of changes and make reuse less flexible.

A module should be sufficiently focused to support independent testing and controlled upgrades.

Parallel execution is possible when dependencies allow independent operations, but provider limits and shared infrastructure constraints must be considered.

The topological sorting implementations demonstrate dependency ordering, not Terraform's complete parallel scheduling behavior.

## 19. Limitations of the Demonstration Programs

The four application programs implement educational infrastructure models rather than complete Terraform-compatible engines.

They do not implement:

- HCL parsing.
- Terraform provider plugins.
- Cloud API provisioning.
- Real Terraform state serialization.
- Remote backend locking.
- Terraform expression evaluation.
- Data-source refresh.
- Provider-specific lifecycle rules.
- Terraform's complete dependency graph.
- Actual infrastructure drift detection.
- Automatic rollback of real cloud resources.

The SQL implementation models module metadata, dependencies, input validation, deployment decisions, and resource-change records.

It does not execute Terraform or communicate with cloud providers.

The models are intended to explain reusable infrastructure design, module interfaces, dependency management, versioning, state comparison, and deployment governance.

## 20. Technical Distinctions

The following concepts represent separate parts of reusable infrastructure engineering.

| Concept | Technical responsibility |
|---|---|
| Module | Encapsulates reusable infrastructure configuration |
| Root module | Coordinates an infrastructure configuration |
| Child module | Implements a reusable infrastructure component |
| Input variable | Accepts caller-provided configuration |
| Output | Exposes selected module results |
| Module composition | Combines modules into a larger system |
| Dependency | Defines required relationships and execution ordering |
| Version constraint | Controls compatible module versions |
| State | Records Terraform's managed infrastructure information |
| Plan | Describes proposed infrastructure changes |
| Apply | Executes planned infrastructure operations |
| Module registry | Distributes and manages reusable module versions |
| Validation | Enforces configuration requirements |
| Abstraction | Separates public interfaces from internal implementation |

A reusable Terraform module is therefore more than a collection of resource declarations. It is a versioned infrastructure component with defined interfaces, dependencies, validation rules, and operational responsibilities.
