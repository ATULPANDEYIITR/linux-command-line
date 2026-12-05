import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.Deque;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.TreeSet;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.stream.Collectors;

/**
 * Infrastructure as Code: Enterprise Governance Platform
 *
 * Java 17
 * No external dependencies.
 *
 * Covers:
 * - Declarative infrastructure modeling
 * - Immutable resource definitions
 * - Dependency resolution
 * - Configuration versioning
 * - Policy-driven validation
 * - Infrastructure planning
 * - Deployment authorization
 * - State transitions
 * - Drift detection
 * - Audit records
 * - Idempotent deployment
 */

public class InfrastructureAsCode {

    // ========================================================
    // 1. Enumerations
    // ========================================================

    enum ResourceType {
        NETWORK,
        FIREWALL,
        SERVER,
        DATABASE,
        STORAGE
    }

    enum Action {
        CREATE,
        UPDATE,
        DELETE,
        NO_CHANGE
    }

    enum DeploymentStatus {
        PENDING,
        VALIDATING,
        PLANNING,
        APPLYING,
        SUCCEEDED,
        FAILED
    }

    enum CheckStatus {
        PASSED,
        FAILED,
        MISSING
    }

    // ========================================================
    // 2. Domain exceptions
    // ========================================================

    static class IaCException extends RuntimeException {
        IaCException(String message) {
            super(message);
        }
    }

    static class ConfigurationException extends IaCException {
        ConfigurationException(String message) {
            super(message);
        }
    }

    static class PolicyException extends IaCException {
        PolicyException(String message) {
            super(message);
        }
    }

    static class StateConflictException extends IaCException {
        StateConflictException(String message) {
            super(message);
        }
    }

    static class DependencyException extends IaCException {
        DependencyException(String message) {
            super(message);
        }
    }

    // ========================================================
    // 3. Immutable infrastructure resource
    // ========================================================

    record Resource(
        String id,
        ResourceType type,
        Map<String, String> properties,
        List<String> dependencies
    ) {

        Resource {
            if (id == null || !id.matches("[a-z][a-z0-9-]{2,62}")) {
                throw new ConfigurationException(
                    "Invalid resource identifier."
                );
            }

            Objects.requireNonNull(type);
            Objects.requireNonNull(properties);
            Objects.requireNonNull(dependencies);

            properties = Collections.unmodifiableMap(
                new LinkedHashMap<>(properties)
            );

            dependencies = List.copyOf(dependencies);

            if (dependencies.contains(id)) {
                throw new DependencyException(
                    "A resource cannot depend on itself."
                );
            }

            if (new HashSet<>(dependencies).size() != dependencies.size()) {
                throw new DependencyException(
                    "Duplicate dependencies are prohibited."
                );
            }
        }

        String property(String key) {
            return properties.getOrDefault(key, "");
        }

        boolean enabled(String key) {
            return Boolean.parseBoolean(property(key));
        }

        String fingerprint() {
            String canonical = id
                + "|" + type
                + "|" + new TreeSet<>(properties.entrySet())
                + "|" + dependencies.stream()
                    .sorted()
                    .collect(Collectors.joining(","));

            return UUID.nameUUIDFromBytes(
                canonical.getBytes(java.nio.charset.StandardCharsets.UTF_8)
            ).toString();
        }
    }

    // ========================================================
    // 4. Declarative configuration
    // ========================================================

    static final class InfrastructureDefinition {

        private final Map<String, Resource> resources;

        InfrastructureDefinition(List<Resource> input) {
            if (input == null || input.isEmpty()) {
                throw new ConfigurationException(
                    "At least one infrastructure resource is required."
                );
            }

            Map<String, Resource> result = new LinkedHashMap<>();

            for (Resource resource : input) {
                if (result.putIfAbsent(resource.id(), resource) != null) {
                    throw new ConfigurationException(
                        "Duplicate resource: " + resource.id()
                    );
                }
            }

            this.resources = Collections.unmodifiableMap(result);

            validateDependencies();
        }

        private void validateDependencies() {
            for (Resource resource : resources.values()) {
                for (String dependency : resource.dependencies()) {
                    if (!resources.containsKey(dependency)) {
                        throw new DependencyException(
                            resource.id()
                                + " depends on missing resource "
                                + dependency
                        );
                    }
                }
            }
        }

        Map<String, Resource> resources() {
            return resources;
        }

        List<String> executionOrder() {
            Map<String, Integer> indegree = new HashMap<>();

            Map<String, List<String>> children = new HashMap<>();

            for (String id : resources.keySet()) {
                indegree.put(id, 0);
                children.put(id, new ArrayList<>());
            }

            for (Resource resource : resources.values()) {
                for (String dependency : resource.dependencies()) {
                    indegree.merge(resource.id(), 1, Integer::sum);
                    children.get(dependency).add(resource.id());
                }
            }

            Deque<String> queue = new ArrayDeque<>(
                indegree.entrySet()
                    .stream()
                    .filter(entry -> entry.getValue() == 0)
                    .map(Map.Entry::getKey)
                    .sorted()
                    .toList()
            );

            List<String> result = new ArrayList<>();

            while (!queue.isEmpty()) {
                String current = queue.removeFirst();

                result.add(current);

                for (String child : children.get(current)
                    .stream()
                    .sorted()
                    .toList()) {

                    int remaining = indegree.merge(
                        child,
                        -1,
                        Integer::sum
                    );

                    if (remaining == 0) {
                        queue.addLast(child);
                    }
                }
            }

            if (result.size() != resources.size()) {
                throw new DependencyException(
                    "Circular dependency detected."
                );
            }

            return List.copyOf(result);
        }

        String configurationFingerprint() {
            return resources.values()
                .stream()
                .sorted(Comparator.comparing(Resource::id))
                .map(Resource::fingerprint)
                .collect(Collectors.joining("|"));
        }
    }

    // ========================================================
    // 5. Enterprise security policy
    // ========================================================

    interface ResourceRule {
        List<String> validate(Resource resource);
    }

    static final class ServerRule implements ResourceRule {

        @Override
        public List<String> validate(Resource resource) {
            List<String> failures = new ArrayList<>();

            if (resource.type() != ResourceType.SERVER) {
                return failures;
            }

            if (!Set.of("small", "medium", "large")
                .contains(resource.property("size"))) {

                failures.add(
                    resource.id() + ": Invalid server size."
                );
            }

            if (resource.enabled("public_ip")) {
                failures.add(
                    resource.id() + ": Public IP is prohibited."
                );
            }

            if (!resource.enabled("monitoring")) {
                failures.add(
                    resource.id() + ": Monitoring is mandatory."
                );
            }

            return failures;
        }
    }

    static final class DatabaseRule implements ResourceRule {

        @Override
        public List<String> validate(Resource resource) {
            List<String> failures = new ArrayList<>();

            if (resource.type() != ResourceType.DATABASE) {
                return failures;
            }

            if (!resource.enabled("encryption")) {
                failures.add(
                    resource.id() + ": Encryption is mandatory."
                );
            }

            if (resource.enabled("public_access")) {
                failures.add(
                    resource.id() + ": Public access is prohibited."
                );
            }

            return failures;
        }
    }

    static final class StorageRule implements ResourceRule {

        @Override
        public List<String> validate(Resource resource) {
            List<String> failures = new ArrayList<>();

            if (
                resource.type() == ResourceType.STORAGE
                && resource.enabled("public_access")
            ) {
                failures.add(
                    resource.id() + ": Public storage is prohibited."
                );
            }

            return failures;
        }
    }

    static final class PolicyEngine {

        private final List<ResourceRule> rules = List.of(
            new ServerRule(),
            new DatabaseRule(),
            new StorageRule()
        );

        private final Set<String> approvedRegions = Set.of(
            "ap-south-1",
            "eu-west-1",
            "us-east-1"
        );

        List<String> evaluate(
            InfrastructureDefinition definition
        ) {
            List<String> failures = new ArrayList<>();

            for (Resource resource : definition.resources().values()) {

                String region = resource.property("region");

                if (
                    !region.isEmpty()
                    && !approvedRegions.contains(region)
                ) {
                    failures.add(
                        resource.id() + ": Unapproved region."
                    );
                }

                for (ResourceRule rule : rules) {
                    failures.addAll(rule.validate(resource));
                }
            }

            return failures;
        }
    }

    // ========================================================
    // 6. Plan and status-check models
    // ========================================================

    record PlanEntry(
        String resourceId,
        Action action,
        Resource desired,
        Resource current
    ) {}

    record StatusCheck(
        String name,
        CheckStatus status,
        String detail
    ) {}

    static final class InfrastructurePlanner {

        List<PlanEntry> generate(
            InfrastructureDefinition definition,
            Map<String, Resource> current
        ) {
            Set<String> ids = new TreeSet<>();

            ids.addAll(definition.resources().keySet());
            ids.addAll(current.keySet());

            List<PlanEntry> plan = new ArrayList<>();

            for (String id : ids) {
                Resource desired = definition.resources().get(id);
                Resource existing = current.get(id);

                Action action;

                if (desired != null && existing == null) {
                    action = Action.CREATE;

                } else if (desired == null) {
                    action = Action.DELETE;

                } else if (!desired.fingerprint()
                    .equals(existing.fingerprint())) {

                    action = Action.UPDATE;

                } else {
                    action = Action.NO_CHANGE;
                }

                plan.add(new PlanEntry(
                    id,
                    action,
                    desired,
                    existing
                ));
            }

            return List.copyOf(plan);
        }
    }

    // ========================================================
    // 7. Deployment policy
    // ========================================================

    record DeploymentPolicy(
        boolean requireApprovedPlan,
        boolean requirePassedChecks,
        boolean prohibitDirectChanges,
        boolean requireProtectedState
    ) {}

    static final class DeploymentAuthorization {

        List<String> evaluate(
            DeploymentPolicy policy,
            boolean approved,
            boolean directChange,
            boolean protectedState,
            List<StatusCheck> checks
        ) {
            List<String> failures = new ArrayList<>();

            if (policy.requireApprovedPlan() && !approved) {
                failures.add(
                    "Infrastructure plan approval is missing."
                );
            }

            if (
                policy.prohibitDirectChanges()
                && directChange
            ) {
                failures.add(
                    "Direct production changes are prohibited."
                );
            }

            if (
                policy.requireProtectedState()
                && !protectedState
            ) {
                failures.add(
                    "Protected infrastructure state is required."
                );
            }

            if (policy.requirePassedChecks()) {
                for (StatusCheck check : checks) {
                    if (check.status() != CheckStatus.PASSED) {
                        failures.add(
                            check.name() + ": Required check did not pass."
                        );
                    }
                }
            }

            return failures;
        }
    }

    // ========================================================
    // 8. Deployment state
    // ========================================================

    static final class DeploymentState {

        private final Map<String, Resource> resources =
            new LinkedHashMap<>();

        private long revision;

        synchronized Map<String, Resource> snapshot() {
            return new LinkedHashMap<>(resources);
        }

        synchronized long revision() {
            return revision;
        }

        synchronized void commit(
            Map<String, Resource> candidate,
            long expectedRevision
        ) {
            if (revision != expectedRevision) {
                throw new StateConflictException(
                    "Concurrent state modification detected."
                );
            }

            resources.clear();
            resources.putAll(candidate);

            revision++;
        }

        synchronized void externalModification(Resource resource) {
            resources.put(resource.id(), resource);
            revision++;
        }
    }

    // ========================================================
    // 9. Audit trail
    // ========================================================

    record AuditRecord(
        String deploymentId,
        String event,
        long revision,
        String configurationFingerprint
    ) {}

    static final class AuditService {

        private final List<AuditRecord> records =
            new ArrayList<>();

        synchronized void record(AuditRecord record) {
            records.add(record);
        }

        synchronized List<AuditRecord> history() {
            return List.copyOf(records);
        }
    }

    // ========================================================
    // 10. Enterprise deployment service
    // ========================================================

    static final class DeploymentService {

        private final DeploymentState state;
        private final PolicyEngine policyEngine;
        private final InfrastructurePlanner planner;
        private final DeploymentAuthorization authorization;
        private final AuditService auditService;

        private final AtomicBoolean running = new AtomicBoolean(false);

        DeploymentService(
            DeploymentState state,
            PolicyEngine policyEngine,
            DeploymentPlannerFactory factory,
            DeploymentAuthorization authorization,
            AuditService auditService
        ) {
            this.state = state;
            this.policyEngine = policyEngine;
            this.planner = factory.create();
            this.authorization = authorization;
            this.auditService = auditService;
        }

        List<StatusCheck> runChecks(
            InfrastructureDefinition definition
        ) {
            List<StatusCheck> checks = new ArrayList<>();

            try {
                definition.executionOrder();

                checks.add(new StatusCheck(
                    "dependency-validation",
                    CheckStatus.PASSED,
                    "Dependency graph is valid."
                ));

            } catch (DependencyException exception) {
                checks.add(new StatusCheck(
                    "dependency-validation",
                    CheckStatus.FAILED,
                    exception.getMessage()
                ));
            }

            List<String> violations = policyEngine.evaluate(definition);

            checks.add(new StatusCheck(
                "security-policy",
                violations.isEmpty()
                    ? CheckStatus.PASSED
                    : CheckStatus.FAILED,
                String.join("; ", violations)
            ));

            return checks;
        }

        List<PlanEntry> preview(
            InfrastructureDefinition definition
        ) {
            List<String> violations = policyEngine.evaluate(definition);

            if (!violations.isEmpty()) {
                throw new PolicyException(
                    String.join("\n", violations)
                );
            }

            return planner.generate(
                definition,
                state.snapshot()
            );
        }

        synchronized DeploymentResult apply(
            InfrastructureDefinition definition,
            DeploymentPolicy deploymentPolicy,
            boolean approved,
            boolean directChange,
            long expectedRevision
        ) {
            if (!running.compareAndSet(false, true)) {
                throw new StateConflictException(
                    "A deployment is already running."
                );
            }

            String deploymentId = UUID.randomUUID().toString();

            try {
                if (state.revision() != expectedRevision) {
                    throw new StateConflictException(
                        "State revision has changed."
                    );
                }

                List<String> policyFailures =
                    policyEngine.evaluate(definition);

                if (!policyFailures.isEmpty()) {
                    throw new PolicyException(
                        String.join("\n", policyFailures)
                    );
                }

                List<StatusCheck> checks = runChecks(definition);

                List<String> authorizationFailures =
                    authorization.evaluate(
                        deploymentPolicy,
                        approved,
                        directChange,
                        true,
                        checks
                    );

                if (!authorizationFailures.isEmpty()) {
                    throw new PolicyException(
                        String.join("\n", authorizationFailures)
                    );
                }

                Map<String, Resource> current = state.snapshot();

                List<PlanEntry> plan = planner.generate(
                    definition,
                    current
                );

                Map<String, Resource> candidate =
                    new LinkedHashMap<>(current);

                Map<String, PlanEntry> indexed = plan.stream()
                    .collect(Collectors.toMap(
                        PlanEntry::resourceId,
                        entry -> entry
                    ));

                List<String> order = definition.executionOrder();

                int created = 0;
                int updated = 0;
                int deleted = 0;
                int unchanged = 0;

                for (String id : order) {
                    PlanEntry entry = indexed.get(id);

                    switch (entry.action()) {
                        case CREATE -> {
                            candidate.put(id, entry.desired());
                            created++;
                        }

                        case UPDATE -> {
                            candidate.put(id, entry.desired());
                            updated++;
                        }

                        case NO_CHANGE -> unchanged++;

                        case DELETE -> {
                            // Deletion is handled in reverse order.
                        }
                    }
                }

                List<String> reverseOrder =
                    new ArrayList<>(order);

                Collections.reverse(reverseOrder);

                for (String id : reverseOrder) {
                    PlanEntry entry = indexed.get(id);

                    if (entry.action() == Action.DELETE) {
                        candidate.remove(id);
                        deleted++;
                    }
                }

                state.commit(candidate, expectedRevision);

                auditService.record(new AuditRecord(
                    deploymentId,
                    "DEPLOYMENT_SUCCEEDED",
                    state.revision(),
                    definition.configurationFingerprint()
                ));

                return new DeploymentResult(
                    deploymentId,
                    DeploymentStatus.SUCCEEDED,
                    created,
                    updated,
                    deleted,
                    unchanged,
                    List.of()
                );

            } catch (RuntimeException exception) {
                auditService.record(new AuditRecord(
                    deploymentId,
                    "DEPLOYMENT_FAILED: " + exception.getMessage(),
                    state.revision(),
                    definition.configurationFingerprint()
                ));

                return new DeploymentResult(
                    deploymentId,
                    DeploymentStatus.FAILED,
                    0,
                    0,
                    0,
                    0,
                    List.of(exception.getMessage())
                );

            } finally {
                running.set(false);
            }
        }
    }

    // ========================================================
    // 11. Planner factory
    // ========================================================

    static final class DeploymentPlannerFactory {

        InfrastructurePlanner create() {
            return new InfrastructurePlanner();
        }
    }

    // ========================================================
    // 12. Deployment result
    // ========================================================

    record DeploymentResult(
        String deploymentId,
        DeploymentStatus status,
        int created,
        int updated,
        int deleted,
        int unchanged,
        List<String> errors
    ) {
        DeploymentResult {
            errors = List.copyOf(errors);
        }
    }

    // ========================================================
    // 13. Drift detector
    // ========================================================

    static final class DriftDetector {

        List<String> detect(
            InfrastructureDefinition desired,
            Map<String, Resource> actual
        ) {
            List<String> differences = new ArrayList<>();

            for (Resource expected : desired.resources().values()) {
                Resource current = actual.get(expected.id());

                if (current == null) {
                    differences.add(
                        expected.id() + ": MISSING"
                    );

                } else if (!expected.fingerprint()
                    .equals(current.fingerprint())) {

                    differences.add(
                        expected.id() + ": MODIFIED"
                    );
                }
            }

            for (String id : actual.keySet()) {
                if (!desired.resources().containsKey(id)) {
                    differences.add(
                        id + ": UNMANAGED"
                    );
                }
            }

            return differences;
        }
    }

    // ========================================================
    // 14. Production configuration
    // ========================================================

    static InfrastructureDefinition productionConfiguration() {

        return new InfrastructureDefinition(List.of(

            new Resource(
                "production-network",
                ResourceType.NETWORK,
                Map.of(
                    "cidr", "10.50.0.0/16",
                    "region", "ap-south-1"
                ),
                List.of()
            ),

            new Resource(
                "production-firewall",
                ResourceType.FIREWALL,
                Map.of(
                    "https_only", "true",
                    "ssh_restricted", "true"
                ),
                List.of("production-network")
            ),

            new Resource(
                "production-server",
                ResourceType.SERVER,
                Map.of(
                    "size", "medium",
                    "public_ip", "false",
                    "monitoring", "true",
                    "region", "ap-south-1"
                ),
                List.of(
                    "production-network",
                    "production-firewall"
                )
            ),

            new Resource(
                "production-database",
                ResourceType.DATABASE,
                Map.of(
                    "encryption", "true",
                    "public_access", "false",
                    "region", "ap-south-1"
                ),
                List.of("production-network")
            ),

            new Resource(
                "production-storage",
                ResourceType.STORAGE,
                Map.of(
                    "encryption", "true",
                    "public_access", "false",
                    "versioning", "true"
                ),
                List.of()
            )
        ));
    }

    // ========================================================
    // 15. Application
    // ========================================================

    public static void main(String[] args) {

        try {
            System.out.println(
                "\nENTERPRISE INFRASTRUCTURE AS CODE PLATFORM"
            );

            InfrastructureDefinition definition =
                productionConfiguration();

            DeploymentState state = new DeploymentState();

            PolicyEngine policyEngine = new PolicyEngine();

            DeploymentAuthorization authorization =
                new DeploymentAuthorization();

            AuditService audit = new AuditService();

            DeploymentService service = new DeploymentService(
                state,
                policyEngine,
                new DeploymentPlannerFactory(),
                authorization,
                audit
            );

            DeploymentPolicy deploymentPolicy =
                new DeploymentPolicy(
                    true,
                    true,
                    true,
                    true
                );

            System.out.println("\n1. Dependency execution order");

            definition.executionOrder().forEach(
                System.out::println
            );

            System.out.println("\n2. Configuration fingerprint");

            System.out.println(
                definition.configurationFingerprint()
            );

            System.out.println("\n3. Security policy evaluation");

            System.out.println(
                policyEngine.evaluate(definition)
            );

            System.out.println("\n4. Automated checks");

            service.runChecks(definition).forEach(
                System.out::println
            );

            System.out.println("\n5. Deployment preview");

            service.preview(definition).forEach(
                System.out::println
            );

            System.out.println("\n6. Enterprise deployment");

            DeploymentResult result = service.apply(
                definition,
                deploymentPolicy,
                true,
                false,
                0
            );

            System.out.println(result);

            if (result.status() != DeploymentStatus.SUCCEEDED) {
                throw new IaCException(
                    "Production deployment failed."
                );
            }

            System.out.println("\n7. Idempotency validation");

            service.preview(definition).forEach(
                System.out::println
            );

            System.out.println("\n8. Drift detection");

            Map<String, Resource> actual = state.snapshot();

            Resource changed = actual.get("production-server");

            Resource modified = new Resource(
                changed.id(),
                changed.type(),
                Map.of(
                    "size", "large",
                    "public_ip", "false",
                    "monitoring", "true",
                    "region", "ap-south-1"
                ),
                changed.dependencies()
            );

            actual.put("production-server", modified);

            actual.put(
                "manual-server",
                new Resource(
                    "manual-server",
                    ResourceType.SERVER,
                    Map.of(
                        "size", "small",
                        "public_ip", "false",
                        "monitoring", "true"
                    ),
                    List.of()
                )
            );

            new DriftDetector()
                .detect(definition, actual)
                .forEach(System.out::println);

            System.out.println("\n9. State revision conflict");

            DeploymentResult conflict = service.apply(
                definition,
                deploymentPolicy,
                true,
                false,
                0
            );

            System.out.println(conflict);

            System.out.println("\n10. Audit history");

            audit.history().forEach(System.out::println);

            System.out.println(
                "\nEnterprise infrastructure demonstration completed."
            );

        } catch (IaCException exception) {
            System.err.println(
                "Infrastructure error: " + exception.getMessage()
            );

            System.exitCodePlaceholder();

        } catch (Exception exception) {
            System.err.println(
                "Unexpected error: " + exception.getMessage()
            );
        }
    }
}
