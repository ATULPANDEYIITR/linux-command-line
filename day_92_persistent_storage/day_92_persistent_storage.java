import java.time.Instant;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.EnumSet;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.regex.Pattern;
import java.util.stream.Collectors;

/**
 * Enterprise Persistent Storage Governance Model.
 *
 * Java 17
 *
 * Models:
 * - StorageClasses and CSI provisioners
 * - PersistentVolumes
 * - PersistentVolumeClaims
 * - Static and dynamic provisioning
 * - Binding modes
 * - Reclaim policies
 * - Volume expansion
 * - StatefulSet identities and scaling
 * - Audit records
 * - Validation and failure handling
 */
public class PersistentStorageEnterprise {

    enum PVState {
        AVAILABLE, BOUND, RELEASED, FAILED
    }

    enum PVCState {
        PENDING, BOUND, LOST
    }

    enum ReclaimPolicy {
        RETAIN, DELETE
    }

    enum BindingMode {
        IMMEDIATE, WAIT_FOR_FIRST_CONSUMER
    }

    enum AccessMode {
        READ_WRITE_ONCE,
        READ_WRITE_MANY,
        READ_ONLY_MANY,
        READ_WRITE_ONCE_POD
    }

    enum VolumeMode {
        FILESYSTEM, BLOCK
    }

    enum PodPhase {
        PENDING, RUNNING, TERMINATING
    }

    static final Pattern DNS_LABEL =
            Pattern.compile(
                    "^[a-z0-9](?:[-a-z0-9]*[a-z0-9])?$"
            );

    static void validateName(String value, String field) {
        if (
                value == null ||
                value.length() > 63 ||
                !DNS_LABEL.matcher(value).matches()
        ) {
            throw new ValidationException(
                    "Invalid " + field + ": " + value
            );
        }
    }

    static void validateCapacity(int capacity) {
        if (capacity <= 0) {
            throw new ValidationException(
                    "Capacity must be positive"
            );
        }
    }

    static class StorageException extends RuntimeException {
        StorageException(String message) {
            super(message);
        }
    }

    static class ValidationException extends StorageException {
        ValidationException(String message) {
            super(message);
        }
    }

    static class ProvisioningException extends StorageException {
        ProvisioningException(String message) {
            super(message);
        }
    }

    static class BindingException extends StorageException {
        BindingException(String message) {
            super(message);
        }
    }

    record AuditEvent(
            String id,
            Instant timestamp,
            String eventType,
            Map<String, String> details
    ) {
        AuditEvent {
            details = Map.copyOf(details);
        }
    }

    record StorageClassPolicy(
            String name,
            String provisioner,
            ReclaimPolicy reclaimPolicy,
            BindingMode bindingMode,
            boolean allowExpansion,
            Map<String, String> parameters
    ) {
        StorageClassPolicy {
            validateName(name, "StorageClass");
            Objects.requireNonNull(reclaimPolicy);
            Objects.requireNonNull(bindingMode);

            if (
                    provisioner == null ||
                    provisioner.isBlank()
            ) {
                throw new ValidationException(
                        "Provisioner cannot be empty"
                );
            }

            parameters = Map.copyOf(parameters);
        }
    }

    static class PersistentVolume {
        private final String name;
        private int capacityGiB;
        private final String storageClass;
        private final Set<AccessMode> accessModes;
        private final VolumeMode volumeMode;
        private final ReclaimPolicy reclaimPolicy;
        private final String nodeAffinity;
        private final String uid;

        private PVState state = PVState.AVAILABLE;
        private String claimUID;

        PersistentVolume(
                String name,
                int capacityGiB,
                String storageClass,
                Set<AccessMode> accessModes,
                VolumeMode volumeMode,
                ReclaimPolicy reclaimPolicy,
                String nodeAffinity
        ) {
            validateName(name, "PV");
            validateCapacity(capacityGiB);

            if (accessModes == null || accessModes.isEmpty()) {
                throw new ValidationException(
                        "PV requires access modes"
                );
            }

            this.name = name;
            this.capacityGiB = capacityGiB;
            this.storageClass = storageClass;
            this.accessModes = Set.copyOf(accessModes);
            this.volumeMode = Objects.requireNonNull(volumeMode);
            this.reclaimPolicy = Objects.requireNonNull(reclaimPolicy);
            this.nodeAffinity = nodeAffinity;
            this.uid = UUID.randomUUID().toString();
        }

        boolean matches(
                PersistentVolumeClaim claim,
                String node
        ) {
            return state == PVState.AVAILABLE
                    && capacityGiB >= claim.requestedGiB()
                    && storageClass.equals(claim.storageClass())
                    && accessModes.containsAll(claim.accessModes())
                    && volumeMode == claim.volumeMode()
                    && (
                        nodeAffinity == null ||
                        node == null ||
                        nodeAffinity.equals(node)
                    );
        }

        void bind(String claimUID) {
            if (state != PVState.AVAILABLE) {
                throw new BindingException(
                        "PV is not Available"
                );
            }

            this.state = PVState.BOUND;
            this.claimUID = claimUID;
        }

        void release() {
            if (state != PVState.BOUND) {
                throw new BindingException(
                        "PV is not Bound"
                );
            }

            state = PVState.RELEASED;
            claimUID = null;
        }

        void expand(int capacity) {
            validateCapacity(capacity);

            if (capacity < capacityGiB) {
                throw new StorageException(
                        "Volume shrinking is not supported"
                );
            }

            capacityGiB = capacity;
        }

        void reclaim(boolean sanitized) {
            if (state != PVState.RELEASED) {
                throw new StorageException(
                        "PV must be Released"
                );
            }

            if (!sanitized) {
                throw new StorageException(
                        "Data sanitization must be confirmed"
                );
            }

            state = PVState.AVAILABLE;
        }

        String name() {
            return name;
        }

        int capacityGiB() {
            return capacityGiB;
        }

        PVState state() {
            return state;
        }

        ReclaimPolicy reclaimPolicy() {
            return reclaimPolicy;
        }

        String uid() {
            return uid;
        }
    }

    record PersistentVolumeClaim(
            String name,
            String namespace,
            int requestedGiB,
            String storageClass,
            Set<AccessMode> accessModes,
            VolumeMode volumeMode,
            String uid,
            PVCState state,
            String volumeName
    ) {
        PersistentVolumeClaim {
            validateName(name, "PVC");
            validateName(namespace, "namespace");
            validateCapacity(requestedGiB);

            if (accessModes == null || accessModes.isEmpty()) {
                throw new ValidationException(
                        "PVC requires access modes"
                );
            }

            accessModes = Set.copyOf(accessModes);
            Objects.requireNonNull(volumeMode);
        }

        static PersistentVolumeClaim create(
                String name,
                String namespace,
                int capacity,
                String storageClass,
                Set<AccessMode> modes
        ) {
            return new PersistentVolumeClaim(
                    name,
                    namespace,
                    capacity,
                    storageClass,
                    modes,
                    VolumeMode.FILESYSTEM,
                    UUID.randomUUID().toString(),
                    PVCState.PENDING,
                    null
            );
        }

        PersistentVolumeClaim withBinding(String volumeName) {
            return new PersistentVolumeClaim(
                    name,
                    namespace,
                    requestedGiB,
                    storageClass,
                    accessModes,
                    volumeMode,
                    uid,
                    PVCState.BOUND,
                    volumeName
            );
        }

        PersistentVolumeClaim withCapacity(int capacity) {
            return new PersistentVolumeClaim(
                    name,
                    namespace,
                    capacity,
                    storageClass,
                    accessModes,
                    volumeMode,
                    uid,
                    state,
                    volumeName
            );
        }

        String key() {
            return namespace + "/" + name;
        }
    }

    record StatefulPod(
            String name,
            int ordinal,
            String pvcName,
            PodPhase phase
    ) {}

    static class StatefulSetPolicy {
        private final String name;
        private final String namespace;
        private final String serviceName;
        private final String claimTemplate;
        private final String storageClass;
        private final int volumeCapacityGiB;
        private final Set<AccessMode> accessModes;

        private final Map<Integer, StatefulPod> pods =
                new LinkedHashMap<>();

        StatefulSetPolicy(
                String name,
                String namespace,
                String serviceName,
                String claimTemplate,
                String storageClass,
                int volumeCapacityGiB,
                Set<AccessMode> accessModes
        ) {
            validateName(name, "StatefulSet");
            validateName(namespace, "namespace");
            validateName(serviceName, "service");
            validateName(claimTemplate, "claim template");
            validateCapacity(volumeCapacityGiB);

            this.name = name;
            this.namespace = namespace;
            this.serviceName = serviceName;
            this.claimTemplate = claimTemplate;
            this.storageClass = storageClass;
            this.volumeCapacityGiB = volumeCapacityGiB;
            this.accessModes = Set.copyOf(accessModes);
        }

        String claimName(int ordinal) {
            return claimTemplate + "-" + name + "-" + ordinal;
        }
    }

    static class StorageService {
        private final Map<String, StorageClassPolicy> storageClasses =
                new HashMap<>();

        private final Map<String, PersistentVolume> volumes =
                new LinkedHashMap<>();

        private final Map<String, PersistentVolumeClaim> claims =
                new LinkedHashMap<>();

        private final Map<String, StatefulSetPolicy> statefulSets =
                new LinkedHashMap<>();

        private final List<AuditEvent> auditEvents =
                new ArrayList<>();

        private int provisionSequence = 0;

        private void audit(
                String event,
                Map<String, String> details
        ) {
            auditEvents.add(new AuditEvent(
                    UUID.randomUUID().toString(),
                    Instant.now(),
                    event,
                    details
            ));
        }

        void registerStorageClass(StorageClassPolicy policy) {
            if (storageClasses.putIfAbsent(
                    policy.name(),
                    policy
            ) != null) {
                throw new ValidationException(
                        "StorageClass already exists"
                );
            }

            audit(
                    "STORAGE_CLASS_REGISTERED",
                    Map.of("name", policy.name())
            );
        }

        void registerVolume(PersistentVolume volume) {
            if (!storageClasses.containsKey(
                    getStorageClass(volume)
            )) {
                throw new ValidationException(
                        "Unknown StorageClass"
                );
            }

            if (volumes.putIfAbsent(
                    volume.name(),
                    volume
            ) != null) {
                throw new ValidationException(
                        "PV already exists"
                );
            }

            audit(
                    "PV_REGISTERED",
                    Map.of("name", volume.name())
            );
        }

        private String getStorageClass(PersistentVolume volume) {
            return volume.storageClass;
        }

        void createClaim(PersistentVolumeClaim claim) {
            if (
                    claim.storageClass() != null &&
                    !claim.storageClass().isBlank() &&
                    !storageClasses.containsKey(claim.storageClass())
            ) {
                throw new ValidationException(
                        "Unknown StorageClass"
                );
            }

            if (claims.putIfAbsent(
                    claim.key(),
                    claim
            ) != null) {
                throw new ValidationException(
                        "PVC already exists"
                );
            }

            audit(
                    "PVC_CREATED",
                    Map.of("key", claim.key())
            );
        }

        PersistentVolume bind(
                PersistentVolumeClaim claim,
                String node
        ) {
            PersistentVolumeClaim current = claims.get(claim.key());

            if (current != claim &&
                    (current == null || !current.uid().equals(claim.uid()))) {
                throw new BindingException(
                        "PVC identity mismatch"
                );
            }

            if (claim.state() != PVCState.PENDING) {
                throw new BindingException(
                        "PVC is not Pending"
                );
            }

            StorageClassPolicy policy =
                    storageClasses.get(claim.storageClass());

            if (
                    policy != null &&
                    policy.bindingMode() ==
                            BindingMode.WAIT_FOR_FIRST_CONSUMER &&
                    node == null
            ) {
                throw new BindingException(
                        "Consumer scheduling context required"
                );
            }

            List<PersistentVolume> candidates =
                    volumes.values()
                            .stream()
                            .filter(v -> v.matches(claim, node))
                            .sorted(
                                    Comparator.comparingInt(
                                            PersistentVolume::capacityGiB
                                    )
                            )
                            .toList();

            if (!candidates.isEmpty()) {
                PersistentVolume volume = candidates.get(0);

                volume.bind(claim.uid());

                claims.put(
                        claim.key(),
                        claim.withBinding(volume.name())
                );

                audit(
                        "PVC_BOUND",
                        Map.of(
                                "pvc", claim.key(),
                                "pv", volume.name()
                        )
                );

                return volume;
            }

            if (policy == null) {
                throw new BindingException(
                        "No matching static volume"
                );
            }

            return provision(claim, policy, node);
        }

        private PersistentVolume provision(
                PersistentVolumeClaim claim,
                StorageClassPolicy policy,
                String node
        ) {
            if (policy.provisioner().isBlank()) {
                throw new ProvisioningException(
                        "CSI provisioner unavailable"
                );
            }

            String name = "dynamic-pv-" + (++provisionSequence);

            PersistentVolume volume = new PersistentVolume(
                    name,
                    claim.requestedGiB(),
                    policy.name(),
                    claim.accessModes(),
                    claim.volumeMode(),
                    policy.reclaimPolicy(),
                    node
            );

            volume.bind(claim.uid());

            volumes.put(name, volume);

            claims.put(
                    claim.key(),
                    claim.withBinding(name)
            );

            audit(
                    "DYNAMIC_PROVISIONING_COMPLETED",
                    Map.of(
                            "pvc", claim.key(),
                            "pv", name
                    )
            );

            return volume;
        }

        void expandClaim(
                String key,
                int newCapacity
        ) {
            validateCapacity(newCapacity);

            PersistentVolumeClaim claim = claims.get(key);

            if (claim == null || claim.state() != PVCState.BOUND) {
                throw new StorageException(
                        "Bound PVC not found"
                );
            }

            StorageClassPolicy policy =
                    storageClasses.get(claim.storageClass());

            if (policy == null || !policy.allowExpansion()) {
                throw new StorageException(
                        "StorageClass prohibits expansion"
                );
            }

            if (newCapacity < claim.requestedGiB()) {
                throw new StorageException(
                        "Shrinking is unsupported"
                );
            }

            PersistentVolume volume = volumes.get(claim.volumeName());

            if (volume == null) {
                throw new StorageException(
                        "Backing PV is missing"
                );
            }

            volume.expand(newCapacity);

            claims.put(key, claim.withCapacity(newCapacity));

            audit(
                    "PVC_EXPANDED",
                    Map.of(
                            "pvc", key,
                            "capacity", String.valueOf(newCapacity)
                    )
            );
        }

        void deleteClaim(String key) {
            PersistentVolumeClaim claim = claims.get(key);

            if (claim == null) {
                throw new StorageException("PVC not found");
            }

            if (claim.state() == PVCState.BOUND) {
                PersistentVolume volume = volumes.get(
                        claim.volumeName()
                );

                if (volume != null) {
                    volume.release();

                    if (
                            volume.reclaimPolicy() ==
                                    ReclaimPolicy.DELETE
                    ) {
                        volumes.remove(volume.name());
                    }
                }
            }

            claims.remove(key);

            audit(
                    "PVC_DELETED",
                    Map.of("key", key)
            );
        }

        void registerStatefulSet(StatefulSetPolicy set) {
            String key = set.namespace + "/" + set.name;

            if (statefulSets.putIfAbsent(key, set) != null) {
                throw new StorageException(
                        "StatefulSet already exists"
                );
            }

            audit(
                    "STATEFULSET_REGISTERED",
                    Map.of("name", key)
            );
        }

        void scaleStatefulSet(
                StatefulSetPolicy set,
                int desiredReplicas,
                String node
        ) {
            if (desiredReplicas < 0 || desiredReplicas > 100) {
                throw new ValidationException(
                        "Invalid replica count"
                );
            }

            int oldReplicas = set.pods.size();

            if (desiredReplicas > oldReplicas) {
                List<String> createdClaims = new ArrayList<>();

                try {
                    for (
                            int ordinal = oldReplicas;
                            ordinal < desiredReplicas;
                            ordinal++
                    ) {
                        String podName =
                                set.name + "-" + ordinal;

                        String claimName =
                                set.claimName(ordinal);

                        PersistentVolumeClaim claim =
                                PersistentVolumeClaim.create(
                                        claimName,
                                        set.namespace,
                                        set.volumeCapacityGiB,
                                        set.storageClass,
                                        set.accessModes
                                );

                        createClaim(claim);
                        createdClaims.add(claim.key());

                        bind(claim, node);

                        set.pods.put(
                                ordinal,
                                new StatefulPod(
                                        podName,
                                        ordinal,
                                        claimName,
                                        PodPhase.RUNNING
                                )
                        );

                        audit(
                                "STATEFUL_POD_STARTED",
                                Map.of("pod", podName)
                        );
                    }
                } catch (RuntimeException exception) {
                    // Roll back resources created by this scale operation.
                    createdClaims.reversed().forEach(this::deleteClaim);

                    for (
                            int ordinal = oldReplicas;
                            ordinal < desiredReplicas;
                            ordinal++
                    ) {
                        set.pods.remove(ordinal);
                    }

                    throw exception;
                }
            } else if (desiredReplicas < oldReplicas) {
                for (
                        int ordinal = oldReplicas - 1;
                        ordinal >= desiredReplicas;
                        ordinal--
                ) {
                    StatefulPod pod = set.pods.remove(ordinal);

                    audit(
                            "STATEFUL_POD_TERMINATED",
                            Map.of(
                                    "pod", pod.name(),
                                    "pvc_retained", pod.pvcName()
                            )
                    );
                }
            }
        }

        Map<String, Object> report() {
            Map<String, Long> states =
                    volumes.values()
                            .stream()
                            .collect(
                                    Collectors.groupingBy(
                                            v -> v.state().name(),
                                            Collectors.counting()
                                    )
                            );

            Map<String, Object> result = new LinkedHashMap<>();

            result.put("storageClasses", storageClasses.size());
            result.put("persistentVolumes", volumes.size());
            result.put("persistentVolumeClaims", claims.size());
            result.put("statefulSets", statefulSets.size());
            result.put("volumeStates", states);
            result.put("auditEvents", auditEvents.size());

            return result;
        }
    }

    private static void runTests() {
        StorageService service = new StorageService();

        service.registerStorageClass(
                new StorageClassPolicy(
                        "fast-ssd",
                        "csi.example.com",
                        ReclaimPolicy.RETAIN,
                        BindingMode.WAIT_FOR_FIRST_CONSUMER,
                        true,
                        Map.of("encrypted", "true")
                )
        );

        PersistentVolumeClaim claim =
                PersistentVolumeClaim.create(
                        "test-data",
                        "testing",
                        20,
                        "fast-ssd",
                        EnumSet.of(AccessMode.READ_WRITE_ONCE)
                );

        service.createClaim(claim);

        boolean rejected = false;

        try {
            service.bind(claim, null);
        } catch (BindingException exception) {
            rejected = true;
        }

        if (!rejected) {
            throw new AssertionError(
                    "Expected delayed binding rejection"
            );
        }

        service.bind(claim, "worker-1");

        service.expandClaim("testing/test-data", 40);

        service.deleteClaim("testing/test-data");

        if (service.report().get("persistentVolumes").equals(0)) {
            throw new AssertionError(
                    "Retain policy did not preserve the PV"
            );
        }

        System.out.println("Java 17 storage tests passed.");
    }

    public static void main(String[] args) {
        StorageService service = new StorageService();

        service.registerStorageClass(
                new StorageClassPolicy(
                        "fast-ssd",
                        "csi.example.com",
                        ReclaimPolicy.RETAIN,
                        BindingMode.WAIT_FOR_FIRST_CONSUMER,
                        true,
                        Map.of(
                                "type", "ssd",
                                "encrypted", "true"
                        )
                )
        );

        service.registerStorageClass(
                new StorageClassPolicy(
                        "standard-hdd",
                        "csi.example.com",
                        ReclaimPolicy.DELETE,
                        BindingMode.IMMEDIATE,
                        false,
                        Map.of("type", "hdd")
                )
        );

        service.registerVolume(
                new PersistentVolume(
                        "database-pv-01",
                        100,
                        "fast-ssd",
                        EnumSet.of(AccessMode.READ_WRITE_ONCE),
                        VolumeMode.FILESYSTEM,
                        ReclaimPolicy.RETAIN,
                        "worker-1"
                )
        );

        PersistentVolumeClaim databaseClaim =
                PersistentVolumeClaim.create(
                        "postgres-data",
                        "production",
                        80,
                        "fast-ssd",
                        EnumSet.of(AccessMode.READ_WRITE_ONCE)
                );

        service.createClaim(databaseClaim);

        service.bind(databaseClaim, "worker-1");

        service.expandClaim("production/postgres-data", 120);

        StatefulSetPolicy postgres =
                new StatefulSetPolicy(
                        "postgres",
                        "production",
                        "postgres-headless",
                        "data",
                        "fast-ssd",
                        25,
                        EnumSet.of(AccessMode.READ_WRITE_ONCE)
                );

        service.registerStatefulSet(postgres);

        service.scaleStatefulSet(postgres, 3, "worker-1");

        System.out.println("Storage report:");
        System.out.println(service.report());

        service.scaleStatefulSet(postgres, 1, "worker-1");

        System.out.println("\nAfter scale-down:");
        System.out.println(service.report());

        runTests();
    }
}
