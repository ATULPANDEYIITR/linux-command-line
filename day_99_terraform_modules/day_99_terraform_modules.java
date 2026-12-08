import java.util.*;
import java.util.function.Predicate;
import java.util.regex.Pattern;
import java.security.MessageDigest;
import java.nio.charset.StandardCharsets;

public class TerraformModulesEnterprise {

    enum ResourceAction {
        CREATE,
        UPDATE,
        REPLACE,
        DELETE,
        NO_CHANGE
    }

    enum DeploymentStatus {
        PLANNED,
        APPROVED,
        APPLYING,
        COMPLETED,
        FAILED,
        REJECTED
    }

    static class InfrastructureException extends RuntimeException {
        InfrastructureException(String message) {
            super(message);
        }
    }

    static class ValidationException extends InfrastructureException {
        ValidationException(String message) {
            super(message);
        }
    }

    static class PolicyException extends InfrastructureException {
        PolicyException(String message) {
            super(message);
        }
    }

    static class DependencyException extends InfrastructureException {
        DependencyException(String message) {
            super(message);
        }
    }

    record InputDefinition(
        String name,
        Class<?> type,
        boolean required,
        Object defaultValue,
        Set<Object> allowedValues,
        boolean sensitive
    ) {
        InputDefinition {
            Objects.requireNonNull(name);
            Objects.requireNonNull(type);
            allowedValues = Set.copyOf(allowedValues);

            if (required && defaultValue != null) {
                throw new ValidationException(
                    "Required inputs cannot define defaults: " + name
                );
            }
        }

        void validate(Object value) {
            if (value == null) {
                if (required) {
                    throw new ValidationException(
                        "Required input missing: " + name
                    );
                }
                return;
            }

            if (!type.isInstance(value)) {
                throw new ValidationException(
                    "Incorrect input type: " + name
                );
            }

            if (
                value instanceof String text &&
                text.isBlank()
            ) {
                throw new ValidationException(
                    "Empty input: " + name
                );
            }

            if (
                !allowedValues.isEmpty() &&
                !allowedValues.contains(value)
            ) {
                throw new ValidationException(
                    "Unsupported value for input: " + name
                );
            }

            if (
                value instanceof Integer number &&
                number < 1
            ) {
                throw new ValidationException(
                    "Input must be positive: " + name
                );
            }
        }
    }

    record OutputDefinition(
        String name,
        String description,
        boolean sensitive
    ) {}

    record ResourceDefinition(
        String name,
        String resourceType,
        Map<String, Object> configuration,
        Set<String> immutableFields
    ) {
        ResourceDefinition {
            configuration = Map.copyOf(configuration);
            immutableFields = Set.copyOf(immutableFields);
        }
    }

    static final class ModuleDefinition {
        private final String name;
        private final String version;
        private final String description;
        private final Map<String, InputDefinition> inputs;
        private final Map<String, OutputDefinition> outputs;
        private final List<ResourceDefinition> resources;

        ModuleDefinition(
            String name,
            String version,
            String description,
            Map<String, InputDefinition> inputs,
            Map<String, OutputDefinition> outputs,
            List<ResourceDefinition> resources
        ) {
            this.name = name;
            this.version = version;
            this.description = description;
            this.inputs = Map.copyOf(inputs);
            this.outputs = Map.copyOf(outputs);
            this.resources = List.copyOf(resources);

            validateIdentity();
        }

        private void validateIdentity() {
            if (
                name == null ||
                !Pattern.matches(
                    "[a-zA-Z][a-zA-Z0-9_-]{0,62}",
                    name
                )
            ) {
                throw new ValidationException(
                    "Invalid module name."
                );
            }

            if (
                version == null ||
                !Pattern.matches(
                    "\\d+\\.\\d+\\.\\d+",
                    version
                )
            ) {
                throw new ValidationException(
                    "Invalid semantic version."
                );
            }

            if (resources.isEmpty()) {
                throw new ValidationException(
                    "A module must define at least one resource."
                );
            }
        }

        String name() {
            return name;
        }

        String version() {
            return version;
        }

        Map<String, InputDefinition> inputs() {
            return inputs;
        }

        Map<String, OutputDefinition> outputs() {
            return outputs;
        }

        List<ResourceDefinition> resources() {
            return resources;
        }

        Map<String, Object> validateInputs(
            Map<String, Object> supplied
        ) {
            for (String key : supplied.keySet()) {
                if (!inputs.containsKey(key)) {
                    throw new ValidationException(
                        "Unknown input: " + key
                    );
                }
            }

            Map<String, Object> result = new LinkedHashMap<>();

            for (var entry : inputs.entrySet()) {
                String key = entry.getKey();
                InputDefinition definition = entry.getValue();

                Object value = supplied.containsKey(key)
                    ? supplied.get(key)
                    : definition.defaultValue();

                definition.validate(value);
                result.put(key, value);
            }

            return Collections.unmodifiableMap(result);
        }
    }

    static final class ModuleRepository {
        private final Map<String, List<ModuleDefinition>> versions =
            new HashMap<>();

        void register(ModuleDefinition definition) {
            List<ModuleDefinition> available =
                versions.computeIfAbsent(
                    definition.name(),
                    ignored -> new ArrayList<>()
                );

            if (
                available.stream().anyMatch(
                    existing ->
                        existing.version().equals(definition.version())
                )
            ) {
                throw new ValidationException(
                    "Module version already registered."
                );
            }

            available.add(definition);
            available.sort(
                (a, b) -> compareVersions(
                    b.version(),
                    a.version()
                )
            );
        }

        ModuleDefinition resolve(
            String name,
            String minimumVersion
        ) {
            return versions.getOrDefault(name, List.of())
                .stream()
                .filter(module ->
                    compareVersions(
                        module.version(),
                        minimumVersion
                    ) >= 0
                )
                .findFirst()
                .orElseThrow(() ->
                    new ValidationException(
                        "No compatible module version: " + name
                    )
                );
        }

        private static int compareVersions(
            String first,
            String second
        ) {
            String[] a = first.split("\\.");
            String[] b = second.split("\\.");

            for (int i = 0; i < 3; i++) {
                int comparison = Integer.compare(
                    Integer.parseInt(a[i]),
                    Integer.parseInt(b[i])
                );

                if (comparison != 0) {
                    return comparison;
                }
            }

            return 0;
        }
    }

    record ModuleInstance(
        String instanceName,
        String moduleName,
        String minimumVersion,
        Map<String, Object> inputs,
        List<String> dependencies
    ) {
        ModuleInstance {
            inputs = Map.copyOf(inputs);
            dependencies = List.copyOf(dependencies);
        }
    }

    record ResourceState(
        String resourceType,
        Map<String, Object> configuration,
        Set<String> immutableFields
    ) {
        ResourceState {
            configuration = Map.copyOf(configuration);
            immutableFields = Set.copyOf(immutableFields);
        }
    }

    record PlannedChange(
        String address,
        ResourceAction action,
        String reason
    ) {}

    record DeploymentRecord(
        String deploymentId,
        DeploymentStatus status,
        List<PlannedChange> changes
    ) {}

    static final class RepositoryConfiguration {
        private final Map<String, ModuleInstance> instances =
            new LinkedHashMap<>();

        void add(ModuleInstance instance) {
            if (instances.containsKey(instance.instanceName())) {
                throw new ValidationException(
                    "Duplicate module instance."
                );
            }

            instances.put(instance.instanceName(), instance);
        }

        Map<String, ModuleInstance> instances() {
            return Collections.unmodifiableMap(instances);
        }

        List<String> resolveDependencyOrder() {
            Map<String, Integer> indegree = new HashMap<>();
            Map<String, List<String>> graph = new HashMap<>();

            for (String name : instances.keySet()) {
                indegree.put(name, 0);
                graph.put(name, new ArrayList<>());
            }

            for (ModuleInstance instance : instances.values()) {
                for (String dependency : instance.dependencies()) {
                    if (!instances.containsKey(dependency)) {
                        throw new DependencyException(
                            "Missing dependency: " + dependency
                        );
                    }

                    graph.get(dependency).add(
                        instance.instanceName()
                    );

                    indegree.merge(
                        instance.instanceName(),
                        1,
                        Integer::sum
                    );
                }
            }

            PriorityQueue<String> ready = new PriorityQueue<>();

            indegree.forEach((name, degree) -> {
                if (degree == 0) {
                    ready.add(name);
                }
            });

            List<String> order = new ArrayList<>();

            while (!ready.isEmpty()) {
                String current = ready.remove();
                order.add(current);

                for (String dependent : graph.get(current)) {
                    int remaining =
                        indegree.merge(
                            dependent,
                            -1,
                            Integer::sum
                        );

                    if (remaining == 0) {
                        ready.add(dependent);
                    }
                }
            }

            if (order.size() != instances.size()) {
                throw new DependencyException(
                    "Circular module dependency detected."
                );
            }

            return List.copyOf(order);
        }
    }

    static final class MergePolicy {
        private final int maximumChanges;
        private final boolean deletionAllowed;
        private final Set<String> permittedEnvironments;

        MergePolicy(
            int maximumChanges,
            boolean deletionAllowed,
            Set<String> permittedEnvironments
        ) {
            if (maximumChanges < 1) {
                throw new ValidationException(
                    "Maximum changes must be positive."
                );
            }

            this.maximumChanges = maximumChanges;
            this.deletionAllowed = deletionAllowed;
            this.permittedEnvironments =
                Set.copyOf(permittedEnvironments);
        }

        void evaluate(
            List<PlannedChange> changes,
            String environment,
            boolean approved
        ) {
            if (!approved) {
                throw new PolicyException(
                    "Deployment approval is missing."
                );
            }

            if (!permittedEnvironments.contains(environment)) {
                throw new PolicyException(
                    "Environment is not authorized."
                );
            }

            if (changes.size() > maximumChanges) {
                throw new PolicyException(
                    "Change limit exceeded."
                );
            }

            if (
                !deletionAllowed &&
                changes.stream().anyMatch(
                    change ->
                        change.action() == ResourceAction.DELETE
                )
            ) {
                throw new PolicyException(
                    "Deletion is prohibited by deployment policy."
                );
            }
        }
    }

    static final class InfrastructureService {
        private final ModuleRepository repository;
        private final RepositoryConfiguration configuration;
        private final MergePolicy policy;

        private Map<String, ResourceState> state = new HashMap<>();
        private DeploymentRecord latestDeployment;

        InfrastructureService(
            ModuleRepository repository,
            RepositoryConfiguration configuration,
            MergePolicy policy
        ) {
            this.repository = repository;
            this.configuration = configuration;
            this.policy = policy;
        }

        Map<String, ResourceState> buildDesiredState() {
            Map<String, ResourceState> desired =
                new LinkedHashMap<>();

            for (
                String instanceName :
                configuration.resolveDependencyOrder()
            ) {
                ModuleInstance instance =
                    configuration.instances().get(instanceName);

                ModuleDefinition module = repository.resolve(
                    instance.moduleName(),
                    instance.minimumVersion()
                );

                Map<String, Object> inputs =
                    module.validateInputs(instance.inputs());

                for (ResourceDefinition resource : module.resources()) {
                    String address =
                        instanceName + "." + resource.name();

                    Map<String, Object> attributes =
                        new LinkedHashMap<>(
                            resource.configuration()
                        );

                    inputs.forEach(
                        (key, value) ->
                            attributes.put("input." + key, value)
                    );

                    ResourceState resourceState = new ResourceState(
                        resource.resourceType(),
                        attributes,
                        resource.immutableFields()
                    );

                    if (desired.putIfAbsent(
                        address,
                        resourceState
                    ) != null) {
                        throw new ValidationException(
                            "Duplicate resource address: " + address
                        );
                    }
                }
            }

            return Collections.unmodifiableMap(desired);
        }

        List<PlannedChange> plan() {
            Map<String, ResourceState> desired =
                buildDesiredState();

            List<PlannedChange> changes = new ArrayList<>();

            desired.forEach((address, after) -> {
                ResourceState before = state.get(address);

                if (before == null) {
                    changes.add(new PlannedChange(
                        address,
                        ResourceAction.CREATE,
                        "Resource is absent."
                    ));
                    return;
                }

                if (before.equals(after)) {
                    changes.add(new PlannedChange(
                        address,
                        ResourceAction.NO_CHANGE,
                        "Configuration unchanged."
                    ));
                    return;
                }

                boolean immutableChanged =
                    after.immutableFields().stream().anyMatch(
                        field ->
                            !Objects.equals(
                                before.configuration().get(field),
                                after.configuration().get(field)
                            )
                    );

                changes.add(new PlannedChange(
                    address,
                    immutableChanged
                        ? ResourceAction.REPLACE
                        : ResourceAction.UPDATE,
                    immutableChanged
                        ? "Immutable field changed."
                        : "Mutable field changed."
                ));
            });

            state.forEach((address, before) -> {
                if (!desired.containsKey(address)) {
                    changes.add(new PlannedChange(
                        address,
                        ResourceAction.DELETE,
                        "Resource removed from configuration."
                    ));
                }
            });

            return List.copyOf(changes);
        }

        DeploymentRecord deploy(
            String environment,
            boolean approved
        ) {
            List<PlannedChange> changes = plan();

            policy.evaluate(changes, environment, approved);

            latestDeployment = new DeploymentRecord(
                UUID.randomUUID().toString(),
                DeploymentStatus.APPROVED,
                changes
            );

            Map<String, ResourceState> desired =
                buildDesiredState();

            // Prepare a replacement state before publishing it.
            Map<String, ResourceState> nextState =
                new HashMap<>(state);

            for (PlannedChange change : changes) {
                if (change.action() == ResourceAction.DELETE) {
                    nextState.remove(change.address());
                } else if (
                    change.action() != ResourceAction.NO_CHANGE
                ) {
                    nextState.put(
                        change.address(),
                        desired.get(change.address())
                    );
                }
            }

            latestDeployment = new DeploymentRecord(
                latestDeployment.deploymentId(),
                DeploymentStatus.COMPLETED,
                changes
            );

            state = nextState;
            return latestDeployment;
        }

        void printSensitiveSafeOutputs() {
            for (ModuleInstance instance :
                configuration.instances().values()) {

                ModuleDefinition module = repository.resolve(
                    instance.moduleName(),
                    instance.minimumVersion()
                );

                for (OutputDefinition output :
                    module.outputs().values()) {

                    System.out.println(
                        instance.instanceName() + "." +
                        output.name() + " = " +
                        (output.sensitive()
                            ? "[REDACTED]"
                            : output.description())
                    );
                }
            }
        }

        void printPlan() {
            System.out.println("\nINFRASTRUCTURE PLAN");

            for (PlannedChange change : plan()) {
                System.out.printf(
                    "%-35s %-12s %s%n",
                    change.address(),
                    change.action(),
                    change.reason()
                );
            }
        }
    }

    static InputDefinition stringInput(
        String name,
        boolean required,
        Set<Object> allowedValues
    ) {
        return new InputDefinition(
            name,
            String.class,
            required,
            null,
            allowedValues,
            false
        );
    }

    public static void main(String[] args) {
        try {
            ModuleRepository repository = new ModuleRepository();

            ModuleDefinition network = new ModuleDefinition(
                "network",
                "1.2.0",
                "Reusable network infrastructure",
                Map.of(
                    "cidr",
                    stringInput("cidr", true, Set.of()),
                    "environment",
                    stringInput(
                        "environment",
                        true,
                        Set.of("dev", "staging", "production")
                    )
                ),
                Map.of(
                    "network_id",
                    new OutputDefinition(
                        "network_id",
                        "Network identifier",
                        false
                    )
                ),
                List.of(
                    new ResourceDefinition(
                        "vpc",
                        "aws_vpc",
                        Map.of("enable_dns_support", true),
                        Set.of("input.cidr")
                    )
                )
            );

            ModuleDefinition compute = new ModuleDefinition(
                "compute",
                "2.1.0",
                "Reusable compute infrastructure",
                Map.of(
                    "instance_type",
                    stringInput(
                        "instance_type",
                        true,
                        Set.of("t3.micro", "t3.small", "t3.medium")
                    ),
                    "instance_count",
                    new InputDefinition(
                        "instance_count",
                        Integer.class,
                        false,
                        1,
                        Set.of(),
                        false
                    )
                ),
                Map.of(
                    "instance_ids",
                    new OutputDefinition(
                        "instance_ids",
                        "Compute instance identifiers",
                        false
                    ),
                    "admin_secret",
                    new OutputDefinition(
                        "admin_secret",
                        "Administrative credential",
                        true
                    )
                ),
                List.of(
                    new ResourceDefinition(
                        "server",
                        "aws_instance",
                        Map.of("monitoring", true),
                        Set.of("ami")
                    )
                )
            );

            repository.register(network);
            repository.register(compute);

            RepositoryConfiguration configuration =
                new RepositoryConfiguration();

            configuration.add(new ModuleInstance(
                "production_network",
                "network",
                "1.2.0",
                Map.of(
                    "cidr", "10.0.0.0/16",
                    "environment", "production"
                ),
                List.of()
            ));

            configuration.add(new ModuleInstance(
                "production_compute",
                "compute",
                "2.0.0",
                Map.of(
                    "instance_type", "t3.small",
                    "instance_count", 3
                ),
                List.of("production_network")
            ));

            MergePolicy policy = new MergePolicy(
                20,
                false,
                Set.of("dev", "staging", "production")
            );

            InfrastructureService service =
                new InfrastructureService(
                    repository,
                    configuration,
                    policy
                );

            System.out.println("MODULE DEPENDENCY ORDER");

            configuration.resolveDependencyOrder()
                .forEach(System.out::println);

            service.printPlan();
            service.printSensitiveSafeOutputs();

            System.out.println("\nAPPROVED DEPLOYMENT");

            DeploymentRecord deployment =
                service.deploy("production", true);

            System.out.println(
                "Deployment ID: " + deployment.deploymentId()
            );

            System.out.println(
                "Deployment status: " + deployment.status()
            );

            service.printPlan();

            System.out.println("\nPOLICY REJECTION TEST");

            try {
                service.deploy("production", false);
            } catch (PolicyException error) {
                System.out.println(
                    "Expected rejection: " + error.getMessage()
                );
            }

            System.out.println("\nVERSION RESOLUTION TEST");

            ModuleDefinition selected = repository.resolve(
                "compute",
                "2.0.0"
            );

            System.out.println(
                selected.name() + "@" + selected.version()
            );

            System.out.println("\nExecution completed.");

        } catch (InfrastructureException error) {
            System.err.println(
                "Infrastructure error: " + error.getMessage()
            );
            System.exitCode = 1;
        }
    }
}
