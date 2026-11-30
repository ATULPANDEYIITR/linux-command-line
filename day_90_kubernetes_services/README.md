# Kubernetes Services: Service Discovery and Traffic Routing

## Domain Scope

Kubernetes Services provide stable network identities for groups of Pods. Pods are replaceable workload instances with dynamically assigned network addresses. A Service provides a consistent access point even when individual Pods are created, terminated, rescheduled, or replaced.

This implementation examines five connected areas:

- Service discovery and DNS.
- ClusterIP networking.
- NodePort exposure.
- LoadBalancer integration.
- Traffic routing and endpoint management.

The implementations use different engineering approaches: Python simulates cluster operations, JavaScript models event-driven reconciliation, C++ implements a routing engine, Java provides enterprise domain modeling, and PostgreSQL maintains a relational representation of cluster resources.

## 1. Kubernetes Networking Architecture

### 1.1 Core components

| Component | Responsibility |
|---|---|
| Cluster | Logical Kubernetes environment |
| Namespace | Resource isolation and naming scope |
| Node | Machine that hosts workloads |
| Pod | Smallest deployable Kubernetes workload unit |
| Container port | Port exposed by a container |
| Service | Stable network identity for backend Pods |
| Selector | Label-based backend selection |
| EndpointSlice | Collection of service backend addresses |
| CoreDNS | Service-name resolution |
| kube-proxy | Implements Service networking rules in common configurations |
| CNI | Provides Pod networking and may enforce network policies |
| Cloud controller | Integrates supported cloud load-balancer infrastructure |

### 1.2 Resource relationship

    Kubernetes Cluster
          |
          +---- Namespaces
          |       |
          |       +---- Pods
          |       |      |
          |       |      +---- Labels
          |       |      +---- Container Ports
          |       |
          |       +---- Services
          |              |
          |              +---- Selectors
          |              +---- EndpointSlices
          |              +---- ClusterIP
          |              +---- NodePort
          |              +---- LoadBalancer
          |
          +---- Worker Nodes
          |
          +---- Networking Infrastructure
                 |
                 +---- CNI
                 +---- kube-proxy or replacement
                 +---- DNS
                 +---- External Load Balancer

A Service does not normally contain the application itself. It identifies the Pods that provide the application and offers a stable way to access them.

## 2. Service Discovery

Service discovery allows an application to locate another application without maintaining individual Pod IP addresses.

### 2.1 Label-based discovery

A Pod can have labels such as:

| Label | Value |
|---|---|
| `app` | `api` |
| `version` | `v1` |
| `environment` | `production` |

A Service selector containing `app=api` matches Pods carrying that label, regardless of their individual IP addresses.

A selector containing both `app=api` and `version=v1` requires both conditions to match.

Selectors use equality-based matching in these examples. Kubernetes also supports richer selector expressions in applicable workload and API resources.

### 2.2 DNS naming

A normal Kubernetes Service receives a DNS name based on its name and namespace.

General format:

`service-name.namespace.svc.cluster.local`

Example:

`api.production.svc.cluster.local`

The DNS name provides a stable reference while the underlying endpoints change.

Applications should generally use the Service DNS name rather than storing Pod IP addresses.

### 2.3 Namespace distinction

The namespace is part of the Service identity.

For example:

- `api.production.svc.cluster.local`
- `api.development.svc.cluster.local`

These names can identify different Services even when both use the same short name.

### 2.4 DNS and endpoint resolution

The discovery sequence is:

    Application
        |
        v
    DNS query
        |
        v
    CoreDNS
        |
        v
    Service DNS record
        |
        v
    Service virtual IP
        |
        v
    Service networking rules
        |
        v
    Ready backend endpoint

For a normal ClusterIP Service, DNS ordinarily resolves to the Service IP rather than an individual Pod IP.

Headless Services are a separate configuration. They do not allocate a normal ClusterIP and can provide DNS records associated with individual endpoints. The source implementations focus on normal Services.

## 3. ClusterIP

<badge color="success">Internal service exposure</badge>

<AsyncImage query="Kubernetes ClusterIP service networking architecture diagram client pods service virtual IP backend pods" aspectRatio="16:9" width="100%" />

ClusterIP is the default Kubernetes Service type.

It exposes a stable virtual IP address inside the cluster.

Example:

| Property | Value |
|---|---|
| Service | `api` |
| Namespace | `production` |
| ClusterIP | `10.96.0.10` |
| Service port | `80` |
| Target port | `8080` |

A client accesses:

`10.96.0.10:80`

The Service networking layer directs traffic to a selected backend Pod on port `8080`.

### 3.1 Traffic flow

    Frontend Pod
         |
         v
    api.production.svc.cluster.local
         |
         v
    ClusterIP: 10.96.0.10:80
         |
         v
    Service routing
         |
         +------> API Pod 1:8080
         |
         +------> API Pod 2:8080
         |
         +------> API Pod 3:8080

### 3.2 Characteristics

- Internal virtual IP.
- Stable DNS identity.
- Selector-based backend discovery.
- Supports TCP and UDP.
- Suitable for internal microservice communication.
- Does not independently provide public internet access.

ClusterIP is appropriate for databases, internal APIs, caching systems, and service-to-service communication.

## 4. NodePort

<badge color="info">Node-level exposure</badge>

<AsyncImage query="Kubernetes NodePort architecture external client worker nodes nodeport service backend pods diagram" aspectRatio="16:9" width="100%" />

NodePort exposes a Service through a port on cluster nodes.

The default Kubernetes NodePort allocation range is `30000-32767`, although clusters can configure a different range.

Example:

| Property | Value |
|---|---|
| Service | `api-nodeport` |
| Node IP | `192.168.1.11` |
| NodePort | `30080` |
| Service port | `80` |
| Target port | `8080` |

A client can access:

`192.168.1.11:30080`

The NodePort networking implementation forwards the request toward a suitable Service endpoint.

### 4.1 Traffic flow

    External Client
          |
          v
    Worker Node IP
          |
          v
    NodePort 30080
          |
          v
    Service Networking
          |
          +------> API Pod 1
          |
          +------> API Pod 2

### 4.2 Characteristics

- Exposes a Service on node addresses.
- Uses a configured NodePort.
- Can provide access through multiple nodes.
- Normally also receives a ClusterIP.
- Requires appropriate node and network firewall access.
- Does not automatically provide a cloud-managed public IP.

NodePort is useful for development, controlled network exposure, and environments where an external load balancer is managed separately.

## 5. LoadBalancer

<badge color="success">External load-balancer integration</badge>

<AsyncImage query="Kubernetes LoadBalancer service cloud external load balancer worker nodes NodePort backend pods architecture diagram" aspectRatio="16:9" width="100%" />

LoadBalancer requests an externally accessible load balancer through the Kubernetes infrastructure integration.

Example:

| Property | Value |
|---|---|
| Service | `api-public` |
| External IP | `203.0.113.20` |
| Service port | `443` |
| NodePort | `30443` |
| Target port | `8080` |

An external client connects to:

`203.0.113.20:443`

The infrastructure forwards traffic toward the Kubernetes Service and its eligible backend endpoints.

### 5.1 Traffic flow

    Internet Client
          |
          v
    External Load Balancer
          |
          v
    Kubernetes Service
          |
          v
    Service Networking
          |
          +------> API Pod 1
          |
          +------> API Pod 2

### 5.2 Characteristics

- Provides an external access mechanism.
- Requests infrastructure integration.
- Commonly uses a cloud-provider load balancer.
- Can integrate with external load-balancer controllers.
- Normally includes a ClusterIP and NodePort allocation, depending on configuration.
- Requires suitable infrastructure, networking and permissions.

A LoadBalancer Service does not itself implement an application-level reverse proxy. TLS termination, HTTP routing and advanced application-level policies may be provided by a separate ingress controller, Gateway implementation or external load balancer.

## 6. Comparison of Service Types

| Feature | ClusterIP | NodePort | LoadBalancer |
|---|---|---|---|
| Primary access | Internal | Node IP and port | External load balancer |
| ClusterIP | Yes | Normally yes | Normally yes |
| NodePort | No | Yes | Normally allocated |
| External IP | Not provided by type | Not provided by type | Requested |
| DNS discovery | Yes | Yes | Yes |
| Backend selection | Service endpoints | Service endpoints | Service endpoints |
| Typical use | Internal APIs | Controlled node exposure | Public or external access |
| Infrastructure dependency | Cluster networking | Node networking | External LB integration |

These are different exposure models, not three different backend application types.

All three can select the same group of Pods through their selectors.

## 7. Port Mapping and Traffic Routing

Three ports must be distinguished.

| Port | Meaning | Example |
|---|---|---|
| `port` | Port exposed by the Service | `80` |
| `targetPort` | Port receiving traffic on the backend Pod | `8080` |
| `nodePort` | Port exposed on cluster nodes | `30080` |

For example:

`NodePort 30080 -> Service port 80 -> Pod targetPort 8080`

A Service port does not have to equal the target port.

This separation allows application containers to listen on one port while clients use a different stable Service port.

### 7.1 Endpoint selection

A Service selector identifies candidate Pods.

The routing layer uses eligible endpoints and distributes traffic according to the actual networking implementation and configuration.

The examples implement round-robin selection in their local simulators.

Real Kubernetes traffic distribution is not guaranteed to follow round-robin ordering. kube-proxy modes, eBPF-based networking, session affinity and other implementation details affect behavior.

### 7.2 Readiness

A Pod may exist and still be unsuitable for traffic.

Readiness probes determine whether a container is ready to serve requests.

A failed readiness probe normally causes the endpoint to become ineligible for regular Service traffic.

This differs from liveness probes, which help determine whether a container should be restarted.

### 7.3 EndpointSlices

EndpointSlices represent the backend addresses associated with Services.

They provide a scalable way to represent service endpoints rather than requiring every consumer to process one large legacy Endpoints object.

The implementations model endpoint records with:

- Pod identity.
- Endpoint IP.
- Backend port.
- Readiness state.

A real Kubernetes cluster manages EndpointSlices through controllers and the Kubernetes API.

## 8. Python Implementation

**File:** `kubernetes_services.py`

The Python implementation provides a stateful cluster simulator.

### Main domain objects

| Class | Responsibility |
|---|---|
| `Pod` | Models workload instances |
| `Node` | Models worker nodes |
| `Endpoint` | Represents a backend address |
| `Service` | Models service configuration |
| `KubernetesCluster` | Maintains cluster state |

### Important operations

- `add_node()` registers worker nodes.
- `add_pod()` registers workloads.
- `add_service()` validates and registers Services.
- `reconcile_service()` evaluates selectors.
- `update_pod_readiness()` changes backend eligibility.
- `dns_lookup()` resolves Service names.
- `route()` selects a backend.
- `check_network_policy()` evaluates modeled traffic restrictions.
- `merge_configuration_report()` provides a service inventory.

### Engineering decisions

The implementation uses dictionaries for resource lookup and sets for allocation conflict detection.

Selector matching uses label equality. Endpoint reconciliation runs when Pods or Services are added and when readiness changes.

The implementation also models session affinity using client IP addresses.

The deterministic random generator makes routing demonstrations reproducible.

The included unit tests cover DNS, selector matching, readiness changes, NodePort, LoadBalancer, unavailable endpoints, duplicate resources and policy denials.

## 9. JavaScript Implementation

**File:** `kubernetes_services.js`

The JavaScript implementation uses an event-driven model.

### Main components

| Component | Responsibility |
|---|---|
| `Pod` | Validates and represents workloads |
| `Service` | Holds service configuration |
| `NetworkPolicyEngine` | Evaluates explicit traffic denials |
| `KubernetesCluster` | Maintains cluster state |
| `EventEmitter` | Publishes resource lifecycle events |

### Event-driven reconciliation

The cluster emits events when resources change.

| Event | Effect |
|---|---|
| `podAdded` | Reconciles matching Services |
| `podReadinessChanged` | Refreshes endpoint readiness |
| `podRemoved` | Removes the Pod from matching endpoints |
| `serviceAdded` | Publishes a new Service |
| `endpointsUpdated` | Reports endpoint reconciliation |

The model uses Maps for resource registries, Sets for allocated addresses and ports, and Promises for asynchronous health checks.

The round-robin cursor distributes successive requests across available endpoints.

This design separates resource lifecycle events from the routing operations that consume the resulting endpoint state.

## 10. C++17 Implementation

**File:** `kubernetes.cpp`

The C++ implementation focuses on a strongly structured routing engine.

### Domain types

- `Pod`
- `Node`
- `Endpoint`
- `NetworkRule`
- `Service`
- `KubernetesCluster`

### Main mechanisms

The cluster stores resources using ordered maps and allocation sets.

The routing operation follows this sequence:

    Request
       |
       v
    Find Service
       |
       v
    Validate Entry Type
       |
       v
    Check Worker Node
       |
       v
    Evaluate Network Rules
       |
       v
    Find Ready Endpoints
       |
       v
    Apply Session Affinity
       |
       v
    Select Endpoint
       |
       v
    Return Routing Result

The implementation uses `std::optional` for optional addresses and NodePorts, STL algorithms for matching and selection, and exceptions for invalid resource states.

The service endpoint selection is based on a ready-endpoint collection and a rotating index.

### Complexity considerations

Let:

- `P` represent the number of Pods.
- `S` represent the number of Services.
- `E` represent the number of endpoints in a Service.
- `L` represent the number of labels in a selector.

A basic selector reconciliation requires approximately `O(P × L)` comparisons per Service.

Routing endpoint filtering requires `O(E)` in this implementation.

A production implementation would use indexed endpoint registries, cached ready-endpoint collections and incremental reconciliation to reduce repeated scanning.

## 11. Java 17 Implementation

**File:** `KubernetesServices.java`

The Java implementation provides an enterprise-oriented domain model.

It separates:

- Resource definitions.
- Validation.
- Service discovery.
- Endpoint reconciliation.
- Network policy evaluation.
- Routing decisions.
- Health reporting.

### Domain modeling

Java records represent immutable values such as:

- `Node`
- `Endpoint`
- `RoutingResult`
- `HealthReport`
- `NetworkRule`

Enums represent controlled lifecycle and service states.

The `ServiceDiscovery` interface separates resource lookup from the implementation of cluster storage.

The `Cluster` class coordinates resource management and routing.

### State management

The implementation distinguishes three service health conditions:

| State | Meaning |
|---|---|
| `ACTIVE` | All discovered endpoints are ready |
| `DEGRADED` | Some endpoints are ready |
| `UNAVAILABLE` | No endpoints are ready |

These health states are application-level reporting decisions, not Kubernetes Service API status values.

### Concurrency considerations

Concurrent collections are used for resource registries and session-affinity storage.

Service endpoint selection is synchronized to protect the routing cursor and affinity state.

The implementation demonstrates domain separation, validation boundaries and immutable routing results.

## 12. PostgreSQL Implementation

**File:** `kubernetes_services.sql`

The PostgreSQL script models the resource relationships in a relational database.

### Relational schema

| Table | Purpose |
|---|---|
| `clusters` | Cluster metadata |
| `namespaces` | Namespace identity |
| `nodes` | Worker-node inventory |
| `pods` | Pod lifecycle and addressing |
| `pod_labels` | Label-based discovery |
| `container_ports` | Backend port configuration |
| `services` | Service configuration |
| `service_selectors` | Service-to-Pod selection criteria |
| `endpoint_slices` | Endpoint grouping |
| `service_endpoints` | Backend endpoint records |
| `network_policies` | Modeled traffic restrictions |
| `routing_logs` | Routing decisions and failures |

### Database integrity

Primary keys uniquely identify resources.

Foreign keys enforce relationships between namespaces, Pods, Services and endpoints.

Unique constraints prevent duplicate service names within namespaces and duplicate allocated addresses or NodePorts in the modeled schema.

Check constraints validate:

- IPv4 address family.
- Port ranges.
- NodePort ranges.
- Service-type-specific configuration.
- Valid policy actions.

Indexes support selector lookup, endpoint inspection, resource reporting and routing audit queries.

### Endpoint reconciliation

The `reconcile_service()` function:

1. Identifies the Service namespace.
2. Reads the target port.
3. Creates or reuses its EndpointSlice.
4. Removes the previous endpoint records.
5. Finds Pods in the correct namespace.
6. Checks the required labels.
7. Checks backend container ports.
8. Records readiness.

The function returns the number of inserted endpoints.

It is designed to be repeatable, so executing reconciliation again replaces the managed endpoint state.

### Transaction management

Sample resources are created within a transaction.

The readiness update demonstrates how endpoint state can be updated atomically.

The `record_routing()` procedure records successful routing decisions and common failure conditions.

The SQL model is an analytical and educational representation, not a replacement for Kubernetes API servers or controllers.

## 13. Practical Traffic Scenarios

### Scenario A: Internal microservice communication

A frontend application communicates with an internal API.

Configuration:

- Frontend namespace: `frontend`
- Backend namespace: `production`
- Service: `api`
- Service type: `ClusterIP`
- Service port: `80`
- Target port: `8080`

The frontend uses the Service DNS name instead of directly accessing an API Pod.

### Scenario B: Development access

A developer accesses an application using a worker-node address.

Configuration:

- Node IP: `192.168.1.11`
- NodePort: `30080`
- Service port: `80`
- Target port: `8080`

The node must be reachable and its firewall must permit the connection.

### Scenario C: Public application access

An application requires externally accessible traffic.

Configuration:

- Service type: `LoadBalancer`
- External IP: `203.0.113.20`
- Service port: `443`
- Backend target port: `8080`

The external load-balancer infrastructure must be provisioned and operational.

### Scenario D: Backend failure

An API deployment has three Pods.

Initially:

| Pod | Readiness |
|---|---|
| `api-1` | Ready |
| `api-2` | Ready |
| `api-3` | Ready |

After a readiness failure:

| Pod | Readiness |
|---|---|
| `api-1` | NotReady |
| `api-2` | Ready |
| `api-3` | Ready |

The Service continues to have two eligible endpoints.

If every backend becomes unavailable, requests cannot be successfully routed to an application endpoint.

### Scenario E: Network restriction

A network policy prevents traffic from the frontend namespace to the production API on port `80`.

The Service can still exist, resolve through DNS and contain healthy endpoints. Traffic can nevertheless be denied by network-policy enforcement.

This distinction is important: service discovery does not imply network authorization.

## 14. Security Considerations

### Service exposure

- Use ClusterIP for internal-only application communication.
- Expose NodePort only when node-level access is required.
- Use LoadBalancer exposure with suitable firewall and access controls.
- Avoid unnecessary public exposure of database Services.

### Network policies

NetworkPolicies can restrict ingress and egress traffic when the cluster's networking implementation supports enforcement.

A policy's effective behavior depends on its selectors, policy types, rules and the applicable CNI implementation.

A database Service should generally accept connections only from authorized application workloads.

### Least privilege

Use Kubernetes RBAC to restrict who can create, update or delete Services, Pods, EndpointSlices and NetworkPolicies.

A user who can change a Service selector may redirect traffic to unintended workloads.

### Encryption

Use TLS for sensitive application traffic.

Encryption between application components should be designed independently of Service type.

A ClusterIP does not automatically encrypt network communication.

### Address management

Avoid manually assigning conflicting ClusterIPs, NodePorts or external IPs.

Production clusters should use their configured allocation and infrastructure integration mechanisms.

### Auditability

Monitor:

- Service creation and modification.
- Endpoint changes.
- Readiness failures.
- External IP allocation.
- Unexpected NodePort exposure.
- Network-policy changes.
- Traffic failures.

The SQL routing audit demonstrates how decisions can be recorded for analysis.

## 15. Failure Modes and Troubleshooting

| Symptom | Possible cause | Investigation |
|---|---|---|
| DNS name does not resolve | DNS configuration or missing Service | Inspect Service and CoreDNS |
| ClusterIP connection fails | Network routing or backend problem | Inspect Service and endpoints |
| No endpoints | Selector mismatch | Compare Service selectors and Pod labels |
| Endpoint not receiving traffic | Pod not ready | Inspect readiness probes |
| Connection refused | Wrong target port or application listener | Check container ports |
| NodePort inaccessible | Firewall or node networking | Inspect node reachability |
| LoadBalancer pending | Infrastructure integration failure | Inspect Service events |
| External traffic blocked | Firewall or policy restriction | Inspect network controls |
| Intermittent failures | Unhealthy endpoints or network issues | Inspect EndpointSlices and Pod events |
| Database inaccessible | Wrong port or restrictive policy | Verify Service and network configuration |

Useful operational commands:

- `kubectl get services -A`
- `kubectl get pods -A -o wide`
- `kubectl get endpointslices -A`
- `kubectl describe service api -n production`
- `kubectl get networkpolicies -A`
- `kubectl get events -A --sort-by=.lastTimestamp`
- `kubectl get nodes -o wide`

For a specific Service, inspect its selectors, endpoints, readiness and target port before investigating more complex networking problems.

## 16. Limitations of the Implementations

The five implementations intentionally simulate important Service behavior without recreating an entire Kubernetes networking stack.

| Area | Implementation scope | Actual Kubernetes behavior |
|---|---|---|
| DNS | Deterministic name resolution | CoreDNS and cluster DNS configuration |
| Endpoint selection | Local round-robin | Networking implementation dependent |
| ClusterIP | Simulated virtual address | Service networking rules |
| NodePort | Validated node and port | Node networking and forwarding |
| LoadBalancer | Simulated external address | Cloud or external infrastructure |
| EndpointSlices | In-memory or relational representation | Kubernetes-managed API objects |
| Readiness | Direct state updates | Probe-driven controller behavior |
| NetworkPolicy | Explicit deny rules | CNI-enforced ingress and egress policy |
| Session affinity | Client-IP mapping | Configured Service affinity behavior |

The examples do not implement real packet forwarding, kube-proxy, eBPF, CNI networking, cloud load-balancer provisioning, TLS termination or the Kubernetes API.

They also do not reproduce all Kubernetes traffic policies, including `externalTrafficPolicy`, `internalTrafficPolicy`, topology-aware routing and terminating-endpoint behavior.

## 17. Execution Requirements

| Implementation | Runtime | Dependencies |
|---|---|---|
| Python | Python 3.10+ | Standard library |
| JavaScript | Node.js 18+ | Node.js standard library |
| C++17 | C++17 compiler | Standard library |
| Java | Java 17 | Java standard library |
| PostgreSQL | PostgreSQL 14+ | PostgreSQL database |

### Python

Run `python kubernetes_services.py`.

The script executes the simulator and its unit tests.

### JavaScript

Run `node kubernetes_services.js`.

The script demonstrates event-driven endpoint updates, routing, health checks and policy enforcement.

### C++17

Compile using:

`g++ -std=c++17 -O2 -Wall -Wextra -pedantic kubernetes.cpp -o kubernetes`

Run using:

`./kubernetes`

### Java 17

Compile using:

`javac KubernetesServices.java`

Run using:

`java KubernetesServices`

Assertions can be enabled explicitly using `java -ea KubernetesServices`.

### PostgreSQL

Execute the complete SQL script against a PostgreSQL 14 or newer database.

The script creates the `k8s` schema, its database objects, sample resources, reconciliation functions, reporting views and operational queries.

The sample uses the `public` documentation address ranges for illustrative IP values. These addresses are not intended to represent routable production infrastructure.

## 18. Technical Distinctions

The central distinctions are:

- A Pod is a workload instance.
- A label identifies workload attributes.
- A selector identifies matching Pods.
- An EndpointSlice represents backend network addresses.
- A Service provides stable network access to eligible endpoints.
- ClusterIP provides an internal virtual service address.
- NodePort exposes a service through node addresses and a port.
- LoadBalancer requests externally accessible load-balancer integration.
- DNS provides name-based service discovery.
- Readiness controls endpoint eligibility.
- NetworkPolicy governs permitted traffic when enforced by a compatible networking implementation.

These mechanisms operate together, but each has a separate responsibility.
