import java.time.Instant;
import java.util.ArrayList;
import java.util.Collections;
import java.util.EnumMap;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.function.Predicate;
import java.util.regex.Pattern;
import java.util.stream.Collectors;

/*
 * Enterprise Ansible Automation Governance and Execution Platform
 *
 * Java 17 implementation covering:
 * - Inventory and host groups
 * - Variable precedence
 * - Playbooks and roles
 * - Typed tasks and module execution
 * - Idempotent reconciliation
 * - Handler notifications
 * - Check mode
 * - Concurrent host execution
 * - Execution audit and reporting
 *
 * No third-party dependencies.
 */

public class AnsibleEnterprise {

    enum TaskStatus {
        OK, CHANGED, FAILED, SKIPPED
    }

    enum Module {
        PACKAGE, SERVICE, TEMPLATE, ASSERT
    }

    enum DesiredState {
        PRESENT, ABSENT, STARTED, STOPPED, RESTARTED
    }

    static class AutomationException extends RuntimeException {
        AutomationException(String message) {
            super(message);
        }
    }

    static class ValidationException extends AutomationException {
        ValidationException(String message) {
            super(message);
        }
    }

    static class ExecutionException extends AutomationException {
        ExecutionException(String message) {
            super(message);
        }
    }

    record TaskResult(
        String host,
        String task,
        TaskStatus status,
        String message,
        Instant timestamp
    ) {}

    record AuditEvent(
        String runId,
        String host,
        String task,
        TaskStatus status,
        String message,
        Instant timestamp
    ) {}

    static final class Host {
        private final String name;
        private final String address;
        private final Set<String> groups;
        private final Map<String, String> variables;
        private final Set<String> packages = new HashSet<>();
        private final Map<String, String> files = new HashMap<>();
        private final Map<String, Boolean> services = new HashMap<>();
        private boolean reachable;

        Host(
            String name,
            String address,
            Set<String> groups,
            Map<String, String> variables,
            boolean reachable
        ) {
            validateName(name);

            if (address == null || address.isBlank()) {
                throw new ValidationException("Address is required");
            }

            if (groups == null || groups.isEmpty()) {
                throw new ValidationException("Host requires a group");
            }

            this.name = name;
            this.address = address;
            this.groups = Set.copyOf(groups);
            this.variables = Map.copyOf(variables);
            this.reachable = reachable;
        }

        private static void validateName(String value) {
            if (value == null ||
                !Pattern.matches(
                    "[a-zA-Z0-9][a-zA-Z0-9._-]{0,127}", value
                )) {
                throw new ValidationException("Invalid hostname");
            }
        }

        String name() {
            return name;
        }
    }

    static final class Inventory {
        private final Map<String, Host> hosts = new LinkedHashMap<>();

        private final Map<String, Map<String, String>>
            groupVariables = new HashMap<>();

        void addGroup(
            String name,
            Map<String, String> variables
        ) {
            if (name == null || name.isBlank()) {
                throw new ValidationException("Group name is required");
            }

            if (groupVariables.containsKey(name)) {
                throw new ValidationException("Duplicate group: " + name);
            }

            groupVariables.put(name, Map.copyOf(variables));
        }

        void addHost(Host host) {
            if (hosts.containsKey(host.name())) {
                throw new ValidationException(
                    "Duplicate host: " + host.name()
                );
            }

            for (String group : host.groups) {
                if (!groupVariables.containsKey(group)) {
                    throw new ValidationException(
                        "Undefined group: " + group
                    );
                }
            }

            hosts.put(host.name(), host);
        }

        List<Host> select(String pattern) {
            if ("all".equals(pattern)) {
                return List.copyOf(hosts.values());
            }

            if (hosts.containsKey(pattern)) {
                return List.of(hosts.get(pattern));
            }

            List<Host> selected = hosts.values()
                .stream()
                .filter(host -> host.groups.contains(pattern))
                .collect(Collectors.toCollection(ArrayList::new));

            if (selected.isEmpty()) {
                throw new ValidationException(
                    "Inventory pattern matched no hosts: " + pattern
                );
            }

            return selected;
        }

        Map<String, String> resolveVariables(
            Host host,
            Map<String, String> roleDefaults,
            Map<String, String> playVariables,
            Map<String, String> extraVariables
        ) {
            Map<String, String> result = new LinkedHashMap<>();

            host.groups.stream()
                .sorted()
                .forEach(group ->
                    result.putAll(groupVariables.get(group))
                );

            result.putAll(roleDefaults);
            result.putAll(host.variables);
            result.putAll(playVariables);
            result.putAll(extraVariables);

            // Immutable snapshot prevents tasks from changing variable precedence.
            return Collections.unmodifiableMap(result);
        }
    }

    interface AutomationModule {
        TaskResult execute(
            Host host,
            AutomationTask task,
            Map<String, String> variables,
            boolean checkMode
        );
    }

    record AutomationTask(
        String name,
        Module module,
        Map<String, String> arguments,
        Set<String> tags,
        Set<String> notify,
        Set<String> dependencies,
        Predicate<Map<String, String>> condition
    ) {
        AutomationTask {
            if (name == null || name.isBlank()) {
                throw new ValidationException("Task name is required");
            }

            Objects.requireNonNull(module);

            arguments = Map.copyOf(arguments);
            tags = Set.copyOf(tags);
            notify = Set.copyOf(notify);
            dependencies = Set.copyOf(dependencies);

            condition = condition == null ? values -> true : condition;
        }

        static AutomationTask create(
            String name,
            Module module,
            Map<String, String> arguments,
            String... tags
        ) {
            return new AutomationTask(
                name,
                module,
                arguments,
                Set.of(tags),
                Set.of(),
                Set.of(),
                values -> true
            );
        }
    }

    record Role(
        String name,
        Map<String, String> defaults,
        List<AutomationTask> tasks
    ) {
        Role {
            if (name == null || name.isBlank()) {
                throw new ValidationException("Role name is required");
            }

            defaults = Map.copyOf(defaults);
            tasks = List.copyOf(tasks);
        }
    }

    record Playbook(
        String name,
        List<String> hosts,
        Map<String, String> variables,
        List<Role> roles,
        List<AutomationTask> tasks,
        Map<String, AutomationTask> handlers,
        int serial
    ) {
        Playbook {
            if (name == null || name.isBlank()) {
                throw new ValidationException("Playbook name is required");
            }

            if (serial < 0) {
                throw new ValidationException("Serial cannot be negative");
            }

            hosts = List.copyOf(hosts);
            variables = Map.copyOf(variables);
            roles = List.copyOf(roles);
            tasks = List.copyOf(tasks);
            handlers = Map.copyOf(handlers);
        }

        List<AutomationTask> compile() {
            List<AutomationTask> compiled = new ArrayList<>();

            roles.forEach(role -> compiled.addAll(role.tasks()));
            compiled.addAll(tasks);

            Set<String> names = new LinkedHashSet<>();

            for (AutomationTask task : compiled) {
                if (!names.add(task.name())) {
                    throw new ValidationException(
                        "Duplicate task: " + task.name()
                    );
                }

                if (!names.containsAll(task.dependencies())) {
                    throw new ValidationException(
                        "Task dependency must precede task: " + task.name()
                    );
                }

                for (String handler : task.notify()) {
                    if (!handlers.containsKey(handler)) {
                        throw new ValidationException(
                            "Undefined handler: " + handler
                        );
                    }
                }
            }

            return List.copyOf(compiled);
        }
    }

    static final class ModuleRegistry {
        private final Map<Module, AutomationModule> modules =
            new EnumMap<>(Module.class);

        ModuleRegistry() {
            modules.put(Module.PACKAGE, this::packageModule);
            modules.put(Module.SERVICE, this::serviceModule);
            modules.put(Module.TEMPLATE, this::templateModule);
            modules.put(Module.ASSERT, this::assertModule);
        }

        TaskResult execute(
            Host host,
            AutomationTask task,
            Map<String, String> variables,
            boolean checkMode
        ) {
            AutomationModule module = modules.get(task.module());

            if (module == null) {
                throw new ValidationException(
                    "No implementation for module: " + task.module()
                );
            }

            return module.execute(host, task, variables, checkMode);
        }

        private TaskResult result(
            Host host,
            AutomationTask task,
            TaskStatus status,
            String message
        ) {
            return new TaskResult(
                host.name(), task.name(), status, message, Instant.now()
            );
        }

        private TaskResult packageModule(
            Host host,
            AutomationTask task,
            Map<String, String> variables,
            boolean checkMode
        ) {
            String name = task.arguments().get("name");
            String state = task.arguments().getOrDefault(
                "state", "present"
            );

            if (name == null || name.isBlank() ||
                !Set.of("present", "absent").contains(state)) {
                throw new ValidationException("Invalid package arguments");
            }

            boolean exists = host.packages.contains(name);
            boolean desired = "present".equals(state);

            if (exists == desired) {
                return result(
                    host, task, TaskStatus.OK, "Package unchanged"
                );
            }

            if (!checkMode) {
                if (desired) host.packages.add(name);
                else host.packages.remove(name);
            }

            return result(
                host, task, TaskStatus.CHANGED, "Package " + state
            );
        }

        private TaskResult serviceModule(
            Host host,
            AutomationTask task,
            Map<String, String> variables,
            boolean checkMode
        ) {
            String name = task.arguments().get("name");
            String state = task.arguments().getOrDefault(
                "state", "started"
            );

            boolean enabled = Boolean.parseBoolean(
                task.arguments().getOrDefault("enabled", "true")
            );

            if (name == null || name.isBlank() ||
                !Set.of("started", "stopped", "restarted").contains(state)) {
                throw new ValidationException("Invalid service arguments");
            }

            boolean desired = !"stopped".equals(state);
            boolean previous = host.services.getOrDefault(name, false);
            boolean changed = previous != desired ||
                "restarted".equals(state);

            if (!changed) {
                return result(
                    host, task, TaskStatus.OK, "Service unchanged"
                );
            }

            if (!checkMode) {
                host.services.put(name, desired);
            }

            return result(
                host,
                task,
                TaskStatus.CHANGED,
                "Service reconciled; enabled=" + enabled
            );
        }

        private TaskResult templateModule(
            Host host,
            AutomationTask task,
            Map<String, String> variables,
            boolean checkMode
        ) {
            String destination = task.arguments().get("destination");
            String content = task.arguments().get("content");

            if (destination == null ||
                !destination.startsWith("/") ||
                content == null) {
                throw new ValidationException(
                    "Invalid template arguments"
                );
            }

            Pattern pattern = Pattern.compile(
                "\\{\\{\\s*([a-zA-Z_][a-zA-Z0-9_]*)\\s*}}"
            );

            var matcher = pattern.matcher(content);
            StringBuffer output = new StringBuffer();

            while (matcher.find()) {
                String key = matcher.group(1);

                if (!variables.containsKey(key)) {
                    throw new ValidationException(
                        "Undefined template variable: " + key
                    );
                }

                matcher.appendReplacement(
                    output,
                    java.util.regex.Matcher.quoteReplacement(
                        variables.get(key)
                    )
                );
            }

            matcher.appendTail(output);

            String rendered = output.toString();
            String previous = host.files.get(destination);

            if (rendered.equals(previous)) {
                return result(
                    host, task, TaskStatus.OK, "Template unchanged"
                );
            }

            if (!checkMode) {
                host.files.put(destination, rendered);
            }

            return result(
                host, task, TaskStatus.CHANGED, "Template updated"
            );
        }

        private TaskResult assertModule(
            Host host,
            AutomationTask task,
            Map<String, String> variables,
            boolean checkMode
        ) {
            String key = task.arguments().get("variable");
            String expected = task.arguments().get("expected");

            if (key == null || !variables.containsKey(key)) {
                throw new ValidationException(
                    "Required variable is missing"
                );
            }

            if (!Objects.equals(variables.get(key), expected)) {
                throw new ExecutionException(
                    "Assertion failed for " + key
                );
            }

            return result(
                host, task, TaskStatus.OK, "Assertion passed"
            );
        }
    }

    static final class AutomationService {
        private final Inventory inventory;
        private final ModuleRegistry registry;
        private final ExecutorService executor;
        private final boolean checkMode;
        private final Set<String> selectedTags;
        private final Map<String, Set<String>> pendingHandlers =
            new HashMap<>();

        private final List<TaskResult> results =
            Collections.synchronizedList(new ArrayList<>());

        private final List<AuditEvent> audit =
            Collections.synchronizedList(new ArrayList<>());

        private final String runId = UUID.randomUUID().toString();

        AutomationService(
            Inventory inventory,
            ModuleRegistry registry,
            int concurrency,
            boolean checkMode,
            Set<String> selectedTags
        ) {
            if (concurrency < 1 || concurrency > 64) {
                throw new ValidationException(
                    "Concurrency must be between 1 and 64"
                );
            }

            this.inventory = inventory;
            this.registry = registry;
            this.executor = Executors.newFixedThreadPool(concurrency);
            this.checkMode = checkMode;
            this.selectedTags = Set.copyOf(selectedTags);
        }

        private void record(TaskResult result) {
            results.add(result);

            audit.add(new AuditEvent(
                runId,
                result.host(),
                result.task(),
                result.status(),
                result.message(),
                result.timestamp()
            ));
        }

        private TaskResult runTask(
            Host host,
            AutomationTask task,
            Map<String, String> variables,
            Set<String> completed
        ) {
            if (!selectedTags.isEmpty() &&
                !task.tags().contains("always") &&
                Collections.disjoint(selectedTags, task.tags())) {
                TaskResult result = new TaskResult(
                    host.name(), task.name(), TaskStatus.SKIPPED,
                    "Tag not selected", Instant.now()
                );
                record(result);
                return result;
            }

            if (!completed.containsAll(task.dependencies())) {
                TaskResult result = new TaskResult(
                    host.name(), task.name(), TaskStatus.SKIPPED,
                    "Dependency not completed", Instant.now()
                );
                record(result);
                return result;
            }

            if (!task.condition().test(variables)) {
                TaskResult result = new TaskResult(
                    host.name(), task.name(), TaskStatus.SKIPPED,
                    "Condition not satisfied", Instant.now()
                );
                record(result);
                return result;
            }

            if (!host.reachable) {
                TaskResult result = new TaskResult(
                    host.name(), task.name(), TaskStatus.FAILED,
                    "Host unreachable", Instant.now()
                );
                record(result);
                return result;
            }

            try {
                TaskResult result = registry.execute(
                    host, task, variables, checkMode
                );

                record(result);

                if (result.status() == TaskStatus.CHANGED) {
                    synchronized (pendingHandlers) {
                        pendingHandlers.computeIfAbsent(
                            host.name(), ignored -> new LinkedHashSet<>()
                        ).addAll(task.notify());
                    }
                }

                if (result.status() != TaskStatus.FAILED) {
                    completed.add(task.name());
                }

                return result;

            } catch (AutomationException exception) {
                TaskResult result = new TaskResult(
                    host.name(), task.name(), TaskStatus.FAILED,
                    exception.getMessage(), Instant.now()
                );

                record(result);
                return result;
            }
        }

        private void runHost(
            Host host,
            Playbook playbook,
            List<AutomationTask> tasks
        ) {
            Map<String, String> defaults = new HashMap<>();

            playbook.roles().forEach(role ->
                defaults.putAll(role.defaults())
            );

            Map<String, String> variables =
                inventory.resolveVariables(
                    host,
                    defaults,
                    playbook.variables(),
                    Map.of()
                );

            Set<String> completed = new HashSet<>();
            boolean failed = false;

            for (AutomationTask task : tasks) {
                TaskResult result = runTask(
                    host, task, variables, completed
                );

                if (result.status() == TaskStatus.FAILED) {
                    failed = true;
                    break;
                }
            }

            if (failed) return;

            Set<String> handlers;

            synchronized (pendingHandlers) {
                handlers = pendingHandlers.remove(host.name());
            }

            if (handlers == null) return;

            for (String name : handlers) {
                AutomationTask handler = playbook.handlers().get(name);

                if (handler == null) {
                    TaskResult failure = new TaskResult(
                        host.name(), name, TaskStatus.FAILED,
                        "Handler not defined", Instant.now()
                    );
                    record(failure);
                    continue;
                }

                runTask(host, handler, variables, new HashSet<>());
            }
        }

        List<TaskResult> execute(Playbook playbook) {
            List<AutomationTask> tasks = playbook.compile();

            LinkedHashMap<String, Host> uniqueHosts = new LinkedHashMap<>();

            for (String pattern : playbook.hosts()) {
                for (Host host : inventory.select(pattern)) {
                    uniqueHosts.put(host.name(), host);
                }
            }

            if (uniqueHosts.isEmpty()) {
                throw new ValidationException("No matching hosts");
            }

            List<Host> hosts = new ArrayList<>(uniqueHosts.values());
            int batchSize = playbook.serial() == 0
                ? hosts.size() : playbook.serial();

            try {
                for (int offset = 0; offset < hosts.size(); offset += batchSize) {
                    List<Host> batch = hosts.subList(
                        offset,
                        Math.min(offset + batchSize, hosts.size())
                    );

                    List<CompletableFuture<Void>> futures = batch.stream()
                        .map(host -> CompletableFuture.runAsync(
                            () -> runHost(host, playbook, tasks),
                            executor
                        ))
                        .toList();

                    CompletableFuture.allOf(
                        futures.toArray(CompletableFuture[]::new)
                    ).join();
                }

                return List.copyOf(results);

            } finally {
                executor.shutdown();

                try {
                    if (!executor.awaitTermination(30, TimeUnit.SECONDS)) {
                        executor.shutdownNow();
                    }
                } catch (InterruptedException exception) {
                    executor.shutdownNow();
                    Thread.currentThread().interrupt();
                    throw new ExecutionException(
                        "Automation interrupted"
                    );
                }
            }
        }

        void printReport() {
            Map<String, Map<TaskStatus, Long>> summary =
                results.stream().collect(
                    Collectors.groupingBy(
                        TaskResult::host,
                        Collectors.groupingBy(
                            TaskResult::status,
                            () -> new HashMap<>(),
                            Collectors.counting()
                        )
                    )
                );

            System.out.println("\nExecution ID: " + runId);
            System.out.println("Check mode: " + checkMode);

            summary.forEach((host, counts) -> {
                System.out.println(host);

                for (TaskStatus status : TaskStatus.values()) {
                    System.out.printf(
                        "  %-8s %d%n",
                        status,
                        counts.getOrDefault(status, 0L)
                    );
                }
            });

            System.out.println("Audit events: " + audit.size());
        }

        boolean hasFailures() {
            return results.stream().anyMatch(
                result -> result.status() == TaskStatus.FAILED
            );
        }
    }

    public static void main(String[] args) {
        boolean checkMode = false;
        Set<String> tags = new HashSet<>();

        for (String argument : args) {
            if ("--check".equals(argument)) {
                checkMode = true;
            } else if (argument.startsWith("--tag=")) {
                tags.add(argument.substring(6));
            } else {
                System.err.println("Unknown argument: " + argument);
                System.exit(2);
            }
        }

        try {
            Inventory inventory = new Inventory();

            inventory.addGroup(
                "webservers",
                Map.of(
                    "environment", "production",
                    "http_port", "8080"
                )
            );

            inventory.addGroup(
                "databases",
                Map.of("database_port", "5432")
            );

            inventory.addHost(new Host(
                "web01", "192.0.2.10",
                Set.of("webservers"),
                Map.of("server_name", "web01.internal"),
                true
            ));

            inventory.addHost(new Host(
                "web02", "192.0.2.11",
                Set.of("webservers"),
                Map.of("server_name", "web02.internal"),
                true
            ));

            inventory.addHost(new Host(
                "db01", "192.0.2.20",
                Set.of("databases"),
                Map.of(),
                true
            ));

            inventory.addHost(new Host(
                "web03", "192.0.2.12",
                Set.of("webservers"),
                Map.of("server_name", "web03.internal"),
                false
            ));

            AutomationTask install = new AutomationTask(
                "Install Nginx",
                Module.PACKAGE,
                Map.of("name", "nginx", "state", "present"),
                Set.of("packages"),
                Set.of(),
                Set.of(),
                variables -> true
            );

            AutomationTask configure = new AutomationTask(
                "Configure virtual host",
                Module.TEMPLATE,
                Map.of(
                    "destination", "/etc/nginx/conf.d/app.conf",
                    "content",
                    "server_name {{ server_name }};\n" +
                    "listen {{ http_port }};\n" +
                    "environment {{ environment }};\n"
                ),
                Set.of("configuration"),
                Set.of("Restart Nginx"),
                Set.of("Install Nginx"),
                variables -> "production".equals(
                    variables.get("environment")
                )
            );

            AutomationTask restart = AutomationTask.create(
                "Restart Nginx",
                Module.SERVICE,
                Map.of(
                    "name", "nginx",
                    "state", "restarted",
                    "enabled", "true"
                )
            );

            Role webRole = new Role(
                "webserver",
                Map.of("application_name", "inventory-api"),
                List.of(install, configure)
            );

            Playbook playbook = new Playbook(
                "Production Web Deployment",
                List.of("webservers"),
                Map.of("http_port", "8080"),
                List.of(webRole),
                List.of(),
                Map.of("Restart Nginx", restart),
                2
            );

            ModuleRegistry registry = new ModuleRegistry();

            AutomationService service = new AutomationService(
                inventory,
                registry,
                2,
                checkMode,
                tags
            );

            service.execute(playbook);
            service.printReport();

            if (service.hasFailures()) {
                System.exit(1);
            }

        } catch (AutomationException exception) {
            System.err.println(
                "Automation failed: " + exception.getMessage()
            );
            System.exit(2);
        }
    }
}
