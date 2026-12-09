import java.time.Instant;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.stream.Collectors;

/*
 * Advanced Terraform Enterprise Infrastructure Governance
 *
 * Java 17 implementation.
 *
 * Demonstrates:
 * - Infrastructure domain modeling
 * - Dependency graph evaluation
 * - Workspace-specific state
 * - Resource lifecycle policies
 * - Infrastructure change planning
 * - Immutable attribute replacement
 * - Provisioner failure handling
 * - Infrastructure drift detection
 * - Enterprise deployment governance
 *
 * Compile:
 * javac TerraformEnterprise.java
 *
 * Run:
 * java TerraformEnterprise
 */

public class TerraformEnterprise {

    enum Action {
        CREATE,
        UPDATE,
        REPLACE,
        DESTROY,
        NO_OP
    }

    enum ResourceStatus {
        PLANNED,
        ACTIVE,
        FAILED,
        DRIFTED
    }

    enum ProvisionerType {
        LOCAL_EXEC,
        REMOTE_EXEC
    }

    static class InfrastructureException extends RuntimeException {
        InfrastructureException(String message) {
            super(message);
        }

        InfrastructureException(String message, Throwable cause) {
            super(message, cause);
        }
    }

    record LifecyclePolicy(
        boolean createBeforeDestroy,
        boolean preventDestroy,
        Set<String> ignoreChanges
    ) {
        LifecyclePolicy {
            ignoreChanges = Set.copyOf(ignoreChanges);
        }

        static LifecyclePolicy standard() {
            return new LifecyclePolicy(
                false,
                false,
                Set.of()
            );
        }

        static LifecyclePolicy protectedResource() {
            return new LifecyclePolicy(
                false,
                true,
                Set.of()
            );
        }
    }

    record Provisioner(
        ProvisionerType type,
        String command,
        boolean simulateFailure
    ) {
        Provisioner {
            Objects.requireNonNull(type);

            if (
                command == null ||
                command.isBlank() ||
                command.length() > 2048
            ) {
                throw new InfrastructureException(
                    "Invalid provisioner command"
                );
            }
        }
    }

    record ResourceDefinition(
        String name,
        String type,
        Map<String, String> attributes,
        List<String> dependencies,
        LifecyclePolicy lifecycle,
        List<Provisioner> provisioners
    ) {
        ResourceDefinition {
            validateName(name);

            if (
                type == null ||
                !type.matches("[a-z][a-z0-9_]*")
            ) {
                throw new InfrastructureException(
                    "Invalid resource type"
                );
            }

            attributes = Collections.unmodifiableMap(
                new LinkedHashMap<>(attributes)
            );

            dependencies = List.copyOf(
                new LinkedHashSet<>(dependencies)
            );

            provisioners = List.copyOf(provisioners);

            Objects.requireNonNull(lifecycle);
        }
    }

    record StateResource(
        String id,
        String type,
        Map<String, String> attributes,
        ResourceStatus status
    ) {
        StateResource {
            attributes = Collections.unmodifiableMap(
                new LinkedHashMap<>(attributes)
            );
        }
    }

    record Change(
        String resource,
        Action action,
        Map<String, String> before,
        Map<String, String> after,
        String reason
    ) {}

    record DeploymentResult(
        String workspace,
        long version,
        Instant appliedAt,
        List<Change> changes
    ) {
        DeploymentResult {
            changes = List.copyOf(changes);
        }
    }

    static void validateName(String name) {
        if (
            name == null ||
            !name.matches("[A-Za-z_][A-Za-z0-9_-]{0,63}")
        ) {
            throw new InfrastructureException(
                "Invalid infrastructure name: " + name
            );
        }
    }

    static class Workspace {

        private final String name;
        private final Map<String, StateResource> resources =
            new LinkedHashMap<>();

        private long version;
        private Instant updatedAt;

        Workspace(String name) {
            validateName(name);
            this.name = name;
        }

        String name() {
            return name;
        }

        Map<String, StateResource> resources() {
            return resources;
        }

        long version() {
            return version;
        }

        void commit() {
            version++;
            updatedAt = Instant.now();
        }

        Instant updatedAt() {
            return updatedAt;
        }
    }

    static class WorkspaceRegistry {

        private final Map<String, Workspace> workspaces =
            new LinkedHashMap<>();

        private Workspace current;

        WorkspaceRegistry() {
            select("default");
        }

        Workspace select(String name) {
            validateName(name);

            current = workspaces.computeIfAbsent(
                name,
                Workspace::new
            );

            return current;
        }

        Workspace current() {
            return current;
        }

        List<String> names() {
            return workspaces.keySet()
                .stream()
                .sorted()
                .toList();
        }
    }

    static class DependencyService {

        static List<String> executionOrder(
            Map<String, ResourceDefinition> definitions
        ) {
            Map<String, Integer> indegree = new HashMap<>();

            Map<String, List<String>> adjacency =
                new HashMap<>();

            definitions.keySet().forEach(name -> {
                indegree.put(name, 0);
                adjacency.put(name, new ArrayList<>());
            });

            definitions.values().forEach(resource -> {
                for (String dependency : resource.dependencies()) {
                    if (!definitions.containsKey(dependency)) {
                        throw new InfrastructureException(
                            "Missing dependency: " + dependency
                        );
                    }

                    if (dependency.equals(resource.name())) {
                        throw new InfrastructureException(
                            "Resource cannot depend on itself"
                        );
                    }

                    adjacency.get(dependency).add(resource.name());

                    indegree.merge(
                        resource.name(),
                        1,
                        Integer::sum
                    );
                }
            });

            List<String> ready = indegree.entrySet()
                .stream()
                .filter(entry -> entry.getValue() == 0)
                .map(Map.Entry::getKey)
                .sorted()
                .collect(Collectors.toCollection(ArrayList::new));

            List<String> result = new ArrayList<>();

            while (!ready.isEmpty()) {
                String current = ready.remove(0);
                result.add(current);

                for (String dependent : adjacency.get(current)) {
                    int remaining = indegree.merge(
                        dependent,
                        -1,
                        Integer::sum
                    );

                    if (remaining == 0) {
                        ready.add(dependent);
                        ready.sort(Comparator.naturalOrder());
                    }
                }
            }

            if (result.size() != definitions.size()) {
                throw new InfrastructureException(
                    "Circular dependency detected"
                );
            }

            return List.copyOf(result);
        }
    }

    static class PolicyService {

        private final Set<String> immutableAttributes = Set.of(
            "region",
            "immutable_identifier",
            "encryption_key"
        );

        Action determineAction(
            ResourceDefinition definition,
            StateResource existing
        ) {
            if (existing == null) {
                return Action.CREATE;
            }

            Map<String, String> desired =
                effectiveAttributes(definition, existing);

            if (existing.attributes().equals(desired)) {
                return Action.NO_OP;
            }

            boolean replacement = immutableAttributes.stream()
                .anyMatch(field -> !Objects.equals(
                    existing.attributes().get(field),
                    desired.get(field)
                ));

            return replacement
                ? Action.REPLACE
                : Action.UPDATE;
        }

        Map<String, String> effectiveAttributes(
            ResourceDefinition definition,
            StateResource existing
        ) {
            Map<String, String> desired = new LinkedHashMap<>(
                definition.attributes()
            );

            if (existing != null) {
                for (
                    String ignored :
                    definition.lifecycle().ignoreChanges()
                ) {
                    if (existing.attributes().containsKey(ignored)) {
                        desired.put(
                            ignored,
                            existing.attributes().get(ignored)
                        );
                    }
                }
            }

            return desired;
        }

        void validateDeletion(ResourceDefinition resource) {
            if (
                resource != null &&
                resource.lifecycle().preventDestroy()
            ) {
                throw new InfrastructureException(
                    "prevent_destroy blocks resource deletion: " +
                    resource.name()
                );
            }
        }
    }

    static class ProvisionerService {

        void execute(Provisioner provisioner) {
            if (provisioner.simulateFailure()) {
                throw new InfrastructureException(
                    "Provisioner failed: " + provisioner.type()
                );
            }

            System.out.println(
                "PROVISIONER COMPLETED: " +
                provisioner.type()
            );
        }
    }

    static class InfrastructureService {

        private final Map<String, ResourceDefinition> definitions =
            new LinkedHashMap<>();

        private final WorkspaceRegistry workspaces =
            new WorkspaceRegistry();

        private final PolicyService policies =
            new PolicyService();

        private final ProvisionerService provisionerService =
            new ProvisionerService();

        WorkspaceRegistry workspaces() {
            return workspaces;
        }

        void register(ResourceDefinition definition) {
            if (definitions.containsKey(definition.name())) {
                throw new InfrastructureException(
                    "Duplicate resource: " + definition.name()
                );
            }

            definitions.put(definition.name(), definition);
        }

        List<String> validate() {
            if (definitions.isEmpty()) {
                throw new InfrastructureException(
                    "Infrastructure configuration is empty"
                );
            }

            return DependencyService.executionOrder(definitions);
        }

        List<Change> plan() {
            validate();

            Workspace workspace = workspaces.current();

            List<Change> changes = new ArrayList<>();

            for (ResourceDefinition definition : definitions.values()) {
                StateResource existing =
                    workspace.resources().get(definition.name());

                Action action = policies.determineAction(
                    definition,
                    existing
                );

                Map<String, String> before =
                    existing == null
                        ? null
                        : existing.attributes();

                Map<String, String> after =
                    action == Action.DESTROY
                        ? null
                        : policies.effectiveAttributes(
                            definition,
                            existing
                        );

                String reason = switch (action) {
                    case CREATE -> "Resource absent from state";
                    case UPDATE -> "Mutable attribute changed";
                    case REPLACE -> "Immutable attribute changed";
                    case NO_OP -> "Configuration matches state";
                    case DESTROY -> "Resource removed";
                };

                changes.add(
                    new Change(
                        definition.name(),
                        action,
                        before,
                        after,
                        reason
                    )
                );
            }

            for (String existing : workspace.resources().keySet()) {
                if (!definitions.containsKey(existing)) {
                    StateResource previous =
                        workspace.resources().get(existing);

                    changes.add(
                        new Change(
                            existing,
                            Action.DESTROY,
                            previous.attributes(),
                            null,
                            "Removed from configuration"
                        )
                    );
                }
            }

            return changes;
        }

        DeploymentResult apply() {
            List<Change> changes = plan();
            List<String> order = validate();

            Workspace workspace = workspaces.current();

            Map<String, Change> changeMap = changes.stream()
                .collect(Collectors.toMap(
                    Change::resource,
                    change -> change,
                    (first, second) -> first,
                    LinkedHashMap::new
                ));

            Map<String, StateResource> original =
                new LinkedHashMap<>(workspace.resources());

            try {
                for (String name : order) {
                    Change change = changeMap.get(name);

                    if (
                        change == null ||
                        change.action() == Action.NO_OP
                    ) {
                        continue;
                    }

                    ResourceDefinition definition =
                        definitions.get(name);

                    if (change.action() == Action.REPLACE) {
                        policies.validateDeletion(definition);
                    }

                    for (
                        Provisioner provisioner :
                        definition.provisioners()
                    ) {
                        provisionerService.execute(provisioner);
                    }

                    StateResource previous =
                        workspace.resources().get(name);

                    String id =
                        change.action() == Action.CREATE ||
                        change.action() == Action.REPLACE
                            ? UUID.randomUUID().toString()
                            : previous.id();

                    workspace.resources().put(
                        name,
                        new StateResource(
                            id,
                            definition.type(),
                            change.after(),
                            ResourceStatus.ACTIVE
                        )
                    );

                    System.out.println(
                        change.action() + ": " + name
                    );
                }

                List<String> reverse = new ArrayList<>(order);
                Collections.reverse(reverse);

                for (String name : reverse) {
                    Change change = changeMap.get(name);

                    if (
                        change == null ||
                        change.action() != Action.DESTROY
                    ) {
                        continue;
                    }

                    policies.validateDeletion(definitions.get(name));

                    workspace.resources().remove(name);

                    System.out.println("DESTROY: " + name);
                }

                workspace.commit();

                return new DeploymentResult(
                    workspace.name(),
                    workspace.version(),
                    workspace.updatedAt(),
                    changes
                );

            } catch (RuntimeException error) {
                // Restore the previous in-memory state if an operation
                // fails. Real infrastructure APIs may still require
                // explicit compensation for external side effects.
                workspace.resources().clear();
                workspace.resources().putAll(original);

                throw new InfrastructureException(
                    "Deployment transaction failed: " +
                    error.getMessage(),
                    error
                );
            }
        }

        List<String> detectDrift(
            Map<String, Map<String, String>> observed
        ) {
            Workspace workspace = workspaces.current();

            return observed.entrySet()
                .stream()
                .filter(entry -> {
                    StateResource expected =
                        workspace.resources().get(entry.getKey());

                    return expected == null ||
                        !expected.attributes().equals(entry.getValue());
                })
                .map(Map.Entry::getKey)
                .sorted()
                .toList();
        }

        Map<String, StateResource> stateSnapshot() {
            return Map.copyOf(
                workspaces.current().resources()
            );
        }
    }

    static InfrastructureService buildInfrastructure() {
        InfrastructureService service =
            new InfrastructureService();

        service.register(
            new ResourceDefinition(
                "network",
                "virtual_network",
                Map.of(
                    "cidr", "10.0.0.0/16",
                    "region", "ap-south-1"
                ),
                List.of(),
                LifecyclePolicy.protectedResource(),
                List.of()
            )
        );

        service.register(
            new ResourceDefinition(
                "subnet",
                "subnet",
                Map.of(
                    "cidr", "10.0.1.0/24"
                ),
                List.of("network"),
                LifecyclePolicy.standard(),
                List.of()
            )
        );

        service.register(
            new ResourceDefinition(
                "application",
                "compute_instance",
                Map.of(
                    "instance_type", "medium",
                    "immutable_identifier", "application-v1",
                    "monitoring", "enabled"
                ),
                List.of("subnet"),
                new LifecyclePolicy(
                    true,
                    false,
                    Set.of("monitoring")
                ),
                List.of(
                    new Provisioner(
                        ProvisionerType.LOCAL_EXEC,
                        "validate-application",
                        false
                    )
                )
            )
        );

        service.register(
            new ResourceDefinition(
                "database",
                "managed_database",
                Map.of(
                    "engine", "postgresql",
                    "version", "17",
                    "encryption_key", "production-kms"
                ),
                List.of("network"),
                LifecyclePolicy.protectedResource(),
                List.of()
            )
        );

        return service;
    }

    static void runTests() {
        WorkspaceRegistry registry = new WorkspaceRegistry();

        registry.select("production");

        registry.current().resources().put(
            "database",
            new StateResource(
                "db-production",
                "database",
                Map.of("version", "17"),
                ResourceStatus.ACTIVE
            )
        );

        registry.select("development");

        if (!registry.current().resources().isEmpty()) {
            throw new InfrastructureException(
                "Workspace isolation test failed"
            );
        }

        Map<String, ResourceDefinition> cyclic =
            new LinkedHashMap<>();

        cyclic.put(
            "a",
            new ResourceDefinition(
                "a", "network", Map.of(),
                List.of("b"),
                LifecyclePolicy.standard(),
                List.of()
            )
        );

        cyclic.put(
            "b",
            new ResourceDefinition(
                "b", "subnet", Map.of(),
                List.of("a"),
                LifecyclePolicy.standard(),
                List.of()
            )
        );

        boolean cycleDetected = false;

        try {
            DependencyService.executionOrder(cyclic);
        } catch (InfrastructureException expected) {
            cycleDetected = true;
        }

        if (!cycleDetected) {
            throw new InfrastructureException(
                "Dependency cycle test failed"
            );
        }

        System.out.println("Unit tests passed");
    }

    public static void main(String[] args) {
        try {
            runTests();

            InfrastructureService service =
                buildInfrastructure();

            service.workspaces().select("development");

            System.out.println("\nDEPENDENCY ORDER");

            service.validate().forEach(System.out::println);

            System.out.println("\nPLAN");

            service.plan().forEach(change ->
                System.out.println(
                    change.action() + " " +
                    change.resource() + " | " +
                    change.reason()
                )
            );

            System.out.println("\nAPPLY");

            DeploymentResult result = service.apply();

            System.out.println(
                "\nDEPLOYMENT VERSION: " + result.version()
            );

            System.out.println("\nSTATE");

            service.stateSnapshot().forEach((name, resource) ->
                System.out.println(
                    name + " | " +
                    resource.id() + " | " +
                    resource.status()
                )
            );

            Map<String, Map<String, String>> observed =
                new HashMap<>();

            service.stateSnapshot().forEach((name, resource) ->
                observed.put(
                    name,
                    new HashMap<>(resource.attributes())
                )
            );

            observed.get("application")
                .put("instance_type", "large");

            System.out.println("\nDRIFT DETECTION");

            service.detectDrift(observed)
                .forEach(name ->
                    System.out.println("DRIFT: " + name)
                );

            System.out.println("\nWORKSPACES");

            service.workspaces().names()
                .forEach(System.out::println);

            System.out.println("\nALL OPERATIONS COMPLETED");

        } catch (InfrastructureException error) {
            System.err.println(
                "INFRASTRUCTURE ERROR: " + error.getMessage()
            );

            System.exit(1);
        }
    }
}
