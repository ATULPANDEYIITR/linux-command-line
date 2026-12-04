# Kubernetes Multi-Service Application Deployment and Management

## 1. Project Description

This project models the deployment and management of a scalable, multi-service application on Kubernetes.

The application uses independently deployable services, containerized workloads, internal networking, persistent data services, resource allocation, health monitoring, and controlled application updates.

The implementations demonstrate different aspects of Kubernetes engineering through Python, JavaScript, C++17, Java 17, and PostgreSQL.

The reference application is a commerce platform with the following components:

| Component | Responsibility | Default Replicas |
|---|---|---:|
| API Gateway | External application entry point | 3 |
| User Service | User-related operations | 2 |
| Product Service | Product-related operations | 2 |
| Order Service | Order processing | 2 |
| PostgreSQL | Relational persistence | 1 |
| Redis | Caching and temporary data | 1 |

The application separates business services from infrastructure services. Each service has its own deployment configuration, container image, network endpoint, and scaling requirements.

The examples use NGINX images for the application containers to demonstrate Kubernetes deployment mechanics without requiring custom application images. These containers represent deployment workloads rather than implementations of the commerce business logic.

## 2. Kubernetes Architecture

Kubernetes is a container orchestration platform that manages containerized workloads across a cluster of machines.

A Kubernetes cluster contains a control plane and worker nodes.

### Control plane

The control plane manages the cluster's desired state and coordinates workload scheduling.

Its principal components include:

- **API Server:** Receives and validates Kubernetes API requests.
- **etcd:** Stores cluster configuration and state.
- **Scheduler:** Assigns unscheduled Pods to suitable worker nodes.
- **Controller Manager:** Runs controllers that reconcile actual state with desired state.
- **Cloud Controller Manager:** Integrates Kubernetes with supported cloud infrastructure.

### Worker nodes

Worker nodes execute application workloads.

Their principal components include:

- **kubelet:** Communicates with the control plane and manages Pods assigned to the node.
- **Container Runtime:** Executes containers.
- **kube-proxy:** Implements Service networking where the selected networking implementation uses it.

A Container Network Interface (CNI) implementation provides Pod networking.

### Application architecture

The application uses a service-oriented architecture.

Plain-text representation:

Cluster
- Control Plane
  - API Server
  - Scheduler
  - Controller Manager
  - etcd
- Worker Nodes
  - API Gateway Pods
  - User Service Pods
  - Product Service Pods
  - Order Service Pods
  - PostgreSQL Pod
  - Redis Pod
- Application Namespace
  - Deployments
  - Services
  - Configuration
  - Health Checks
  - Ingress

## 3. Kubernetes Core Concepts

### 3.1 Cluster

A cluster is the complete Kubernetes environment containing its control plane and worker nodes.

It provides the infrastructure on which application workloads run.

### 3.2 Namespace

A Namespace provides logical separation of Kubernetes resources within a cluster.

The project uses the `application` namespace to group the commerce platform resources.

Namespaces are useful for separating development, testing, and production workloads.

A Namespace does not provide complete security isolation by itself. Access restrictions require appropriate Role-Based Access Control (RBAC), NetworkPolicies, and other security controls.

### 3.3 Pod

A Pod is the smallest deployable Kubernetes workload unit.

It contains one or more containers that share network and storage resources.

The project models Pods as independent application instances.

A Pod has several relevant states:

| State | Meaning |
|---|---|
| Pending | Waiting for scheduling or initialization |
| Running | Containers are executing |
| Ready | The Pod is eligible to receive Service traffic |
| Failed | The Pod has encountered an unrecoverable execution failure |
| Terminating | The Pod is being removed |

Pods are replaceable resources. Applications should not depend on permanent Pod identities.

### 3.4 Deployment

A Deployment manages stateless application replicas through ReplicaSets.

Its specification defines the desired number of replicas and the Pod template.

For example, an API Gateway Deployment requests three replicas.

The Deployment controller continually reconciles the actual number of replicas with the desired number.

A Deployment supports:

- Replica management
- Rolling updates
- Revision tracking
- Rollback
- Declarative configuration
- Pod replacement

The Python, JavaScript, C++17, and Java 17 programs simulate these operations.

### 3.5 ReplicaSet

A ReplicaSet maintains a specified number of matching Pods.

Deployments manage ReplicaSets to support controlled updates and revision management.

A ReplicaSet is generally managed through its Deployment rather than modified directly.

### 3.6 Service

A Kubernetes Service provides a stable network endpoint for a group of Pods.

Pods can be replaced or rescheduled, causing their individual network identities to change.

A Service provides stable discovery and routing to matching endpoints.

The project uses ClusterIP Services for internal communication.

The API Gateway is exposed through an illustrative LoadBalancer Service and Ingress configuration.

The principal Service types are:

| Type | Purpose |
|---|---|
| ClusterIP | Internal cluster communication |
| NodePort | Exposes a port on cluster nodes |
| LoadBalancer | Requests an externally accessible load balancer from a supported environment |

### 3.7 Ingress

Ingress provides HTTP and HTTPS routing into cluster Services.

An Ingress resource describes routing rules. An Ingress controller must be installed to implement those rules.

The generated manifest routes application traffic to the API Gateway.

An Ingress resource alone does not create a functioning external endpoint.

### 3.8 ConfigMap

A ConfigMap stores non-confidential configuration separately from container images.

Examples include:

- Application environment
- Service endpoint configuration
- Feature settings
- Operational parameters

The generated manifests include an application ConfigMap.

### 3.9 Secret

A Secret stores sensitive configuration such as passwords, tokens, and certificates.

Sensitive values should not be embedded directly in Deployment manifests, source repositories, or container images.

Kubernetes Secret data is not automatically encrypted at rest in every cluster configuration. Production environments should configure encryption at rest, restrict RBAC access, and use an appropriate secret-management system.

### 3.10 Resource Requests and Limits

Kubernetes uses resource requests and limits to control container resource consumption.

CPU is commonly expressed in millicores.

For example:

- `100m` represents 0.1 CPU.
- `500m` represents 0.5 CPU.
- `1000m` represents one CPU.

Memory can be expressed using binary units such as Mi and Gi.

A request influences scheduling decisions. A limit restricts resource consumption.

Requests should reflect expected workload requirements. Limits should account for workload behavior and operational constraints.

## 4. Application Deployment Workflow

The project follows a dependency-aware deployment sequence.

PostgreSQL and Redis are initialized before application services.

The application services are initialized before the API Gateway.

Deployment order:

PostgreSQL ─┐
            ├── User Service ──────┐
Redis ──────┤                      │
            ├── Product Service ───┼── API Gateway
            └── Order Service ─────┘

The dependency relationships describe application initialization requirements.

They do not replace Kubernetes Service discovery, retry mechanisms, readiness probes, or application-level connection management.

Kubernetes itself does not provide a general-purpose mechanism for guaranteeing that one Deployment is initialized before another. Readiness conditions, retries, initialization containers, and application-level resilience are required where dependencies matter.

### Deployment lifecycle

A typical Kubernetes deployment follows this process:

1. Define application containers and images.
2. Create the Namespace.
3. Define ConfigMaps and Secrets.
4. Create Deployments.
5. Create Services.
6. Configure Ingress where external HTTP access is required.
7. Schedule Pods onto suitable worker nodes.
8. Initialize containers.
9. Evaluate startup, liveness, and readiness probes.
10. Route traffic to ready Service endpoints.
11. Monitor resource consumption and application health.
12. Scale or update workloads when required.

## 5. Python Implementation

The Python program provides a repository-independent Kubernetes deployment simulation and manifest generator.

### Implemented mechanisms

| Mechanism | Implementation |
|---|---|
| Application configuration | `ApplicationConfig` dataclass |
| Resource configuration | `ResourceRequirements` |
| Pod lifecycle | `Pod` |
| Deployment lifecycle | `Deployment` |
| Cluster management | `Cluster` |
| Service configuration | `KubernetesService` |
| Scaling | `Deployment.scale()` |
| Rolling updates | `Deployment.rolling_update()` |
| Manifest generation | `generate_manifests()` |
| Validation | Configuration validation methods |
| Testing | Assertions in `run_tests()` |

The implementation separates application configuration from runtime state.

An ApplicationConfig defines the desired application properties. A Deployment maintains the simulated Pod instances and their runtime states.

Scaling creates additional Pod instances when the requested replica count increases.

When the replica count decreases, excess Pods are marked for termination and removed from the simulation.

The rolling-update implementation changes the image and simulated version of existing replicas.

The manifest generator writes a Kubernetes YAML file containing:

- Namespace
- ConfigMap
- Deployments
- Services
- Ingress

### Execution

Run the Python file using:

`python kubernetes_project.py`

The program performs internal assertions, initializes the application, scales the User Service, updates the Product Service, and creates the `kubernetes-manifests` directory.

The generated file is:

`kubernetes-manifests/application.yaml`

The Deployment specifications contain resource requests, limits, readiness probes, liveness probes, and rolling-update settings.

The generated environment values are examples. They should not be treated as production credentials or application configuration.

The Python simulation does not communicate with an actual Kubernetes API server.

## 6. JavaScript Implementation

The JavaScript implementation provides an event-driven deployment controller.

It uses Node.js standard-library functionality, asynchronous methods, Promises, Maps, Sets, and EventEmitter.

### Main components

| Component | Responsibility |
|---|---|
| Pod | Models an individual application instance |
| ServiceDeployment | Manages service replicas and updates |
| DeploymentPolicy | Evaluates deployment conditions |
| ApplicationController | Coordinates deployment operations |

### Event-driven architecture

The controller emits events when important state changes occur.

Events include:

- `registered`
- `deployed`
- `scaled`
- `updated`

Event consumers can subscribe to these notifications without being directly coupled to the deployment implementation.

### Dependency validation

The controller validates dependencies before deployment.

It uses depth-first traversal to detect circular dependency relationships.

A topological ordering determines the sequence in which services are initialized.

The algorithm has time complexity O(V + E), where V represents services and E represents dependency relationships.

### Asynchronous operations

Replica initialization uses Promise-based operations.

Independent replicas can initialize concurrently.

The controller waits for the required operations to complete before reporting successful deployment.

### Deployment policy

DeploymentPolicy evaluates:

- Minimum ready replicas
- Resource limits
- Dependency availability

This separates deployment decisions from deployment execution.

The implementation is a simulation rather than a Kubernetes controller. It does not establish actual cluster state or replace Kubernetes reconciliation mechanisms.

### Execution

Run:

`node kubernetes_project.js`

The program executes validation tests, registers application services, deploys them in dependency order, scales the User Service, updates the Product Service, and prints a structured deployment report.

## 7. C++17 Implementation

The C++17 implementation concentrates on cluster resource allocation and Pod scheduling.

It provides a capacity-aware scheduling model.

### Main components

| Component | Responsibility |
|---|---|
| Resources | CPU and memory requirements |
| ResourceCapacity | Node capacity |
| ApplicationDefinition | Workload configuration |
| Node | Tracks resource allocation |
| Scheduler | Assigns Pods to nodes |
| Pod | Represents a scheduled workload |
| Deployment | Manages replicas and updates |
| Cluster | Coordinates workloads and dependencies |

### Resource-aware scheduling

The scheduler uses a first-fit strategy.

For every incoming Pod, it checks worker nodes sequentially.

A Pod is assigned to the first node that has sufficient available CPU and memory.

The scheduling operation takes O(N) time in the number of worker nodes.

Resource allocation is tracked independently for each node.

A node rejects a Pod when either CPU or memory capacity would be exceeded.

### Rolling updates

The Deployment class creates replacement Pods using the new image.

It preserves the previous Pod information to support recovery when an update fails.

The simulation releases resources associated with replaced Pods and maintains a record of available replicas.

### Failure handling

The implementation handles:

- Insufficient CPU capacity
- Insufficient memory capacity
- Invalid replica counts
- Unknown dependencies
- Duplicate node definitions
- Deployment initialization failures
- Update failures
- Recovery failures

### Execution

Compile:

`g++ -std=c++17 -O2 -Wall -Wextra -pedantic kubernetes_project.cpp -o kubernetes_project`

Run:

`./kubernetes_project`

The program schedules the commerce platform workloads across three worker nodes and displays deployment and resource-allocation reports.

The scheduler is a simplified model. Real Kubernetes scheduling considers additional factors, including taints, tolerations, affinity, topology spread constraints, storage requirements, and scheduling policies.

## 8. Java 17 Implementation

The Java program models an enterprise-oriented deployment management system using explicit domain types.

### Domain model

Java records provide immutable configuration objects.

The principal records are:

- ResourceRequest
- ResourceCapacity
- ContainerDefinition
- ServiceDefinition
- AuditEvent

The classes represent operational services and stateful entities.

### ClusterScheduler

The ClusterScheduler allocates resources to Pods.

It checks node capacity before assigning a workload.

Synchronized methods protect resource-allocation operations against concurrent modifications within the simulated process.

### DeploymentPolicy

DeploymentPolicy evaluates whether a workload satisfies enterprise deployment conditions.

It checks:

- Minimum ready replica count
- Required resource limits
- Dependency availability

### Audit events

Deployment operations produce timestamped audit records.

These records distinguish important operational changes from the current deployment state.

Examples include deployment creation, scaling, image updates, and rollback events.

### State transitions

A Deployment progresses through states such as:

`CREATED → PROGRESSING → AVAILABLE`

A deployment with insufficient ready replicas can enter `DEGRADED`.

A deployment without available replicas can enter `FAILED`.

These states describe the application model rather than every possible Kubernetes API condition.

### Execution

Compile:

`javac --release 17 KubernetesApplication.java`

Run:

`java KubernetesApplication`

The program runs internal tests, creates worker nodes, registers services, deploys workloads, scales the User Service, updates the Product Service, and prints deployment and resource reports.

## 9. PostgreSQL Implementation

The PostgreSQL implementation provides a relational operational inventory for Kubernetes resources.

It separates infrastructure, application configuration, runtime workloads, and operational events.

### Relational structure

| Table | Purpose |
|---|---|
| clusters | Kubernetes cluster inventory |
| namespaces | Namespace configuration |
| nodes | Worker node capacity |
| applications | Application definitions |
| container_images | Container image inventory |
| deployments | Desired workload configuration |
| services | Network service definitions |
| service_dependencies | Service relationships |
| pods | Runtime Pod inventory |
| health_checks | Probe results |
| deployment_revisions | Deployment revision history |
| cluster_events | Operational audit events |

### Referential integrity

Primary keys uniquely identify records.

Foreign keys preserve relationships between clusters, namespaces, applications, Deployments, Services, Pods, and Nodes.

Check constraints validate:

- Port ranges
- Replica limits
- Resource values
- Available replica counts
- Container resource limits
- Pod readiness consistency

Indexes support frequent queries involving deployment status, Pod readiness, node assignment, and event history.

### Resource allocation

The `allocate_pod_resources()` function checks whether a selected worker node has sufficient CPU and memory capacity.

The function locks the relevant Pod and Node rows while evaluating and updating resource allocation.

The operation uses a transaction to avoid partial allocation changes.

A production scheduler must also account for concurrency across all resource-allocation operations. The example is an operational database model, not a replacement for the Kubernetes scheduler.

### Deployment eligibility

The `deployment_is_eligible()` function determines whether a Deployment has all its desired replicas available and has an AVAILABLE status.

The function distinguishes the desired replica count from the number of replicas currently available.

This is important because a Deployment can exist successfully while remaining operationally degraded.

### Deployment status procedure

The `refresh_deployment_status()` procedure calculates the number of ready Pods and updates the Deployment's availability information.

It provides a database-side operational reporting mechanism.

### Reporting

The SQL script creates views for:

- Deployment overview
- Node resource utilization
- Pod health

It also includes queries for application availability, degraded Deployments, service dependencies, and deployment eligibility.

### Transaction handling

The scaling example updates the desired replica count and records an operational event within the same transaction block.

The invalid configuration example demonstrates constraint enforcement.

The script uses PostgreSQL-specific features such as:

- Identity columns
- ENUM types
- JSONB
- Common Table Expressions
- Window functions
- Aggregate filtering
- Stored functions
- Procedures
- Triggers
- Partial indexes

The database stores an operational representation of cluster resources. It does not automatically synchronize with a real Kubernetes API server.

## 10. Scaling Strategies

Scaling adjusts application capacity according to workload requirements.

Kubernetes supports several scaling mechanisms.

### 10.1 Manual scaling

Manual scaling changes the desired replica count.

Example:

`kubectl scale deployment user-service --replicas=4 -n application`

This increases the desired number of User Service replicas to four.

The Deployment controller creates additional Pods and maintains the requested count.

### 10.2 Horizontal Pod Autoscaler

The Horizontal Pod Autoscaler (HPA) automatically changes replica counts according to configured metrics.

Common metrics include:

- CPU utilization
- Memory utilization where supported and configured
- Custom application metrics
- External metrics

Example configuration:

- Minimum replicas: 2
- Maximum replicas: 10
- Target CPU utilization: 70%

The HPA requires an appropriate metrics source.

CPU-based scaling also depends on meaningful CPU resource requests because utilization is evaluated relative to those requests.

### 10.3 Vertical Pod Autoscaler

The Vertical Pod Autoscaler (VPA) recommends or adjusts container resource requests based on observed workload behavior.

Its operation depends on the configured update mode and the availability of the VPA components.

### 10.4 Cluster Autoscaler

Cluster Autoscaler adjusts cluster node capacity when workloads cannot be scheduled because of insufficient available resources.

It works with supported infrastructure providers and node-group configurations.

### 10.5 Scaling considerations

Scaling the number of Pods does not automatically guarantee higher application throughput.

Other constraints include:

- Database connection limits
- Cache capacity
- Network bandwidth
- External API limits
- CPU availability
- Memory availability
- Storage performance
- Application concurrency
- Load-balancing behavior

Stateful services require particular attention to persistent storage, replication, backup, recovery, and consistency.

The example keeps PostgreSQL and Redis at one replica each to simplify the deployment model. This configuration is not highly available.

## 11. Health Monitoring and Availability

Kubernetes uses three principal probe types.

### Startup probe

A startup probe determines whether an application has completed initialization.

It prevents liveness checks from terminating an application before its startup process has finished.

### Liveness probe

A liveness probe determines whether a container should be restarted.

A failed liveness probe can trigger a container restart according to the configured failure threshold.

### Readiness probe

A readiness probe determines whether a container is ready to receive traffic.

A Pod that fails readiness checks is excluded from ready Service endpoints.

Readiness and liveness have different purposes.

An application can be alive but not ready to receive traffic.

For example, a service might still be initializing database connections.

### Monitoring indicators

Useful application indicators include:

| Indicator | Purpose |
|---|---|
| Available replicas | Measures workload availability |
| Restart count | Identifies recurring container failures |
| CPU utilization | Identifies compute pressure |
| Memory utilization | Identifies memory pressure |
| Request latency | Measures response performance |
| Error rate | Measures application reliability |
| Failed probes | Identifies health problems |
| Pending Pods | Identifies scheduling or initialization problems |

Production monitoring should combine Kubernetes resource metrics with application-level telemetry.

## 12. Rolling Updates and Rollbacks

A rolling update replaces existing application instances with a new version while maintaining service availability.

The Deployment strategy controls how many additional and unavailable Pods are permitted during the update.

The example uses:

- `maxSurge: 1`
- `maxUnavailable: 0`

This requests one additional Pod during the update and does not permit a planned reduction in available replicas.

Actual rollout behavior also depends on resource capacity, readiness probes, Pod termination, scheduling, and image availability.

### Deployment update

Example:

`kubectl set image deployment/product-service product-service=nginx:1.28 -n application`

Monitor:

`kubectl rollout status deployment/product-service -n application`

Review history:

`kubectl rollout history deployment/product-service -n application`

Rollback:

`kubectl rollout undo deployment/product-service -n application`

A successful image replacement does not prove that the application functions correctly.

Production rollout policies should include application-level verification and monitoring.

## 13. Networking and Service Discovery

Kubernetes provides network connectivity between Pods and Services.

The Service abstraction allows applications to communicate without depending on individual Pod addresses.

For example:

- API Gateway communicates with User Service.
- API Gateway communicates with Product Service.
- API Gateway communicates with Order Service.
- User Service communicates with PostgreSQL.
- Product Service communicates with PostgreSQL and Redis.
- Order Service communicates with PostgreSQL and Redis.

ClusterIP Services are appropriate for internal communication.

Ingress provides HTTP and HTTPS routing from outside the cluster when an Ingress controller is installed.

NetworkPolicies can restrict communication between workloads.

A production implementation should use explicit network rules rather than assuming every Pod should communicate with every other Pod.

## 14. Security Architecture

A production Kubernetes application requires security controls at multiple layers.

### Container security

- Use trusted container registries.
- Pin production images to immutable digests.
- Scan images for vulnerabilities.
- Use minimal base images.
- Run processes as non-root users.
- Avoid privileged containers.
- Restrict Linux capabilities.
- Use read-only root filesystems where appropriate.

### Kubernetes access security

- Apply least-privilege RBAC.
- Separate service accounts by workload.
- Restrict access to Secrets.
- Avoid unnecessary cluster-admin permissions.
- Audit administrative operations.
- Restrict access to the Kubernetes API server.

### Network security

- Apply NetworkPolicies.
- Restrict external exposure.
- Use TLS for service communication where appropriate.
- Protect database endpoints.
- Restrict ingress and egress traffic.

### Configuration security

- Keep passwords outside source files.
- Use Kubernetes Secrets with appropriate protection.
- Configure encryption at rest.
- Rotate credentials.
- Avoid storing sensitive data in application logs.

### Supply-chain security

- Verify image provenance.
- Use image signing where supported.
- Maintain software inventories.
- Monitor dependencies.
- Apply controlled image-update policies.

## 15. Operational Commands

The following commands illustrate common Kubernetes operations for the application.

| Operation | Command |
|---|---|
| View cluster nodes | `kubectl get nodes` |
| View Namespaces | `kubectl get namespaces` |
| View Deployments | `kubectl get deployments -n application` |
| View Pods | `kubectl get pods -n application -o wide` |
| View Services | `kubectl get services -n application` |
| View Ingress | `kubectl get ingress -n application` |
| Inspect a Deployment | `kubectl describe deployment api-gateway -n application` |
| Inspect a Pod | `kubectl describe pod POD_NAME -n application` |
| View application logs | `kubectl logs POD_NAME -n application` |
| Follow logs | `kubectl logs -f POD_NAME -n application` |
| Scale a Deployment | `kubectl scale deployment user-service --replicas=4 -n application` |
| Restart a Deployment | `kubectl rollout restart deployment/user-service -n application` |
| Inspect rollout | `kubectl rollout status deployment/user-service -n application` |
| Inspect events | `kubectl get events -n application --sort-by=.metadata.creationTimestamp` |
| View resource usage | `kubectl top pods -n application` |
| View node utilization | `kubectl top nodes` |

## 16. Applying the Generated Manifests

The Python implementation generates:

`kubernetes-manifests/application.yaml`

After reviewing the generated configuration and confirming that the required container images and cluster dependencies are available, apply the manifests using:

`kubectl apply -f kubernetes-manifests/application.yaml`

Inspect the resources:

`kubectl get all -n application`

Check the Ingress:

`kubectl get ingress -n application`

The generated example contains an illustrative application hostname. A real environment requires a configured DNS record, an operational Ingress controller, and suitable network infrastructure.

The example does not create a PostgreSQL PersistentVolumeClaim, StatefulSet, Redis persistence configuration, or database initialization workflow. These must be designed before using the sample infrastructure workloads for production data.

## 17. Implementation Comparison

| Language | Main Engineering Focus | Distinct Capability |
|---|---|---|
| Python | Workflow simulation and manifest generation | Configuration modeling and file generation |
| JavaScript | Deployment orchestration | Asynchronous operations and event handling |
| C++17 | Resource scheduling | CPU and memory capacity allocation |
| Java 17 | Enterprise deployment management | Typed domain model and audit records |
| PostgreSQL | Operational resource inventory | Relational integrity and reporting |

The five implementations model related Kubernetes concepts but use different abstractions.

The Python implementation focuses on configuration and deployment artifacts.

The JavaScript implementation focuses on event-driven coordination.

The C++17 implementation focuses on resource scheduling.

The Java implementation focuses on enterprise domain modeling and policy enforcement.

The PostgreSQL implementation focuses on persistent operational records and reporting.

## 18. Limitations and Engineering Considerations

These implementations are educational models, not complete replacements for Kubernetes.

Several distinctions are important.

**Simulation versus actual orchestration:** The four programming-language implementations simulate deployment behavior. They do not create Pods, communicate with kubelets, or invoke Kubernetes API operations.

**Manifest generation versus deployment:** Generating valid YAML does not guarantee successful deployment. The target cluster must support the requested APIs, images, networking, and resources.

**Dependency ordering versus runtime readiness:** Initializing services in dependency order does not guarantee that their dependencies remain available. Real applications require retries, timeouts, connection pooling, health-aware behavior, and recovery mechanisms.

**Pod availability versus application correctness:** A ready Pod is not necessarily free from business-level errors. Application-level monitoring and testing remain necessary.

**Resource scheduling versus complete Kubernetes scheduling:** The C++ and Java schedulers implement simplified capacity checks. Kubernetes scheduling includes additional constraints and plugins.

**Database inventory versus cluster synchronization:** The PostgreSQL schema maintains a relational representation of resources. A production integration would require a controlled synchronization process using the Kubernetes API, event handling, reconciliation, and suitable access permissions.

**Stateful workloads:** PostgreSQL and Redis require persistent storage and appropriate backup and recovery mechanisms. Simply increasing the replica count of a stateful application does not create a safe or consistent database cluster.

These distinctions are necessary when translating a simulated deployment model into a real Kubernetes environment.
