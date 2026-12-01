#!/usr/bin/env python3
"""
Persistent Storage: Kubernetes PersistentVolumes, PersistentVolumeClaims,
StorageClasses, and StatefulSets.

Self-contained simulation of storage provisioning, binding, lifecycle,
StatefulSet identity, volume retention, and failure handling.

Requires: Python 3.10+
"""

from __future__ import annotations

from dataclasses import dataclass, field
from enum import Enum
from typing import Optional
import json
import logging
import re
import unittest
import uuid


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s"
)
logger = logging.getLogger("persistent-storage")


class StorageError(Exception):
    """Base exception for storage workflow failures."""


class ValidationError(StorageError):
    pass


class ProvisioningError(StorageError):
    pass


class BindingError(StorageError):
    pass


class CapacityError(StorageError):
    pass


class VolumeState(str, Enum):
    AVAILABLE = "Available"
    BOUND = "Bound"
    RELEASED = "Released"
    FAILED = "Failed"


class ClaimState(str, Enum):
    PENDING = "Pending"
    BOUND = "Bound"
    LOST = "Lost"


class ReclaimPolicy(str, Enum):
    RETAIN = "Retain"
    DELETE = "Delete"


class VolumeMode(str, Enum):
    FILESYSTEM = "Filesystem"
    BLOCK = "Block"


class AccessMode(str, Enum):
    RWO = "ReadWriteOnce"
    RWX = "ReadWriteMany"
    ROX = "ReadOnlyMany"
    RWOP = "ReadWriteOncePod"


class BindingMode(str, Enum):
    IMMEDIATE = "Immediate"
    WAIT_FOR_FIRST_CONSUMER = "WaitForFirstConsumer"


class PodState(str, Enum):
    PENDING = "Pending"
    RUNNING = "Running"
    TERMINATING = "Terminating"


DNS_LABEL = re.compile(r"^[a-z0-9](?:[-a-z0-9]*[a-z0-9])?$")


def validate_name(name: str, field_name: str = "name") -> None:
    if not isinstance(name, str) or not DNS_LABEL.fullmatch(name):
        raise ValidationError(
            f"{field_name} must be a valid lowercase DNS label"
        )
    if len(name) > 63:
        raise ValidationError(f"{field_name} exceeds 63 characters")


def validate_capacity(capacity_gib: int) -> None:
    if not isinstance(capacity_gib, int) or isinstance(capacity_gib, bool):
        raise ValidationError("Capacity must be an integer")
    if capacity_gib <= 0:
        raise ValidationError("Capacity must be positive")


@dataclass
class StorageClass:
    name: str
    provisioner: str
    reclaim_policy: ReclaimPolicy = ReclaimPolicy.DELETE
    binding_mode: BindingMode = BindingMode.IMMEDIATE
    allow_expansion: bool = False
    parameters: dict[str, str] = field(default_factory=dict)

    def __post_init__(self):
        validate_name(self.name)
        if not self.provisioner.strip():
            raise ValidationError("Provisioner cannot be empty")


@dataclass
class PersistentVolume:
    name: str
    capacity_gib: int
    storage_class: str
    access_modes: set[AccessMode]
    volume_mode: VolumeMode = VolumeMode.FILESYSTEM
    reclaim_policy: ReclaimPolicy = ReclaimPolicy.RETAIN
    state: VolumeState = VolumeState.AVAILABLE
    claim_id: Optional[str] = None
    storage_path: Optional[str] = None
    node_affinity: Optional[str] = None

    def __post_init__(self):
        validate_name(self.name)
        validate_capacity(self.capacity_gib)
        if not self.access_modes:
            raise ValidationError("At least one access mode is required")


@dataclass
class PersistentVolumeClaim:
    name: str
    namespace: str
    requested_gib: int
    storage_class: Optional[str]
    access_modes: set[AccessMode]
    volume_mode: VolumeMode = VolumeMode.FILESYSTEM
    state: ClaimState = ClaimState.PENDING
    volume_name: Optional[str] = None
    uid: str = field(default_factory=lambda: str(uuid.uuid4()))

    def __post_init__(self):
        validate_name(self.name)
        validate_name(self.namespace, "namespace")
        validate_capacity(self.requested_gib)
        if not self.access_modes:
            raise ValidationError("At least one access mode is required")


@dataclass
class StatefulSet:
    name: str
    namespace: str
    replicas: int
    service_name: str
    volume_claim_template: str
    pods: dict[int, PodState] = field(default_factory=dict)

    def __post_init__(self):
        validate_name(self.name)
        validate_name(self.namespace, "namespace")
        validate_name(self.service_name, "service_name")
        validate_name(self.volume_claim_template, "volume_claim_template")

        if self.replicas < 0:
            raise ValidationError("Replicas cannot be negative")


class PersistentStorageCluster:
    """
    In-memory Kubernetes storage lifecycle simulator.

    This model demonstrates control-plane behavior. It does not mount
    real filesystems, create cloud disks, or communicate with Kubernetes.
    """

    def __init__(self):
        self.storage_classes: dict[str, StorageClass] = {}
        self.volumes: dict[str, PersistentVolume] = {}
        self.claims: dict[tuple[str, str], PersistentVolumeClaim] = {}
        self.stateful_sets: dict[tuple[str, str], StatefulSet] = {}

    def add_storage_class(self, storage_class: StorageClass) -> None:
        if storage_class.name in self.storage_classes:
            raise ValidationError("StorageClass already exists")

        self.storage_classes[storage_class.name] = storage_class
        logger.info("StorageClass created: %s", storage_class.name)

    def add_volume(self, volume: PersistentVolume) -> None:
        if volume.name in self.volumes:
            raise ValidationError("PersistentVolume already exists")

        if volume.storage_class not in self.storage_classes:
            raise ValidationError("Unknown StorageClass")

        self.volumes[volume.name] = volume
        logger.info("PersistentVolume created: %s", volume.name)

    def create_claim(self, claim: PersistentVolumeClaim) -> None:
        key = (claim.namespace, claim.name)

        if key in self.claims:
            raise ValidationError("PersistentVolumeClaim already exists")

        if claim.storage_class is not None:
            if claim.storage_class not in self.storage_classes:
                raise ValidationError("Unknown StorageClass")

        self.claims[key] = claim
        logger.info(
            "PVC created: %s/%s",
            claim.namespace,
            claim.name
        )

        if claim.storage_class:
            storage_class = self.storage_classes[claim.storage_class]

            if storage_class.binding_mode == BindingMode.IMMEDIATE:
                self.bind_claim(claim)

    def bind_claim(
        self,
        claim: PersistentVolumeClaim,
        node: Optional[str] = None
    ) -> PersistentVolume:
        if claim.state != ClaimState.PENDING:
            raise BindingError("Claim is not Pending")

        storage_class = (
            self.storage_classes.get(claim.storage_class)
            if claim.storage_class
            else None
        )

        if storage_class and (
            storage_class.binding_mode == BindingMode.WAIT_FOR_FIRST_CONSUMER
            and node is None
        ):
            raise BindingError(
                "WaitForFirstConsumer requires a consumer scheduling context"
            )

        candidates = sorted(
            self.volumes.values(),
            key=lambda volume: (
                volume.capacity_gib,
                volume.name
            )
        )

        for volume in candidates:
            if volume.state != VolumeState.AVAILABLE:
                continue

            if volume.capacity_gib < claim.requested_gib:
                continue

            if volume.storage_class != claim.storage_class:
                continue

            if not claim.access_modes.issubset(volume.access_modes):
                continue

            if volume.volume_mode != claim.volume_mode:
                continue

            if (
                volume.node_affinity is not None
                and node is not None
                and volume.node_affinity != node
            ):
                continue

            volume.state = VolumeState.BOUND
            volume.claim_id = claim.uid
            claim.volume_name = volume.name
            claim.state = ClaimState.BOUND

            logger.info(
                "PVC %s/%s bound to PV %s",
                claim.namespace,
                claim.name,
                volume.name
            )

            return volume

        if storage_class:
            return self.provision_volume(claim, storage_class, node)

        raise BindingError(
            f"No matching available PV for PVC {claim.name}"
        )

    def provision_volume(
        self,
        claim: PersistentVolumeClaim,
        storage_class: StorageClass,
        node: Optional[str] = None
    ) -> PersistentVolume:
        """
        Simulate dynamic provisioning by a StorageClass provisioner.
        """

        if not storage_class.provisioner:
            raise ProvisioningError("Missing storage provisioner")

        name = f"dynamic-{uuid.uuid4().hex[:12]}"

        volume = PersistentVolume(
            name=name,
            capacity_gib=claim.requested_gib,
            storage_class=storage_class.name,
            access_modes=set(claim.access_modes),
            volume_mode=claim.volume_mode,
            reclaim_policy=storage_class.reclaim_policy,
            state=VolumeState.BOUND,
            claim_id=claim.uid,
            storage_path=f"/simulated-storage/{name}",
            node_affinity=node
        )

        self.volumes[name] = volume
        claim.volume_name = name
        claim.state = ClaimState.BOUND

        logger.info("Dynamically provisioned PV: %s", name)
        return volume

    def expand_claim(
        self,
        namespace: str,
        claim_name: str,
        new_capacity_gib: int
    ) -> None:
        validate_capacity(new_capacity_gib)

        claim = self.get_claim(namespace, claim_name)

        if claim.state != ClaimState.BOUND:
            raise CapacityError("Only bound claims can be expanded")

        if not claim.storage_class:
            raise CapacityError("Expansion requires a StorageClass")

        storage_class = self.storage_classes[claim.storage_class]

        if not storage_class.allow_expansion:
            raise CapacityError("StorageClass does not allow expansion")

        volume = self.volumes[claim.volume_name]

        if new_capacity_gib < claim.requested_gib:
            raise CapacityError("Volume shrinking is not supported")

        if new_capacity_gib == claim.requested_gib:
            return

        volume.capacity_gib = new_capacity_gib
        claim.requested_gib = new_capacity_gib

        logger.info(
            "Expanded %s to %d GiB",
            claim_name,
            new_capacity_gib
        )

    def get_claim(
        self,
        namespace: str,
        name: str
    ) -> PersistentVolumeClaim:
        try:
            return self.claims[(namespace, name)]
        except KeyError:
            raise ValidationError("PVC does not exist") from None

    def delete_claim(self, namespace: str, name: str) -> None:
        claim = self.get_claim(namespace, name)

        if claim.state == ClaimState.BOUND:
            volume = self.volumes[claim.volume_name]
            volume.state = VolumeState.RELEASED
            volume.claim_id = None

            if volume.reclaim_policy == ReclaimPolicy.DELETE:
                volume.state = VolumeState.FAILED
                del self.volumes[volume.name]
                logger.info("PV deleted: %s", volume.name)
            else:
                logger.info(
                    "PV retained after PVC deletion: %s",
                    volume.name
                )

        del self.claims[(namespace, name)]

    def reclaim_retained_volume(
        self,
        volume_name: str,
        wipe_storage: bool = False
    ) -> None:
        volume = self.volumes.get(volume_name)

        if not volume:
            raise ValidationError("PV does not exist")

        if volume.state != VolumeState.RELEASED:
            raise StorageError("Only Released volumes can be reclaimed")

        if not wipe_storage:
            raise StorageError(
                "Explicit data sanitization confirmation is required"
            )

        volume.state = VolumeState.AVAILABLE
        volume.storage_path = None
        logger.info("PV reclaimed: %s", volume_name)

    def create_stateful_set(self, stateful_set: StatefulSet) -> None:
        key = (stateful_set.namespace, stateful_set.name)

        if key in self.stateful_sets:
            raise ValidationError("StatefulSet already exists")

        if stateful_set.volume_claim_template not in {
            "data",
            "database",
            "storage"
        }:
            raise ValidationError("Unsupported claim template name")

        if stateful_set.replicas > 100:
            raise ValidationError("Replica limit exceeded")

        self.stateful_sets[key] = stateful_set
        self.scale_stateful_set(
            stateful_set.namespace,
            stateful_set.name,
            stateful_set.replicas
        )

    def scale_stateful_set(
        self,
        namespace: str,
        name: str,
        replicas: int
    ) -> None:
        if replicas < 0 or replicas > 100:
            raise ValidationError("Invalid replica count")

        stateful_set = self.stateful_sets[(namespace, name)]

        if replicas > stateful_set.replicas:
            for ordinal in range(stateful_set.replicas, replicas):
                pod_name = f"{name}-{ordinal}"
                claim_name = (
                    f"{stateful_set.volume_claim_template}-{pod_name}"
                )

                claim = PersistentVolumeClaim(
                    name=claim_name,
                    namespace=namespace,
                    requested_gib=10,
                    storage_class="fast-ssd",
                    access_modes={AccessMode.RWO}
                )

                self.create_claim(claim)

                if claim.state != ClaimState.BOUND:
                    raise ProvisioningError(
                        f"Storage provisioning failed for {pod_name}"
                    )

                stateful_set.pods[ordinal] = PodState.RUNNING

                logger.info(
                    "StatefulSet pod started: %s",
                    pod_name
                )

        elif replicas < stateful_set.replicas:
            for ordinal in reversed(
                range(replicas, stateful_set.replicas)
            ):
                stateful_set.pods[ordinal] = PodState.TERMINATING

                claim_name = (
                    f"{stateful_set.volume_claim_template}-"
                    f"{name}-{ordinal}"
                )

                # StatefulSet scale-down retains PVCs by default.
                stateful_set.pods.pop(ordinal)

                logger.info(
                    "Pod scaled down; PVC retained: %s",
                    claim_name
                )

        stateful_set.replicas = replicas

    def storage_report(self) -> dict:
        return {
            "storage_classes": len(self.storage_classes),
            "persistent_volumes": len(self.volumes),
            "persistent_volume_claims": len(self.claims),
            "available_gib": sum(
                v.capacity_gib
                for v in self.volumes.values()
                if v.state == VolumeState.AVAILABLE
            ),
            "bound_gib": sum(
                v.capacity_gib
                for v in self.volumes.values()
                if v.state == VolumeState.BOUND
            ),
            "volume_states": {
                state.value: sum(
                    1 for v in self.volumes.values()
                    if v.state == state
                )
                for state in VolumeState
            }
        }


def build_demo_cluster() -> PersistentStorageCluster:
    cluster = PersistentStorageCluster()

    cluster.add_storage_class(
        StorageClass(
            name="fast-ssd",
            provisioner="csi.example.com",
            reclaim_policy=ReclaimPolicy.RETAIN,
            binding_mode=BindingMode.WAIT_FOR_FIRST_CONSUMER,
            allow_expansion=True,
            parameters={
                "type": "ssd",
                "encrypted": "true"
            }
        )
    )

    cluster.add_storage_class(
        StorageClass(
            name="standard-hdd",
            provisioner="csi.example.com",
            reclaim_policy=ReclaimPolicy.DELETE,
            allow_expansion=False
        )
    )

    cluster.add_volume(
        PersistentVolume(
            name="database-pv-01",
            capacity_gib=100,
            storage_class="fast-ssd",
            access_modes={AccessMode.RWO},
            reclaim_policy=ReclaimPolicy.RETAIN,
            node_affinity="worker-1"
        )
    )

    return cluster


class StorageTests(unittest.TestCase):

    def setUp(self):
        self.cluster = build_demo_cluster()

    def test_dynamic_provisioning(self):
        claim = PersistentVolumeClaim(
            name="test-claim",
            namespace="testing",
            requested_gib=20,
            storage_class="fast-ssd",
            access_modes={AccessMode.RWO}
        )

        self.cluster.create_claim(claim)

        with self.assertRaises(BindingError):
            self.cluster.bind_claim(claim)

        volume = self.cluster.bind_claim(claim, node="worker-1")

        self.assertEqual(claim.state, ClaimState.BOUND)
        self.assertEqual(volume.state, VolumeState.BOUND)

    def test_retention(self):
        claim = PersistentVolumeClaim(
            name="retained-data",
            namespace="testing",
            requested_gib=50,
            storage_class="fast-ssd",
            access_modes={AccessMode.RWO}
        )

        self.cluster.create_claim(claim)
        volume = self.cluster.bind_claim(claim, node="worker-1")

        self.cluster.delete_claim("testing", "retained-data")

        self.assertEqual(volume.state, VolumeState.RELEASED)

    def test_invalid_capacity(self):
        with self.assertRaises(ValidationError):
            PersistentVolumeClaim(
                name="invalid",
                namespace="testing",
                requested_gib=0,
                storage_class="fast-ssd",
                access_modes={AccessMode.RWO}
            )

    def test_expansion(self):
        claim = PersistentVolumeClaim(
            name="expand-data",
            namespace="testing",
            requested_gib=20,
            storage_class="fast-ssd",
            access_modes={AccessMode.RWO}
        )

        self.cluster.create_claim(claim)
        self.cluster.bind_claim(claim, node="worker-1")
        self.cluster.expand_claim("testing", "expand-data", 40)

        self.assertEqual(claim.requested_gib, 40)

    def test_stateful_set(self):
        self.cluster.create_stateful_set(
            StatefulSet(
                name="postgres",
                namespace="production",
                replicas=2,
                service_name="postgres-headless",
                volume_claim_template="data"
            )
        )

        stateful_set = self.cluster.stateful_sets[
            ("production", "postgres")
        ]

        self.assertEqual(len(stateful_set.pods), 2)
        self.assertEqual(stateful_set.pods[0], PodState.RUNNING)

        self.cluster.scale_stateful_set(
            "production",
            "postgres",
            1
        )

        self.assertEqual(len(stateful_set.pods), 1)
        self.assertIn(
            ("production", "data-postgres-1"),
            self.cluster.claims
        )


def main():
    cluster = build_demo_cluster()

    print("\n=== Persistent Storage Simulation ===")

    claim = PersistentVolumeClaim(
        name="postgres-data",
        namespace="production",
        requested_gib=80,
        storage_class="fast-ssd",
        access_modes={AccessMode.RWO}
    )

    cluster.create_claim(claim)
    volume = cluster.bind_claim(claim, node="worker-1")

    print("Claim state:", claim.state.value)
    print("Bound volume:", volume.name)

    cluster.expand_claim(
        "production",
        "postgres-data",
        120
    )

    cluster.create_stateful_set(
        StatefulSet(
            name="postgres",
            namespace="production",
            replicas=3,
            service_name="postgres-headless",
            volume_claim_template="data"
        )
    )

    print("\nStorage report:")
    print(json.dumps(cluster.storage_report(), indent=2))

    print("\n=== Automated Tests ===")
    suite = unittest.defaultTestLoader.loadTestsFromTestCase(
        StorageTests
    )
    result = unittest.TextTestRunner(verbosity=2).run(suite)

    if not result.wasSuccessful():
        raise SystemExit(1)


if __name__ == "__main__":
    main()
