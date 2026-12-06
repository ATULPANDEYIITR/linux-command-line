import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.function.Predicate;
import java.util.stream.Collectors;

/*
 * Terraform Fundamentals
 *
 * Enterprise infrastructure governance and execution model.
 *
 * Demonstrates:
 * - Provider configuration
 * - Validated variables
 * - Immutable resource specifications
 * - Dependency management
 * - Infrastructure plans
 * - Execution services
 * - State persistence
 * - Output evaluation
 * - Drift detection
 * - Lifecycle management
 *
 * Java 17, no third-party dependencies.
 */

public class TerraformEnterprise {

    enum Action {
        CREATE, UPDATE, DELETE, NO_CHANGE
    }

    enum RunStatus {
        INITIALIZED, PLANNED, APPLYING,
        APPLIED, FAILED, DESTROYED
    }

    enum ResourceStatus {
        ACTIVE, MISSING, DRIFTED
    }

    static class TerraformException extends RuntimeException {
        TerraformException(String message) {
            super(message);
        }

        TerraformException(String message, Throwable cause) {
            super(message, cause);
        }
    }

    record Provider(
        String name,
        String region,
        String version
    ) {
        Provider {
            if (name == null || name.isBlank()
                    || region == null || region.isBlank()
                    || version == null || version.isBlank()) {
                throw new TerraformException(
                    "Invalid provider configuration."
                );
            }
        }
    }

    record Variable<T>(
        String name,
        T value,
        String description,
        Predicate<T> validator
    ) {
        Variable {
            if (name == null || name.isBlank()
                    || description == null
                    || validator == null
                    || !validator.test(value)) {
                throw new TerraformException(
                    "Invalid variable: " + name
                );
            }
        }
    }

    record ResourceSpec(
        String type,
        String name,
        Map<String, String> attributes,
        List<String> dependencies,
        boolean preventDestroy
    ) {
        ResourceSpec {
            if (type == null || type.isBlank()
                    || name == null || name.isBlank()) {
                throw new TerraformException(
                    "Resource type and name are required."
                );
            }

            attributes = Map.copyOf(attributes);
            dependencies = List.copyOf(dependencies);
        }

        String address() {
            return type + "." + name;
        }
    }

    record PlannedChange(
        String address,
        Action action,
        Map<String, String> before,
        Map<String, String> after
    ) {}

    record DriftResult(
        String address,
        ResourceStatus status
    ) {}

    interface ResourceExecutor {
        void execute(PlannedChange change);
    }

    static class ProviderRegistry {
        private final Map<String, Provider> providers =
            new LinkedHashMap<>();

        void register(Provider provider) {
            if (providers.putIfAbsent(
                    provider.name(), provider) != null) {
                throw new TerraformException(
                    "Duplicate provider: " + provider.name()
                );
            }
        }

        Provider get(String name) {
            Provider provider = providers.get(name);

            if (provider == null) {
                throw new TerraformException(
                    "Provider not registered: " + name
                );
            }

            return provider;
        }
    }

    static class VariableCatalog {
        private final Map<String, Variable<?>> variables =
            new LinkedHashMap<>();

        <T> void define(Variable<T> variable) {
            if (variables.putIfAbsent(
                    variable.name(), variable) != null) {
                throw new TerraformException(
                    "Duplicate variable: " + variable.name()
                );
            }
        }

        Object get(String name) {
            Variable<?> variable = variables.get(name);

            if (variable == null) {
                throw new TerraformException(
                    "Unknown variable: " + name
                );
            }

            return variable.value();
        }

        Map<String, Variable<?>> all() {
            return Collections.unmodifiableMap(variables);
        }
    }

    static class DependencyGraph {
        private final Map<String, ResourceSpec> resources =
            new LinkedHashMap<>();

        void add(ResourceSpec resource) {
            if (resources.putIfAbsent(
                    resource.address(), resource) != null) {
                throw new TerraformException(
                    "Duplicate resource: " + resource.address()
                );
            }
        }

        ResourceSpec get(String address) {
            ResourceSpec resource = resources.get(address);

            if (resource == null) {
                throw new TerraformException(
                    "Resource not found: " + address
                );
            }

            return resource;
        }

        boolean contains(String address) {
            return resources.containsKey(address);
        }

        Map<String, ResourceSpec> all() {
            return Collections.unmodifiableMap(resources);
        }

        List<String> ordered() {
            Set<String> visited = new LinkedHashSet<>();
            Set<String> active = new LinkedHashSet<>();
            List<String> result = new ArrayList<>();

            for (String address : resources.keySet()) {
                visit(address, visited, active, result);
            }

            return result;
        }

        private void visit(
            String address,
            Set<String> visited,
            Set<String> active,
            List<String> result
        ) {
            if (active.contains(address)) {
                throw new TerraformException(
                    "Circular dependency: " + address
                );
            }

            if (visited.contains(address)) {
                return;
            }

            ResourceSpec resource = resources.get(address);

            if (resource == null) {
                throw new TerraformException(
                    "Unknown dependency: " + address
                );
            }

            active.add(address);

            for (String dependency : resource.dependencies()) {
                visit(dependency, visited, active, result);
            }

            active.remove(address);
            visited.add(address);
            result.add(address);
        }
    }

    static class InfrastructureSimulator
            implements ResourceExecutor {

        private final Map<String, Map<String, String>> actual =
            new LinkedHashMap<>();

        private boolean failNextOperation;

        void failNextOperation() {
            failNextOperation = true;
        }

        @Override
        public void execute(PlannedChange change) {
            if (failNextOperation) {
                failNextOperation = false;

                throw new TerraformException(
                    "Provider execution failed: " + change.address()
                );
            }

            switch (change.action()) {
                case CREATE -> {
                    if (actual.containsKey(change.address())) {
                        throw new TerraformException(
                            "Resource already exists: " +
                            change.address()
                        );
                    }

                    actual.put(
                        change.address(),
                        Map.copyOf(change.after())
                    );
                }

                case UPDATE -> {
                    if (!actual.containsKey(change.address())) {
                        throw new TerraformException(
                            "Missing resource: " + change.address()
                        );
                    }

                    actual.put(
                        change.address(),
                        Map.copyOf(change.after())
                    );
                }

                case DELETE -> {
                    if (actual.remove(change.address()) == null) {
                        throw new TerraformException(
                            "Cannot delete missing resource: " +
                            change.address()
                        );
                    }
                }

                case NO_CHANGE -> {
                    // No provider operation is required.
                }
            }
        }

        Map<String, Map<String, String>> snapshot() {
            return new LinkedHashMap<>(actual);
        }

        void restore(
            Map<String, Map<String, String>> snapshot
        ) {
            actual.clear();
            actual.putAll(snapshot);
        }

        Map<String, Map<String, String>> actual() {
            return Collections.unmodifiableMap(actual);
        }

        void modifyExternally(
            String address,
            String attribute,
            String value
        ) {
            Map<String, String> resource = actual.get(address);

            if (resource == null) {
                throw new TerraformException(
                    "External modification target missing."
                );
            }

            Map<String, String> modified =
                new HashMap<>(resource);

            modified.put(attribute, value);

            actual.put(address, Map.copyOf(modified));
        }
    }

    static class StateRepository {
        private final Path path;
        private final String lineage = UUID.randomUUID().toString();

        private final Map<String, Map<String, String>> resources =
            new LinkedHashMap<>();

        private long serial = 0;

        StateRepository(Path path) {
            this.path = path;
        }

        Map<String, Map<String, String>> snapshot() {
            return new LinkedHashMap<>(resources);
        }

        void restore(
            Map<String, Map<String, String>> snapshot
        ) {
            resources.clear();
            resources.putAll(snapshot);
        }

        boolean contains(String address) {
            return resources.containsKey(address);
        }

        Map<String, String> get(String address) {
            return resources.get(address);
        }

        void set(String address, Map<String, String> attributes) {
            resources.put(address, Map.copyOf(attributes));
        }

        void delete(String address) {
            resources.remove(address);
        }

        Map<String, Map<String, String>> all() {
            return Collections.unmodifiableMap(resources);
        }

        void save() {
            try {
                Path parent = path.getParent();

                if (parent != null) {
                    Files.createDirectories(parent);
                }

                Path temporary = path.resolveSibling(
                    path.getFileName() + "." +
                    UUID.randomUUID() + ".tmp"
                );

                StringBuilder content = new StringBuilder();

                content.append("format_version=1\n");
                content.append("lineage=").append(lineage).append("\n");
                content.append("serial=").append(serial + 1).append("\n");

                for (var resource : resources.entrySet()) {
                    content.append("resource=")
                        .append(resource.getKey()).append("\n");

                    for (var attribute :
                            resource.getValue().entrySet()) {
                        content.append("attribute=")
                            .append(attribute.getKey())
                            .append("=")
                            .append(attribute.getValue())
                            .append("\n");
                    }
                }

                Files.writeString(
                    temporary,
                    content.toString(),
                    StandardCharsets.UTF_8,
                    StandardOpenOption.CREATE_NEW,
                    StandardOpenOption.WRITE
                );

                try {
                    Files.move(
                        temporary,
                        path,
                        StandardCopyOption.ATOMIC_MOVE,
                        StandardCopyOption.REPLACE_EXISTING
                    );
                } catch (IOException atomicFailure) {
                    Files.move(
                        temporary,
                        path,
                        StandardCopyOption.REPLACE_EXISTING
                    );
                }

                serial++;

            } catch (IOException error) {
                throw new TerraformException(
                    "State persistence failed.", error
                );
            }
        }

        void display() {
            System.out.println("State lineage: " + lineage);
            System.out.println("State serial: " + serial);

            resources.forEach((address, attributes) ->
                System.out.println(address + " " + attributes)
            );
        }
    }

    static class PlanService {
        private final DependencyGraph graph;
        private final StateRepository state;

        PlanService(
            DependencyGraph graph,
            StateRepository state
        ) {
            this.graph = graph;
            this.state = state;
        }

        List<PlannedChange> createPlan() {
            List<PlannedChange> changes = new ArrayList<>();

            for (String address : graph.ordered()) {
                Map<String, String> desired =
                    graph.get(address).attributes();

                Map<String, String> previous =
                    state.get(address);

                Action action;

                if (previous == null) {
                    action = Action.CREATE;
                } else if (previous.equals(desired)) {
                    action = Action.NO_CHANGE;
                } else {
                    action = Action.UPDATE;
                }

                changes.add(new PlannedChange(
                    address,
                    action,
                    previous,
                    desired
                ));
            }

            for (var entry : state.all().entrySet()) {
                if (!graph.contains(entry.getKey())) {
                    changes.add(new PlannedChange(
                        entry.getKey(),
                        Action.DELETE,
                        entry.getValue(),
                        null
                    ));
                }
            }

            return List.copyOf(changes);
        }
    }

    static class GovernanceService {
        private final DependencyGraph graph;
        private final StateRepository state;
        private final InfrastructureSimulator infrastructure;
        private final Path lockFile;

        private RunStatus status = RunStatus.INITIALIZED;

        GovernanceService(
            DependencyGraph graph,
            StateRepository state,
            InfrastructureSimulator infrastructure,
            Path lockFile
        ) {
            this.graph = graph;
            this.state = state;
            this.infrastructure = infrastructure;
            this.lockFile = lockFile;
        }

        void initialize() {
            graph.ordered();
            status = RunStatus.INITIALIZED;
        }

        List<PlannedChange> plan() {
            List<PlannedChange> changes =
                new PlanService(graph, state).createPlan();

            status = RunStatus.PLANNED;
            return changes;
        }

        void apply(List<PlannedChange> changes) {
            if (status != RunStatus.PLANNED) {
                throw new TerraformException(
                    "Plan must be generated before apply."
                );
            }

            // Prevent overlapping executions using a local lock.
            try (var ignored = Files.newOutputStream(
                    lockFile,
                    StandardOpenOption.CREATE_NEW,
                    StandardOpenOption.WRITE)) {

                Map<String, Map<String, String>> stateBackup =
                    state.snapshot();

                Map<String, Map<String, String>> infraBackup =
                    infrastructure.snapshot();

                status = RunStatus.APPLYING;

                try {
                    for (PlannedChange change : changes) {
                        if (change.action() == Action.NO_CHANGE) {
                            continue;
                        }

                        if (change.action() == Action.DELETE &&
                                graph.contains(change.address()) &&
                                graph.get(change.address()).preventDestroy()) {
                            throw new TerraformException(
                                "prevent_destroy blocks " +
                                change.address()
                            );
                        }

                        infrastructure.execute(change);

                        if (change.action() == Action.DELETE) {
                            state.delete(change.address());
                        } else {
                            state.set(
                                change.address(),
                                change.after()
                            );
                        }
                    }

                    state.save();
                    status = RunStatus.APPLIED;

                } catch (RuntimeException error) {
                    state.restore(stateBackup);
                    infrastructure.restore(infraBackup);
                    status = RunStatus.FAILED;
                    throw error;
                }

            } catch (java.nio.file.FileAlreadyExistsException error) {
                throw new TerraformException(
                    "Another execution holds the state lock."
                );
            } catch (IOException error) {
                throw new TerraformException(
                    "Unable to acquire or release state lock.",
                    error
                );
            }
        }

        List<DriftResult> detectDrift() {
            List<DriftResult> results = new ArrayList<>();

            for (var entry : state.all().entrySet()) {
                Map<String, String> actual =
                    infrastructure.actual().get(entry.getKey());

                if (actual == null) {
                    results.add(new DriftResult(
                        entry.getKey(),
                        ResourceStatus.MISSING
                    ));
                } else if (!actual.equals(entry.getValue())) {
                    results.add(new DriftResult(
                        entry.getKey(),
                        ResourceStatus.DRIFTED
                    ));
                }
            }

            return results;
        }

        Map<String, String> outputs() {
            Map<String, String> outputs = new LinkedHashMap<>();

            state.all().forEach((address, attributes) -> {
                if (attributes.containsKey("public_ip")) {
                    outputs.put(
                        address + "_public_ip",
                        attributes.get("public_ip")
                    );
                }
            });

            return outputs;
        }

        void destroy() {
            List<String> order = new ArrayList<>(
                graph.ordered()
            );

            Collections.reverse(order);

            for (String address : order) {
                if (!state.contains(address)) {
                    continue;
                }

                ResourceSpec resource = graph.get(address);

                if (resource.preventDestroy()) {
                    throw new TerraformException(
                        "prevent_destroy blocks " + address
                    );
                }

                infrastructure.execute(new PlannedChange(
                    address,
                    Action.DELETE,
                    state.get(address),
                    null
                ));

                state.delete(address);
            }

            state.save();
            status = RunStatus.DESTROYED;
        }

        RunStatus status() {
            return status;
        }
    }

    static void testValidation() {
        boolean rejected = false;

        try {
            new Variable<>(
                "instance_count",
                -1,
                "Compute instance count",
                value -> value > 0
            );
        } catch (TerraformException error) {
            rejected = true;
        }

        if (!rejected) {
            throw new AssertionError(
                "Invalid variable was accepted."
            );
        }

        DependencyGraph graph = new DependencyGraph();

        graph.add(new ResourceSpec(
            "aws_vpc",
            "a",
            Map.of(),
            List.of("aws_vpc.b"),
            false
        ));

        graph.add(new ResourceSpec(
            "aws_vpc",
            "b",
            Map.of(),
            List.of("aws_vpc.a"),
            false
        ));

        rejected = false;

        try {
            graph.ordered();
        } catch (TerraformException error) {
            rejected = true;
        }

        if (!rejected) {
            throw new AssertionError(
                "Circular dependency was accepted."
            );
        }

        System.out.println("Java validation tests passed.");
    }

    public static void main(String[] args) {
        try {
            testValidation();

            ProviderRegistry registry = new ProviderRegistry();

            registry.register(new Provider(
                "aws",
                "ap-south-1",
                "5.80.0"
            ));

            VariableCatalog variables = new VariableCatalog();

            variables.define(new Variable<>(
                "environment",
                "development",
                "Deployment environment",
                value -> List.of(
                    "development", "staging", "production"
                ).contains(value)
            ));

            variables.define(new Variable<>(
                "instance_type",
                "t3.micro",
                "Compute instance type",
                value -> List.of(
                    "t3.micro", "t3.small", "t3.medium"
                ).contains(value)
            ));

            variables.define(new Variable<>(
                "instance_count",
                2,
                "Number of instances",
                value -> value >= 1 && value <= 10
            ));

            DependencyGraph graph = new DependencyGraph();

            graph.add(new ResourceSpec(
                "aws_vpc",
                "main",
                Map.of(
                    "name", "development-vpc",
                    "cidr_block", "10.0.0.0/16"
                ),
                List.of(),
                false
            ));

            graph.add(new ResourceSpec(
                "aws_subnet",
                "public",
                Map.of(
                    "name", "public-subnet",
                    "cidr_block", "10.0.1.0/24"
                ),
                List.of("aws_vpc.main"),
                false
            ));

            graph.add(new ResourceSpec(
                "aws_instance",
                "web",
                Map.of(
                    "instance_type",
                    (String) variables.get("instance_type"),
                    "instance_count",
                    String.valueOf(variables.get("instance_count")),
                    "public_ip",
                    "203.0.113.40"
                ),
                List.of("aws_subnet.public"),
                false
            ));

            Path directory = Path.of(
                System.getProperty("java.io.tmpdir"),
                "terraform-enterprise"
            );

            StateRepository state = new StateRepository(
                directory.resolve("terraform.tfstate")
            );

            InfrastructureSimulator infrastructure =
                new InfrastructureSimulator();

            GovernanceService service = new GovernanceService(
                graph,
                state,
                infrastructure,
                directory.resolve("terraform.lock")
            );

            registry.get("aws");
            service.initialize();

            System.out.println(
                "\n=== TERRAFORM INITIALIZATION ==="
            );

            System.out.println("Provider: aws");
            System.out.println("Region: ap-south-1");

            System.out.println("\n=== DEPENDENCY ORDER ===");

            graph.ordered().forEach(System.out::println);

            System.out.println("\n=== PLAN ===");

            List<PlannedChange> plan = service.plan();

            plan.forEach(change ->
                System.out.println(
                    change.action() + " " + change.address()
                )
            );

            System.out.println("\n=== APPLY ===");

            service.apply(plan);

            System.out.println("Status: " + service.status());

            System.out.println("\n=== STATE ===");
            state.display();

            System.out.println("\n=== OUTPUTS ===");
            service.outputs().forEach((key, value) ->
                System.out.println(key + " = " + value)
            );

            System.out.println("\n=== DRIFT DETECTION ===");

            infrastructure.modifyExternally(
                "aws_instance.web",
                "instance_type",
                "t3.small"
            );

            service.detectDrift().forEach(System.out::println);

            System.out.println("\n=== UPDATED PLAN ===");

            service.plan().forEach(change ->
                System.out.println(
                    change.action() + " " + change.address()
                )
            );

            System.out.println("\n=== DESTROY ===");

            service.destroy();

            System.out.println("Status: " + service.status());

        } catch (Exception error) {
            System.err.println(
                "Infrastructure workflow failed: " +
                error.getMessage()
            );

            System.exitCode = 1;
        }
    }
}
