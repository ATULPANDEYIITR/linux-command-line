#!/usr/bin/env python3
"""
Infrastructure as Code Fundamentals

Demonstrates:
- Declarative infrastructure definitions
- Resource dependency management
- Infrastructure planning and execution
- Reproducible deployments
- Version-controlled configurations
- Infrastructure state management
- Drift detection and reconciliation
- Idempotency
- Validation and policy enforcement
- Rollback and audit logging

Python 3.10+
Standard library only.
"""

from __future__ import annotations

import copy
import hashlib
import json
import logging
import os
import tempfile
import threading
import time
import uuid

from dataclasses import asdict, dataclass, field
from enum import Enum
from pathlib import Path
from typing import Any


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s"
)

logger = logging.getLogger("iac")


# ============================================================
# 1. Domain models
# ============================================================

class ResourceType(str, Enum):
    NETWORK = "network"
    FIREWALL = "firewall"
    SERVER = "server"
    DATABASE = "database"
    STORAGE = "storage"


class Action(str, Enum):
    CREATE = "create"
    UPDATE = "update"
    DELETE = "delete"
    NO_CHANGE = "no_change"


class DeploymentStatus(str, Enum):
    PENDING = "pending"
    RUNNING = "running"
    SUCCEEDED = "succeeded"
    FAILED = "failed"


class IaCError(Exception):
    """Base exception for infrastructure operations."""


class ValidationError(IaCError):
    pass


class DependencyError(IaCError):
    pass


class StateError(IaCError):
    pass


class PolicyError(IaCError):
    pass


@dataclass(frozen=True)
class Resource:
    resource_id: str
    resource_type: ResourceType
    properties: dict[str, Any]
    depends_on: tuple[str, ...] = ()

    def __post_init__(self):
        if not self.resource_id or not self.resource_id.strip():
            raise ValidationError("Resource ID cannot be empty.")

        if not isinstance(self.properties, dict):
            raise ValidationError("Resource properties must be a dictionary.")

        if self.resource_id in self.depends_on:
            raise DependencyError("A resource cannot depend on itself.")

    def fingerprint(self) -> str:
        """Stable hash used to detect configuration changes."""
        payload = {
            "resource_id": self.resource_id,
            "resource_type": self.resource_type.value,
            "properties": self.properties,
            "depends_on": sorted(self.depends_on)
        }

        encoded = json.dumps(
            payload,
            sort_keys=True,
            separators=(",", ":")
        ).encode("utf-8")

        return hashlib.sha256(encoded).hexdigest()


@dataclass
class PlanEntry:
    resource_id: str
    action: Action
    desired: Resource | None
    current: Resource | None


@dataclass
class DeploymentResult:
    deployment_id: str
    status: DeploymentStatus
    created: int = 0
    updated: int = 0
    deleted: int = 0
    unchanged: int = 0
    errors: list[str] = field(default_factory=list)


# ============================================================
# 2. Declarative infrastructure configuration
# ============================================================

class InfrastructureDefinition:

    def __init__(self, resources: list[Resource]):
        self.resources: dict[str, Resource] = {}

        for resource in resources:
            if resource.resource_id in self.resources:
                raise ValidationError(
                    f"Duplicate resource: {resource.resource_id}"
                )

            self.resources[resource.resource_id] = resource

        self.validate_dependencies()

    def validate_dependencies(self):
        for resource in self.resources.values():
            for dependency in resource.depends_on:
                if dependency not in self.resources:
                    raise DependencyError(
                        f"{resource.resource_id} references missing "
                        f"dependency {dependency}"
                    )

    def deployment_order(self) -> list[str]:
        """
        Topological sorting using Kahn's algorithm.
        Time complexity: O(V + E).
        """
        indegree = {
            resource_id: 0
            for resource_id in self.resources
        }

        children = {
            resource_id: []
            for resource_id in self.resources
        }

        for resource in self.resources.values():
            for dependency in resource.depends_on:
                indegree[resource.resource_id] += 1
                children[dependency].append(resource.resource_id)

        queue = sorted(
            resource_id
            for resource_id, degree in indegree.items()
            if degree == 0
        )

        result = []

        while queue:
            current = queue.pop(0)
            result.append(current)

            for child in sorted(children[current]):
                indegree[child] -= 1

                if indegree[child] == 0:
                    queue.append(child)

            queue.sort()

        if len(result) != len(self.resources):
            raise DependencyError(
                "Circular infrastructure dependency detected."
            )

        return result

    def configuration_hash(self) -> str:
        fingerprints = sorted(
            resource.fingerprint()
            for resource in self.resources.values()
        )

        return hashlib.sha256(
            "".join(fingerprints).encode()
        ).hexdigest()


# ============================================================
# 3. Infrastructure policy validation
# ============================================================

class InfrastructurePolicy:

    ALLOWED_REGIONS = {"ap-south-1", "eu-west-1", "us-east-1"}

    def validate(self, definition: InfrastructureDefinition):
        for resource in definition.resources.values():

            properties = resource.properties

            if resource.resource_type == ResourceType.SERVER:
                size = properties.get("instance_size")

                if size not in {"small", "medium", "large"}:
                    raise PolicyError(
                        f"{resource.resource_id}: Invalid server size."
                    )

                if properties.get("public_ip", False):
                    raise PolicyError(
                        f"{resource.resource_id}: Public IP is prohibited."
                    )

            if resource.resource_type == ResourceType.DATABASE:
                if properties.get("encryption") is not True:
                    raise PolicyError(
                        f"{resource.resource_id}: Database encryption required."
                    )

                if properties.get("public_access", False):
                    raise PolicyError(
                        f"{resource.resource_id}: Public database access prohibited."
                    )

            if resource.resource_type == ResourceType.STORAGE:
                if properties.get("public_access", False):
                    raise PolicyError(
                        f"{resource.resource_id}: Public storage prohibited."
                    )

            region = properties.get("region")

            if region and region not in self.ALLOWED_REGIONS:
                raise PolicyError(
                    f"{resource.resource_id}: Region {region} is not approved."
                )


# ============================================================
# 4. Infrastructure state management
# ============================================================

class InfrastructureState:

    def __init__(self, state_file: str):
        self.state_file = Path(state_file)
        self.resources: dict[str, Resource] = {}
        self.revision = 0
        self.lock = threading.RLock()

        self.load()

    def load(self):
        if not self.state_file.exists():
            return

        try:
            data = json.loads(
                self.state_file.read_text(encoding="utf-8")
            )

            resources = {}

            for item in data.get("resources", []):
                resource = Resource(
                    resource_id=item["resource_id"],
                    resource_type=ResourceType(item["resource_type"]),
                    properties=item["properties"],
                    depends_on=tuple(item.get("depends_on", []))
                )

                resources[resource.resource_id] = resource

            self.resources = resources
            self.revision = int(data.get("revision", 0))

        except (OSError, ValueError, KeyError, TypeError) as exc:
            raise StateError(
                f"Unable to load infrastructure state: {exc}"
            ) from exc

    def save(self):
        with self.lock:
            self.state_file.parent.mkdir(
                parents=True,
                exist_ok=True
            )

            payload = {
                "revision": self.revision,
                "resources": [
                    {
                        **asdict(resource),
                        "resource_type": resource.resource_type.value
                    }
                    for resource in sorted(
                        self.resources.values(),
                        key=lambda item: item.resource_id
                    )
                ]
            }

            content = json.dumps(
                payload,
                indent=2,
                sort_keys=True
            )

            temporary = None

            try:
                with tempfile.NamedTemporaryFile(
                    mode="w",
                    encoding="utf-8",
                    dir=self.state_file.parent,
                    delete=False
                ) as handle:
                    temporary = Path(handle.name)
                    handle.write(content)
                    handle.flush()
                    os.fsync(handle.fileno())

                os.replace(temporary, self.state_file)

            except OSError as exc:
                if temporary and temporary.exists():
                    temporary.unlink()

                raise StateError(
                    f"Unable to persist state: {exc}"
                ) from exc

    def snapshot(self):
        with self.lock:
            return copy.deepcopy(self.resources), self.revision


# ============================================================
# 5. Infrastructure planning
# ============================================================

class InfrastructurePlanner:

    @staticmethod
    def create_plan(
        desired: InfrastructureDefinition,
        current: dict[str, Resource]
    ) -> list[PlanEntry]:

        plan = []

        all_ids = sorted(
            set(desired.resources) | set(current)
        )

        for resource_id in all_ids:
            expected = desired.resources.get(resource_id)
            existing = current.get(resource_id)

            if expected is not None and existing is None:
                action = Action.CREATE

            elif expected is None and existing is not None:
                action = Action.DELETE

            elif expected.fingerprint() != existing.fingerprint():
                action = Action.UPDATE

            else:
                action = Action.NO_CHANGE

            plan.append(
                PlanEntry(
                    resource_id=resource_id,
                    action=action,
                    desired=expected,
                    current=existing
                )
            )

        return plan


# ============================================================
# 6. Infrastructure execution engine
# ============================================================

class InfrastructureEngine:

    def __init__(
        self,
        state: InfrastructureState,
        policy: InfrastructurePolicy
    ):
        self.state = state
        self.policy = policy

    def execute(
        self,
        definition: InfrastructureDefinition,
        expected_revision: int | None = None,
        dry_run: bool = False
    ) -> DeploymentResult:

        deployment_id = str(uuid.uuid4())

        result = DeploymentResult(
            deployment_id=deployment_id,
            status=DeploymentStatus.PENDING
        )

        self.policy.validate(definition)
        order = definition.deployment_order()

        with self.state.lock:

            if (
                expected_revision is not None
                and expected_revision != self.state.revision
            ):
                raise StateError(
                    "State revision changed. Recalculate the plan."
                )

            previous_state = copy.deepcopy(self.state.resources)

            plan = InfrastructurePlanner.create_plan(
                definition,
                previous_state
            )

            if dry_run:
                result.status = DeploymentStatus.SUCCEEDED

                for entry in plan:
                    self._count_action(result, entry.action)

                return result

            result.status = DeploymentStatus.RUNNING

            try:
                actions = {
                    entry.resource_id: entry
                    for entry in plan
                }

                # Create and update in dependency order.
                for resource_id in order:
                    entry = actions[resource_id]

                    if entry.action == Action.CREATE:
                        self._create(entry.desired)
                        result.created += 1

                    elif entry.action == Action.UPDATE:
                        self._update(entry.desired)
                        result.updated += 1

                    else:
                        result.unchanged += 1

                # Delete in reverse dependency order.
                for resource_id in reversed(order):
                    entry = actions[resource_id]

                    if entry.action == Action.DELETE:
                        self._delete(resource_id)
                        result.deleted += 1

                self.state.revision += 1
                self.state.save()

                result.status = DeploymentStatus.SUCCEEDED

            except Exception as exc:
                # Restore the in-memory state if execution fails.
                self.state.resources = previous_state
                result.status = DeploymentStatus.FAILED
                result.errors.append(str(exc))

                logger.exception(
                    "Deployment %s failed",
                    deployment_id
                )

            return result

    def _create(self, resource: Resource):
        if resource.resource_id in self.state.resources:
            raise StateError("Resource already exists.")

        self.state.resources[resource.resource_id] = resource

        logger.info("Created %s", resource.resource_id)

    def _update(self, resource: Resource):
        if resource.resource_id not in self.state.resources:
            raise StateError("Cannot update a missing resource.")

        self.state.resources[resource.resource_id] = resource

        logger.info("Updated %s", resource.resource_id)

    def _delete(self, resource_id: str):
        if resource_id not in self.state.resources:
            raise StateError("Cannot delete a missing resource.")

        self.state.resources.pop(resource_id)

        logger.info("Deleted %s", resource_id)

    @staticmethod
    def _count_action(result, action):
        if action == Action.CREATE:
            result.created += 1
        elif action == Action.UPDATE:
            result.updated += 1
        elif action == Action.DELETE:
            result.deleted += 1
        else:
            result.unchanged += 1


# ============================================================
# 7. Drift detection
# ============================================================

class DriftDetector:

    @staticmethod
    def detect(
        desired: InfrastructureDefinition,
        actual: dict[str, Resource]
    ) -> dict[str, str]:

        drift = {}

        for resource_id, expected in desired.resources.items():
            existing = actual.get(resource_id)

            if existing is None:
                drift[resource_id] = "MISSING_RESOURCE"

            elif expected.fingerprint() != existing.fingerprint():
                drift[resource_id] = "PROPERTY_MISMATCH"

        for resource_id in actual:
            if resource_id not in desired.resources:
                drift[resource_id] = "UNMANAGED_RESOURCE"

        return drift


# ============================================================
# 8. Configuration versioning
# ============================================================

class ConfigurationRepository:

    def __init__(self):
        self.versions: list[dict[str, Any]] = []

    def commit(self, definition: InfrastructureDefinition, author: str):
        if not author or not author.strip():
            raise ValidationError("Commit author is required.")

        commit = {
            "version": len(self.versions) + 1,
            "author": author,
            "timestamp": time.time(),
            "configuration_hash": definition.configuration_hash(),
            "resources": [
                resource.resource_id
                for resource in definition.resources.values()
            ]
        }

        self.versions.append(commit)

        return commit

    def history(self):
        return copy.deepcopy(self.versions)


# ============================================================
# 9. Realistic infrastructure scenario
# ============================================================

def build_infrastructure():
    return InfrastructureDefinition([
        Resource(
            resource_id="production-network",
            resource_type=ResourceType.NETWORK,
            properties={
                "region": "ap-south-1",
                "cidr": "10.20.0.0/16"
            }
        ),

        Resource(
            resource_id="production-firewall",
            resource_type=ResourceType.FIREWALL,
            properties={
                "inbound_ssh": False,
                "https_only": True
            },
            depends_on=("production-network",)
        ),

        Resource(
            resource_id="application-server",
            resource_type=ResourceType.SERVER,
            properties={
                "instance_size": "medium",
                "public_ip": False,
                "region": "ap-south-1",
                "monitoring": True
            },
            depends_on=(
                "production-network",
                "production-firewall"
            )
        ),

        Resource(
            resource_id="application-database",
            resource_type=ResourceType.DATABASE,
            properties={
                "engine": "postgresql",
                "encryption": True,
                "public_access": False,
                "backup": True,
                "region": "ap-south-1"
            },
            depends_on=("production-network",)
        ),

        Resource(
            resource_id="application-storage",
            resource_type=ResourceType.STORAGE,
            properties={
                "versioning": True,
                "encryption": True,
                "public_access": False
            }
        )
    ])


# ============================================================
# 10. Demonstration and validation
# ============================================================

def main():

    print("\nINFRASTRUCTURE AS CODE SIMULATOR")
    print("=" * 55)

    with tempfile.TemporaryDirectory() as directory:

        state = InfrastructureState(
            str(Path(directory) / "infrastructure-state.json")
        )

        engine = InfrastructureEngine(
            state,
            InfrastructurePolicy()
        )

        repository = ConfigurationRepository()

        definition = build_infrastructure()

        print("\n1. Dependency execution order")

        for index, resource_id in enumerate(
            definition.deployment_order(),
            start=1
        ):
            print(f"{index}. {resource_id}")

        print("\n2. Configuration version control")

        commit = repository.commit(
            definition,
            author="infrastructure-team"
        )

        print(json.dumps(commit, indent=2))

        print("\n3. Preview deployment")

        preview = engine.execute(
            definition,
            expected_revision=0,
            dry_run=True
        )

        print(asdict(preview))

        print("\n4. Apply infrastructure")

        deployment = engine.execute(
            definition,
            expected_revision=0
        )

        print(asdict(deployment))

        assert deployment.status == DeploymentStatus.SUCCEEDED

        print("\n5. Idempotency verification")

        second = engine.execute(
            definition,
            expected_revision=1,
            dry_run=True
        )

        print(asdict(second))
        assert second.created == 0
        assert second.updated == 0

        print("\n6. Drift detection")

        actual = copy.deepcopy(state.resources)

        actual["application-server"] = Resource(
            resource_id="application-server",
            resource_type=ResourceType.SERVER,
            properties={
                "instance_size": "large",
                "public_ip": False,
                "region": "ap-south-1",
                "monitoring": False
            },
            depends_on=(
                "production-network",
                "production-firewall"
            )
        )

        actual["manual-server"] = Resource(
            resource_id="manual-server",
            resource_type=ResourceType.SERVER,
            properties={
                "instance_size": "small",
                "public_ip": False
            }
        )

        drift = DriftDetector.detect(definition, actual)

        print(json.dumps(drift, indent=2))

        assert drift["application-server"] == "PROPERTY_MISMATCH"
        assert drift["manual-server"] == "UNMANAGED_RESOURCE"

        print("\n7. Configuration validation failure")

        try:
            invalid = InfrastructureDefinition([
                Resource(
                    resource_id="unsafe-database",
                    resource_type=ResourceType.DATABASE,
                    properties={
                        "encryption": False,
                        "public_access": True
                    }
                )
            ])

            InfrastructurePolicy().validate(invalid)

        except PolicyError as exc:
            print(f"Rejected configuration: {exc}")

        print("\n8. Dependency cycle detection")

        try:
            InfrastructureDefinition([
                Resource(
                    "resource-a",
                    ResourceType.NETWORK,
                    {},
                    ("resource-b",)
                ),
                Resource(
                    "resource-b",
                    ResourceType.NETWORK,
                    {},
                    ("resource-a",)
                )
            ]).deployment_order()

        except DependencyError as exc:
            print(f"Rejected dependency graph: {exc}")

        print("\n9. Persistent state verification")

        restored = InfrastructureState(
            str(Path(directory) / "infrastructure-state.json")
        )

        print("Revision:", restored.revision)
        print("Managed resources:", len(restored.resources))

        assert len(restored.resources) == 5

        print("\nAll infrastructure demonstrations completed.")


if __name__ == "__main__":
    main()
