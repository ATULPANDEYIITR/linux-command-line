import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.locks.ReentrantLock;
import java.util.stream.Collectors;

/*
 * Terraform State Management
 *
 * Enterprise-oriented state governance model.
 *
 * Java 17, standard library only.
 * Demonstrates backend abstractions, immutable resource definitions,
 * controlled state transitions, locking, serial validation,
 * sensitive data protection, and operational reporting.
 */

public class TerraformStateManagement {

    enum BackendType {
        LOCAL,
        REMOTE
    }

    enum OperationType {
        CREATE,
        UPDATE,
        DELETE
    }

    static class StateException extends RuntimeException {
        StateException(String message) {
            super(message);
        }
    }

    static class StateConflictException extends StateException {
        StateConflictException(String message) {
            super(message);
        }
    }

    static class LockException extends StateException {
        LockException(String message) {
            super(message);
        }
    }

    static class IntegrityException extends StateException {
        IntegrityException(String message) {
            super(message);
        }
    }

    record Resource(
        String address,
        String type,
        Map<String, String> attributes,
        Set<String> sensitiveAttributes
    ) {
        Resource {
            if (address == null || address.isBlank()) {
                throw new IllegalArgumentException(
                    "Resource address is required."
                );
            }

            if (type == null || type.isBlank()) {
                throw new IllegalArgumentException(
                    "Resource type is required."
                );
            }

            Objects.requireNonNull(attributes);
            Objects.requireNonNull(sensitiveAttributes);

            Map<String, String> copiedAttributes =
                Map.copyOf(attributes);

            Set<String> copiedSensitive =
                Set.copyOf(sensitiveAttributes);

            if (!copiedAttributes.keySet().containsAll(copiedSensitive)) {
                throw new IllegalArgumentException(
                    "Sensitive attributes must exist."
                );
            }

            attributes = copiedAttributes;
            sensitiveAttributes = copiedSensitive;
        }

        Map<String, String> safeAttributes() {
            Map<String, String> safe = new HashMap<>(attributes);

            sensitiveAttributes.forEach(
                key -> safe.put(key, "***REDACTED***")
            );

            return Collections.unmodifiableMap(safe);
        }
    }

    record StateOutput(
        String name,
        String value,
        boolean sensitive
    ) {
        StateOutput {
            if (name == null || name.isBlank()) {
                throw new IllegalArgumentException(
                    "Output name is required."
                );
            }

            Objects.requireNonNull(value);
        }

        String safeValue() {
            return sensitive ? "***REDACTED***" : value;
        }
    }

    /*
     * Immutable state snapshot.
     * Each successful state transition produces a new snapshot.
     */
    record StateSnapshot(
        String lineage,
        long serial,
        String terraformVersion,
        Map<String, Resource> resources,
        Map<String, StateOutput> outputs,
        Instant updatedAt
    ) {
        StateSnapshot {
            if (lineage == null || lineage.isBlank()) {
                throw new IntegrityException("Missing state lineage.");
            }

            if (serial < 0) {
                throw new IntegrityException("Invalid state serial.");
            }

            Objects.requireNonNull(terraformVersion);
            Objects.requireNonNull(updatedAt);

            resources = Map.copyOf(resources);
            outputs = Map.copyOf(outputs);

            resources.forEach((address, resource) -> {
                if (!address.equals(resource.address())) {
                    throw new IntegrityException(
                        "Resource address mismatch."
                    );
                }
            });
        }

        static StateSnapshot initial() {
            return new StateSnapshot(
                UUID.randomUUID().toString(),
                0,
                "1.9.0",
                Map.of(),
                Map.of(),
                Instant.now()
            );
        }

        StateSnapshot next(
            Map<String, Resource> newResources,
            Map<String, StateOutput> newOutputs
        ) {
            return new StateSnapshot(
                lineage,
                serial + 1,
                terraformVersion,
                newResources,
                newOutputs,
                Instant.now()
            );
        }

        String checksum() {
            try {
                MessageDigest digest =
                    MessageDigest.getInstance("SHA-256");

                String canonical = lineage + "|" + serial + "|"
                    + terraformVersion + "|"
                    + resources.keySet().stream()
                        .sorted()
                        .collect(Collectors.joining(","))
                    + "|" + outputs.keySet().stream()
                        .sorted()
                        .collect(Collectors.joining(","));

                byte[] hash = digest.digest(
                    canonical.getBytes(StandardCharsets.UTF_8)
                );

                StringBuilder result = new StringBuilder();

                for (byte value : hash) {
                    result.append(String.format("%02x", value));
                }

                return result.toString();

            } catch (NoSuchAlgorithmException exception) {
                throw new IllegalStateException(exception);
            }
        }
    }

    interface StateBackend {
        StateSnapshot read();

        void write(
            StateSnapshot next,
            long expectedSerial
        );

        BackendType type();
    }

    /*
     * Simulated local state backend.
     * A production implementation would persist to a protected file.
     */
    static final class LocalBackend implements StateBackend {
        private StateSnapshot state;
        private final ReentrantLock mutex = new ReentrantLock();

        LocalBackend(StateSnapshot initial) {
            this.state = initial;
        }

        @Override
        public StateSnapshot read() {
            mutex.lock();

            try {
                return state;
            } finally {
                mutex.unlock();
            }
        }

        @Override
        public void write(
            StateSnapshot next,
            long expectedSerial
        ) {
            mutex.lock();

            try {
                validateTransition(state, next, expectedSerial);
                state = next;
            } finally {
                mutex.unlock();
            }
        }

        @Override
        public BackendType type() {
            return BackendType.LOCAL;
        }
    }

    /*
     * Remote backend simulation.
     * Real remote implementations require cloud authentication,
     * encrypted transport, backend locking, and durable storage.
     */
    static final class RemoteBackend implements StateBackend {
        private StateSnapshot state;
        private final ReentrantLock mutex = new ReentrantLock();
        private long objectRevision = 0;

        RemoteBackend(StateSnapshot initial) {
            this.state = initial;
        }

        @Override
        public StateSnapshot read() {
            mutex.lock();

            try {
                return state;
            } finally {
                mutex.unlock();
            }
        }

        @Override
        public void write(
            StateSnapshot next,
            long expectedSerial
        ) {
            mutex.lock();

            try {
                validateTransition(state, next, expectedSerial);
                state = next;
                objectRevision++;
            } finally {
                mutex.unlock();
            }
        }

        @Override
        public BackendType type() {
            return BackendType.REMOTE;
        }

        long revision() {
            mutex.lock();

            try {
                return objectRevision;
            } finally {
                mutex.unlock();
            }
        }
    }

    static void validateTransition(
        StateSnapshot current,
        StateSnapshot next,
        long expectedSerial
    ) {
        if (current.serial() != expectedSerial) {
            throw new StateConflictException(
                "State serial changed."
            );
        }

        if (!current.lineage().equals(next.lineage())) {
            throw new StateConflictException(
                "State lineage mismatch."
            );
        }

        if (next.serial() != expectedSerial + 1) {
            throw new StateConflictException(
                "Invalid serial transition."
            );
        }
    }

    static final class LockService {
        private final Set<String> activeLocks = new HashSet<>();
        private final ReentrantLock mutex = new ReentrantLock();

        void acquire(String key) {
            mutex.lock();

            try {
                if (!activeLocks.add(key)) {
                    throw new LockException(
                        "State is already locked: " + key
                    );
                }
            } finally {
                mutex.unlock();
            }
        }

        void release(String key) {
            mutex.lock();

            try {
                if (!activeLocks.remove(key)) {
                    throw new LockException(
                        "Lock does not exist: " + key
                    );
                }
            } finally {
                mutex.unlock();
            }
        }

        Lease acquireLease(String key) {
            acquire(key);
            return new Lease(this, key);
        }
    }

    static final class Lease implements AutoCloseable {
        private final LockService service;
        private final String key;
        private boolean closed = false;

        Lease(LockService service, String key) {
            this.service = service;
            this.key = key;
        }

        @Override
        public void close() {
            if (!closed) {
                service.release(key);
                closed = true;
            }
        }
    }

    static final class StatePolicy {
        private final boolean requireLock;
        private final boolean permitEmptyOutputs;

        StatePolicy(
            boolean requireLock,
            boolean permitEmptyOutputs
        ) {
            this.requireLock = requireLock;
            this.permitEmptyOutputs = permitEmptyOutputs;
        }

        void validateOutput(StateOutput output) {
            if (!permitEmptyOutputs && output.value().isBlank()) {
                throw new StateException(
                    "Empty output values are prohibited."
                );
            }
        }

        boolean requiresLock() {
            return requireLock;
        }
    }

    static final class StateManagementService {
        private final StateBackend backend;
        private final LockService lockService;
        private final StatePolicy policy;
        private final String lockKey;

        StateManagementService(
            StateBackend backend,
            LockService lockService,
            StatePolicy policy,
            String lockKey
        ) {
            this.backend = backend;
            this.lockService = lockService;
            this.policy = policy;
            this.lockKey = lockKey;
        }

        StateSnapshot snapshot() {
            return backend.read();
        }

        StateSnapshot addResource(Resource resource) {
            return transact(current -> {
                if (current.resources().containsKey(resource.address())) {
                    throw new StateException(
                        "Duplicate resource: " + resource.address()
                    );
                }

                Map<String, Resource> resources =
                    new HashMap<>(current.resources());

                resources.put(resource.address(), resource);

                return current.next(resources, current.outputs());
            });
        }

        StateSnapshot removeResource(String address) {
            return transact(current -> {
                if (!current.resources().containsKey(address)) {
                    throw new StateException(
                        "Resource does not exist: " + address
                    );
                }

                Map<String, Resource> resources =
                    new HashMap<>(current.resources());

                resources.remove(address);

                return current.next(resources, current.outputs());
            });
        }

        StateSnapshot setOutput(StateOutput output) {
            policy.validateOutput(output);

            return transact(current -> {
                Map<String, StateOutput> outputs =
                    new HashMap<>(current.outputs());

                outputs.put(output.name(), output);

                return current.next(current.resources(), outputs);
            });
        }

        private StateSnapshot transact(
            java.util.function.Function<StateSnapshot, StateSnapshot> action
        ) {
            if (!policy.requiresLock()) {
                StateSnapshot current = backend.read();
                StateSnapshot next = action.apply(current);

                backend.write(next, current.serial());
                return next;
            }

            try (Lease ignored = lockService.acquireLease(lockKey)) {
                StateSnapshot current = backend.read();
                StateSnapshot next = action.apply(current);

                backend.write(next, current.serial());
                return next;
            }
        }

        void report() {
            StateSnapshot state = backend.read();

            System.out.println("\nBackend: " + backend.type());
            System.out.println("Lineage: " + state.lineage());
            System.out.println("Serial: " + state.serial());
            System.out.println("Checksum: " + state.checksum());

            System.out.println("Resources:");

            state.resources().values().forEach(resource -> {
                System.out.println(
                    resource.address() + " " + resource.type()
                );

                resource.safeAttributes().forEach(
                    (key, value) ->
                        System.out.println("  " + key + " = " + value)
                );
            });

            System.out.println("Outputs:");

            state.outputs().values().forEach(output ->
                System.out.println(
                    output.name() + " = " + output.safeValue()
                )
            );
        }
    }

    @FunctionalInterface
    interface StateOperation {
        StateSnapshot execute(StateSnapshot snapshot);
    }

    static void runTests() {
        LockService locks = new LockService();

        StateManagementService service =
            new StateManagementService(
                new RemoteBackend(StateSnapshot.initial()),
                locks,
                new StatePolicy(true, false),
                "test"
            );

        service.addResource(
            new Resource(
                "aws_vpc.main",
                "aws_vpc",
                Map.of("cidr_block", "10.0.0.0/16"),
                Set.of()
            )
        );

        if (service.snapshot().serial() != 1) {
            throw new AssertionError("Serial validation failed.");
        }

        try {
            service.addResource(
                new Resource(
                    "aws_vpc.main",
                    "aws_vpc",
                    Map.of("cidr_block", "10.1.0.0/16"),
                    Set.of()
                )
            );

            throw new AssertionError("Duplicate resource accepted.");

        } catch (StateException expected) {
            // Expected.
        }

        try {
            service.setOutput(
                new StateOutput("empty", "", false)
            );

            throw new AssertionError("Empty output accepted.");

        } catch (StateException expected) {
            // Expected.
        }

        try {
            locks.acquire("locked-test");

            try {
                locks.acquire("locked-test");
                throw new AssertionError("Duplicate lock accepted.");
            } catch (LockException expected) {
                // Expected.
            }

        } finally {
            locks.release("locked-test");
        }

        System.out.println("\nAll Java tests passed.");
    }

    public static void main(String[] args) {
        try {
            System.out.println("TERRAFORM STATE MANAGEMENT");
            System.out.println("==========================");

            LockService locks = new LockService();

            StateManagementService local =
                new StateManagementService(
                    new LocalBackend(StateSnapshot.initial()),
                    locks,
                    new StatePolicy(true, false),
                    "local-development"
                );

            local.addResource(
                new Resource(
                    "aws_vpc.development",
                    "aws_vpc",
                    Map.of(
                        "cidr_block", "10.0.0.0/16",
                        "environment", "development"
                    ),
                    Set.of()
                )
            );

            local.setOutput(
                new StateOutput(
                    "vpc_id",
                    "vpc-example-001",
                    false
                )
            );

            local.report();

            StateManagementService remote =
                new StateManagementService(
                    new RemoteBackend(StateSnapshot.initial()),
                    locks,
                    new StatePolicy(true, false),
                    "remote-production"
                );

            remote.addResource(
                new Resource(
                    "aws_db_instance.production",
                    "aws_db_instance",
                    Map.of(
                        "engine", "postgres",
                        "password", "example-secret"
                    ),
                    Set.of("password")
                )
            );

            remote.setOutput(
                new StateOutput(
                    "database_password",
                    "example-secret",
                    true
                )
            );

            remote.addResource(
                new Resource(
                    "aws_instance.application",
                    "aws_instance",
                    Map.of("instance_type", "t3.small"),
                    Set.of()
                )
            );

            remote.report();

            runTests();

        } catch (Exception exception) {
            System.err.println(
                "Execution failed: " + exception.getMessage()
            );

            System.exit(1);
        }
    }
}
