# ConfigMaps and Secrets Management

## 1. Introduction

ConfigMaps and Secrets are configuration-management resources used in Kubernetes-based application environments. They separate application configuration from application source code and container images.

A ConfigMap stores non-sensitive configuration information. A Secret stores sensitive information such as passwords, API tokens, database credentials, private keys, and certificates.

The separation allows application configuration to change independently of application builds while providing different handling requirements for confidential information.

The implementations in this project demonstrate configuration management through Python, JavaScript, C++17, Java 17, and PostgreSQL.

The examples use an application called `payment-service`, deployed in a production namespace.

## 2. Core Concepts

### 2.1 ConfigMaps

A ConfigMap is a Kubernetes API resource that stores non-confidential configuration data as key-value pairs.

Example configuration:

| Key | Value |
|---|---|
| APP_NAME | payment-service |
| APP_PORT | 8080 |
| LOG_LEVEL | INFO |
| DATABASE_HOST | postgres.internal |
| CACHE_HOST | redis.internal |

Typical uses include:

- Application names and service identifiers.
- Database hostnames and ports.
- Logging levels.
- Feature flags.
- External service endpoints.
- Application-specific operating parameters.

ConfigMaps should not contain passwords, private keys, authentication tokens, or other confidential information.

### 2.2 Secrets

A Kubernetes Secret stores sensitive information separately from ordinary application configuration.

Typical examples include:

| Key | Purpose |
|---|---|
| DATABASE_USERNAME | Database authentication |
| DATABASE_PASSWORD | Database password |
| API_TOKEN | External service authentication |
| TLS_CERTIFICATE | Transport security certificate |
| PRIVATE_KEY | Cryptographic authentication |

Secrets provide a separate resource type and access-control boundary. They should not be interpreted as automatically encrypted application data.

Kubernetes Secret values are represented using Base64 encoding in their standard API representation. Base64 is an encoding mechanism, not encryption.

Confidentiality requires appropriate encryption at rest, access restrictions, transport protection, key management, and controlled application access.

### 2.3 Fundamental Distinction

| Property | ConfigMap | Secret |
|---|---|---|
| Primary purpose | Non-sensitive configuration | Sensitive configuration |
| Typical data | Hostnames, ports, flags | Passwords, tokens, keys |
| Kubernetes resource type | ConfigMap | Secret |
| Confidentiality requirement | Ordinary configuration controls | Stronger access restrictions |
| Recommended exposure | Application configuration | Restricted application access |
| Version management | Application-controlled | Application-controlled |
| Encryption requirement | Depends on sensitivity | Strongly recommended |

The resource type determines the intended handling of the information. It does not independently guarantee that the information is protected.

## 3. Configuration Delivery in Kubernetes

A ConfigMap or Secret can provide configuration through several mechanisms.

### 3.1 Environment Variables

Applications can receive individual configuration values through environment variables.

A Deployment can use `env` and `valueFrom` to reference specific keys.

This approach is suitable when an application expects configuration values through its process environment.

Advantages:

- Simple application integration.
- Explicit key selection.
- Compatibility with conventional application configuration libraries.

Limitations:

- Environment variables are established when a container starts.
- Updating the referenced resource does not automatically update existing process environment variables.
- Values may be exposed through process inspection, debugging output, or diagnostic interfaces.

### 3.2 Environment Variable Collections

The `envFrom` mechanism imports multiple keys from a ConfigMap or Secret.

This is convenient for applications that use a consistent naming convention.

It requires careful management of key collisions, variable naming, and unnecessary exposure of sensitive values.

Applications should import only the configuration they actually require.

### 3.3 Volume Mounts

ConfigMaps and Secrets can be mounted into containers as files.

This is useful for:

- TLS certificates.
- Application configuration files.
- Database connection files.
- Cryptographic material.
- Structured application settings.

Mounted configuration files can be updated by Kubernetes for supported volume configurations.

Applications must still detect and reload changes correctly.

A `subPath` mount does not receive automatic updates in the same way as a normal projected ConfigMap or Secret volume.

### 3.4 Application-Level Loading

An application can load configuration from:

1. Built-in application defaults.
2. ConfigMap values.
3. Secret values.
4. Environment-specific overrides.
5. Environment variables supplied directly to the process.

The precise precedence is an application design decision.

The implementations in this project use the following precedence:

`ConfigMap + Secret → Environment overrides`

The environment identifier is also included in the resolved configuration.

Duplicate keys between ConfigMap and Secret are rejected in the examples to avoid ambiguous configuration ownership.

## 4. Kubernetes Resource Lifecycle

The general configuration lifecycle is:

`Create → Validate → Store → Reference → Deploy → Monitor → Update → Reload`

### 4.1 Creation

A ConfigMap or Secret is created in a Kubernetes namespace.

The namespace provides a resource-management and access-control boundary.

Resource names must satisfy Kubernetes naming restrictions.

### 4.2 Reference

A workload references configuration resources through:

- `configMapKeyRef`
- `secretKeyRef`
- `configMapRef`
- `secretRef`
- ConfigMap volume references.
- Secret volume references.

The workload and referenced resources must be in the appropriate namespace.

### 4.3 Deployment

Kubernetes makes the referenced configuration available to containers according to the selected delivery mechanism.

The application must validate its configuration before starting critical operations.

Missing required values should result in a controlled startup failure rather than an unpredictable runtime failure.

### 4.4 Update

An administrator or deployment process changes the ConfigMap or Secret.

The effect depends on how the application consumes the resource.

| Delivery method | Behavior after resource update |
|---|---|
| Environment variable | Existing process environment remains unchanged |
| Normal volume mount | Updated files become available after propagation |
| `subPath` mount | Does not receive normal automatic projected-volume updates |
| Application reload mechanism | Depends on application implementation |
| New Pod | Receives configuration available when it starts |

A configuration update does not necessarily restart an application.

A controlled rollout is commonly used when an application requires a restart to consume new environment variables.

## 5. Secret Security and Access Management

### 5.1 Base64 Encoding

Base64 converts binary or textual data into a printable representation.

It does not provide confidentiality.

Anyone with access to the encoded value can decode it.

### 5.2 Encryption at Rest

Kubernetes Secret data should be protected through encryption at rest.

A production implementation should use an appropriate encryption provider and protect the associated encryption keys.

External key-management services can provide key lifecycle management and stronger separation of responsibilities.

### 5.3 RBAC

Role-Based Access Control determines which users and service accounts can access resources.

Relevant Kubernetes permissions include:

- `get`
- `list`
- `watch`
- `create`
- `update`
- `patch`
- `delete`

Access to Secrets should be restricted to the identities that require the information.

Permission to list or retrieve Secrets can expose all confidential values within the applicable authorization scope.

### 5.4 Least Privilege

Applications should receive only the credentials required for their operations.

A payment-processing service should not automatically receive credentials belonging to unrelated services.

Separate service accounts, namespaces, and Secret resources help enforce this separation.

### 5.5 Secret Redaction

Passwords, API tokens, and private keys should never appear in ordinary application logs.

The Python, JavaScript, C++17, and Java implementations provide redaction functions for common sensitive key names.

Redaction is a presentation safeguard. It does not replace authorization or secure storage.

### 5.6 External Secret Management

An enterprise deployment may use an external secrets-management platform or a cloud key-management service.

Such systems can provide:

- Centralized credential storage.
- Controlled secret retrieval.
- Encryption-key management.
- Credential rotation.
- Access auditing.
- Secret lifecycle policies.

The database example separates encrypted payload metadata from ordinary configuration records to illustrate this architectural distinction.

## 6. Configuration Versioning and Rollback

Configuration changes can introduce production failures even when application code remains unchanged.

Version management makes it possible to identify previous configuration states.

The implementations use the following version model:

| Operation | Result |
|---|---|
| Initial creation | Version 1 |
| First update | Version 2 |
| Second update | Version 3 |
| Rollback to version 1 | New version 4 containing version 1 data |

Rollback creates a new version instead of deleting historical versions.

This provides an auditable sequence of configuration changes.

### 6.1 Optimistic Concurrency

Two administrators may attempt to update the same resource.

Without concurrency protection, one administrator could overwrite another administrator's changes.

The implementations compare the expected version against the current version.

An update is accepted only when the expected version matches the stored version.

A mismatch produces a concurrency conflict.

### 6.2 Immutable Resources

An immutable resource cannot be modified after creation.

Immutability is useful when a deployment must use an exact configuration snapshot.

A new resource can be created when a different configuration is required.

This avoids accidental modification of configuration already referenced by a workload.

## 7. Environment-Specific Configuration

Applications generally require different values across development, testing, staging, and production.

| Environment | Example application port | Logging level | Database |
|---|---:|---|---|
| Development | 8000 | DEBUG | Development database |
| Testing | 8080 | INFO | Test database |
| Staging | 8080 | WARNING | Staging database |
| Production | 8080 | ERROR | Production database |

The examples model four environments through explicit environment enumerations.

Environment separation prevents development credentials or endpoints from being accidentally reused in production.

Production should use independently managed credentials and restricted access policies.

Environment-specific values should be stored and delivered using an intentional configuration strategy rather than relying on uncontrolled manual changes.

## 8. Python Implementation

**File:** `config_manager.py`

The Python implementation models configuration management as a resource registry and resolver.

### Main components

| Component | Responsibility |
|---|---|
| `ConfigurationResource` | Represents a ConfigMap or Secret |
| `ConfigurationManager` | Creates, retrieves, updates, deletes, and rolls back resources |
| `ApplicationConfiguration` | Combines configuration and secret values |
| `EnvironmentLoader` | Loads file-based and process-environment configuration |
| `AuditEvent` | Records resource-management operations |
| `ConfigurationValidator` | Validates application configuration |

### Important mechanisms

The `ConfigurationResource` dataclass stores:

- Resource name.
- Namespace.
- Resource type.
- Configuration data.
- Immutability state.
- Version number.

The manager stores resources using a dictionary keyed by resource identity.

Historical versions are maintained separately.

The `ApplicationConfiguration` class resolves configuration from two independently managed resources.

The implementation rejects overlapping keys and validates the effective application configuration.

Sensitive values are masked when producing public resource representations.

The example also demonstrates rollback and expected validation failures.

### Execution

Run using Python 3.10 or later:

`python config_manager.py`

Only Python standard-library modules are required.

## 9. JavaScript Implementation

**File:** `config_manager.js`

The JavaScript implementation uses Node.js event-driven architecture.

It provides an alternative perspective focused on asynchronous operations, resource events, and deployment snapshots.

### Main components

| Component | Responsibility |
|---|---|
| `ConfigurationResource` | Models individual configuration resources |
| `ConfigurationStore` | Manages resource persistence and history |
| `ConfigurationResolver` | Resolves application configuration |
| `DeploymentManager` | Maintains deployment snapshots |
| `EventEmitter` | Publishes resource and deployment events |

### Event-driven behavior

The store publishes events when resources are created, updated, or deleted.

Subscribers can respond to these events without directly controlling the resource-management implementation.

This separation is useful in larger systems where configuration changes must trigger monitoring, deployment coordination, or notification workflows.

### Asynchronous operations

Resource operations use asynchronous interfaces.

`Promise.all()` retrieves the ConfigMap and Secret concurrently.

Optimistic concurrency is enforced using the expected resource version.

The private class fields protect internal resource collections from direct external modification.

Deployment snapshots provide a record of the configuration used for a deployment.

### Execution

Run using Node.js 18 or later:

`node config_manager.js`

No third-party npm packages are required.

## 10. C++17 Implementation

**File:** `config_manager.cpp`

The C++ implementation emphasizes typed domain modeling and deployment eligibility evaluation.

### Main components

| Component | Responsibility |
|---|---|
| `ConfigurationResource` | Represents configuration resources |
| `ConfigurationRegistry` | Maintains resources and historical versions |
| `ConfigurationValidator` | Enforces validation rules |
| `ConfigurationResolver` | Evaluates configuration and deployment eligibility |
| `DeploymentResult` | Stores the decision and validation errors |
| `AuditRecord` | Records configuration-management activity |

### Design decisions

Enumerations distinguish:

- ConfigMap and Secret resource types.
- Deployment environments.
- Resource lifecycle states.
- Deployment eligibility states.

The registry uses an unordered map for resource lookup and an ordered map for configuration key-value pairs.

The resolver combines the configuration sources and validates the resulting application configuration.

The implementation rejects:

- Invalid resource types.
- Namespace mismatches.
- Duplicate keys.
- Missing mandatory values.
- Invalid application ports.
- Invalid logging levels.
- Concurrent updates.
- Modifications to immutable resources.

The program uses standard-library containers and algorithms without external dependencies.

### Compilation

Compile using a C++17-compatible compiler:

`g++ -std=c++17 -Wall -Wextra -pedantic config_manager.cpp -o config_manager`

Execute:

`./config_manager`

## 11. Java 17 Implementation

**File:** `ConfigManagement.java`

The Java implementation models enterprise configuration governance through repositories, services, policy objects, and immutable domain types.

### Main components

| Component | Responsibility |
|---|---|
| `ConfigurationResource` | Immutable resource representation |
| `ConfigurationRepository` | Defines resource persistence operations |
| `InMemoryConfigurationRepository` | Implements resource storage |
| `ConfigurationService` | Coordinates configuration operations |
| `ConfigurationValidator` | Applies validation rules |
| `ConfigurationPolicyService` | Determines deployment eligibility |
| `DeploymentService` | Processes approved deployment requests |
| `AuditService` | Records administrative actions |

### Enterprise architecture

The repository interface separates business operations from storage implementation.

The service layer coordinates repository operations and audit recording.

The policy service evaluates whether a deployment satisfies environment requirements.

The deployment service rejects requests when validation or authorization conditions fail.

Java records provide compact immutable representations for audit events, deployment decisions, policy objects, and deployment records.

Concurrent resource storage uses `ConcurrentHashMap`.

Version comparisons prevent outdated updates.

The implementation distinguishes configuration validation from authorization and deployment policy evaluation.

### Execution

Compile:

`javac ConfigManagement.java`

Run:

`java ConfigManagement`

Java 17 is required. No third-party dependencies are used.

## 12. PostgreSQL Implementation

**File:** `config_management.sql`

The PostgreSQL implementation models configuration management through relational structures and database-level integrity controls.

### Database schema

The project creates the `config_management` schema.

| Table | Purpose |
|---|---|
| `namespaces` | Namespace ownership |
| `applications` | Application registration |
| `operators` | Administrative identities |
| `operator_roles` | Available administrative roles |
| `operator_role_assignments` | Role assignments |
| `configuration_resources` | ConfigMap and Secret registry |
| `configuration_versions` | Historical configuration versions |
| `secret_payloads` | Encrypted secret payload metadata |
| `application_environments` | Application environment definitions |
| `environment_resource_bindings` | Environment-resource associations |
| `configuration_policies` | Environment-specific policies |
| `required_configuration_keys` | Mandatory configuration keys |
| `deployment_requests` | Deployment requests and decisions |
| `configuration_audit` | Administrative activity history |

### Relational integrity

Primary keys uniquely identify records.

Foreign keys maintain relationships between namespaces, applications, resources, configuration versions, and deployment requests.

Check constraints restrict resource names, version numbers, resource types, and configuration data structures.

Unique constraints prevent duplicate resource names within the same namespace and resource type.

### JSONB configuration storage

Configuration versions use PostgreSQL `JSONB`.

This allows configuration to be stored as structured key-value data while supporting indexing and querying.

A GIN index supports searches involving JSONB configuration documents.

The implementation separates encrypted secret payload metadata from ordinary configuration records.

### Database functions

`validate_application_configuration()` checks mandatory configuration keys, application ports, and logging levels.

`evaluate_deployment()` evaluates resource types, namespaces, versions, and configuration validity.

`create_configuration_version()` creates a new historical version and updates the current resource version.

### Stored procedure

`process_deployment()` evaluates a pending deployment request and changes its status to either `ELIGIBLE` or `REJECTED`.

The procedure records validation errors and an audit event.

### Triggers

Two triggers enforce important integrity rules:

- `trg_immutable_resource_update` prevents modifications to immutable resource records.
- `trg_protect_configuration_versions` prevents modification or deletion of historical configuration versions.

### Reporting

The SQL script includes queries for:

- Resource inventory.
- Configuration version history.
- Secret encryption metadata.
- Deployment eligibility.
- Deployment processing.
- Deployment reporting.
- Configuration version aggregation.
- Missing required configuration keys.
- Audit history.
- Environment-resource associations.
- Deployment failure analysis.

### Execution

Execute the complete SQL file using PostgreSQL:

`psql -U postgres -d postgres -f config_management.sql`

The script creates a dedicated schema and sample records.

It requires a PostgreSQL role with permission to create schemas, tables, functions, procedures, and triggers.

The demonstration uses synthetic sample data.

## 13. Configuration Validation and Failure Handling

Configuration validation prevents invalid application states from reaching deployment.

The implementations validate the following conditions:

| Validation | Failure condition |
|---|---|
| Resource name | Invalid naming format |
| Namespace | Invalid namespace identifier |
| Resource type | Unsupported resource category |
| Required keys | Mandatory values are absent |
| Application port | Non-numeric or outside 1-65535 |
| Logging level | Unsupported logging value |
| Configuration data | Invalid structure or value type |
| Resource version | Outdated version supplied |
| Immutability | Attempted modification |
| Resource lookup | Requested resource does not exist |
| Namespace consistency | ConfigMap and Secret belong to different namespaces |
| Duplicate keys | Conflicting configuration ownership |

Validation should occur before deployment.

A failed validation should produce a clear error and prevent the application from starting with incomplete or invalid configuration.

## 14. Configuration Reload and Application Restart

Configuration reload behavior depends on the delivery method and application architecture.

### Environment variables

Environment variables are established for a process when it starts.

Changing a Kubernetes ConfigMap or Secret does not automatically change environment variables inside an already-running process.

A new Pod or process is generally required.

### Mounted files

Projected ConfigMap and Secret volumes can receive updates.

Applications must still implement file-change detection or periodic configuration reload.

Applications should avoid reading partially updated configuration or accepting invalid replacement settings.

### Controlled reload

A safe reload sequence is:

1. Read the updated configuration.
2. Validate all required values.
3. Verify dependent service connectivity.
4. Construct a replacement configuration snapshot.
5. Activate the snapshot atomically.
6. Retain the previous valid configuration for recovery.
7. Record the reload result.

The Python and JavaScript implementations model version changes and deployment snapshots. The C++ and Java implementations evaluate configuration before deployment.

The PostgreSQL implementation maintains historical resource versions and deployment decisions.

## 15. Configuration Governance and Operational Controls

A production configuration-management process should enforce the following controls:

| Control | Operational purpose |
|---|---|
| Namespace separation | Limits configuration scope |
| RBAC | Restricts resource access |
| Least privilege | Limits unnecessary secret exposure |
| Encryption at rest | Protects stored sensitive information |
| TLS | Protects data in transit |
| Secret rotation | Limits the impact of compromised credentials |
| Audit logging | Records administrative activity |
| Versioning | Preserves historical configuration |
| Immutable resources | Prevents unintended modification |
| Validation | Rejects invalid settings |
| Controlled rollout | Reduces configuration deployment risk |
| Rollback | Restores a previously validated state |

A configuration administrator and a secret administrator may have separate responsibilities.

Deployment identities should receive only the permissions required to execute approved operations.

Production secrets should not be copied into development environments or committed to source-control repositories.

## 16. Performance and Scalability

Configuration management has different performance characteristics depending on the storage and delivery mechanism.

### In-memory registries

The Python, JavaScript, C++17, and Java examples use in-memory storage.

Typical resource lookup is efficient:

- Python dictionary: average O(1).
- JavaScript Map: average O(1).
- C++ unordered map: average O(1).
- Java ConcurrentHashMap: expected O(1).

Historical-version lookup may require O(n) time because the examples use sequential collections.

A production implementation can use a version-indexed map for more efficient historical retrieval.

### PostgreSQL

The relational implementation uses:

- B-tree indexes for resource lookup.
- Composite indexes for namespace and resource type.
- Version indexes for historical retrieval.
- GIN indexes for JSONB searches.
- Transactions for atomic version creation.
- Row-level locking for concurrent resource updates.

The database provides durable storage and relational integrity.

The in-memory examples are educational models rather than distributed configuration services.

## 17. Limitations and Production Considerations

The five implementations demonstrate configuration-management mechanisms but are not complete Kubernetes controllers or production secret-management systems.

Important limitations include:

- The in-memory implementations do not provide durable distributed storage.
- Application-level redaction does not guarantee that secrets never enter logs.
- The examples do not implement a real Kubernetes API client.
- The Python and JavaScript examples use synthetic secret values.
- The C++ and Java examples simulate resource and deployment policies.
- The SQL example stores synthetic encrypted-payload metadata rather than performing encryption.
- Database sample checksums are illustrative and are not calculated from the configuration payload.
- The SQL role tables demonstrate authorization data structures but do not replace PostgreSQL grants, row-level security, or application authentication.
- The Java in-memory repository is not a distributed transaction coordinator.
- The examples do not implement automatic credential rotation or external key retrieval.

A production implementation should integrate Kubernetes RBAC, API authorization, encryption at rest, secure key management, TLS, monitoring, controlled secret rotation, and verified deployment procedures.

The most important architectural distinction remains the separation between ordinary application configuration and confidential application credentials. ConfigMaps manage non-sensitive settings, while Secrets provide a dedicated resource model for sensitive values. Both must be validated, versioned, access-controlled, and delivered through a controlled application configuration lifecycle.
