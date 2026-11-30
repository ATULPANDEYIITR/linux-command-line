import java.time.Instant;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.TreeMap;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;
import java.util.regex.Pattern;
import java.util.stream.Collectors;

/*
 * ConfigMaps and Secrets Management
 *
 * Enterprise configuration governance implementation.
 *
 * Java 17 features:
 * - Records and sealed domain concepts through enums
 * - Immutable configuration snapshots
 * - Repository and service interfaces
 * - Generic validation
 * - Concurrent resource storage
 * - Explicit state transitions
 * - Approval of configuration deployment
 * - Optimistic version control
 * - Audit records
 * - Rollback
 * - Secret redaction
 */

public class ConfigManagement {

    enum ResourceType {
        CONFIG_MAP,
        SECRET
    }

    enum Environment {
        DEVELOPMENT,
        TESTING,
        STAGING,
        PRODUCTION
    }

    enum DeploymentStatus {
        PENDING,
        APPROVED,
        REJECTED,
        DEPLOYED,
        ROLLED_BACK
    }

    static class ConfigurationException extends RuntimeException {
        ConfigurationException(String message) {
            super(message);
        }
    }

    static class ValidationException extends ConfigurationException {
        ValidationException(String message) {
            super(message);
        }
    }

    static class ResourceNotFoundException extends ConfigurationException {
        ResourceNotFoundException(String message) {
            super(message);
        }
    }

    static class VersionConflictException extends ConfigurationException {
        VersionConflictException(String message) {
            super(message);
        }
    }

    static class ImmutableResourceException extends ConfigurationException {
        ImmutableResourceException(String message) {
            super(message);
        }
    }

    record ResourceKey(
        String namespace,
        ResourceType type,
        String name
    ) {
        ResourceKey {
            Objects.requireNonNull(namespace);
            Objects.requireNonNull(type);
            Objects.requireNonNull(name);
        }

        @Override
        public String toString() {
            return namespace + "/" + type + "/" + name;
        }
    }

    record AuditEvent(
        UUID id,
        String actor,
        String action,
        String resourceId,
        int version,
        Instant timestamp
    ) {}

    record DeploymentDecision(
        boolean eligible,
        List<String> violations,
        Map<String, String> effectiveConfiguration
    ) {
        DeploymentDecision {
            violations = List.copyOf(violations);
            effectiveConfiguration = Collections.unmodifiableMap(
                new LinkedHashMap<>(effectiveConfiguration)
            );
        }
    }

    record DeploymentRecord(
        UUID id,
        String application,
        Environment environment,
        DeploymentStatus status,
        int configMapVersion,
        int secretVersion,
        Instant timestamp,
        String actor
    ) {}

    record Policy(
        Set<String> allowedActors,
        Set<String> productionRequiredKeys,
        boolean requireProductionSecret
    ) {
        Policy {
            allowedActors = Set.copyOf(allowedActors);
            productionRequiredKeys = Set.copyOf(
                productionRequiredKeys
            );
        }
    }

    static final class ConfigurationResource {

        private final ResourceKey key;
        private final Map<String, String> data;
        private final boolean immutable;
        private final int version;
        private final Instant createdAt;

        ConfigurationResource(
            ResourceKey key,
            Map<String, String> data,
            boolean immutable,
            int version
        ) {
            this.key = Objects.requireNonNull(key);

            if (version < 1) {
                throw new ValidationException(
                    "Version must be positive."
                );
            }

            ConfigurationValidator.validateName(key.name());
            ConfigurationValidator.validateName(key.namespace());
            ConfigurationValidator.validateData(data);

            this.data = Collections.unmodifiableMap(
                new LinkedHashMap<>(data)
            );

            this.immutable = immutable;
            this.version = version;
            this.createdAt = Instant.now();
        }

        ResourceKey key() {
            return key;
        }

        Map<String, String> data() {
            return data;
        }

        boolean immutable() {
            return immutable;
        }

        int version() {
            return version;
        }

        Instant createdAt() {
            return createdAt;
        }

        ConfigurationResource nextVersion(
            Map<String, String> replacement
        ) {
            if (immutable) {
                throw new ImmutableResourceException(
                    "Resource is immutable: " + key
                );
            }

            return new ConfigurationResource(
                key,
                replacement,
                false,
                version + 1
            );
        }

        Map<String, String> publicData() {
            if (key.type() == ResourceType.CONFIG_MAP) {
                return data;
            }

            return data.keySet().stream().collect(
                Collectors.toUnmodifiableMap(
                    name -> name,
                    name -> "[REDACTED]"
                )
            );
        }
    }

    static class ConfigurationValidator {

        private static final Pattern NAME_PATTERN =
            Pattern.compile(
                "^[a-z0-9](?:[a-z0-9.-]{0,251}[a-z0-9])?$"
            );

        static void validateName(String name) {
            if (
                name == null ||
                !NAME_PATTERN.matcher(name).matches()
            ) {
                throw new ValidationException(
                    "Invalid resource name: " + name
                );
            }
        }

        static void validateData(Map<String, String> data) {
            Objects.requireNonNull(data);

            data.forEach((key, value) -> {
                if (
                    key == null ||
                    key.isBlank() ||
                    value == null ||
                    value.indexOf('\0') >= 0
                ) {
                    throw new ValidationException(
                        "Invalid configuration entry."
                    );
                }
            });
        }

        static List<String> validateApplication(
            Map<String, String> config
        ) {
            List<String> violations = new ArrayList<>();

            List<String> required = List.of(
                "APP_NAME",
                "APP_PORT",
                "LOG_LEVEL",
                "DATABASE_HOST"
            );

            for (String key : required) {
                if (
                    config.get(key) == null ||
                    config.get(key).isBlank()
                ) {
                    violations.add(
                        "Missing required key: " + key
                    );
                }
            }

            if (!violations.isEmpty()) {
                return violations;
            }

            try {
                int port = Integer.parseInt(config.get("APP_PORT"));

                if (port < 1 || port > 65535) {
                    violations.add("APP_PORT is outside valid range.");
                }
            } catch (NumberFormatException exception) {
                violations.add("APP_PORT must be numeric.");
            }

            if (!Set.of(
                "DEBUG", "INFO", "WARNING", "ERROR", "CRITICAL"
            ).contains(config.get("LOG_LEVEL"))) {
                violations.add("Invalid LOG_LEVEL.");
            }

            return violations;
        }
    }

    interface ConfigurationRepository {
        void create(ConfigurationResource resource);
        ConfigurationResource find(ResourceKey key);
        ConfigurationResource update(
            ResourceKey key,
            Map<String, String> data,
            int expectedVersion
        );
    }

    static class InMemoryConfigurationRepository
        implements ConfigurationRepository {

        private final Map<ResourceKey, ConfigurationResource> resources =
            new ConcurrentHashMap<>();

        private final Map<ResourceKey, List<ConfigurationResource>> history =
            new ConcurrentHashMap<>();

        @Override
        public void create(ConfigurationResource resource) {
            ConfigurationResource existing = resources.putIfAbsent(
                resource.key(),
                resource
            );

            if (existing != null) {
                throw new VersionConflictException(
                    "Resource already exists: " + resource.key()
                );
            }

            history.put(
                resource.key(),
                new ArrayList<>(List.of(resource))
            );
        }

        @Override
        public ConfigurationResource find(ResourceKey key) {
            ConfigurationResource resource = resources.get(key);

            if (resource == null) {
                throw new ResourceNotFoundException(
                    "Resource not found: " + key
                );
            }

            return resource;
        }

        @Override
        public synchronized ConfigurationResource update(
            ResourceKey key,
            Map<String, String> data,
            int expectedVersion
        ) {
            ConfigurationResource current = find(key);

            if (current.immutable()) {
                throw new ImmutableResourceException(
                    "Cannot update immutable resource."
                );
            }

            if (current.version() != expectedVersion) {
                throw new VersionConflictException(
                    "Expected version " + expectedVersion +
                    ", actual version " + current.version()
                );
            }

            ConfigurationResource replacement =
                current.nextVersion(data);

            resources.put(key, replacement);

            history.get(key).add(replacement);

            return replacement;
        }

        synchronized ConfigurationResource rollback(
            ResourceKey key,
            int targetVersion
        ) {
            ConfigurationResource current = find(key);

            if (current.immutable()) {
                throw new ImmutableResourceException(
                    "Cannot roll back immutable resource."
                );
            }

            ConfigurationResource previous = history
                .get(key)
                .stream()
                .filter(resource ->
                    resource.version() == targetVersion
                )
                .findFirst()
                .orElseThrow(() ->
                    new ResourceNotFoundException(
                        "Historical version not found."
                    )
                );

            return update(
                key,
                previous.data(),
                current.version()
            );
        }

        List<ConfigurationResource> history(ResourceKey key) {
            List<ConfigurationResource> versions = history.get(key);

            if (versions == null) {
                throw new ResourceNotFoundException(
                    "Resource history not found."
                );
            }

            return List.copyOf(versions);
        }
    }

    static class AuditService {

        private final List<AuditEvent> events =
            Collections.synchronizedList(new ArrayList<>());

        void record(
            String actor,
            String action,
            ConfigurationResource resource
        ) {
            events.add(new AuditEvent(
                UUID.randomUUID(),
                actor,
                action,
                resource.key().toString(),
                resource.version(),
                Instant.now()
            ));
        }

        List<AuditEvent> all() {
            synchronized (events) {
                return List.copyOf(events);
            }
        }
    }

    static class ConfigurationService {

        private final ConfigurationRepository repository;
        private final AuditService audit;

        ConfigurationService(
            ConfigurationRepository repository,
            AuditService audit
        ) {
            this.repository = repository;
            this.audit = audit;
        }

        void create(
            ConfigurationResource resource,
            String actor
        ) {
            repository.create(resource);
            audit.record(actor, "CREATE", resource);
        }

        ConfigurationResource update(
            ResourceKey key,
            Map<String, String> data,
            int expectedVersion,
            String actor
        ) {
            ConfigurationResource updated = repository.update(
                key,
                data,
                expectedVersion
            );

            audit.record(actor, "UPDATE", updated);

            return updated;
        }

        ConfigurationResource get(ResourceKey key) {
            return repository.find(key);
        }

        ConfigurationResource rollback(
            ResourceKey key,
            int targetVersion,
            String actor
        ) {
            if (!(repository instanceof InMemoryConfigurationRepository)) {
                throw new ConfigurationException(
                    "Repository does not support rollback."
                );
            }

            ConfigurationResource restored =
                ((InMemoryConfigurationRepository) repository)
                    .rollback(key, targetVersion);

            audit.record(actor, "ROLLBACK", restored);

            return restored;
        }
    }

    static class ConfigurationPolicyService {

        private final Policy policy;

        ConfigurationPolicyService(Policy policy) {
            this.policy = policy;
        }

        DeploymentDecision evaluate(
            ConfigurationResource configMap,
            ConfigurationResource secret,
            Environment environment,
            Map<String, String> overrides,
            String actor
        ) {
            List<String> violations = new ArrayList<>();

            if (!policy.allowedActors().contains(actor)) {
                violations.add("Actor is not authorized to deploy.");
            }

            if (
                configMap.key().type() != ResourceType.CONFIG_MAP
            ) {
                violations.add("Invalid ConfigMap resource type.");
            }

            if (secret.key().type() != ResourceType.SECRET) {
                violations.add("Invalid Secret resource type.");
            }

            if (!configMap.key().namespace().equals(
                secret.key().namespace()
            )) {
                violations.add("Resource namespace mismatch.");
            }

            Map<String, String> effective = new TreeMap<>();

            effective.putAll(configMap.data());

            for (String key : secret.data().keySet()) {
                if (effective.containsKey(key)) {
                    violations.add(
                        "Duplicate key across resources: " + key
                    );
                } else {
                    effective.put(key, secret.data().get(key));
                }
            }

            effective.putAll(overrides);

            effective.put(
                "APP_ENV",
                environment.name().toLowerCase()
            );

            if (
                environment == Environment.PRODUCTION &&
                policy.requireProductionSecret() &&
                secret.data().isEmpty()
            ) {
                violations.add(
                    "Production deployment requires Secret data."
                );
            }

            if (environment == Environment.PRODUCTION) {
                for (String key : policy.productionRequiredKeys()) {
                    if (
                        !effective.containsKey(key) ||
                        effective.get(key).isBlank()
                    ) {
                        violations.add(
                            "Production policy requires: " + key
                        );
                    }
                }
            }

            violations.addAll(
                ConfigurationValidator.validateApplication(effective)
            );

            return new DeploymentDecision(
                violations.isEmpty(),
                violations,
                effective
            );
        }
    }

    static class DeploymentService {

        private final ConfigurationPolicyService policyService;
        private final AtomicLong deploymentCounter =
            new AtomicLong();

        private final List<DeploymentRecord> records =
            new ArrayList<>();

        DeploymentService(ConfigurationPolicyService policyService) {
            this.policyService = policyService;
        }

        synchronized DeploymentRecord deploy(
            String application,
            ConfigurationResource configMap,
            ConfigurationResource secret,
            Environment environment,
            Map<String, String> overrides,
            String actor
        ) {
            DeploymentDecision decision = policyService.evaluate(
                configMap,
                secret,
                environment,
                overrides,
                actor
            );

            if (!decision.eligible()) {
                throw new ConfigurationException(
                    "Deployment rejected: " +
                    String.join("; ", decision.violations())
                );
            }

            DeploymentRecord record = new DeploymentRecord(
                UUID.randomUUID(),
                application,
                environment,
                DeploymentStatus.DEPLOYED,
                configMap.version(),
                secret.version(),
                Instant.now(),
                actor
            );

            records.add(record);
            deploymentCounter.incrementAndGet();

            return record;
        }

        long deploymentCount() {
            return deploymentCounter.get();
        }

        List<DeploymentRecord> records() {
            return List.copyOf(records);
        }
    }

    static Map<String, String> redact(
        Map<String, String> configuration
    ) {
        return configuration.entrySet()
            .stream()
            .collect(Collectors.toMap(
                Map.Entry::getKey,
                entry -> {
                    String key = entry.getKey().toUpperCase();

                    return (
                        key.contains("PASSWORD") ||
                        key.contains("SECRET") ||
                        key.contains("TOKEN") ||
                        key.contains("API_KEY") ||
                        key.contains("PRIVATE_KEY")
                    )
                        ? "[REDACTED]"
                        : entry.getValue();
                },
                (first, second) -> first,
                TreeMap::new
            ));
    }

    public static void main(String[] args) {

        System.out.println(
            "ENTERPRISE CONFIGURATION GOVERNANCE"
        );

        System.out.println(
            "====================================\n"
        );

        var repository =
            new InMemoryConfigurationRepository();

        var audit = new AuditService();

        var configurationService =
            new ConfigurationService(repository, audit);

        ResourceKey configKey = new ResourceKey(
            "production",
            ResourceType.CONFIG_MAP,
            "payment-config"
        );

        ResourceKey secretKey = new ResourceKey(
            "production",
            ResourceType.SECRET,
            "payment-secret"
        );

        ConfigurationResource configMap =
            new ConfigurationResource(
                configKey,
                Map.of(
                    "APP_NAME", "payment-service",
                    "APP_PORT", "8080",
                    "LOG_LEVEL", "INFO",
                    "DATABASE_HOST", "postgres.internal",
                    "CACHE_HOST", "redis.internal"
                ),
                false,
                1
            );

        ConfigurationResource secret =
            new ConfigurationResource(
                secretKey,
                Map.of(
                    "DATABASE_USERNAME", "payment_user",
                    "DATABASE_PASSWORD", "example-password",
                    "API_TOKEN", "example-token"
                ),
                false,
                1
            );

        configurationService.create(
            configMap,
            "configuration-admin"
        );

        configurationService.create(
            secret,
            "security-admin"
        );

        Policy policy = new Policy(
            Set.of(
                "deployment-admin",
                "release-manager"
            ),
            Set.of(
                "APP_NAME",
                "DATABASE_HOST",
                "DATABASE_PASSWORD"
            ),
            true
        );

        var policyService =
            new ConfigurationPolicyService(policy);

        var deploymentService =
            new DeploymentService(policyService);

        var decision = policyService.evaluate(
            configMap,
            secret,
            Environment.PRODUCTION,
            Map.of("APP_PORT", "8081"),
            "deployment-admin"
        );

        System.out.println("Policy eligibility: " + decision.eligible());

        if (!decision.eligible()) {
            decision.violations().forEach(
                System.out::println
            );
        }

        System.out.println("\nEffective configuration:");

        redact(decision.effectiveConfiguration())
            .forEach((key, value) ->
                System.out.println(key + " = " + value)
            );

        DeploymentRecord deployment =
            deploymentService.deploy(
                "payment-service",
                configMap,
                secret,
                Environment.PRODUCTION,
                Map.of("APP_PORT", "8081"),
                "deployment-admin"
            );

        System.out.println(
            "\nDeployment status: " + deployment.status()
        );

        System.out.println(
            "Deployment identifier: " + deployment.id()
        );

        ConfigurationResource updated =
            configurationService.update(
                configKey,
                Map.of(
                    "APP_NAME", "payment-service",
                    "APP_PORT", "8080",
                    "LOG_LEVEL", "WARNING",
                    "DATABASE_HOST", "postgres.internal",
                    "CACHE_HOST", "redis.internal"
                ),
                1,
                "configuration-admin"
            );

        System.out.println(
            "\nUpdated ConfigMap version: " + updated.version()
        );

        ConfigurationResource restored =
            configurationService.rollback(
                configKey,
                1,
                "release-manager"
            );

        System.out.println(
            "Rollback version: " + restored.version()
        );

        try {
            configurationService.update(
                configKey,
                updated.data(),
                1,
                "configuration-admin"
            );
        } catch (VersionConflictException exception) {
            System.out.println(
                "Expected concurrency failure: " +
                exception.getMessage()
            );
        }

        try {
            policyService.evaluate(
                configMap,
                secret,
                Environment.PRODUCTION,
                Map.of("APP_PORT", "99999"),
                "unauthorized-user"
            ).violations().forEach(
                message -> System.out.println(
                    "Policy violation: " + message
                )
            );

            deploymentService.deploy(
                "payment-service",
                configMap,
                secret,
                Environment.PRODUCTION,
                Map.of("APP_PORT", "99999"),
                "unauthorized-user"
            );

        } catch (ConfigurationException exception) {
            System.out.println(
                "Expected deployment rejection: " +
                exception.getMessage()
            );
        }

        System.out.println(
            "\nDeployment count: " +
            deploymentService.deploymentCount()
        );

        System.out.println("\nAudit history:");

        audit.all().forEach(System.out::println);

        if (
            !decision.eligible() ||
            !restored.data().get("LOG_LEVEL").equals("INFO") ||
            deployment.status() != DeploymentStatus.DEPLOYED
        ) {
            throw new IllegalStateException(
                "Enterprise governance assertion failed."
            );
        }

        System.out.println(
            "\nAll enterprise configuration tests passed."
        );
    }
}
