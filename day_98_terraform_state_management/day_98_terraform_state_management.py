#!/usr/bin/env python3
"""
Terraform State Management
Demonstrates local state, remote state, locking, concurrency,
state versioning, integrity validation, sensitive-data handling,
and collaborative infrastructure operations.

Python 3.10+
Standard library only.
"""

from __future__ import annotations

import copy
import hashlib
import json
import os
import tempfile
import threading
import time
import uuid

from dataclasses import dataclass, field
from enum import Enum
from pathlib import Path
from typing import Any, Optional, Protocol


class StateError(Exception):
    """Base exception for state-management failures."""


class LockError(StateError):
    """Raised when state locking fails."""


class StateConflictError(StateError):
    """Raised when a state update uses an outdated serial."""


class IntegrityError(StateError):
    """Raised when state integrity validation fails."""


class BackendType(Enum):
    LOCAL = "local"
    REMOTE = "remote"


class LockStatus(Enum):
    ACQUIRED = "acquired"
    RELEASED = "released"
    LOCKED = "locked"


@dataclass(frozen=True)
class Resource:
    address: str
    resource_type: str
    attributes: dict[str, Any]
    sensitive_attributes: tuple[str, ...] = ()

    def __post_init__(self):
        if not self.address or not self.resource_type:
            raise ValueError("Resource address and type are required.")

        if not isinstance(self.attributes, dict):
            raise ValueError("Resource attributes must be a dictionary.")

        if not set(self.sensitive_attributes).issubset(self.attributes):
            raise ValueError("Sensitive attributes must exist in attributes.")

    def to_dict(self) -> dict:
        return {
            "address": self.address,
            "type": self.resource_type,
            "attributes": self.attributes,
            "sensitive_attributes": list(self.sensitive_attributes),
        }

    @classmethod
    def from_dict(cls, data: dict) -> Resource:
        return cls(
            address=data["address"],
            resource_type=data["type"],
            attributes=data["attributes"],
            sensitive_attributes=tuple(data.get("sensitive_attributes", [])),
        )

    def safe_view(self) -> dict:
        result = copy.deepcopy(self.attributes)
        for key in self.sensitive_attributes:
            result[key] = "***REDACTED***"
        return {
            "address": self.address,
            "type": self.resource_type,
            "attributes": result,
        }


@dataclass
class StateSnapshot:
    lineage: str = field(default_factory=lambda: str(uuid.uuid4()))
    serial: int = 0
    terraform_version: str = "1.9.0"
    resources: dict[str, Resource] = field(default_factory=dict)
    outputs: dict[str, Any] = field(default_factory=dict)
    updated_at: float = field(default_factory=time.time)

    def validate(self) -> None:
        if not self.lineage:
            raise IntegrityError("State lineage is missing.")

        if self.serial < 0:
            raise IntegrityError("State serial cannot be negative.")

        if len(self.resources) != len(set(self.resources)):
            raise IntegrityError("Duplicate resource addresses.")

        for address, resource in self.resources.items():
            if address != resource.address:
                raise IntegrityError("Resource address mismatch.")

    def to_dict(self) -> dict:
        return {
            "lineage": self.lineage,
            "serial": self.serial,
            "terraform_version": self.terraform_version,
            "resources": {
                key: value.to_dict()
                for key, value in self.resources.items()
            },
            "outputs": self.outputs,
            "updated_at": self.updated_at,
        }

    @classmethod
    def from_dict(cls, data: dict) -> StateSnapshot:
        snapshot = cls(
            lineage=data["lineage"],
            serial=data["serial"],
            terraform_version=data["terraform_version"],
            resources={
                key: Resource.from_dict(value)
                for key, value in data["resources"].items()
            },
            outputs=data.get("outputs", {}),
            updated_at=data.get("updated_at", time.time()),
        )
        snapshot.validate()
        return snapshot

    def checksum(self) -> str:
        payload = json.dumps(
            self.to_dict(),
            sort_keys=True,
            separators=(",", ":"),
        )
        return hashlib.sha256(payload.encode()).hexdigest()

    def safe_view(self) -> dict:
        return {
            "lineage": self.lineage,
            "serial": self.serial,
            "terraform_version": self.terraform_version,
            "resources": [
                resource.safe_view()
                for resource in self.resources.values()
            ],
            "outputs": self.outputs,
        }


class StateBackend(Protocol):
    def read(self) -> StateSnapshot:
        ...

    def write(self, snapshot: StateSnapshot, expected_serial: int) -> None:
        ...


class LockRegistry:
    """
    Demonstration lock registry.

    This lock is process-local. Production Terraform collaboration
    requires backend-supported distributed locking.
    """

    def __init__(self):
        self._lock = threading.Lock()
        self._owners: dict[str, str] = {}

    def acquire(self, key: str, owner: str) -> None:
        with self._lock:
            if key in self._owners:
                raise LockError(
                    f"State is already locked by {self._owners[key]}"
                )
            self._owners[key] = owner

    def release(self, key: str, owner: str) -> None:
        with self._lock:
            if self._owners.get(key) != owner:
                raise LockError("Lock owner mismatch.")
            del self._owners[key]


class StateLease:
    def __init__(self, registry: LockRegistry, key: str):
        self.registry = registry
        self.key = key
        self.owner = str(uuid.uuid4())
        self.acquired = False

    def __enter__(self):
        self.registry.acquire(self.key, self.owner)
        self.acquired = True
        print(f"LOCK ACQUIRED: {self.key}")
        return self

    def __exit__(self, exc_type, exc_value, traceback):
        if self.acquired:
            self.registry.release(self.key, self.owner)
            self.acquired = False
            print(f"LOCK RELEASED: {self.key}")
        return False


class LocalBackend:
    """Filesystem-backed state storage with atomic replacement."""

    def __init__(self, filename: str):
        self.path = Path(filename)
        self.path.parent.mkdir(parents=True, exist_ok=True)

    def read(self) -> StateSnapshot:
        if not self.path.exists():
            return StateSnapshot()

        try:
            data = json.loads(self.path.read_text(encoding="utf-8"))
            return StateSnapshot.from_dict(data)
        except (OSError, json.JSONDecodeError, KeyError, TypeError) as exc:
            raise IntegrityError(f"Cannot read local state: {exc}") from exc

    def write(self, snapshot: StateSnapshot, expected_serial: int) -> None:
        snapshot.validate()
        current = self.read()

        if current.serial != expected_serial:
            raise StateConflictError("Local state serial changed.")

        if current.lineage != snapshot.lineage:
            raise StateConflictError("State lineage mismatch.")

        if snapshot.serial != expected_serial + 1:
            raise StateConflictError("Invalid serial transition.")

        temporary = self.path.with_name(
            self.path.name + "." + str(uuid.uuid4()) + ".tmp"
        )

        try:
            payload = json.dumps(snapshot.to_dict(), indent=2)
            with open(temporary, "x", encoding="utf-8") as file:
                file.write(payload)
                file.flush()
                os.fsync(file.fileno())

            try:
                os.chmod(temporary, 0o600)
            except OSError:
                pass

            os.replace(temporary, self.path)

        finally:
            if temporary.exists():
                temporary.unlink()


class RemoteBackend:
    """
    In-memory remote object-storage simulation.

    It models optimistic serial checks and remote-state access.
    It is not a cloud storage implementation.
    """

    def __init__(self):
        self._snapshot = StateSnapshot()
        self._mutex = threading.RLock()
        self._revision = 0

    def read(self) -> StateSnapshot:
        with self._mutex:
            return StateSnapshot.from_dict(self._snapshot.to_dict())

    def write(self, snapshot: StateSnapshot, expected_serial: int) -> None:
        snapshot.validate()

        with self._mutex:
            if self._snapshot.serial != expected_serial:
                raise StateConflictError("Remote state has changed.")

            if snapshot.lineage != self._snapshot.lineage:
                raise StateConflictError("Remote lineage mismatch.")

            if snapshot.serial != expected_serial + 1:
                raise StateConflictError("Invalid serial transition.")

            self._snapshot = StateSnapshot.from_dict(snapshot.to_dict())
            self._revision += 1

    @property
    def revision(self) -> int:
        with self._mutex:
            return self._revision


class TerraformStateManager:
    def __init__(
        self,
        backend: StateBackend,
        lock_registry: LockRegistry,
        backend_name: str,
    ):
        self.backend = backend
        self.registry = lock_registry
        self.backend_name = backend_name

    def snapshot(self) -> StateSnapshot:
        return self.backend.read()

    def add_resource(self, resource: Resource) -> StateSnapshot:
        key = self.backend_name

        with StateLease(self.registry, key):
            current = self.backend.read()

            if resource.address in current.resources:
                raise StateError(
                    f"Resource already exists: {resource.address}"
                )

            updated = StateSnapshot.from_dict(current.to_dict())
            updated.resources[resource.address] = resource
            updated.serial += 1
            updated.updated_at = time.time()

            self.backend.write(updated, current.serial)
            return updated

    def remove_resource(self, address: str) -> StateSnapshot:
        with StateLease(self.registry, self.backend_name):
            current = self.backend.read()

            if address not in current.resources:
                raise StateError(f"Resource not found: {address}")

            updated = StateSnapshot.from_dict(current.to_dict())
            del updated.resources[address]
            updated.serial += 1
            updated.updated_at = time.time()

            self.backend.write(updated, current.serial)
            return updated

    def set_output(self, name: str, value: Any) -> StateSnapshot:
        if not name:
            raise ValueError("Output name cannot be empty.")

        with StateLease(self.registry, self.backend_name):
            current = self.backend.read()
            updated = StateSnapshot.from_dict(current.to_dict())

            updated.outputs[name] = value
            updated.serial += 1
            updated.updated_at = time.time()

            self.backend.write(updated, current.serial)
            return updated

    def report(self) -> None:
        snapshot = self.snapshot()

        print(f"\nBackend: {self.backend_name}")
        print(f"Lineage: {snapshot.lineage}")
        print(f"Serial: {snapshot.serial}")
        print(f"Checksum: {snapshot.checksum()}")

        print(json.dumps(snapshot.safe_view(), indent=2))


def demonstrate_concurrent_access(manager: TerraformStateManager):
    """
    Two workers attempt to modify the same state.

    Locking ensures that only one operation owns the state at a time.
    """

    results = []

    def worker(number: int):
        try:
            resource = Resource(
                address=f"aws_instance.worker_{number}",
                resource_type="aws_instance",
                attributes={
                    "instance_type": "t3.micro",
                    "environment": "development",
                },
            )
            manager.add_resource(resource)
            results.append(f"Worker {number}: success")
        except StateError as exc:
            results.append(f"Worker {number}: {exc}")

    threads = [
        threading.Thread(target=worker, args=(number,))
        for number in range(1, 3)
    ]

    for thread in threads:
        thread.start()

    for thread in threads:
        thread.join()

    for result in results:
        print(result)


def run_tests():
    state = StateSnapshot()
    state.validate()

    assert state.serial == 0

    resource = Resource(
        address="aws_s3_bucket.audit",
        resource_type="aws_s3_bucket",
        attributes={"bucket": "example-audit-bucket"},
    )

    backend = RemoteBackend()
    manager = TerraformStateManager(
        backend,
        LockRegistry(),
        "test-remote",
    )

    manager.add_resource(resource)
    assert manager.snapshot().serial == 1

    try:
        manager.add_resource(resource)
        raise AssertionError("Duplicate resource was accepted.")
    except StateError:
        pass

    try:
        backend.write(StateSnapshot(), expected_serial=0)
        raise AssertionError("Stale state update was accepted.")
    except StateConflictError:
        pass

    registry = LockRegistry()
    registry.acquire("test", "owner-1")

    try:
        registry.acquire("test", "owner-2")
        raise AssertionError("Concurrent lock was accepted.")
    except LockError:
        pass

    registry.release("test", "owner-1")

    print("\nAll tests passed.")


def main():
    print("=" * 65)
    print("TERRAFORM STATE MANAGEMENT")
    print("=" * 65)

    registry = LockRegistry()

    with tempfile.TemporaryDirectory(prefix="terraform-state-") as folder:
        local = LocalBackend(str(Path(folder) / "terraform.tfstate"))

        local_manager = TerraformStateManager(
            local,
            registry,
            "local-development",
        )

        local_manager.add_resource(
            Resource(
                address="aws_vpc.main",
                resource_type="aws_vpc",
                attributes={
                    "cidr_block": "10.0.0.0/16",
                    "environment": "development",
                },
            )
        )

        local_manager.set_output("vpc_id", "vpc-example-001")
        local_manager.report()

    remote = RemoteBackend()

    remote_manager = TerraformStateManager(
        remote,
        registry,
        "remote-production",
    )

    remote_manager.add_resource(
        Resource(
            address="aws_db_instance.production",
            resource_type="aws_db_instance",
            attributes={
                "engine": "postgres",
                "instance_class": "db.t3.medium",
                "password": "example-secret",
            },
            sensitive_attributes=("password",),
        )
    )

    remote_manager.report()

    demonstrate_concurrent_access(remote_manager)
    remote_manager.report()

    run_tests()


if __name__ == "__main__":
    main()
