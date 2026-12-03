import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;

/*
 * Kubernetes Enterprise Scaling and Governance System
 *
 * Java 17 implementation.
 *
 * Covers:
 * - Horizontal Pod Autoscaling
 * - Vertical Pod Autoscaling recommendations
 * - Cluster Autoscaling
 * - Resource requests and limits
 * - Pod scheduling and lifecycle
 * - Policy-driven reconciliation
 * - Immutable resource configurations
 * - Enterprise validation and exceptions
 */

public class KubernetesScaling {

    enum PodPhase {
        PENDING,
        RUNNING,
        TERMINATED
    }

    enum ScalingDecision {
        SCALE_UP,
        SCALE_DOWN,
        STABLE
    }

    static class ScalingException extends RuntimeException {
        ScalingException(String message) {
            super(message);
        }
    }

    static class ResourceException extends ScalingException {
        ResourceException(String message) {
            super(message);
        }
    }

    static class CapacityException extends ScalingException {
        CapacityException(String message) {
            super(message);
        }
    }

    record ResourceSpec(
        double cpuRequest,
        double memoryRequest,
        double cpuLimit,
        double memoryLimit
    ) {
        ResourceSpec {
            validatePositive(cpuRequest, "CPU request");
            validatePositive(memoryRequest, "Memory request");
            validatePositive(cpuLimit, "CPU limit");
            validatePositive(memoryLimit, "Memory limit");

            if (cpuRequest > cpuLimit) {
                throw new ResourceException(
                    "CPU request exceeds CPU limit"
                );
            }

            if (memoryRequest > memoryLimit) {
                throw new ResourceException(
                    "Memory request exceeds memory limit"
                );
            }
        }

        private static void validatePositive(
            double value,
            String field
        ) {
            if (!Double.isFinite(value) || value <= 0) {
                throw new ResourceException(
                    field + " must be positive and finite"
                );
            }
        }
    }

    record ScalingPolicy(
        int minReplicas,
        int maxReplicas,
        double targetCPU,
        double targetMemory,
        double tolerance,
        int maximumScaleUp,
        int maximumScaleDown
    ) {
        ScalingPolicy {
            if (
                minReplicas < 1 ||
                maxReplicas < minReplicas ||
                targetCPU <= 0 ||
                targetCPU > 100 ||
                targetMemory <= 0 ||
                targetMemory > 100 ||
                tolerance < 0 ||
                tolerance >= 1 ||
                maximumScaleUp < 1 ||
                maximumScaleDown < 1
            ) {
                throw new ScalingException(
                    "Invalid scaling policy"
                );
            }
        }
    }

    record UsageSample(double cpu, double memory) {
        UsageSample {
            if (
                !Double.isFinite(cpu) ||
                !Double.isFinite(memory) ||
                cpu < 0 ||
                memory < 0
            ) {
                throw new ResourceException(
                    "Invalid resource usage sample"
                );
            }
        }
    }

    record VPARecommendation(
        double cpuRequest,
        double memoryRequest,
        String reason
    ) {}

    static final class Pod {
        private final String id;
        private final ResourceSpec resources;

        private PodPhase phase = PodPhase.PENDING;
        private boolean ready;
        private double cpuUsage;
        private double memoryUsage;
        private int restartCount;

        Pod(String deploymentName, ResourceSpec resources) {
            this.id = deploymentName + "-" + UUID.randomUUID();
            this.resources = Objects.requireNonNull(resources);
        }

        String id() {
            return id;
        }

        ResourceSpec resources() {
            return resources;
        }

        PodPhase phase() {
            return phase;
        }

        boolean isReady() {
            return ready && phase == PodPhase.RUNNING;
        }

        void activate() {
            if (phase == PodPhase.TERMINATED) {
                throw new ScalingException(
                    "Terminated pod cannot be activated"
                );
            }

            phase = PodPhase.RUNNING;
            ready = true;
        }

        void updateUsage(UsageSample sample) {
            if (phase != PodPhase.RUNNING) {
                throw new ScalingException(
                    "Metrics received for non-running pod"
                );
            }

            if (sample.memory() > resources.memoryLimit()) {
                phase = PodPhase.TERMINATED;
                ready = false;
                restartCount++;
                System.out.println(
                    "OOMKilled: " + id
                );
                return;
            }

            if (sample.cpu() > resources.cpuLimit()) {
                System.out.println(
                    "CPU throttling: " + id
                );
            }

            cpuUsage = Math.min(
                sample.cpu(),
                resources.cpuLimit()
            );

            memoryUsage = sample.memory();
        }

        double cpuUtilization() {
            return cpuUsage / resources.cpuRequest() * 100;
        }

        double memoryUtilization() {
            return memoryUsage / resources.memoryRequest() * 100;
        }

        void terminate() {
            phase = PodPhase.TERMINATED;
            ready = false;
        }
    }

    static final class Deployment {
        private final String name;
        private final ResourceSpec resources;
        private final ScalingPolicy policy;
        private final List<Pod> pods = new ArrayList<>();

        Deployment(
            String name,
            ResourceSpec resources,
            ScalingPolicy policy,
            int initialReplicas
        ) {
            if (
                name == null ||
                !name.matches("[a-z][a-z0-9-]{0,62}")
            ) {
                throw new ScalingException(
                    "Invalid deployment name"
                );
            }

            this.name = name;
            this.resources = resources;
            this.policy = policy;

            validateReplicaCount(initialReplicas);
            scale(initialReplicas);
        }

        String name() {
            return name;
        }

        ScalingPolicy policy() {
            return policy;
        }

        List<Pod> pods() {
            return List.copyOf(pods);
        }

        int replicaCount() {
            return pods.size();
        }

        long readyCount() {
            return pods.stream()
                .filter(Pod::isReady)
                .count();
        }

        List<Pod> pendingPods() {
            return pods.stream()
                .filter(p -> p.phase() == PodPhase.PENDING)
                .toList();
        }

        private void validateReplicaCount(int count) {
            if (
                count < policy.minReplicas() ||
                count > policy.maxReplicas()
            ) {
                throw new ScalingException(
                    "Replica count violates policy bounds"
                );
            }
        }

        void scale(int desired) {
            validateReplicaCount(desired);

            while (pods.size() < desired) {
                pods.add(new Pod(name, resources));
            }

            while (pods.size() > desired) {
                Pod removed = pods.remove(pods.size() - 1);
                removed.terminate();
            }
        }

        double[] averageUtilization() {
            List<Pod> ready = pods.stream()
                .filter(Pod::isReady)
                .toList();

            if (ready.isEmpty()) {
                throw new ScalingException(
                    "No ready pods available for metrics"
                );
            }

            double cpu = ready.stream()
                .mapToDouble(Pod::cpuUtilization)
                .average()
                .orElseThrow();

            double memory = ready.stream()
                .mapToDouble(Pod::memoryUtilization)
                .average()
                .orElseThrow();

            return new double[]{cpu, memory};
        }
    }

    interface MetricsProvider {
        double[] collect(Deployment deployment);
    }

    static final class InMemoryMetricsProvider
        implements MetricsProvider {

        @Override
        public double[] collect(Deployment deployment) {
            return deployment.averageUtilization();
        }
    }

    static final class HorizontalAutoscaler {
        private final MetricsProvider metricsProvider;

        HorizontalAutoscaler(MetricsProvider metricsProvider) {
            this.metricsProvider = metricsProvider;
        }

        ScalingDecision reconcile(Deployment deployment) {
            int current = deployment.replicaCount();

            double[] metrics = metricsProvider.collect(deployment);

            ScalingPolicy policy = deployment.policy();

            double cpuRatio = metrics[0] / policy.targetCPU();
            double memoryRatio = metrics[1] / policy.targetMemory();

            double ratio = Math.max(cpuRatio, memoryRatio);

            if (Math.abs(ratio - 1.0) <= policy.tolerance()) {
                return ScalingDecision.STABLE;
            }

            int desired = (int) Math.ceil(current * ratio);

            if (desired > current) {
                desired = Math.min(
                    desired,
                    current + policy.maximumScaleUp()
                );
            } else {
                desired = Math.max(
                    desired,
                    current - policy.maximumScaleDown()
                );
            }

            desired = Math.max(
                policy.minReplicas(),
                Math.min(desired, policy.maxReplicas())
            );

            deployment.scale(desired);

            if (desired > current) {
                return ScalingDecision.SCALE_UP;
            }

            if (desired < current) {
                return ScalingDecision.SCALE_DOWN;
            }

            return ScalingDecision.STABLE;
        }
    }

    static final class VerticalAutoscaler {

        private double percentile(
            List<Double> values,
            double percentile
        ) {
            if (values.isEmpty()) {
                throw new ScalingException(
                    "VPA samples cannot be empty"
                );
            }

            List<Double> sorted = new ArrayList<>(values);
            sorted.sort(Comparator.naturalOrder());

            int index = Math.max(
                0,
                (int) Math.ceil(sorted.size() * percentile) - 1
            );

            return sorted.get(index);
        }

        VPARecommendation recommend(
            List<UsageSample> samples,
            ResourceSpec current
        ) {
            if (samples == null || samples.isEmpty()) {
                throw new ScalingException(
                    "VPA requires usage history"
                );
            }

            List<Double> cpu = samples.stream()
                .map(UsageSample::cpu)
                .toList();

            List<Double> memory = samples.stream()
                .map(UsageSample::memory)
                .toList();

            double recommendedCPU = Math.min(
                current.cpuLimit(),
                Math.max(0.05, percentile(cpu, 0.90) * 1.20)
            );

            double recommendedMemory = Math.min(
                current.memoryLimit(),
                Math.max(32, percentile(memory, 0.90) * 1.20)
            );

            return new VPARecommendation(
                recommendedCPU,
                recommendedMemory,
                "90th percentile with 20% safety margin"
            );
        }
    }

    static final class ClusterNode {
        private final String id;
        private final double cpuCapacity;
        private final double memoryCapacity;
        private final Map<String, Pod> pods = new HashMap<>();

        ClusterNode(
            String id,
            double cpuCapacity,
            double memoryCapacity
        ) {
            if (
                cpuCapacity <= 0 ||
                memoryCapacity <= 0
            ) {
                throw new CapacityException(
                    "Invalid node capacity"
                );
            }

            this.id = id;
            this.cpuCapacity = cpuCapacity;
            this.memoryCapacity = memoryCapacity;
        }

        double allocatedCPU() {
            return pods.values().stream()
                .filter(p -> p.phase() != PodPhase.TERMINATED)
                .mapToDouble(p -> p.resources().cpuRequest())
                .sum();
        }

        double allocatedMemory() {
            return pods.values().stream()
                .filter(p -> p.phase() != PodPhase.TERMINATED)
                .mapToDouble(p -> p.resources().memoryRequest())
                .sum();
        }

        boolean canFit(Pod pod) {
            return (
                allocatedCPU() + pod.resources().cpuRequest()
                    <= cpuCapacity &&
                allocatedMemory() + pod.resources().memoryRequest()
                    <= memoryCapacity
            );
        }

        boolean schedule(Pod pod) {
            if (!canFit(pod)) {
                return false;
            }

            pods.put(pod.id(), pod);
            pod.activate();

            return true;
        }

        String report() {
            return String.format(
                "%s | CPU %.2f/%.2f | Memory %.2f/%.2f | Pods %d",
                id,
                allocatedCPU(),
                cpuCapacity,
                allocatedMemory(),
                memoryCapacity,
                pods.size()
            );
        }
    }

    static final class ClusterAutoscaler {
        private final List<ClusterNode> nodes = new ArrayList<>();
        private final int maxNodes;
        private final double nodeCPU;
        private final double nodeMemory;
        private int sequence;

        ClusterAutoscaler(
            List<ClusterNode> initialNodes,
            int maxNodes,
            double nodeCPU,
            double nodeMemory
        ) {
            if (
                maxNodes < initialNodes.size() ||
                nodeCPU <= 0 ||
                nodeMemory <= 0
            ) {
                throw new CapacityException(
                    "Invalid cluster configuration"
                );
            }

            nodes.addAll(initialNodes);
            this.maxNodes = maxNodes;
            this.nodeCPU = nodeCPU;
            this.nodeMemory = nodeMemory;
            this.sequence = nodes.size();
        }

        void schedule(List<Deployment> deployments) {
            List<Pod> pending = deployments.stream()
                .flatMap(d -> d.pendingPods().stream())
                .toList();

            List<Pod> unscheduled = new ArrayList<>();

            for (Pod pod : pending) {
                boolean scheduled = false;

                for (ClusterNode node : nodes) {
                    if (node.schedule(pod)) {
                        scheduled = true;
                        break;
                    }
                }

                if (!scheduled) {
                    unscheduled.add(pod);
                }
            }

            while (
                !unscheduled.isEmpty() &&
                nodes.size() < maxNodes
            ) {
                ClusterNode node = new ClusterNode(
                    "node-" + (++sequence),
                    nodeCPU,
                    nodeMemory
                );

                nodes.add(node);

                unscheduled.removeIf(node::schedule);
            }

            if (!unscheduled.isEmpty()) {
                throw new CapacityException(
                    unscheduled.size() +
                    " pods remain unscheduled"
                );
            }
        }

        void report() {
            System.out.println("\nCLUSTER CAPACITY");

            nodes.forEach(
                node -> System.out.println(node.report())
            );
        }

        int nodeCount() {
            return nodes.size();
        }
    }

    static void runTests() {
        ResourceSpec resources = new ResourceSpec(
            0.5, 256, 1.0, 512
        );

        ScalingPolicy policy = new ScalingPolicy(
            2, 8, 70, 80, 0.10, 4, 2
        );

        Deployment deployment = new Deployment(
            "test-api",
            resources,
            policy,
            2
        );

        deployment.pods().forEach(pod -> {
            pod.activate();
            pod.updateUsage(new UsageSample(0.9, 200));
        });

        HorizontalAutoscaler hpa =
            new HorizontalAutoscaler(
                new InMemoryMetricsProvider()
            );

        ScalingDecision decision = hpa.reconcile(deployment);

        if (decision != ScalingDecision.SCALE_UP) {
            throw new ScalingException(
                "HPA scale-up test failed"
            );
        }

        VerticalAutoscaler vpa = new VerticalAutoscaler();

        VPARecommendation recommendation = vpa.recommend(
            List.of(
                new UsageSample(0.2, 100),
                new UsageSample(0.5, 200),
                new UsageSample(0.8, 300)
            ),
            resources
        );

        if (recommendation.cpuRequest() <= 0) {
            throw new ScalingException("VPA test failed");
        }

        try {
            new ResourceSpec(2, 256, 1, 512);
            throw new ScalingException(
                "Invalid resource test failed"
            );
        } catch (ResourceException expected) {
            // Expected validation failure.
        }

        System.out.println("All Java 17 tests passed.");
    }

    public static void main(String[] args) {
        try {
            runTests();

            ResourceSpec resources = new ResourceSpec(
                0.5,
                256,
                1.0,
                512
            );

            ScalingPolicy policy = new ScalingPolicy(
                2,
                10,
                70,
                80,
                0.10,
                4,
                2
            );

            Deployment deployment = new Deployment(
                "customer-api",
                resources,
                policy,
                2
            );

            ClusterAutoscaler cluster = new ClusterAutoscaler(
                List.of(
                    new ClusterNode("node-1", 4, 2048)
                ),
                5,
                4,
                2048
            );

            HorizontalAutoscaler hpa =
                new HorizontalAutoscaler(
                    new InMemoryMetricsProvider()
                );

            cluster.schedule(List.of(deployment));

            List<UsageSample> loads = List.of(
                new UsageSample(0.20, 100),
                new UsageSample(0.30, 150),
                new UsageSample(0.55, 220),
                new UsageSample(0.80, 300),
                new UsageSample(0.95, 350),
                new UsageSample(0.30, 150)
            );

            int iteration = 0;

            for (UsageSample load : loads) {
                System.out.println(
                    "\nIteration " + (++iteration)
                );

                deployment.pods().stream()
                    .filter(Pod::isReady)
                    .forEach(pod -> pod.updateUsage(load));

                ScalingDecision decision =
                    hpa.reconcile(deployment);

                cluster.schedule(List.of(deployment));

                double[] metrics =
                    deployment.averageUtilization();

                System.out.printf(
                    "Decision: %s | Replicas: %d | Ready: %d"
                    + " | CPU: %.2f%% | Memory: %.2f%% | Nodes: %d%n",
                    decision,
                    deployment.replicaCount(),
                    deployment.readyCount(),
                    metrics[0],
                    metrics[1],
                    cluster.nodeCount()
                );
            }

            VerticalAutoscaler vpa =
                new VerticalAutoscaler();

            VPARecommendation recommendation = vpa.recommend(
                List.of(
                    new UsageSample(0.30, 120),
                    new UsageSample(0.40, 180),
                    new UsageSample(0.50, 220),
                    new UsageSample(0.65, 270),
                    new UsageSample(0.80, 320)
                ),
                resources
            );

            System.out.println("\nVPA RECOMMENDATION");
            System.out.println(recommendation);

            cluster.report();

        } catch (ScalingException exception) {
            System.err.println(
                "Scaling operation failed: " + exception.getMessage()
            );

            System.exit(1);
        }
    }
}
