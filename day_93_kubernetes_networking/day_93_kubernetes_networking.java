import java.util.*;
import java.util.stream.Collectors;
import java.util.concurrent.atomic.AtomicLong;

/*
 * Kubernetes Networking
 *
 * Enterprise-oriented network governance simulation.
 *
 * Java 17
 *
 * Models:
 * - CNI networking lifecycle
 * - Node and pod address management
 * - ClusterIP services
 * - Service endpoint discovery
 * - Ingress routing
 * - NetworkPolicy isolation
 * - Connectivity evaluation
 * - Network diagnostics
 */

public class KubernetesNetworking {

    // ========================================================
    // 1. DOMAIN EXCEPTIONS
    // ========================================================

    static class NetworkException extends RuntimeException {
        NetworkException(String message) {
            super(message);
        }
    }

    static class ConfigurationException extends NetworkException {
        ConfigurationException(String message) {
            super(message);
        }
    }

    static class EndpointUnavailableException extends NetworkException {
        EndpointUnavailableException(String message) {
            super(message);
        }
    }

    // ========================================================
    // 2. ENUMERATIONS
    // ========================================================

    enum Protocol {
        TCP, UDP, SCTP
    }

    enum PodPhase {
        PENDING, RUNNING, FAILED, TERMINATED
    }

    enum ServiceType {
        CLUSTER_IP, NODE_PORT, LOAD_BALANCER
    }

    enum Direction {
        INGRESS, EGRESS
    }

    enum MergeStyle {
        ROUND_ROBIN, LEAST_LOADED
    }

    // ========================================================
    // 3. VALIDATION UTILITIES
    // ========================================================

    static final class Validation {

        private Validation() {}

        static void name(String value) {
            if (
                value == null ||
                !value.matches("[a-z0-9]([-a-z0-9]*[a-z0-9])?")
            ) {
                throw new ConfigurationException(
                    "Invalid Kubernetes resource name: " + value
                );
            }

            if (value.length() > 63) {
                throw new ConfigurationException("Name exceeds 63 characters.");
            }
        }

        static void port(int port) {
            if (port < 1 || port > 65535) {
                throw new ConfigurationException("Invalid port: " + port);
            }
        }

        static void ipv4(String address) {
            String[] parts = address.split("\\.", -1);

            if (parts.length != 4) {
                throw new ConfigurationException("Invalid IPv4 address.");
            }

            for (String part : parts) {
                try {
                    if (
                        part.isEmpty() ||
                        part.length() > 3 ||
                        Integer.parseInt(part) < 0 ||
                        Integer.parseInt(part) > 255
                    ) {
                        throw new ConfigurationException(
                            "Invalid IPv4 octet."
                        );
                    }
                } catch (NumberFormatException exception) {
                    throw new ConfigurationException(
                        "Invalid IPv4 octet."
                    );
                }
            }
        }

        static boolean labelsMatch(
            Map<String, String> selector,
            Map<String, String> labels
        ) {
            return selector.entrySet().stream().allMatch(entry ->
                Objects.equals(
                    labels.get(entry.getKey()),
                    entry.getValue()
                )
            );
        }
    }

    // ========================================================
    // 4. IMMUTABLE DOMAIN RECORDS
    // ========================================================

    record NodeConfiguration(
        String name,
        String podCIDR,
        String internalIP
    ) {
        NodeConfiguration {
            Validation.name(name);
            Validation.ipv4(internalIP);

            Objects.requireNonNull(podCIDR);
        }
    }

    record ServicePort(
        int port,
        int targetPort,
        Protocol protocol
    ) {
        ServicePort {
            Validation.port(port);
            Validation.port(targetPort);
            Objects.requireNonNull(protocol);
        }
    }

    record ConnectionRequest(
        String sourcePod,
        String destinationPod,
        Protocol protocol,
        int port
    ) {
        ConnectionRequest {
            Validation.name(sourcePod);
            Validation.name(destinationPod);
            Validation.port(port);
            Objects.requireNonNull(protocol);
        }
    }

    record ConnectionDecision(
        boolean allowed,
        String reason,
        ConnectionRequest request
    ) {}

    record IngressRequest(
        String host,
        String path,
        boolean tls
    ) {
        IngressRequest {
            if (
                host == null ||
                !host.matches("[a-z0-9.-]+") ||
                path == null ||
                !path.startsWith("/")
            ) {
                throw new ConfigurationException("Invalid ingress request.");
            }
        }
    }

    record IngressDestination(
        String podIP,
        String podName,
        int servicePort,
        boolean tls
    ) {}

    // ========================================================
    // 5. NODE AND POD STATE
    // ========================================================

    static final class Pod {

        private final String name;
        private final String namespace;
        private final String nodeName;
        private final Map<String, String> labels;
        private final Map<String, Integer> ports;

        private String ip;
        private PodPhase phase = PodPhase.PENDING;

        Pod(
            String name,
            String namespace,
            String nodeName,
            Map<String, String> labels,
            Map<String, Integer> ports
        ) {
            Validation.name(name);
            Validation.name(namespace);
            Validation.name(nodeName);

            this.name = name;
            this.namespace = namespace;
            this.nodeName = nodeName;
            this.labels = Map.copyOf(labels);
            this.ports = Map.copyOf(ports);

            this.ports.values().forEach(Validation::port);
        }

        void assignIP(String address) {
            if (phase != PodPhase.PENDING) {
                throw new NetworkException(
                    "IP assignment requires Pending state."
                );
            }

            Validation.ipv4(address);
            ip = address;
            phase = PodPhase.RUNNING;
        }

        void terminate() {
            if (phase != PodPhase.RUNNING) {
                throw new NetworkException(
                    "Only running pods can be terminated."
                );
            }

            phase = PodPhase.TERMINATED;
        }

        String name() {
            return name;
        }

        String namespace() {
            return namespace;
        }

        String nodeName() {
            return nodeName;
        }

        String ip() {
            return ip;
        }

        PodPhase phase() {
            return phase;
        }

        Map<String, String> labels() {
            return labels;
        }
    }

    // ========================================================
    // 6. CNI IP ADDRESS MANAGEMENT
    // ========================================================

    static final class IPAddressManager {

        private final long network;
        private final long broadcast;
        private long next;
        private final Deque<String> released = new ArrayDeque<>();
        private final Set<String> allocated = new HashSet<>();

        IPAddressManager(String cidr) {
            String[] parts = cidr.split("/", -1);

            if (parts.length != 2) {
                throw new ConfigurationException("Invalid pod CIDR.");
            }

            Validation.ipv4(parts[0]);

            int prefix;

            try {
                prefix = Integer.parseInt(parts[1]);
            } catch (NumberFormatException exception) {
                throw new ConfigurationException("Invalid CIDR prefix.");
            }

            if (prefix < 16 || prefix > 30) {
                throw new ConfigurationException(
                    "Supported prefixes are /16 to /30."
                );
            }

            long address = toLong(parts[0]);
            long mask = (0xFFFFFFFFL << (32 - prefix)) & 0xFFFFFFFFL;

            network = address & mask;
            broadcast = network | (~mask & 0xFFFFFFFFL);

            if (network != address) {
                throw new ConfigurationException(
                    "CIDR has non-zero host bits."
                );
            }

            next = network + 1;
        }

        private static long toLong(String ip) {
            String[] octets = ip.split("\\.");

            long result = 0;

            for (String octet : octets) {
                result = (result << 8) | Integer.parseInt(octet);
            }

            return result;
        }

        private static String toIP(long value) {
            return ((value >>> 24) & 255) + "." +
                ((value >>> 16) & 255) + "." +
                ((value >>> 8) & 255) + "." +
                (value & 255);
        }

        synchronized String allocate() {
            if (!released.isEmpty()) {
                String address = released.removeLast();
                allocated.add(address);
                return address;
            }

            while (next < broadcast) {
                String address = toIP(next++);

                if (allocated.add(address)) {
                    return address;
                }
            }

            throw new NetworkException("CNI address pool exhausted.");
        }

        synchronized void release(String address) {
            if (!allocated.remove(address)) {
                throw new NetworkException("IP address is not allocated.");
            }

            released.addLast(address);
        }

        synchronized int usedAddresses() {
            return allocated.size();
        }
    }

    // ========================================================
    // 7. CNI PLUGIN INTERFACE
    // ========================================================

    interface CNIPlugin {
        void setup(Pod pod, Node node);
        void teardown(Pod pod, Node node);
        String pluginName();
    }

    static final class StandardCNIPlugin implements CNIPlugin {

        private final String name;

        StandardCNIPlugin(String name) {
            Validation.name(name);
            this.name = name;
        }

        @Override
        public void setup(Pod pod, Node node) {
            pod.assignIP(node.allocate());
        }

        @Override
        public void teardown(Pod pod, Node node) {
            node.release(pod.ip());
            pod.terminate();
        }

        @Override
        public String pluginName() {
            return name;
        }
    }

    static final class Node {

        private final NodeConfiguration configuration;
        private final IPAddressManager addressManager;

        Node(NodeConfiguration configuration) {
            this.configuration = configuration;
            this.addressManager = new IPAddressManager(
                configuration.podCIDR()
            );
        }

        String name() {
            return configuration.name();
        }

        String allocate() {
            return addressManager.allocate();
        }

        void release(String ip) {
            addressManager.release(ip);
        }

        int allocatedAddresses() {
            return addressManager.usedAddresses();
        }
    }

    // ========================================================
    // 8. SERVICE REGISTRY
    // ========================================================

    static final class Service {

        private final String name;
        private final String namespace;
        private final Map<String, String> selector;
        private final ServicePort port;
        private final ServiceType type;

        private final String clusterIP;

        Service(
            String name,
            String namespace,
            Map<String, String> selector,
            ServicePort port,
            ServiceType type,
            String clusterIP
        ) {
            Validation.name(name);
            Validation.name(namespace);
            Validation.ipv4(clusterIP);

            this.name = name;
            this.namespace = namespace;
            this.selector = Map.copyOf(selector);
            this.port = port;
            this.type = type;
            this.clusterIP = clusterIP;
        }

        String name() {
            return name;
        }

        String namespace() {
            return namespace;
        }

        ServicePort port() {
            return port;
        }

        String clusterIP() {
            return clusterIP;
        }

        boolean selects(Pod pod) {
            return namespace.equals(pod.namespace()) &&
                Validation.labelsMatch(selector, pod.labels());
        }
    }

    static final class ServiceRegistry {

        private final Map<String, Service> services = new LinkedHashMap<>();
        private final Map<String, Pod> pods = new LinkedHashMap<>();

        private final AtomicLong nextIP =
            new AtomicLong(0x0A600001L);

        private static String key(String namespace, String name) {
            return namespace + "/" + name;
        }

        private static String ipFromLong(long value) {
            return ((value >>> 24) & 255) + "." +
                ((value >>> 16) & 255) + "." +
                ((value >>> 8) & 255) + "." +
                (value & 255);
        }

        void registerPod(Pod pod) {
            if (pods.putIfAbsent(pod.name(), pod) != null) {
                throw new ConfigurationException("Duplicate pod name.");
            }
        }

        void removePod(Pod pod) {
            pods.remove(pod.name());
        }

        Service createService(
            String name,
            String namespace,
            Map<String, String> selector,
            ServicePort port,
            ServiceType type
        ) {
            String key = key(namespace, name);

            if (services.containsKey(key)) {
                throw new ConfigurationException("Duplicate service.");
            }

            String clusterIP = ipFromLong(nextIP.getAndIncrement());

            Service service = new Service(
                name,
                namespace,
                selector,
                port,
                type,
                clusterIP
            );

            services.put(key, service);
            return service;
        }

        List<Pod> endpoints(Service service) {
            return pods.values().stream()
                .filter(service::selects)
                .filter(pod -> pod.phase() == PodPhase.RUNNING)
                .sorted(Comparator.comparing(Pod::name))
                .toList();
        }

        Pod selectEndpoint(String namespace, String serviceName) {
            Service service = services.get(
                key(namespace, serviceName)
            );

            if (service == null) {
                throw new ConfigurationException("Service not found.");
            }

            return endpoints(service).stream()
                .findFirst()
                .orElseThrow(() ->
                    new EndpointUnavailableException(
                        "No ready service endpoints."
                    )
                );
        }

        Service get(String namespace, String name) {
            Service service = services.get(key(namespace, name));

            if (service == null) {
                throw new ConfigurationException("Unknown service.");
            }

            return service;
        }

        String resolveDNS(String namespace, String name) {
            Service service = get(namespace, name);

            return service.name() + "." +
                service.namespace() +
                ".svc.cluster.local";
        }

        int size() {
            return services.size();
        }
    }

    // ========================================================
    // 9. NETWORK POLICY DOMAIN
    // ========================================================

    record PolicyRule(
        Direction direction,
        Protocol protocol,
        Integer port,
        String peerNamespace,
        Map<String, String> peerSelector
    ) {
        PolicyRule {
            Objects.requireNonNull(direction);
            Objects.requireNonNull(protocol);
            peerSelector = Map.copyOf(peerSelector);

            if (port != null) {
                Validation.port(port);
            }
        }

        boolean matches(Pod peer, Protocol requested, int requestedPort) {
            return protocol == requested &&
                (port == null || port == requestedPort) &&
                (
                    peerNamespace == null ||
                    peerNamespace.equals(peer.namespace())
                ) &&
                Validation.labelsMatch(peerSelector, peer.labels());
        }
    }

    static final class NetworkPolicy {

        private final String name;
        private final String namespace;
        private final Map<String, String> podSelector;
        private final Set<Direction> isolatedDirections;
        private final List<PolicyRule> rules;

        NetworkPolicy(
            String name,
            String namespace,
            Map<String, String> podSelector,
            Set<Direction> isolatedDirections,
            List<PolicyRule> rules
        ) {
            Validation.name(name);
            Validation.name(namespace);

            this.name = name;
            this.namespace = namespace;
            this.podSelector = Map.copyOf(podSelector);
            this.isolatedDirections = Set.copyOf(isolatedDirections);
            this.rules = List.copyOf(rules);
        }

        String name() {
            return name;
        }

        boolean appliesTo(Pod pod, Direction direction) {
            return namespace.equals(pod.namespace()) &&
                isolatedDirections.contains(direction) &&
                Validation.labelsMatch(podSelector, pod.labels());
        }

        boolean permits(
            Pod peer,
            Direction direction,
            Protocol protocol,
            int port
        ) {
            return rules.stream().anyMatch(rule ->
                rule.direction() == direction &&
                rule.matches(peer, protocol, port)
            );
        }
    }

    // ========================================================
    // 10. POLICY EVALUATION SERVICE
    // ========================================================

    static final class PolicyEvaluationService {

        private final List<NetworkPolicy> policies = new ArrayList<>();

        void register(NetworkPolicy policy) {
            boolean duplicate = policies.stream().anyMatch(existing ->
                existing.name().equals(policy.name())
            );

            if (duplicate) {
                throw new ConfigurationException(
                    "Duplicate network policy."
                );
            }

            policies.add(policy);
        }

        private boolean directionAllowed(
            Pod selectedPod,
            Pod peer,
            Direction direction,
            Protocol protocol,
            int port
        ) {
            List<NetworkPolicy> applicable = policies.stream()
                .filter(policy -> policy.appliesTo(selectedPod, direction))
                .toList();

            if (applicable.isEmpty()) {
                return true;
            }

            // Allow rules from multiple policies are additive.
            return applicable.stream().anyMatch(policy ->
                policy.permits(peer, direction, protocol, port)
            );
        }

        ConnectionDecision evaluate(
            ConnectionRequest request,
            Pod source,
            Pod destination
        ) {
            if (
                source.phase() != PodPhase.RUNNING ||
                destination.phase() != PodPhase.RUNNING
            ) {
                return new ConnectionDecision(
                    false,
                    "Source or destination pod is not running.",
                    request
                );
            }

            boolean ingress = directionAllowed(
                destination,
                source,
                Direction.INGRESS,
                request.protocol(),
                request.port()
            );

            boolean egress = directionAllowed(
                source,
                destination,
                Direction.EGRESS,
                request.protocol(),
                request.port()
            );

            boolean allowed = ingress && egress;

            return new ConnectionDecision(
                allowed,
                allowed
                    ? "Ingress and egress policy checks passed."
                    : "Traffic rejected by network policy isolation.",
                request
            );
        }
    }

    // ========================================================
    // 11. INGRESS CONTROLLER
    // ========================================================

    record IngressRoute(
        String host,
        String path,
        String namespace,
        String service,
        int port,
        boolean tls
    ) {
        IngressRoute {
            Objects.requireNonNull(host);
            Objects.requireNonNull(path);

            if (!host.matches("[a-z0-9.-]+") || !path.startsWith("/")) {
                throw new ConfigurationException("Invalid ingress route.");
            }

            Validation.port(port);
        }
    }

    static final class IngressController {

        private final ServiceRegistry registry;
        private final List<IngressRoute> routes = new ArrayList<>();

        IngressController(ServiceRegistry registry) {
            this.registry = registry;
        }

        void addRoute(IngressRoute route) {
            registry.get(route.namespace(), route.service());

            boolean duplicate = routes.stream().anyMatch(existing ->
                existing.host().equals(route.host()) &&
                existing.path().equals(route.path())
            );

            if (duplicate) {
                throw new ConfigurationException(
                    "Duplicate host and path."
                );
            }

            routes.add(route);
        }

        IngressDestination route(IngressRequest request) {
            IngressRoute selected = routes.stream()
                .filter(route ->
                    route.host().equals(request.host()) &&
                    request.path().startsWith(route.path())
                )
                .max(Comparator.comparingInt(
                    route -> route.path().length()
                ))
                .orElseThrow(() ->
                    new NetworkException("No ingress route matches request.")
                );

            if (request.tls() && !selected.tls()) {
                throw new NetworkException(
                    "HTTPS requested for a route without TLS."
                );
            }

            Pod endpoint = registry.selectEndpoint(
                selected.namespace(),
                selected.service()
            );

            return new IngressDestination(
                endpoint.ip(),
                endpoint.name(),
                selected.port(),
                selected.tls()
            );
        }
    }

    // ========================================================
    // 12. ENTERPRISE NETWORKING SERVICE
    // ========================================================

    static final class KubernetesNetworkService {

        private final Map<String, Node> nodes = new LinkedHashMap<>();
        private final Map<String, Pod> pods = new LinkedHashMap<>();

        private final CNIPlugin cni = new StandardCNIPlugin("standard-cni");
        private final ServiceRegistry serviceRegistry = new ServiceRegistry();
        private final PolicyEvaluationService policyService =
            new PolicyEvaluationService();

        private final IngressController ingressController =
            new IngressController(serviceRegistry);

        private long allowedConnections;
        private long deniedConnections;

        void registerNode(NodeConfiguration configuration) {
            if (nodes.containsKey(configuration.name())) {
                throw new ConfigurationException("Node already exists.");
            }

            nodes.put(configuration.name(), new Node(configuration));
        }

        Pod deployPod(
            String name,
            String namespace,
            String nodeName,
            Map<String, String> labels,
            Map<String, Integer> ports
        ) {
            Node node = nodes.get(nodeName);

            if (node == null) {
                throw new ConfigurationException("Unknown node.");
            }

            Pod pod = new Pod(name, namespace, nodeName, labels, ports);

            cni.setup(pod, node);

            if (pods.putIfAbsent(name, pod) != null) {
                cni.teardown(pod, node);
                throw new ConfigurationException("Duplicate pod.");
            }

            serviceRegistry.registerPod(pod);

            return pod;
        }

        void deletePod(String name) {
            Pod pod = pods.get(name);

            if (pod == null) {
                throw new ConfigurationException("Unknown pod.");
            }

            cni.teardown(pod, nodes.get(pod.nodeName()));
            serviceRegistry.removePod(pod);
            pods.remove(name);
        }

        Service createService(
            String name,
            String namespace,
            Map<String, String> selector,
            ServicePort port
        ) {
            return serviceRegistry.createService(
                name,
                namespace,
                selector,
                port,
                ServiceType.CLUSTER_IP
            );
        }

        void createNetworkPolicy(NetworkPolicy policy) {
            policyService.register(policy);
        }

        void createIngress(IngressRoute route) {
            ingressController.addRoute(route);
        }

        ConnectionDecision evaluate(ConnectionRequest request) {
            Pod source = pods.get(request.sourcePod());
            Pod destination = pods.get(request.destinationPod());

            if (source == null || destination == null) {
                throw new ConfigurationException("Unknown pod in request.");
            }

            ConnectionDecision decision = policyService.evaluate(
                request,
                source,
                destination
            );

            if (decision.allowed()) {
                allowedConnections++;
            } else {
                deniedConnections++;
            }

            return decision;
        }

        IngressDestination route(IngressRequest request) {
            return ingressController.route(request);
        }

        Map<String, Object> diagnostics() {
            Map<String, Object> result = new LinkedHashMap<>();

            result.put("nodes", nodes.size());
            result.put("runningPods", pods.values().stream()
                .filter(pod -> pod.phase() == PodPhase.RUNNING)
                .count());

            result.put("services", serviceRegistry.size());
            result.put("allowedConnections", allowedConnections);
            result.put("deniedConnections", deniedConnections);

            result.put("nodeIPAllocations", nodes.values().stream()
                .collect(Collectors.toMap(
                    Node::name,
                    Node::allocatedAddresses
                )));

            return Collections.unmodifiableMap(result);
        }

        ServiceRegistry serviceRegistry() {
            return serviceRegistry;
        }
    }

    // ========================================================
    // 13. EXECUTABLE ENTERPRISE SCENARIO
    // ========================================================

    public static void main(String[] args) {

        KubernetesNetworkService cluster =
            new KubernetesNetworkService();

        cluster.registerNode(new NodeConfiguration(
            "worker-1",
            "10.244.1.0/24",
            "192.168.1.10"
        ));

        cluster.registerNode(new NodeConfiguration(
            "worker-2",
            "10.244.2.0/24",
            "192.168.1.11"
        ));

        Pod frontend = cluster.deployPod(
            "frontend",
            "production",
            "worker-1",
            Map.of("app", "frontend"),
            Map.of("http", 8080)
        );

        Pod backend = cluster.deployPod(
            "backend",
            "production",
            "worker-2",
            Map.of("app", "backend"),
            Map.of("http", 8080)
        );

        Pod database = cluster.deployPod(
            "database",
            "production",
            "worker-2",
            Map.of("app", "database"),
            Map.of("postgres", 5432)
        );

        Service backendService = cluster.createService(
            "backend",
            "production",
            Map.of("app", "backend"),
            new ServicePort(80, 8080, Protocol.TCP)
        );

        cluster.createNetworkPolicy(new NetworkPolicy(
            "database-ingress",
            "production",
            Map.of("app", "database"),
            Set.of(Direction.INGRESS),
            List.of(
                new PolicyRule(
                    Direction.INGRESS,
                    Protocol.TCP,
                    5432,
                    "production",
                    Map.of("app", "backend")
                )
            )
        ));

        cluster.createIngress(new IngressRoute(
            "api.example.internal",
            "/api",
            "production",
            "backend",
            80,
            true
        ));

        List<ConnectionRequest> requests = List.of(
            new ConnectionRequest(
                "frontend", "backend", Protocol.TCP, 8080
            ),
            new ConnectionRequest(
                "backend", "database", Protocol.TCP, 5432
            ),
            new ConnectionRequest(
                "frontend", "database", Protocol.TCP, 5432
            )
        );

        System.out.println("NETWORK POLICY EVALUATION");

        for (ConnectionRequest request : requests) {
            ConnectionDecision decision = cluster.evaluate(request);

            System.out.printf(
                "%s -> %s:%d : %s (%s)%n",
                request.sourcePod(),
                request.destinationPod(),
                request.port(),
                decision.allowed() ? "ALLOWED" : "DENIED",
                decision.reason()
            );
        }

        System.out.println("\nSERVICE DISCOVERY");

        System.out.println(
            "DNS: " + cluster.serviceRegistry().resolveDNS(
                "production", "backend"
            )
        );

        System.out.println(
            "ClusterIP: " + backendService.clusterIP()
        );

        System.out.println(
            "Endpoints: " +
            cluster.serviceRegistry()
                .endpoints(backendService)
                .stream()
                .map(Pod::ip)
                .toList()
        );

        System.out.println("\nINGRESS");

        IngressDestination destination = cluster.route(
            new IngressRequest(
                "api.example.internal",
                "/api/orders",
                true
            )
        );

        System.out.println(
            "Selected backend: " + destination.podName()
        );

        System.out.println(
            "Backend IP: " + destination.podIP()
        );

        System.out.println("\nCLUSTER DIAGNOSTICS");

        cluster.diagnostics().forEach((key, value) ->
            System.out.println(key + ": " + value)
        );

        if (
            cluster.evaluate(new ConnectionRequest(
                "backend", "database", Protocol.TCP, 5432
            )).allowed() == false
        ) {
            throw new AssertionError("Backend database access should be allowed.");
        }

        if (
            cluster.evaluate(new ConnectionRequest(
                "frontend", "database", Protocol.TCP, 5432
            )).allowed()
        ) {
            throw new AssertionError("Frontend database access must be denied.");
        }

        System.out.println("\nAll networking assertions passed.");
    }
}
