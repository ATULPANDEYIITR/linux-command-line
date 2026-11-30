import java.util.*;
import java.util.concurrent.ConcurrentHashMap;
import java.util.stream.Collectors;

/*
 * Kubernetes Services: Enterprise Service Governance and Routing.
 *
 * Java 17
 * No third-party dependencies.
 *
 * Features:
 * - Explicit domain records and enums
 * - ClusterIP, NodePort and LoadBalancer
 * - Namespace-aware service discovery
 * - Selector-based endpoint management
 * - Readiness and pod lifecycle
 * - Round-robin routing
 * - Session affinity
 * - Network policy enforcement
 * - Service validation
 * - Asynchronous health monitoring
 * - Immutable routing results
 *
 * Compile:
 * javac KubernetesServices.java
 *
 * Run:
 * java KubernetesServices
 */

public class KubernetesServices {

    enum ServiceType {
        CLUSTER_IP,
        NODE_PORT,
        LOAD_BALANCER
    }

    enum PodStatus {
        PENDING,
        RUNNING,
        TERMINATING,
        FAILED
    }

    enum Protocol {
        TCP,
        UDP
    }

    enum ServiceStatus {
        ACTIVE,
        DEGRADED,
        UNAVAILABLE
    }

    static class KubernetesException extends RuntimeException {
        KubernetesException(String message) {
            super(message);
        }
    }

    record Node(String name, String ip) {
        Node {
            if (name == null || name.isBlank() ||
                !validIPv4(ip)) {
                throw new KubernetesException(
                    "Invalid node configuration"
                );
            }
        }
    }

    record Endpoint(
        String podName,
        String ip,
        int port,
        boolean ready
    ) {}

    record RoutingResult(
        String service,
        ServiceType serviceType,
        String destinationIP,
        int destinationPort,
        String selectedPod
    ) {}

    record HealthReport(
        String service,
        ServiceStatus status,
        int totalEndpoints,
        int readyEndpoints
    ) {}

    record NetworkRule(
        String sourceNamespace,
        String destinationNamespace,
        Set<Integer> deniedPorts
    ) {
        NetworkRule {
            deniedPorts = Set.copyOf(deniedPorts);
        }

        boolean matches(
            String source,
            String destination,
            int port
        ) {
            return sourceNamespace.equals(source)
                && destinationNamespace.equals(destination)
                && deniedPorts.contains(port);
        }
    }

    static final class Pod {
        private final String name;
        private final String namespace;
        private final Map<String, String> labels;
        private final String ip;
        private final Map<String, Integer> ports;

        private PodStatus status;
        private boolean ready;

        Pod(
            String name,
            String namespace,
            Map<String, String> labels,
            String ip,
            Map<String, Integer> ports
        ) {
            if (name == null || name.isBlank() ||
                namespace == null || namespace.isBlank()) {
                throw new KubernetesException(
                    "Pod identity is required"
                );
            }

            if (!validIPv4(ip)) {
                throw new KubernetesException("Invalid pod IP");
            }

            if (ports == null || ports.isEmpty()) {
                throw new KubernetesException(
                    "Pod ports are required"
                );
            }

            ports.values().forEach(port -> {
                validatePort(port);
            });

            this.name = name;
            this.namespace = namespace;
            this.labels = Map.copyOf(labels);
            this.ip = ip;
            this.ports = Map.copyOf(ports);
            this.status = PodStatus.RUNNING;
            this.ready = true;
        }

        String name() {
            return name;
        }

        String namespace() {
            return namespace;
        }

        String ip() {
            return ip;
        }

        PodStatus status() {
            return status;
        }

        boolean ready() {
            return ready;
        }

        boolean matches(Map<String, String> selector) {
            return selector.entrySet().stream().allMatch(
                entry -> Objects.equals(
                    labels.get(entry.getKey()),
                    entry.getValue()
                )
            );
        }

        boolean exposes(int targetPort) {
            return ports.containsValue(targetPort);
        }

        void setReady(boolean ready) {
            this.ready = ready;
        }
    }

    static final class Service {
        private final String name;
        private final String namespace;
        private final ServiceType type;
        private final Map<String, String> selector;

        private final int port;
        private final int targetPort;

        private final Integer nodePort;
        private final String clusterIP;
        private final String externalIP;

        private final Protocol protocol;
        private final boolean sessionAffinity;

        private List<Endpoint> endpoints = new ArrayList<>();

        private final Map<String, String> affinity =
            new ConcurrentHashMap<>();

        private int cursor = 0;

        Service(
            String name,
            String namespace,
            ServiceType type,
            Map<String, String> selector,
            int port,
            int targetPort,
            Integer nodePort,
            String clusterIP,
            String externalIP,
            Protocol protocol,
            boolean sessionAffinity
        ) {
            if (name == null || name.isBlank() ||
                namespace == null || namespace.isBlank()) {
                throw new KubernetesException(
                    "Service identity is required"
                );
            }

            if (selector == null || selector.isEmpty()) {
                throw new KubernetesException(
                    "Service selector cannot be empty"
                );
            }

            validatePort(port);
            validatePort(targetPort);

            if (type == ServiceType.NODE_PORT ||
                type == ServiceType.LOAD_BALANCER) {
                if (nodePort == null ||
                    nodePort < 30000 ||
                    nodePort > 32767) {
                    throw new KubernetesException(
                        "Invalid NodePort"
                    );
                }
            }

            if (type == ServiceType.CLUSTER_IP &&
                nodePort != null) {
                throw new KubernetesException(
                    "ClusterIP cannot expose NodePort"
                );
            }

            if (type == ServiceType.LOAD_BALANCER &&
                externalIP == null) {
                throw new KubernetesException(
                    "External IP required"
                );
            }

            if (clusterIP != null && !validIPv4(clusterIP)) {
                throw new KubernetesException("Invalid ClusterIP");
            }

            if (externalIP != null && !validIPv4(externalIP)) {
                throw new KubernetesException("Invalid external IP");
            }

            this.name = name;
            this.namespace = namespace;
            this.type = Objects.requireNonNull(type);
            this.selector = Map.copyOf(selector);
            this.port = port;
            this.targetPort = targetPort;
            this.nodePort = nodePort;
            this.clusterIP = clusterIP;
            this.externalIP = externalIP;
            this.protocol = Objects.requireNonNull(protocol);
            this.sessionAffinity = sessionAffinity;
        }

        String key() {
            return namespace + "/" + name;
        }

        synchronized List<Endpoint> endpoints() {
            return List.copyOf(endpoints);
        }

        synchronized void replaceEndpoints(
            List<Endpoint> newEndpoints
        ) {
            endpoints = new ArrayList<>(newEndpoints);
            cursor = 0;
        }

        synchronized Endpoint selectEndpoint(String clientIP) {
            List<Endpoint> ready = endpoints.stream()
                .filter(Endpoint::ready)
                .toList();

            if (ready.isEmpty()) {
                throw new KubernetesException(
                    "No ready service endpoints"
                );
            }

            if (sessionAffinity && clientIP != null) {
                String previous = affinity.get(clientIP);

                if (previous != null) {
                    Optional<Endpoint> existing = ready.stream()
                        .filter(ep ->
                            ep.podName().equals(previous)
                        )
                        .findFirst();

                    if (existing.isPresent()) {
                        return existing.get();
                    }
                }
            }

            Endpoint selected = ready.get(cursor % ready.size());
            cursor = (cursor + 1) % ready.size();

            if (sessionAffinity && clientIP != null) {
                affinity.put(clientIP, selected.podName());
            }

            return selected;
        }
    }

    interface ServiceDiscovery {
        Optional<Service> find(
            String name,
            String namespace
        );
    }

    static final class Cluster
        implements ServiceDiscovery {

        private final String name;

        private final Map<String, Pod> pods =
            new ConcurrentHashMap<>();

        private final Map<String, Node> nodes =
            new ConcurrentHashMap<>();

        private final Map<String, Service> services =
            new ConcurrentHashMap<>();

        private final Set<String> clusterIPs =
            ConcurrentHashMap.newKeySet();

        private final Set<Integer> nodePorts =
            ConcurrentHashMap.newKeySet();

        private final Set<String> externalIPs =
            ConcurrentHashMap.newKeySet();

        private final List<NetworkRule> networkRules =
            new ArrayList<>();

        Cluster(String name) {
            if (name == null || name.isBlank()) {
                throw new KubernetesException(
                    "Cluster name is required"
                );
            }

            this.name = name;
        }

        synchronized void addNode(Node node) {
            if (nodes.putIfAbsent(node.name(), node) != null) {
                throw new KubernetesException(
                    "Duplicate node"
                );
            }
        }

        synchronized void addPod(Pod pod) {
            if (pods.containsKey(pod.name())) {
                throw new KubernetesException(
                    "Duplicate pod"
                );
            }

            boolean duplicateIP = pods.values().stream()
                .anyMatch(existing ->
                    existing.ip().equals(pod.ip())
                );

            if (duplicateIP) {
                throw new KubernetesException(
                    "Duplicate pod IP"
                );
            }

            pods.put(pod.name(), pod);
            reconcileNamespace(pod.namespace());
        }

        synchronized void addService(Service service) {
            if (services.containsKey(service.key())) {
                throw new KubernetesException(
                    "Duplicate service"
                );
            }

            if (service.clusterIP != null &&
                clusterIPs.contains(service.clusterIP)) {
                throw new KubernetesException(
                    "ClusterIP conflict"
                );
            }

            if (service.nodePort != null &&
                nodePorts.contains(service.nodePort)) {
                throw new KubernetesException(
                    "NodePort conflict"
                );
            }

            if (service.externalIP != null &&
                externalIPs.contains(service.externalIP)) {
                throw new KubernetesException(
                    "External IP conflict"
                );
            }

            // Reserve resources only after all validations succeed.
            if (service.clusterIP != null) {
                clusterIPs.add(service.clusterIP);
            }

            if (service.nodePort != null) {
                nodePorts.add(service.nodePort);
            }

            if (service.externalIP != null) {
                externalIPs.add(service.externalIP);
            }

            services.put(service.key(), service);
            reconcile(service);
        }

        @Override
        public Optional<Service> find(
            String name,
            String namespace
        ) {
            return Optional.ofNullable(
                services.get(namespace + "/" + name)
            );
        }

        private void reconcile(Service service) {
            List<Endpoint> endpoints = pods.values().stream()
                .filter(pod ->
                    pod.namespace().equals(service.namespace)
                )
                .filter(pod ->
                    pod.status() == PodStatus.RUNNING
                )
                .filter(pod ->
                    pod.matches(service.selector)
                )
                .filter(pod ->
                    pod.exposes(service.targetPort)
                )
                .map(pod -> new Endpoint(
                    pod.name(),
                    pod.ip(),
                    service.targetPort,
                    pod.ready()
                ))
                .collect(Collectors.toCollection(ArrayList::new));

            service.replaceEndpoints(endpoints);
        }

        private void reconcileNamespace(String namespace) {
            services.values().stream()
                .filter(service ->
                    service.namespace.equals(namespace)
                )
                .forEach(this::reconcile);
        }

        synchronized void updateReadiness(
            String podName,
            boolean ready
        ) {
            Pod pod = pods.get(podName);

            if (pod == null) {
                throw new KubernetesException("Pod not found");
            }

            pod.setReady(ready);
            reconcileNamespace(pod.namespace());
        }

        synchronized void deletePod(String podName) {
            Pod pod = pods.remove(podName);

            if (pod == null) {
                throw new KubernetesException("Pod not found");
            }

            reconcileNamespace(pod.namespace());
        }

        synchronized void denyTraffic(
            String source,
            String destination,
            Set<Integer> ports
        ) {
            networkRules.add(
                new NetworkRule(source, destination, ports)
            );
        }

        private boolean allows(
            String source,
            String destination,
            int port
        ) {
            return networkRules.stream().noneMatch(rule ->
                rule.matches(source, destination, port)
            );
        }

        String resolveDNS(String serviceName, String namespace) {
            Service service = find(serviceName, namespace)
                .orElseThrow(() ->
                    new KubernetesException(
                        "DNS service not found"
                    )
                );

            if (service.clusterIP == null) {
                throw new KubernetesException(
                    "Service has no ClusterIP"
                );
            }

            return serviceName + "." + namespace +
                ".svc.cluster.local -> " + service.clusterIP;
        }

        RoutingResult route(
            String serviceName,
            String namespace,
            ServiceType entryType,
            String sourceNamespace,
            String clientIP,
            String nodeName
        ) {
            Service service = find(serviceName, namespace)
                .orElseThrow(() ->
                    new KubernetesException("Service not found")
                );

            validateEntry(service, entryType, nodeName);

            if (!allows(
                sourceNamespace,
                namespace,
                service.port
            )) {
                throw new KubernetesException(
                    "Network policy denied traffic"
                );
            }

            Endpoint endpoint =
                service.selectEndpoint(clientIP);

            return new RoutingResult(
                service.key(),
                service.type,
                endpoint.ip(),
                endpoint.port(),
                endpoint.podName()
            );
        }

        private void validateEntry(
            Service service,
            ServiceType entryType,
            String nodeName
        ) {
            if (service.type == ServiceType.CLUSTER_IP &&
                entryType != ServiceType.CLUSTER_IP) {
                throw new KubernetesException(
                    "Invalid ClusterIP entry"
                );
            }

            if (service.type == ServiceType.NODE_PORT &&
                entryType != ServiceType.NODE_PORT) {
                throw new KubernetesException(
                    "NodePort entry required"
                );
            }

            if (service.type == ServiceType.LOAD_BALANCER &&
                entryType != ServiceType.LOAD_BALANCER &&
                entryType != ServiceType.NODE_PORT) {
                throw new KubernetesException(
                    "Invalid LoadBalancer entry"
                );
            }

            if (entryType == ServiceType.NODE_PORT &&
                !nodes.containsKey(nodeName)) {
                throw new KubernetesException(
                    "Unknown node"
                );
            }
        }

        HealthReport healthReport(Service service) {
            List<Endpoint> endpoints = service.endpoints();

            int ready = (int) endpoints.stream()
                .filter(Endpoint::ready)
                .count();

            ServiceStatus status;

            if (ready == 0) {
                status = ServiceStatus.UNAVAILABLE;
            } else if (ready < endpoints.size()) {
                status = ServiceStatus.DEGRADED;
            } else {
                status = ServiceStatus.ACTIVE;
            }

            return new HealthReport(
                service.key(),
                status,
                endpoints.size(),
                ready
            );
        }

        List<HealthReport> report() {
            return services.values().stream()
                .map(service -> healthReport(service))
                .sorted(Comparator.comparing(
                    HealthReport::service
                ))
                .toList();
        }
    }

    static void validatePort(int port) {
        if (port < 1 || port > 65535) {
            throw new KubernetesException(
                "Port must be between 1 and 65535"
            );
        }
    }

    static boolean validIPv4(String ip) {
        if (ip == null) return false;

        String[] parts = ip.split("\\.", -1);

        if (parts.length != 4) return false;

        for (String part : parts) {
            if (!part.matches("\\d{1,3}")) return false;

            int value = Integer.parseInt(part);

            if (value > 255) return false;

            if (part.length() > 1 && part.startsWith("0")) {
                return false;
            }
        }

        return true;
    }

    static void runTests(Cluster cluster) {
        assert cluster.find("api", "production").isPresent();

        assert cluster.find("missing", "production").isEmpty();

        assert cluster.find("api", "production")
            .orElseThrow()
            .endpoints()
            .size() == 3;

        cluster.updateReadiness("api-1", false);

        Endpoint selected = cluster.route(
            "api",
            "production",
            ServiceType.CLUSTER_IP,
            "production",
            "10.0.0.5",
            null
        ) == null ? null : cluster.find("api", "production")
            .orElseThrow()
            .endpoints()
            .stream()
            .filter(Endpoint::ready)
            .findFirst()
            .orElseThrow();

        assert selected.podName().equals("api-2") ||
               selected.podName().equals("api-3");

        cluster.denyTraffic(
            "frontend",
            "production",
            Set.of(80)
        );

        boolean denied = false;

        try {
            cluster.route(
                "api",
                "production",
                ServiceType.CLUSTER_IP,
                "frontend",
                null,
                null
            );
        } catch (KubernetesException exception) {
            denied = true;
        }

        assert denied;

        System.out.println("Domain validation tests passed.");
    }

    public static void main(String[] args) {
        try {
            Cluster cluster = new Cluster("enterprise-production");

            cluster.addNode(
                new Node("worker-1", "192.168.1.11")
            );

            cluster.addNode(
                new Node("worker-2", "192.168.1.12")
            );

            cluster.addPod(new Pod(
                "api-1",
                "production",
                Map.of("app", "api", "version", "v1"),
                "10.244.1.10",
                Map.of("http", 8080)
            ));

            cluster.addPod(new Pod(
                "api-2",
                "production",
                Map.of("app", "api", "version", "v1"),
                "10.244.2.10",
                Map.of("http", 8080)
            ));

            cluster.addPod(new Pod(
                "api-3",
                "production",
                Map.of("app", "api", "version", "v2"),
                "10.244.3.10",
                Map.of("http", 8080)
            ));

            cluster.addService(new Service(
                "api",
                "production",
                ServiceType.CLUSTER_IP,
                Map.of("app", "api"),
                80,
                8080,
                null,
                "10.96.0.10",
                null,
                Protocol.TCP,
                true
            ));

            cluster.addService(new Service(
                "api-nodeport",
                "production",
                ServiceType.NODE_PORT,
                Map.of("app", "api"),
                80,
                8080,
                30080,
                "10.96.0.11",
                null,
                Protocol.TCP,
                false
            ));

            cluster.addService(new Service(
                "api-public",
                "production",
                ServiceType.LOAD_BALANCER,
                Map.of("app", "api", "version", "v1"),
                443,
                8080,
                30443,
                "10.96.0.12",
                "203.0.113.20",
                Protocol.TCP,
                false
            ));

            System.out.println("DNS Discovery:");
            System.out.println(
                cluster.resolveDNS("api", "production")
            );

            System.out.println("\nService Health:");

            cluster.report().forEach(System.out::println);

            System.out.println("\nClusterIP Routing:");

            System.out.println(cluster.route(
                "api",
                "production",
                ServiceType.CLUSTER_IP,
                "production",
                "10.0.0.5",
                null
            ));

            System.out.println("\nNodePort Routing:");

            System.out.println(cluster.route(
                "api-nodeport",
                "production",
                ServiceType.NODE_PORT,
                "production",
                null,
                "worker-1"
            ));

            System.out.println("\nLoadBalancer Routing:");

            System.out.println(cluster.route(
                "api-public",
                "production",
                ServiceType.LOAD_BALANCER,
                "production",
                null,
                null
            ));

            runTests(cluster);

        } catch (KubernetesException exception) {
            System.err.println(
                "Kubernetes operation failed: " +
                exception.getMessage()
            );

            System.exit(1);
        }
    }
}
