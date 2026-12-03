# Kubernetes Scaling and Resource Governance

## 1. System Overview

Kubernetes scaling is the process of adjusting application resources and cluster infrastructure to accommodate workload demand.

A Kubernetes workload can require more capacity for several different reasons:

- An application receives more requests.
- Individual containers need more CPU or memory.
- Existing worker nodes cannot accommodate additional pods.
- Workloads have insufficient resource requests or excessively restrictive limits.
- Available infrastructure is underutilized.

These conditions require different scaling mechanisms.

This project implements four related but technically distinct concepts:

| Mechanism | Scaling target | Primary purpose |
|---|---|---|
| Horizontal Pod Autoscaling (HPA) | Number of pod replicas | Distribute workload across more or fewer pods |
| Vertical Pod Autoscaling (VPA) | CPU and memory requests | Adjust resources allocated to individual containers |
| Cluster Autoscaling | Number of worker nodes | Provide additional infrastructure capacity |
| Resource requests and limits | Container resource allocation | Control scheduling and resource consumption |

The implementations use Python, JavaScript, C++17, Java 17, and PostgreSQL to model these mechanisms from different engineering perspectives.

## 2. Kubernetes Resource Model

### 2.1 Pod

A pod is the smallest deployable unit in Kubernetes.

It contains one or more containers that share certain resources and networking characteristics.

A pod belongs to a workload managed by a controller such as a Deployment or StatefulSet.

The project models the following pod states:

| State | Meaning |
|---|---|
| Pending | Pod has not completed scheduling |
| Running | Pod has been assigned to a node and is executing |
| Succeeded | Pod completed successfully |
| Failed | Pod execution failed |
| Terminated | Pod is no longer active |

A pod can be running without being ready to receive application traffic.

Readiness and execution status are separate operational properties.

### 2.2 Deployment

A Deployment manages a desired number of interchangeable pod replicas.

For example, a payment API might have:

- Desired replicas: 3
- Available replicas: 3
- CPU request: 500 millicores
- Memory request: 256 MiB
- CPU limit: 1 CPU
- Memory limit: 512 MiB

The Deployment controller works to reconcile the observed workload with the declared desired state.

The project represents this using:

- Deployment identity
- Replica configuration
- Pod collections
- Resource specifications
- Scaling policies
- Deployment generation

The number of pods represents workload capacity at the application level. It does not represent the number of worker nodes.

## 3. Horizontal Pod Autoscaling

### 3.1 Concept

Horizontal Pod Autoscaling changes the number of replicas belonging to a workload.

When demand increases, HPA can increase the replica count. When demand decreases, it can reduce the number of replicas within configured minimum and maximum boundaries.

For example:

| Condition | Replica count |
|---|---:|
| Minimum capacity | 2 |
| Normal workload | 3 |
| Increased traffic | 5 |
| High traffic | 9 |
| Maximum configured capacity | 10 |

HPA does not directly increase the CPU or memory allocation of an individual container.

It changes the number of pod replicas.

### 3.2 Scaling algorithm

The basic HPA recommendation is calculated as:

\[
DesiredReplicas =
\left\lceil
CurrentReplicas \times
\frac{CurrentMetric}{TargetMetric}
\right\rceil
\]

For example:

- Current replicas: 4
- Current CPU utilization: 90%
- Target CPU utilization: 60%

\[
DesiredReplicas =
\left\lceil4\times\frac{90}{60}\right\rceil
=6
\]

The calculated recommendation is six replicas.

The actual Kubernetes HPA controller also considers metric availability, tolerance, scaling behavior, stabilization windows, and other policy conditions.

### 3.3 CPU utilization

CPU utilization for HPA is generally calculated relative to CPU requests.

\[
CPUUtilization =
\frac{CPUUsage}{CPURequest}\times100
\]

Consider a container with:

- CPU request: 500m
- Actual CPU consumption: 350m

\[
CPUUtilization =
\frac{350}{500}\times100
=70\%
\]

This distinction matters because CPU requests influence the utilization percentage used by resource-based HPA policies.

Changing CPU requests can therefore change HPA behavior even when actual CPU consumption remains constant.

### 3.4 Multiple metrics

HPA can evaluate multiple metrics.

For example:

- CPU target: 70%
- Memory target: 80%

When multiple valid metrics are configured, Kubernetes calculates recommendations for each metric and generally selects the largest replica recommendation.

This prevents one metric from recommending a reduction that conflicts with another metric indicating increased demand.

### 3.5 Minimum and maximum replicas

HPA policies define:

- `minReplicas`
- `maxReplicas`

These values restrict the allowed replica count.

Minimum replicas help maintain baseline capacity.

Maximum replicas prevent unlimited horizontal expansion and help control infrastructure costs.

### 3.6 Stabilization and scaling behavior

Real workloads can experience short traffic spikes.

Immediate scaling in response to every metric fluctuation can produce unnecessary infrastructure changes.

Kubernetes HPA supports scaling behavior policies, including:

- Stabilization windows
- Scaling velocity limits
- Policies based on pod counts
- Policies based on percentages

The sample implementations use tolerance and bounded scaling changes to demonstrate controlled reconciliation.

These simplified controls are not a complete reproduction of the Kubernetes HPA controller.

### 3.7 Metric dependencies

HPA depends on valid metrics.

Resource-based CPU and memory scaling normally requires appropriate resource requests and an available metrics source.

Missing or stale metrics can prevent a scaling decision from being safely calculated.

The implementations explicitly reject missing metrics rather than treating missing information as zero utilization.

## 4. Vertical Pod Autoscaling

### 4.1 Concept

Vertical Pod Autoscaling adjusts CPU and memory resource requests for containers.

Unlike HPA, which changes replica count, VPA changes the resource configuration of individual containers.

For example:

| Resource | Existing request | Recommended request |
|---|---:|---:|
| CPU | 250m | 500m |
| Memory | 256 MiB | 512 MiB |

VPA evaluates historical resource consumption and calculates recommendations.

### 4.2 Recommendation calculation

The project uses a percentile-based approach.

For a set of CPU measurements:

\[
CPURecommendation =
P_{90}(CPUUsage)\times(1+SafetyMargin)
\]

For memory:

\[
MemoryRecommendation =
P_{90}(MemoryUsage)\times(1+SafetyMargin)
\]

Here:

- \(P_{90}\) represents the 90th percentile.
- Safety margin provides additional capacity.
- Configured resource limits bound the recommendations.

For example, if the 90th percentile CPU usage is 400m and the safety margin is 20%:

\[
400\times1.20=480m
\]

The recommended CPU request is 480m, provided that it does not exceed the configured CPU limit.

### 4.3 VPA operating modes

VPA supports several update modes.

| Mode | Behavior |
|---|---|
| Off | Generates recommendations without applying them |
| Initial | Applies recommendations when new pods are created |
| Recreate | Updates resources by evicting and recreating affected pods |
| Auto | Historically associated with automated updates; exact behavior depends on the VPA implementation and version |

VPA updates can cause pod restarts or recreation, depending on its update mode and implementation.

The sample programs implement recommendation generation, not a complete Kubernetes VPA controller.

### 4.4 HPA and VPA interaction

HPA and VPA can operate together, but their interaction requires careful configuration.

For example, consider an HPA policy that uses CPU utilization relative to CPU requests.

If VPA increases CPU requests, the same absolute CPU usage produces a lower utilization percentage.

This can reduce the replica recommendation.

Consequently, the two controllers can influence each other's decisions.

A common design approach is to use:

- HPA for CPU or custom-metric-based horizontal scaling.
- VPA in recommendation mode for resource analysis.
- Carefully selected metrics and update policies when both mechanisms operate together.

## 5. Cluster Autoscaling

### 5.1 Concept

Cluster Autoscaling adjusts the number of worker nodes available to a Kubernetes cluster.

HPA can request additional pods, but those pods still need infrastructure on which to run.

Consider this situation:

- A Deployment requires 10 replicas.
- Existing nodes have insufficient available resources.
- Several pods remain Pending.
- The cluster has permission and capacity to provision additional nodes.

A Cluster Autoscaler can identify eligible unschedulable pods and increase the node count.

### 5.2 Scheduling and resource requests

Kubernetes scheduling considers pod resource requests when determining whether a node can accommodate a pod.

The simplified CPU capacity condition is:

\[
AllocatedCPU + PodCPURequest
\leq NodeCPUCapacity
\]

The memory condition is:

\[
AllocatedMemory + PodMemoryRequest
\leq NodeMemoryCapacity
\]

Both conditions must be satisfied.

For example:

| Parameter | CPU | Memory |
|---|---:|---:|
| Node capacity | 4 CPU | 8 GiB |
| Existing allocation | 3 CPU | 6 GiB |
| New pod request | 1 CPU | 3 GiB |
| Scheduling result | Eligible | Ineligible |

Although sufficient CPU capacity exists, the memory requirement cannot be satisfied.

The pod therefore cannot be scheduled on that node.

### 5.3 Scale-up conditions

Cluster Autoscaling can increase infrastructure capacity when eligible pods cannot be scheduled because of insufficient node resources.

Additional nodes must satisfy relevant scheduling requirements, including:

- CPU requests
- Memory requests
- Node selectors
- Affinity and anti-affinity
- Taints and tolerations
- Topology constraints
- Storage and networking requirements

Adding a node does not guarantee that every Pending pod becomes schedulable.

### 5.4 Scale-down conditions

Scale-down is more complex than simply removing nodes with low CPU utilization.

A node can be considered for removal only when its workloads can be safely relocated and relevant constraints are satisfied.

Important considerations include:

- Pod disruption budgets
- Eviction restrictions
- Pod scheduling constraints
- Local storage
- DaemonSets
- System workloads
- Available replacement capacity

The C++ and JavaScript implementations demonstrate scale-up and resource-aware scheduling. They do not implement complete node eviction or disruption-budget logic.

## 6. Kubernetes Resource Requests and Limits

### 6.1 Resource requests

A resource request specifies the amount of CPU or memory a container requests.

Requests influence scheduling decisions.

A scheduler evaluates the resources requested by workloads against the allocatable capacity of nodes.

For CPU, a request of `500m` represents half a CPU core.

For memory, `512Mi` represents 512 mebibytes.

### 6.2 Resource limits

A resource limit establishes an upper resource boundary for a container.

CPU and memory limits have different operational consequences.

| Resource | Limit behavior |
|---|---|
| CPU | Excess CPU demand can result in throttling |
| Memory | Exceeding the enforced memory limit can result in container termination |

CPU is a compressible resource.

Memory is generally treated as a non-compressible resource.

A container exceeding its memory limit can be terminated with an OOM-related failure.

### 6.3 Requests versus limits

| Property | Request | Limit |
|---|---|---|
| Main purpose | Resource allocation and scheduling | Resource consumption boundary |
| CPU | Influences scheduling and utilization calculations | Controls CPU consumption |
| Memory | Influences scheduling | Enforces memory boundary |
| Relationship | Normally no greater than limit | Normally no smaller than request |

A container without correctly configured requests can produce unreliable scheduling and autoscaling behavior.

### 6.4 Resource contention

A node can experience resource contention when multiple workloads compete for available resources.

CPU contention can increase application latency.

Memory pressure can cause eviction or termination.

Resource specifications should therefore reflect actual workload behavior rather than arbitrary values.

## 7. Implementation Architecture

The five source files use a common conceptual model but deliberately different implementation approaches.

### 7.1 Python: Repository-independent simulation

The Python implementation provides a complete scaling simulation.

Its main components are:

| Component | Responsibility |
|---|---|
| `ResourceSpec` | Validates CPU and memory configuration |
| `Pod` | Tracks lifecycle and resource consumption |
| `Node` | Tracks allocated node capacity |
| `Deployment` | Manages replica count |
| `HPAConfig` | Defines horizontal scaling boundaries |
| `HorizontalPodAutoscaler` | Calculates replica recommendations |
| `VerticalPodAutoscaler` | Produces resource recommendations |
| `ClusterAutoscaler` | Schedules pods and expands node capacity |

The simulation includes multiple traffic scenarios.

It records:

- Replica count
- Ready pod count
- CPU utilization
- Memory utilization
- Scaling direction
- Node count

The VPA component uses historical samples to calculate recommendations.

The cluster component uses first-fit scheduling to assign Pending pods to nodes.

The Python program uses dataclasses, enums, exceptions, and assertions to maintain a clear domain model.

### 7.2 JavaScript: Event-driven scaling

The JavaScript implementation models scaling as an event-driven process.

Its main components are:

| Component | Responsibility |
|---|---|
| `Pod` | Tracks container state |
| `Deployment` | Manages pod replicas |
| `MetricCollector` | Represents asynchronous metrics collection |
| `HorizontalAutoscaler` | Performs asynchronous reconciliation |
| `VerticalAutoscaler` | Calculates resource recommendations |
| `ClusterNode` | Tracks resource allocation |
| `ClusterAutoscaler` | Schedules pods and adds nodes |

The implementation uses:

- Classes
- Maps
- Sets-compatible collection patterns
- Promises
- Async functions
- EventEmitter
- UUID-based identities
- Immutable policy objects

The `reconcile()` operation is asynchronous.

A reconciliation lock prevents concurrent scaling operations from modifying the same Deployment through the same autoscaler instance.

Events communicate operational changes, including successful reconciliation, node creation, and capacity failures.

### 7.3 C++17: Resource and scheduling engine

The C++17 implementation emphasizes explicit resource accounting.

Its major classes are:

- `Resources`
- `Pod`
- `Deployment`
- `HorizontalAutoscaler`
- `VerticalAutoscaler`
- `Node`
- `ClusterAutoscaler`

The implementation uses STL containers and algorithms.

Vectors maintain pod and node collections.

`count_if`, `min`, `max`, `sort`, and `ceil` implement domain operations.

The node scheduler tracks CPU and memory allocations independently.

Pod objects are referenced by node scheduling structures. Consequently, their addresses must remain valid during scheduling. The demonstration schedules pods after Deployment scaling and does not subsequently resize the Deployment while retaining node references.

The implementation uses exceptions for invalid configurations and insufficient cluster capacity.

### 7.4 Java 17: Enterprise resource governance

The Java implementation uses a service-oriented domain structure.

It contains:

- Immutable records for resource specifications and scaling policies.
- A dedicated Deployment model.
- A Pod lifecycle model.
- A metrics-provider interface.
- HPA reconciliation service.
- VPA recommendation service.
- Cluster node capacity management.
- Custom exception types.

The `MetricsProvider` interface separates metric acquisition from scaling policy evaluation.

This design makes it possible to replace the in-memory metrics provider with another implementation without changing the HPA service.

Java records provide immutable value objects for configuration and recommendation data.

Streams support filtering, aggregation, and collection operations.

### 7.5 PostgreSQL: Relational governance model

The database implementation stores scaling information in a relational structure.

The principal relationships are:

    Cluster
      |
      +-- Namespaces
             |
             +-- Deployments
                    |
                    +-- HPA Policies
                    |      |
                    |      +-- HPA Decisions
                    |
                    +-- VPA Policies
                    |      |
                    |      +-- VPA Recommendations
                    |
                    +-- Pods
                           |
                           +-- Resource Metrics
                           |
                           +-- Worker Nodes

The schema uses foreign keys, primary keys, unique constraints, check constraints, indexes, functions, procedures, triggers, and views.

It also demonstrates transactional replica updates and auditable scaling decisions.

The database records scaling decisions. Actual Kubernetes infrastructure changes must still be performed by an authorized controller or orchestration service.

## 8. PostgreSQL Workflow

The database supports several operational workflows.

### 8.1 Registering infrastructure

A cluster is registered first.

Namespaces are associated with clusters.

Worker nodes are registered with their CPU and memory capacities.

Deployments are associated with namespaces.

### 8.2 Configuring resource policies

Deployment records define:

- Desired replicas
- CPU requests
- Memory requests
- CPU limits
- Memory limits

HPA policies define:

- Minimum replicas
- Maximum replicas
- Target CPU utilization
- Optional memory utilization target
- Scaling tolerance
- Maximum scaling increments

VPA policies define:

- Recommendation percentile
- Safety margin
- Update mode

### 8.3 Recording operational metrics

Pod metrics are recorded with timestamps.

Each metric record contains:

- CPU consumption
- Memory consumption
- CPU utilization percentage
- Memory utilization percentage
- Collection status

The timestamp supports time-window analysis and identification of stale observations.

### 8.4 Evaluating HPA

The `evaluate_hpa()` function:

1. Retrieves and locks the HPA policy.
2. Retrieves and locks the associated Deployment.
3. Calculates average recent CPU utilization.
4. Calculates memory utilization when configured.
5. Calculates a desired replica count.
6. Applies tolerance and scaling limits.
7. Enforces minimum and maximum replicas.
8. Records the decision.
9. Returns the calculated result.

The function records a desired state. It does not create or terminate actual Kubernetes pods.

### 8.5 Generating VPA recommendations

The `generate_vpa_recommendation()` function:

1. Retrieves the VPA policy.
2. Reads recent resource measurements.
3. Calculates configured percentiles.
4. Applies the safety margin.
5. Bounds recommendations using configured limits.
6. Stores the recommendation.

The resulting record provides an auditable resource recommendation.

### 8.6 Transactional updates

The `apply_replica_count()` procedure validates replica counts against the active HPA policy.

The transaction example updates the desired replica count and records the corresponding infrastructure scaling event.

A transaction ensures that the database changes either commit together or roll back together.

## 9. Distinctions Between the Four Scaling Mechanisms

These mechanisms operate at different layers of Kubernetes infrastructure.

| Characteristic | HPA | VPA | Cluster Autoscaler | Requests and limits |
|---|---|---|---|---|
| Primary level | Workload | Container | Cluster | Container |
| Changes pod count | Yes | No | No, directly | No |
| Changes resource requests | No | Yes | No | Defines them |
| Adds worker nodes | No | No | Yes | No |
| Removes worker nodes | No | No | Yes | No |
| Controls CPU consumption | Indirectly | Indirectly | No | Yes, through limits |
| Influences scheduling | Through additional pods | Through changed requests | Through node capacity | Directly through requests |

A typical scaling workflow connects all four mechanisms.

    Increased application demand
              |
              v
       Metrics collection
              |
              v
       HPA evaluates demand
              |
              v
       Additional pod replicas
              |
              v
       Kubernetes scheduler
              |
        +-----+-----+
        |           |
     Capacity     Capacity
     available    unavailable
        |           |
        v           v
     Schedule    Pods remain
      pods       Pending
                    |
                    v
            Cluster Autoscaler
                    |
                    v
             New worker nodes
                    |
                    v
              Pod scheduling

VPA operates alongside this workflow by evaluating whether individual containers have appropriate CPU and memory requests.

## 10. Realistic Operational Scenario

Consider a production payment service with the following configuration:

| Parameter | Value |
|---|---:|
| Minimum replicas | 2 |
| Maximum replicas | 10 |
| CPU request | 500m |
| CPU limit | 1 CPU |
| Memory request | 256 MiB |
| Memory limit | 512 MiB |
| CPU utilization target | 70% |
| Memory utilization target | 80% |

During normal traffic, two replicas provide sufficient capacity.

During increased transaction volume, CPU utilization rises.

HPA calculates a higher replica recommendation.

The Deployment controller creates additional pods.

The scheduler attempts to assign those pods to available worker nodes.

If existing nodes have insufficient requested capacity, some pods remain Pending.

Cluster Autoscaling can provision additional worker nodes if the cluster configuration and infrastructure provider permit expansion.

Once the nodes become available and scheduling constraints are satisfied, the pods can start.

Meanwhile, VPA examines historical resource consumption.

If the application consistently uses more memory than its configured request, VPA can recommend a higher memory request.

This workflow illustrates why application scaling and infrastructure scaling must be coordinated.

## 11. Failure Conditions and Edge Cases

### 11.1 Missing metrics

HPA cannot reliably calculate resource-based recommendations when required metrics are unavailable.

The implementations reject missing measurements rather than interpreting them as zero.

### 11.2 CPU throttling

A container can request additional CPU while operating under a CPU limit.

Excess CPU demand may result in throttling.

This can increase application latency without terminating the container.

### 11.3 Out-of-memory termination

A container exceeding its memory limit can be terminated.

The Python, JavaScript, C++17, and Java implementations model this as an OOM-related pod failure.

In an actual Kubernetes environment, container restart behavior depends on the pod restart policy and workload controller.

### 11.4 Insufficient cluster capacity

A pod may remain Pending when no eligible node has enough allocatable resources.

Cluster expansion can also fail when:

- The configured node maximum is reached.
- The cloud provider cannot provision additional instances.
- Quotas are exhausted.
- Scheduling constraints prevent placement.

### 11.5 Invalid resource configurations

The implementations reject:

- Zero or negative requests.
- Zero or negative limits.
- CPU requests exceeding CPU limits.
- Memory requests exceeding memory limits.
- Invalid replica boundaries.
- Negative resource measurements.

### 11.6 Scaling instability

Rapidly changing metrics can cause repeated scale-up and scale-down operations.

Stabilization windows, tolerance, scaling velocity policies, and workload-specific thresholds help reduce unnecessary scaling activity.

### 11.7 VPA and HPA conflicts

Changing resource requests can change utilization percentages used by HPA.

This can produce unexpected scaling behavior if both controllers operate without a compatible policy.

### 11.8 Node removal

A node cannot safely be removed solely because its average utilization is low.

Workload eviction, replacement capacity, disruption budgets, and scheduling constraints must be considered.

## 12. Performance and Security Considerations

### 12.1 Performance

The implementations use simple in-memory collections to make scaling behavior understandable.

Their performance characteristics differ:

| Operation | Approach |
|---|---|
| Replica management | Linear in the number of added or removed pods |
| Average utilization | Linear in the number of ready pods |
| First-fit scheduling | Linear search across nodes for each pending pod |
| VPA percentile calculation | Sorting-based, \(O(n\log n)\) |
| Database metric retrieval | Indexed timestamp and pod lookups |

For larger clusters, scheduling and metric aggregation should use more efficient data structures and appropriately partitioned or aggregated metric storage.

### 12.2 Security

A production scaling system should enforce:

- Kubernetes RBAC.
- Least-privilege service accounts.
- Restricted permissions for scaling operations.
- Namespace isolation.
- Validated resource quotas.
- Secure metrics collection.
- Protected database credentials.
- TLS for service communication.
- Audit logging.
- Restricted access to cluster administration APIs.

Scaling authority should not automatically imply permission to modify unrelated workloads or infrastructure.

### 12.3 Cost governance

Autoscaling can increase infrastructure costs.

Useful governance controls include:

- Maximum replica counts.
- Maximum node counts.
- Namespace resource quotas.
- CPU and memory requests.
- Infrastructure budgets.
- Scaling event audits.
- Historical utilization analysis.

Cost limits should be balanced against application availability and performance requirements.

## 13. Technical Limitations

The project is an educational scaling and resource-governance model, not a replacement for Kubernetes control-plane components.

The following distinctions are important:

| Project implementation | Actual Kubernetes behavior |
|---|---|
| Simulated HPA calculation | Kubernetes HPA controller |
| Historical VPA recommendation | Kubernetes VPA recommender and updater |
| First-fit node scheduling | Kubernetes scheduler |
| Simulated node expansion | Cluster Autoscaler or another supported node-provisioning mechanism |
| In-memory resource accounting | Kubernetes node allocatable and resource accounting |
| PostgreSQL scaling records | Actual Kubernetes API state |

The implementations simplify several production behaviors.

They do not fully implement:

- Kubernetes API authentication.
- Informer caches and watch events.
- Pod disruption budgets.
- Node affinity and topology scheduling.
- Taints and tolerations.
- Container-level multi-resource accounting.
- Custom and external metrics adapters.
- Full VPA eviction behavior.
- Cloud-provider node provisioning.
- Workload availability guarantees.

The Python, JavaScript, C++17, and Java implementations are standalone simulations.

The PostgreSQL implementation provides relational persistence, policy evaluation, and operational reporting.

## 14. Execution Requirements

| Deliverable | Runtime | External dependencies |
|---|---|---|
| Python | Python 3.10+ | None |
| JavaScript | Node.js 18+ | None |
| C++17 | C++17 compiler | None |
| Java | Java 17 | None |
| PostgreSQL | PostgreSQL 14+ | None |

The Python and JavaScript files include validation and execution tests.

The C++17 and Java programs include test routines that run before the demonstration.

The PostgreSQL script creates its schema, tables, constraints, sample records, functions, procedures, views, indexes, and operational queries.

## 15. Important Terminology

| Term | Definition |
|---|---|
| Pod | Smallest deployable Kubernetes workload unit |
| Replica | An instance of a workload managed by a controller |
| Deployment | Controller that manages replicated stateless applications |
| HPA | Horizontal Pod Autoscaler |
| VPA | Vertical Pod Autoscaler |
| Cluster Autoscaler | Component that adjusts worker-node capacity |
| CPU request | CPU amount used for scheduling and resource-utilization calculations |
| CPU limit | Maximum CPU consumption enforced through throttling |
| Memory request | Memory amount used for scheduling |
| Memory limit | Enforced memory consumption boundary |
| Pending pod | Pod waiting for scheduling or another prerequisite |
| OOMKilled | Container termination caused by an out-of-memory condition |
| Node allocatable | Resources available for scheduling workloads after system reservations |
| Reconciliation | Process of comparing actual state with desired state and correcting differences |
| Resource utilization | Resource consumption relative to a defined capacity or request |
| Stabilization window | Period used to reduce unnecessary scaling reactions |
| Resource quota | Namespace-level constraint on resource consumption |
| Readiness | Whether a pod is ready to receive application traffic |
| Scheduling | Assignment of a pod to a suitable worker node |

## 16. Educational Learning Outcomes

The implementations demonstrate how application-level scaling, container resource allocation, and infrastructure capacity management interact.

The main technical distinctions are:

- HPA changes the number of replicas.
- VPA recommends or applies changes to container resource requests.
- Cluster Autoscaling changes worker-node capacity.
- Resource requests influence scheduling and utilization calculations.
- Resource limits constrain container resource consumption.

The combined workflow demonstrates how a Kubernetes environment can respond to changing application demand while maintaining resource boundaries, scheduling constraints, and operational governance.
