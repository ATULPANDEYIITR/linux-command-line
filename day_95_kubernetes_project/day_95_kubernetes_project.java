import java.time.Instant;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.stream.Collectors;

/*
 * Kubernetes Enterprise Multi-Service Deployment Manager
 *
 * Java 17
 * No third-party dependencies.
 *
 * Enterprise capabilities:
 * - Typed deployment domain model
 * - Cluster resource management
 * - Dependency validation
 * - Deployment lifecycle
 * - Replica scaling
 * - Rolling updates
 * - Health and readiness evaluation
 * - Deployment policies
 * - Audit events
 * - Capacity-aware scheduling
 * - Failure recovery
 */

public class KubernetesApplication {

    enum PodStatus {
        PENDING,
        RUNNING,
        READY,
        FAILED,
        TERMINATING
    }

    enum DeploymentStatus {
        CREATED,
        PROGRESSING,
        AVAILABLE,
        DEGRADED,
        FAILED
    }

    enum EventType {
        DEPLOYMENT_CREATED,
        DEPLOYMENT_AVAILABLE,
        REPLICA_COUNT_CHANGED,
        IMAGE_UPDATED,
        UPDATE_ROLLED_BACK,
        DEPLOYMENT_FAILED
    }

    record ResourceRequest(
        int cpuMillicores,
        int memoryMiB
    ) {
        ResourceRequest {
            if (cpuMillicores <= 0 || memoryMiB <= 0) {
                throw new IllegalArgumentException(
                    "Resource requests must be positive"
                );
            }
        }
    }

    record ResourceCapacity(
        int cpuMillicores,
        int memoryMiB
    ) {
        ResourceCapacity {
            if (cpuMillicores <= 0 || memoryMiB <= 0) {
                throw new IllegalArgumentException(
                    "Node capacity must be positive"
                );
            }
        }
    }

    record ContainerDefinition(
        String image,
        int port,
        ResourceRequest requests,
        ResourceRequest limits,
        String healthPath,
        String readinessPath
    ) {
        ContainerDefinition {
            Objects.requireNonNull(image);
            Objects.requireNonNull(requests);
            Objects.requireNonNull(limits);
            Objects.requireNonNull(healthPath);
            Objects.requireNonNull(readinessPath);

            if (image.isBlank() || image.contains(" ")) {
                throw new IllegalArgumentException(
                    "Invalid container image"
                );
            }

            if (port < 1 || port > 65535) {
                throw new IllegalArgumentException(
                    "Invalid container port"
                );
            }

            if (limits.cpuMillicores() < requests.cpuMillicores() ||
                limits.memoryMiB() < requests.memoryMiB()) {
                throw new IllegalArgumentException(
                    "Resource limits cannot be lower than requests"
                );
            }

            if (!healthPath.startsWith("/") ||
                !readinessPath.startsWith("/")) {
                throw new IllegalArgumentException(
                    "Probe paths must begin with /"
                );
            }
        }
    }

    record ServiceDefinition(
        String name,
        ContainerDefinition container,
        int replicas,
        Set<String> dependencies
    ) {
        ServiceDefinition {
            Objects.requireNonNull(name);
            Objects.requireNonNull(container);
            Objects.requireNonNull(dependencies);

            if (!name.matches("[a-z0-9]([-a-z0-9]*[a-z0-9])?")) {
                throw new IllegalArgumentException(
                    "Invalid Kubernetes service name"
                );
            }

            if (replicas < 1 || replicas > 100) {
                throw new IllegalArgumentException(
                    "Replica count must be between 1 and 100"
                );
            }

            dependencies = Set.copyOf(dependencies);
        }
    }

    record AuditEvent(
        Instant timestamp,
        EventType type,
        String deployment,
        String description
    ) {}

    static final class DeploymentException extends RuntimeException {
        DeploymentException(String message) {
            super(message);
        }
    }

    static final class ClusterNode {

        private final String name;
        private final ResourceCapacity capacity;

        private int allocatedCpu;
        private int allocatedMemory;

        private final Set<String> allocatedPods =
            new HashSet<>();

        ClusterNode(
            String name,
            ResourceCapacity capacity
        ) {
            this.name = Objects.requireNonNull(name);
            this.capacity = Objects.requireNonNull(capacity);

            if (name.isBlank()) {
                throw new IllegalArgumentException(
                    "Node name cannot be empty"
                );
            }
        }

        synchronized boolean allocate(
            String podName,
            ResourceRequest request
        ) {
            if (allocatedPods.contains(podName)) {
                return true;
            }

            if (allocatedCpu + request.cpuMillicores()
                    > capacity.cpuMillicores()
                ||
                allocatedMemory + request.memoryMiB()
                    > capacity.memoryMiB()) {
                return false;
            }

            allocatedCpu += request.cpuMillicores();
            allocatedMemory += request.memoryMiB();

            allocatedPods.add(podName);

            return true;
        }

        synchronized void release(
            String podName,
            ResourceRequest request
        ) {
            if (!allocatedPods.remove(podName)) {
                return;
            }

            allocatedCpu -= request.cpuMillicores();
            allocatedMemory -= request.memoryMiB();
        }

        String getName() {
            return name;
        }

        String resourceReport() {
            return name
                + " CPU=" + allocatedCpu
                + "/" + capacity.cpuMillicores()
                + "m MEMORY=" + allocatedMemory
                + "/" + capacity.memoryMiB()
                + "Mi";
        }
    }

    static final class Pod {

        private final String id;
        private final String name;
        private final String deploymentName;
        private String image;
        private String nodeName;

        private PodStatus status;
        private boolean ready;
        private int restartCount;

        Pod(
            String deploymentName,
            int index,
            String image
        ) {
            this.id = UUID.randomUUID().toString();
            this.name = deploymentName + "-" + index;
            this.deploymentName = deploymentName;
            this.image = image;
            this.status = PodStatus.PENDING;
            this.ready = false;
            this.restartCount = 0;
        }

        void start() {
            if (status == PodStatus.FAILED) {
                restartCount++;
            }

            status = PodStatus.RUNNING;
        }

        void passReadiness() {
            if (status != PodStatus.RUNNING) {
                throw new DeploymentException(
                    "Pod must be running before readiness succeeds"
                );
            }

            ready = true;
            status = PodStatus.READY;
        }

        void terminate() {
            ready = false;
            status = PodStatus.TERMINATING;
        }

        String report() {
            return name
                + " image=" + image
                + " node=" + nodeName
                + " state=" + status
                + " ready=" + ready
                + " restarts=" + restartCount;
        }
    }

    static final class ClusterScheduler {

        private final List<ClusterNode> nodes =
            new ArrayList<>();

        void addNode(ClusterNode node) {
            if (nodes.stream().anyMatch(
                existing -> existing.getName().equals(node.getName())
            )) {
                throw new IllegalArgumentException(
                    "Duplicate node name"
                );
            }

            nodes.add(node);
        }

        synchronized String schedule(
            Pod pod,
            ResourceRequest request
        ) {
            for (ClusterNode node : nodes) {
                if (node.allocate(pod.name, request)) {
                    return node.getName();
                }
            }

            throw new DeploymentException(
                "Insufficient cluster resources for " + pod.name
            );
        }

        synchronized void release(
            Pod pod,
            ResourceRequest request
        ) {
            for (ClusterNode node : nodes) {
                if (node.getName().equals(pod.nodeName)) {
                    node.release(pod.name, request);
                    return;
                }
            }
        }

        List<String> reports() {
            return nodes.stream()
                .map(ClusterNode::resourceReport)
                .toList();
        }
    }

    static final class DeploymentPolicy {

        private final int minimumReadyReplicas;
        private final boolean requireResourceLimits;
        private final boolean requireHealthyDependencies;

        DeploymentPolicy(
            int minimumReadyReplicas,
            boolean requireResourceLimits,
            boolean requireHealthyDependencies
        ) {
            if (minimumReadyReplicas < 1) {
                throw new IllegalArgumentException(
                    "Minimum ready replicas must be positive"
                );
            }

            this.minimumReadyReplicas = minimumReadyReplicas;
            this.requireResourceLimits = requireResourceLimits;
            this.requireHealthyDependencies =
                requireHealthyDependencies;
        }

        List<String> evaluate(
            Deployment deployment,
            Map<String, Deployment> deployments
        ) {
            List<String> failures = new ArrayList<>();

            if (deployment.availableReplicas()
                    < minimumReadyReplicas) {
                failures.add("Insufficient ready replicas");
            }

            if (requireResourceLimits &&
                deployment.definition.container().limits() == null) {
                failures.add("Resource limits are required");
            }

            if (requireHealthyDependencies) {
                for (String dependency :
                     deployment.definition.dependencies()) {

                    Deployment target = deployments.get(dependency);

                    if (target == null ||
                        target.status != DeploymentStatus.AVAILABLE) {
                        failures.add(
                            "Dependency unavailable: " + dependency
                        );
                    }
                }
            }

            return List.copyOf(failures);
        }
    }

    static final class Deployment {

        private final ServiceDefinition definition;
        private final ClusterScheduler scheduler;
        private final List<Pod> pods = new ArrayList<>();
        private final List<AuditEvent> auditEvents =
            new ArrayList<>();

        private DeploymentStatus status =
            DeploymentStatus.CREATED;

        private int generation = 1;
        private int desiredReplicas;

        Deployment(
            ServiceDefinition definition,
            ClusterScheduler scheduler
        ) {
            this.definition = definition;
            this.scheduler = scheduler;
            this.desiredReplicas = definition.replicas();

            record(
                EventType.DEPLOYMENT_CREATED,
                "Deployment registered"
            );
        }

        private void record(
            EventType type,
            String description
        ) {
            auditEvents.add(
                new AuditEvent(
                    Instant.now(),
                    type,
                    definition.name(),
                    description
                )
            );
        }

        private Pod createPod(
            int index,
            String image
        ) {
            Pod pod = new Pod(
                definition.name(),
                index,
                image
            );

            pod.nodeName = scheduler.schedule(
                pod,
                definition.container().requests()
            );

            pod.start();
            pod.passReadiness();

            return pod;
        }

        synchronized void deploy() {
            if (!pods.isEmpty()) {
                throw new DeploymentException(
                    "Deployment already initialized"
                );
            }

            status = DeploymentStatus.PROGRESSING;

            List<Pod> created = new ArrayList<>();

            try {
                for (int i = 0; i < desiredReplicas; i++) {
                    created.add(
                        createPod(
                            i,
                            definition.container().image()
                        )
                    );
                }

                pods.addAll(created);

                refreshStatus();

                record(
                    EventType.DEPLOYMENT_AVAILABLE,
                    "All replicas became ready"
                );

            } catch (RuntimeException exception) {
                created.forEach(
                    pod -> scheduler.release(
                        pod,
                        definition.container().requests()
                    )
                );

                status = DeploymentStatus.FAILED;

                record(
                    EventType.DEPLOYMENT_FAILED,
                    exception.getMessage()
                );

                throw exception;
            }
        }

        synchronized void scale(int target) {
            if (target < 1 || target > 100) {
                throw new IllegalArgumentException(
                    "Replica count must be between 1 and 100"
                );
            }

            int current = pods.size();

            if (target > current) {
                List<Pod> additions = new ArrayList<>();

                try {
                    for (int i = current; i < target; i++) {
                        additions.add(
                            createPod(i, definition.container().image())
                        );
                    }

                } catch (RuntimeException exception) {
                    additions.forEach(
                        pod -> scheduler.release(
                            pod,
                            definition.container().requests()
                        )
                    );

                    throw exception;
                }

                pods.addAll(additions);

            } else if (target < current) {
                for (int i = target; i < current; i++) {
                    Pod pod = pods.get(i);
                    pod.terminate();

                    scheduler.release(
                        pod,
                        definition.container().requests()
                    );
                }

                pods.subList(target, current).clear();
            }

            desiredReplicas = target;
            generation++;

            refreshStatus();

            record(
                EventType.REPLICA_COUNT_CHANGED,
                "Desired replicas: " + target
            );
        }

        synchronized void rollingUpdate(String newImage) {
            if (newImage == null ||
                newImage.isBlank() ||
                newImage.contains(" ")) {
                throw new IllegalArgumentException(
                    "Invalid replacement image"
                );
            }

            List<Pod> previous = new ArrayList<>(pods);

            String oldImage = definition.container().image();

            List<Pod> replacements = new ArrayList<>();

            try {
                for (int i = 0; i < previous.size(); i++) {
                    if (availableReplicas() <= 1 &&
                        previous.size() > 1) {
                        throw new DeploymentException(
                            "Insufficient healthy replicas"
                        );
                    }

                    Pod replacement = createPod(i, newImage);

                    replacements.add(replacement);

                    scheduler.release(
                        previous.get(i),
                        definition.container().requests()
                    );
                }

                pods.clear();
                pods.addAll(replacements);

                generation++;
                refreshStatus();

                record(
                    EventType.IMAGE_UPDATED,
                    "Updated image to " + newImage
                );

            } catch (RuntimeException exception) {
                replacements.forEach(
                    pod -> scheduler.release(
                        pod,
                        definition.container().requests()
                    )
                );

                pods.clear();

                try {
                    for (int i = 0; i < previous.size(); i++) {
                        Pod restored = createPod(
                            i,
                            previous.get(i).image
                        );

                        pods.add(restored);
                    }

                    status = DeploymentStatus.AVAILABLE;

                    record(
                        EventType.UPDATE_ROLLED_BACK,
                        "Restored image " + oldImage
                    );

                } catch (RuntimeException recoveryFailure) {
                    status = DeploymentStatus.FAILED;

                    throw new DeploymentException(
                        "Update and recovery both failed"
                    );
                }

                throw exception;
            }
        }

        synchronized int availableReplicas() {
            return (int) pods.stream()
                .filter(pod -> pod.ready)
                .count();
        }

        private void refreshStatus() {
            int ready = availableReplicas();

            if (ready == desiredReplicas && ready > 0) {
                status = DeploymentStatus.AVAILABLE;
            } else if (ready > 0) {
                status = DeploymentStatus.DEGRADED;
            } else {
                status = DeploymentStatus.FAILED;
            }
        }

        DeploymentStatus getStatus() {
            return status;
        }

        ServiceDefinition getDefinition() {
            return definition;
        }

        void printReport() {
            System.out.println(
                "\nDeployment: " + definition.name()
            );

            System.out.println("Status: " + status);
            System.out.println("Desired: " + desiredReplicas);
            System.out.println(
                "Available: " + availableReplicas()
            );

            pods.forEach(
                pod -> System.out.println("  " + pod.report())
            );
        }

        List<AuditEvent> auditEvents() {
            return Collections.unmodifiableList(auditEvents);
        }
    }

    static final class ApplicationManager {

        private final ClusterScheduler scheduler =
            new ClusterScheduler();

        private final Map<String, Deployment> deployments =
            new LinkedHashMap<>();

        private final DeploymentPolicy policy =
            new DeploymentPolicy(1, true, true);

        void addNode(
            String name,
            int cpu,
            int memory
        ) {
            scheduler.addNode(
                new ClusterNode(
                    name,
                    new ResourceCapacity(cpu, memory)
                )
            );
        }

        void register(ServiceDefinition definition) {
            if (deployments.containsKey(definition.name())) {
                throw new IllegalArgumentException(
                    "Duplicate service: " + definition.name()
                );
            }

            deployments.put(
                definition.name(),
                new Deployment(definition, scheduler)
            );
        }

        void validateDependencies() {
            for (Deployment deployment : deployments.values()) {
                for (String dependency :
                     deployment.getDefinition().dependencies()) {

                    if (!deployments.containsKey(dependency)) {
                        throw new DeploymentException(
                            "Unknown dependency: " + dependency
                        );
                    }
                }
            }

            Set<String> visited = new HashSet<>();
            Set<String> active = new HashSet<>();

            for (String name : deployments.keySet()) {
                detectCycle(name, visited, active);
            }
        }

        private void detectCycle(
            String name,
            Set<String> visited,
            Set<String> active
        ) {
            if (active.contains(name)) {
                throw new DeploymentException(
                    "Circular dependency detected: " + name
                );
            }

            if (visited.contains(name)) {
                return;
            }

            active.add(name);

            Deployment deployment = deployments.get(name);

            for (String dependency :
                 deployment.getDefinition().dependencies()) {
                detectCycle(dependency, visited, active);
            }

            active.remove(name);
            visited.add(name);
        }

        void deployAll() {
            validateDependencies();

            Set<String> deployed = new HashSet<>();

            while (deployed.size() < deployments.size()) {
                boolean progress = false;

                for (Deployment deployment : deployments.values()) {
                    String name =
                        deployment.getDefinition().name();

                    if (deployed.contains(name)) {
                        continue;
                    }

                    boolean dependenciesReady =
                        deployment.getDefinition()
                            .dependencies()
                            .stream()
                            .allMatch(deployed::contains);

                    if (!dependenciesReady) {
                        continue;
                    }

                    deployment.deploy();

                    List<String> violations =
                        policy.evaluate(deployment, deployments);

                    if (!violations.isEmpty()) {
                        throw new DeploymentException(
                            String.join("; ", violations)
                        );
                    }

                    deployed.add(name);
                    progress = true;
                }

                if (!progress) {
                    throw new DeploymentException(
                        "Unable to resolve deployment dependencies"
                    );
                }
            }
        }

        Deployment get(String name) {
            Deployment deployment = deployments.get(name);

            if (deployment == null) {
                throw new DeploymentException(
                    "Unknown service: " + name
                );
            }

            return deployment;
        }

        void printReport() {
            System.out.println("\nCLUSTER DEPLOYMENT REPORT");

            deployments.values().forEach(
                Deployment::printReport
            );

            System.out.println("\nNODE RESOURCE ALLOCATION");

            scheduler.reports().forEach(
                System.out::println
            );
        }
    }

    private static ContainerDefinition container(
        String image,
        int port,
        int cpu,
        int memory
    ) {
        ResourceRequest requests =
            new ResourceRequest(cpu, memory);

        ResourceRequest limits =
            new ResourceRequest(cpu * 2, memory * 2);

        return new ContainerDefinition(
            image,
            port,
            requests,
            limits,
            "/health",
            "/ready"
        );
    }

    private static void runTests() {
        ApplicationManager manager = new ApplicationManager();

        manager.addNode("test-node-1", 4000, 8192);
        manager.addNode("test-node-2", 4000, 8192);

        manager.register(
            new ServiceDefinition(
                "test-service",
                container("nginx:1.27", 8080, 250, 256),
                2,
                Set.of()
            )
        );

        manager.deployAll();

        Deployment deployment = manager.get("test-service");

        if (deployment.availableReplicas() != 2) {
            throw new AssertionError("Initial deployment failed");
        }

        deployment.scale(4);

        if (deployment.availableReplicas() != 4) {
            throw new AssertionError("Scaling failed");
        }

        deployment.scale(2);
        deployment.rollingUpdate("nginx:1.28");

        if (deployment.availableReplicas() != 2) {
            throw new AssertionError("Rolling update failed");
        }

        try {
            deployment.scale(0);
            throw new AssertionError("Invalid scaling was accepted");
        } catch (IllegalArgumentException expected) {
            // Expected validation result.
        }

        System.out.println("All Java 17 tests passed.");
    }

    public static void main(String[] args) {
        try {
            runTests();

            ApplicationManager manager =
                new ApplicationManager();

            manager.addNode("worker-1", 4000, 8192);
            manager.addNode("worker-2", 4000, 8192);
            manager.addNode("worker-3", 4000, 8192);

            manager.register(
                new ServiceDefinition(
                    "postgres",
                    container("postgres:17", 5432, 1000, 1024),
                    1,
                    Set.of()
                )
            );

            manager.register(
                new ServiceDefinition(
                    "redis",
                    container("redis:7.4", 6379, 250, 256),
                    1,
                    Set.of()
                )
            );

            manager.register(
                new ServiceDefinition(
                    "user-service",
                    container("nginx:1.27", 8001, 500, 512),
                    2,
                    Set.of("postgres")
                )
            );

            manager.register(
                new ServiceDefinition(
                    "product-service",
                    container("nginx:1.27", 8002, 500, 512),
                    2,
                    Set.of("postgres", "redis")
                )
            );

            manager.register(
                new ServiceDefinition(
                    "order-service",
                    container("nginx:1.27", 8003, 500, 512),
                    2,
                    Set.of("postgres", "redis")
                )
            );

            manager.register(
                new ServiceDefinition(
                    "api-gateway",
                    container("nginx:1.27", 8080, 500, 512),
                    3,
                    Set.of(
                        "user-service",
                        "product-service",
                        "order-service"
                    )
                )
            );

            manager.deployAll();

            manager.get("user-service").scale(4);

            manager.get("product-service").rollingUpdate(
                "nginx:1.28"
            );

            manager.printReport();

            System.out.println(
                "\nApplication deployment simulation completed."
            );

        } catch (RuntimeException exception) {
            System.err.println(
                "Deployment failure: " + exception.getMessage()
            );

            System.exit(1);
        }
    }
}
