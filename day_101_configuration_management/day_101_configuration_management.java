import java.time.Instant;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Deque;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.function.Consumer;

/*
 * Configuration Management and Server Automation
 *
 * Java 17
 *
 * Enterprise-oriented configuration management model.
 *
 * Features:
 * - Immutable resource definitions
 * - Server inventory
 * - Desired-state configuration
 * - Typed configuration policies
 * - Dependency resolution
 * - Configuration planning
 * - Drift detection
 * - Idempotent reconciliation
 * - Application transactions
 * - Rollback snapshots
 * - Audit records
 * - Event notifications
 */

public class ConfigurationManagement {

    enum ResourceType {
        PACKAGE,
        SERVICE,
        FILE,
        FIREWALL,
        USER
    }

    enum Operation {
        CREATE,
        UPDATE,
        NO_CHANGE
    }

    enum ChangeStatus {
        PLANNED,
        APPLIED,
        FAILED,
        ROLLED_BACK
    }

    static class ConfigurationException extends RuntimeException {
        ConfigurationException(String message) {
            super(message);
        }

        ConfigurationException(String message, Throwable cause) {
            super(message, cause);
        }
    }

    static class ValidationException extends ConfigurationException {
        ValidationException(String message) {
            super(message);
        }
    }

    static class ConflictException extends ConfigurationException {
        ConflictException(String message) {
            super(message);
        }
    }

    record Resource(
        String name,
        ResourceType type,
        Map<String, String> desiredState,
        List<String> dependencies
    ) {
        Resource {
            if (name == null ||
                !name.matches("[a-zA-Z0-9_.-]{1,100}")) {
                throw new ValidationException("Invalid resource name");
            }

            Objects.requireNonNull(type);
            Objects.requireNonNull(desiredState);
            Objects.requireNonNull(dependencies);

            desiredState = Map.copyOf(desiredState);
            dependencies = List.copyOf(dependencies);

            if (dependencies.contains(name)) {
                throw new ValidationException("Self-dependency prohibited");
            }
        }
    }

    record AuditEvent(
        Instant timestamp,
        String serverId,
        String actor,
        String action,
        String details
    ) {}

    record Change(
        String resourceName,
        Operation operation,
        Map<String, String> previous,
        Map<String, String> desired,
        ChangeStatus status
    ) {
        Change withStatus(ChangeStatus newStatus) {
            return new Change(
                resourceName,
                operation,
                previous,
                desired,
                newStatus
            );
        }
    }

    static final class Server {
        private final String id;
        private final String hostname;
        private final String environment;
        private final String operatingSystem;

        private Map<String, Map<String, String>> actual =
            new LinkedHashMap<>();

        private long version;
        private boolean maintenanceMode;
        private boolean busy;

        Server(
            String id,
            String hostname,
            String environment,
            String operatingSystem
        ) {
            if (id == null || id.isBlank() ||
                hostname == null || hostname.isBlank() ||
                environment == null || environment.isBlank() ||
                operatingSystem == null || operatingSystem.isBlank()) {
                throw new ValidationException("Invalid server identity");
            }

            this.id = id;
            this.hostname = hostname;
            this.environment = environment;
            this.operatingSystem = operatingSystem;
        }

        String id() {
            return id;
        }

        long version() {
            return version;
        }

        void setMaintenanceMode(boolean enabled) {
            maintenanceMode = enabled;
        }

        Map<String, Map<String, String>> actualConfiguration() {
            Map<String, Map<String, String>> result =
                new LinkedHashMap<>();

            actual.forEach((key, value) ->
                result.put(key, Map.copyOf(value))
            );

            return Collections.unmodifiableMap(result);
        }
    }

    interface ConfigurationPolicy {
        void validate(Resource resource);
    }

    static final class StandardConfigurationPolicy
        implements ConfigurationPolicy {

        private static final Set<String> ALLOWED_SERVICES = Set.of(
            "nginx", "postgresql", "ssh", "docker", "redis"
        );

        @Override
        public void validate(Resource resource) {
            Map<String, String> state = resource.desiredState();

            switch (resource.type()) {
                case PACKAGE -> {
                    require(state, "name");
                    requireBoolean(state, "installed");
                }

                case SERVICE -> {
                    require(state, "name");
                    requireBoolean(state, "enabled");
                    requireBoolean(state, "running");

                    if (!ALLOWED_SERVICES.contains(state.get("name"))) {
                        throw new ValidationException(
                            "Service is not allowlisted"
                        );
                    }
                }

                case FILE -> {
                    String path = state.get("path");
                    require(state, "content");

                    if (path == null ||
                        !path.startsWith("/etc/") ||
                        path.contains("..")) {
                        throw new ValidationException(
                            "Invalid configuration file path"
                        );
                    }

                    String mode = state.getOrDefault("mode", "0644");

                    if (!mode.matches("0[0-7]{3}") ||
                        mode.equals("0777") ||
                        mode.equals("0666")) {
                        throw new ValidationException(
                            "Insecure file permissions"
                        );
                    }
                }

                case FIREWALL -> {
                    require(state, "protocol");
                    requireBoolean(state, "allowed");

                    int port;

                    try {
                        port = Integer.parseInt(state.get("port"));
                    } catch (RuntimeException exception) {
                        throw new ValidationException(
                            "Invalid firewall port"
                        );
                    }

                    if (port < 1 || port > 65535 ||
                        !Set.of("tcp", "udp").contains(state.get("protocol"))) {
                        throw new ValidationException(
                            "Invalid firewall rule"
                        );
                    }
                }

                case USER -> {
                    String username = state.get("username");

                    if (username == null ||
                        !username.matches("[a-z_][a-z0-9_-]{0,31}")) {
                        throw new ValidationException("Invalid username");
                    }

                    if ("true".equals(state.get("sudo")) &&
                        !"true".equals(state.get("approved"))) {
                        throw new ValidationException(
                            "Privileged access requires approval"
                        );
                    }
                }
            }
        }

        private static void require(
            Map<String, String> state,
            String key
        ) {
            if (!state.containsKey(key) ||
                state.get(key) == null ||
                state.get(key).isBlank()) {
                throw new ValidationException(
                    "Required configuration field: " + key
                );
            }
        }

        private static void requireBoolean(
            Map<String, String> state,
            String key
        ) {
            if (!Set.of("true", "false").contains(state.get(key))) {
                throw new ValidationException(
                    "Expected boolean configuration field: " + key
                );
            }
        }
    }

    static final class ConfigurationService {

        private final Map<String, Server> servers =
            new LinkedHashMap<>();

        private final Map<String, Resource> resources =
            new LinkedHashMap<>();

        private final Map<String, Deque<Map<String,
            Map<String, String>>>> history = new HashMap<>();

        private final List<AuditEvent> audit = new ArrayList<>();

        private final ConfigurationPolicy policy;

        private final List<Consumer<AuditEvent>> listeners =
            new ArrayList<>();

        ConfigurationService(ConfigurationPolicy policy) {
            this.policy = Objects.requireNonNull(policy);
        }

        synchronized void registerServer(Server server) {
            if (servers.putIfAbsent(server.id(), server) != null) {
                throw new ConflictException("Duplicate server");
            }

            history.put(server.id(), new ArrayDeque<>());
        }

        synchronized void defineResource(Resource resource) {
            policy.validate(resource);
            resources.put(resource.name(), resource);

            // Validate dependency existence and cycles before accepting
            // a configuration that cannot be ordered.
            orderedResources();
        }

        synchronized void addAuditListener(
            Consumer<AuditEvent> listener
        ) {
            listeners.add(Objects.requireNonNull(listener));
        }

        private List<Resource> orderedResources() {
            List<Resource> ordered = new ArrayList<>();
            Set<String> visiting = new HashSet<>();
            Set<String> visited = new HashSet<>();

            for (String name : resources.keySet()) {
                visit(name, visiting, visited, ordered);
            }

            return ordered;
        }

        private void visit(
            String name,
            Set<String> visiting,
            Set<String> visited,
            List<Resource> ordered
        ) {
            if (visited.contains(name)) return;

            if (!visiting.add(name)) {
                throw new ValidationException(
                    "Configuration dependency cycle detected"
                );
            }

            Resource resource = resources.get(name);

            if (resource == null) {
                throw new ValidationException(
                    "Unknown resource dependency: " + name
                );
            }

            for (String dependency : resource.dependencies()) {
                visit(dependency, visiting, visited, ordered);
            }

            visiting.remove(name);
            visited.add(name);
            ordered.add(resource);
        }

        synchronized List<Change> createPlan(String serverId) {
            Server server = getServer(serverId);
            List<Change> result = new ArrayList<>();

            for (Resource resource : orderedResources()) {
                Map<String, String> previous =
                    server.actual.get(resource.name());

                Operation operation;

                if (previous == null) {
                    operation = Operation.CREATE;
                } else if (!previous.equals(resource.desiredState())) {
                    operation = Operation.UPDATE;
                } else {
                    operation = Operation.NO_CHANGE;
                }

                result.add(new Change(
                    resource.name(),
                    operation,
                    previous == null ? Map.of() : Map.copyOf(previous),
                    resource.desiredState(),
                    ChangeStatus.PLANNED
                ));
            }

            return List.copyOf(result);
        }

        synchronized List<Change> apply(
            String serverId,
            String actor,
            boolean dryRun
        ) {
            Server server = getServer(serverId);

            if (actor == null || actor.isBlank()) {
                throw new ValidationException("Actor identity required");
            }

            if (server.maintenanceMode) {
                throw new ConflictException(
                    "Server is under maintenance"
                );
            }

            if (server.busy) {
                throw new ConflictException(
                    "Configuration operation already running"
                );
            }

            List<Change> plan = createPlan(serverId);

            if (dryRun) return plan;

            server.busy = true;

            Map<String, Map<String, String>> snapshot =
                deepCopy(server.actual);

            long originalVersion = server.version;

            try {
                List<Change> completed = new ArrayList<>();

                for (Change change : plan) {
                    if (change.operation() == Operation.NO_CHANGE) {
                        completed.add(change);
                        continue;
                    }

                    Resource resource = resources.get(
                        change.resourceName()
                    );

                    policy.validate(resource);

                    /*
                     * Production adapters execute actual operating-system
                     * operations. This model updates managed state only.
                     */
                    server.actual.put(
                        resource.name(),
                        new LinkedHashMap<>(resource.desiredState())
                    );

                    completed.add(
                        change.withStatus(ChangeStatus.APPLIED)
                    );
                }

                if (plan.stream().anyMatch(
                    c -> c.operation() != Operation.NO_CHANGE
                )) {
                    server.version++;
                }

                history.get(serverId).push(snapshot);

                writeAudit(
                    serverId,
                    actor,
                    "CONFIGURATION_APPLIED",
                    "Version " + server.version
                );

                return List.copyOf(completed);

            } catch (RuntimeException exception) {
                server.actual = snapshot;
                server.version = originalVersion;

                writeAudit(
                    serverId,
                    actor,
                    "CONFIGURATION_FAILED",
                    exception.getMessage()
                );

                throw new ConfigurationException(
                    "Application failed; state restored",
                    exception
                );

            } finally {
                server.busy = false;
            }
        }

        synchronized Map<String, List<String>> detectDrift(
            String serverId
        ) {
            Server server = getServer(serverId);

            List<String> missing = new ArrayList<>();
            List<String> modified = new ArrayList<>();
            List<String> unexpected = new ArrayList<>();

            for (Resource resource : resources.values()) {
                Map<String, String> actual =
                    server.actual.get(resource.name());

                if (actual == null) {
                    missing.add(resource.name());
                } else if (!actual.equals(resource.desiredState())) {
                    modified.add(resource.name());
                }
            }

            for (String name : server.actual.keySet()) {
                if (!resources.containsKey(name)) {
                    unexpected.add(name);
                }
            }

            Map<String, List<String>> result = new LinkedHashMap<>();
            result.put("missing", List.copyOf(missing));
            result.put("modified", List.copyOf(modified));
            result.put("unexpected", List.copyOf(unexpected));

            return Collections.unmodifiableMap(result);
        }

        synchronized void rollback(
            String serverId,
            String actor
        ) {
            Server server = getServer(serverId);
            Deque<Map<String, Map<String, String>>> snapshots =
                history.get(serverId);

            if (server.busy) {
                throw new ConflictException("Server is busy");
            }

            if (snapshots.isEmpty()) {
                throw new ConfigurationException(
                    "No rollback snapshot exists"
                );
            }

            server.actual = snapshots.pop();
            server.version++;

            writeAudit(
                serverId,
                actor,
                "CONFIGURATION_ROLLBACK",
                "Version " + server.version
            );
        }

        synchronized List<AuditEvent> auditEvents() {
            return List.copyOf(audit);
        }

        private Server getServer(String id) {
            Server server = servers.get(id);

            if (server == null) {
                throw new ConfigurationException("Unknown server");
            }

            return server;
        }

        private void writeAudit(
            String serverId,
            String actor,
            String action,
            String details
        ) {
            AuditEvent event = new AuditEvent(
                Instant.now(),
                serverId,
                actor,
                action,
                details == null ? "" : details
            );

            audit.add(event);

            for (Consumer<AuditEvent> listener : listeners) {
                listener.accept(event);
            }
        }

        private static Map<String, Map<String, String>> deepCopy(
            Map<String, Map<String, String>> source
        ) {
            Map<String, Map<String, String>> result =
                new LinkedHashMap<>();

            source.forEach((key, value) ->
                result.put(key, new LinkedHashMap<>(value))
            );

            return result;
        }
    }

    public static void main(String[] args) {
        try {
            ConfigurationService service =
                new ConfigurationService(
                    new StandardConfigurationPolicy()
                );

            service.addAuditListener(
                event -> System.out.println(
                    "AUDIT: " + event.action() +
                    " | " + event.serverId()
                )
            );

            Server server = new Server(
                "SRV-001",
                "web-01.internal",
                "production",
                "Ubuntu 24.04"
            );

            service.registerServer(server);

            service.defineResource(new Resource(
                "nginx-package",
                ResourceType.PACKAGE,
                Map.of(
                    "name", "nginx",
                    "version", "1.24",
                    "installed", "true"
                ),
                List.of()
            ));

            service.defineResource(new Resource(
                "nginx-service",
                ResourceType.SERVICE,
                Map.of(
                    "name", "nginx",
                    "enabled", "true",
                    "running", "true"
                ),
                List.of("nginx-package")
            ));

            service.defineResource(new Resource(
                "nginx-config",
                ResourceType.FILE,
                Map.of(
                    "path", "/etc/nginx/nginx.conf",
                    "content", "worker_processes auto;",
                    "mode", "0644"
                ),
                List.of("nginx-package")
            ));

            service.defineResource(new Resource(
                "ssh-firewall",
                ResourceType.FIREWALL,
                Map.of(
                    "port", "22",
                    "protocol", "tcp",
                    "allowed", "true"
                ),
                List.of()
            ));

            System.out.println("\n1. Configuration plan");

            service.createPlan("SRV-001").forEach(
                change -> System.out.println(
                    change.resourceName() + " -> " +
                    change.operation()
                )
            );

            System.out.println("\n2. Dry run");
            service.apply("SRV-001", "system-admin", true);
            System.out.println("Version: " + server.version());

            System.out.println("\n3. Apply configuration");
            service.apply("SRV-001", "system-admin", false);
            System.out.println("Version: " + server.version());

            System.out.println("\n4. Idempotency verification");

            service.createPlan("SRV-001").forEach(
                change -> System.out.println(
                    change.resourceName() + " -> " +
                    change.operation()
                )
            );

            System.out.println("\n5. Drift detection");

            service.detectDrift("SRV-001").forEach(
                (category, values) ->
                    System.out.println(category + ": " + values)
            );

            System.out.println("\n6. Rollback");

            service.rollback("SRV-001", "system-admin");

            System.out.println(
                "Configuration version: " + server.version()
            );

            System.out.println("\n7. Audit history");

            service.auditEvents().forEach(System.out::println);

        } catch (ConfigurationException exception) {
            System.err.println(
                "Configuration failure: " + exception.getMessage()
            );

            System.exit(1);
        }
    }
}
