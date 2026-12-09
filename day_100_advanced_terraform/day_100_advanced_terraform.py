#!/usr/bin/env python3
"""
Advanced Terraform Infrastructure Lifecycle Simulator

Demonstrates:
- Dependency graphs and execution ordering
- Terraform workspaces and state isolation
- Resource lifecycle management
- Create-before-destroy and prevent-destroy
- Provisioners and failure handling
- Infrastructure dependency validation
- Infrastructure drift detection
- Plan, apply, refresh, and destroy operations
- Infrastructure patterns and reusable modules

Python 3.10+
Uses only the Python standard library.
"""

from __future__ import annotations

import copy
import json
import logging
import re
import sys
import uuid

from dataclasses import dataclass, field, asdict
from datetime import datetime, timezone
from enum import Enum
from pathlib import Path
from typing import Any


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s"
)

logger = logging.getLogger("terraform-simulator")


class TerraformError(Exception):
    """Base exception for infrastructure operations."""


class ValidationError(TerraformError):
    """Invalid infrastructure configuration."""


class DependencyError(TerraformError):
    """Invalid or circular resource dependency."""


class LifecycleError(TerraformError):
    """Invalid resource lifecycle operation."""


class ProvisionerError(TerraformError):
    """Provisioner execution failure."""


class ResourceStatus(str, Enum):
    PLANNED = "planned"
    CREATED = "created"
    UPDATED = "updated"
    DESTROYED = "destroyed"
    FAILED = "failed"
    DRIFTED = "drifted"


class Action(str, Enum):
    CREATE = "create"
    UPDATE = "update"
    REPLACE = "replace"
    DESTROY = "destroy"
    NO_OP = "no-op"


@dataclass
class Lifecycle:
    create_before_destroy: bool = False
    prevent_destroy: bool = False
    ignore_changes: set[str] = field(default_factory=set)


@dataclass
class Resource:
    name: str
    resource_type: str
    attributes: dict[str, Any]
    depends_on: list[str] = field(default_factory=list)
    lifecycle: Lifecycle = field(default_factory=Lifecycle)
    provisioners: list[dict[str, Any]] = field(default_factory=list)
    status: ResourceStatus = ResourceStatus.PLANNED
    resource_id: str | None = None

    def __post_init__(self) -> None:
        if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_-]*", self.name):
            raise ValidationError(f"Invalid resource name: {self.name}")

        if not re.fullmatch(r"[a-z][a-z0-9_]*", self.resource_type):
            raise ValidationError(
                f"Invalid resource type: {self.resource_type}"
            )

        if not isinstance(self.attributes, dict):
            raise ValidationError("Resource attributes must be a dictionary")


@dataclass
class Change:
    resource_name: str
    action: Action
    before: dict[str, Any] | None
    after: dict[str, Any] | None
    reason: str


@dataclass
class TerraformState:
    workspace: str
    resources: dict[str, dict[str, Any]] = field(default_factory=dict)
    version: int = 0
    updated_at: str | None = None

    def snapshot(self) -> dict[str, Any]:
        return {
            "workspace": self.workspace,
            "version": self.version,
            "updated_at": self.updated_at,
            "resources": copy.deepcopy(self.resources)
        }


class DependencyGraph:
    """Directed graph using Kahn's topological sorting algorithm."""

    def __init__(self, resources: dict[str, Resource]):
        self.resources = resources

    def execution_order(self) -> list[str]:
        indegree = {name: 0 for name in self.resources}
        adjacency = {name: [] for name in self.resources}

        for name, resource in self.resources.items():
            for dependency in resource.depends_on:
                if dependency not in self.resources:
                    raise DependencyError(
                        f"{name} depends on unknown resource {dependency}"
                    )

                if dependency == name:
                    raise DependencyError(
                        f"Resource {name} cannot depend on itself"
                    )

                adjacency[dependency].append(name)
                indegree[name] += 1

        ready = sorted(
            name for name, degree in indegree.items() if degree == 0
        )

        result = []

        while ready:
            current = ready.pop(0)
            result.append(current)

            for dependent in sorted(adjacency[current]):
                indegree[dependent] -= 1

                if indegree[dependent] == 0:
                    ready.append(dependent)
                    ready.sort()

        if len(result) != len(self.resources):
            raise DependencyError("Circular dependency detected")

        return result


class WorkspaceManager:
    """Maintains isolated state for each workspace."""

    def __init__(self):
        self.states: dict[str, TerraformState] = {}
        self.current = "default"
        self.select("default")

    @staticmethod
    def validate_name(name: str) -> None:
        if not re.fullmatch(r"[A-Za-z0-9_-]{1,64}", name):
            raise ValidationError(f"Invalid workspace name: {name}")

    def select(self, name: str) -> TerraformState:
        self.validate_name(name)

        if name not in self.states:
            self.states[name] = TerraformState(workspace=name)

        self.current = name
        return self.states[name]

    def current_state(self) -> TerraformState:
        return self.states[self.current]

    def list_workspaces(self) -> list[str]:
        return sorted(self.states)


class Provisioner:
    """Simulates local and remote provisioner execution."""

    ALLOWED_TYPES = {"local-exec", "remote-exec"}

    @classmethod
    def execute(cls, configuration: dict[str, Any]) -> None:
        provisioner_type = configuration.get("type")

        if provisioner_type not in cls.ALLOWED_TYPES:
            raise ProvisionerError(
                f"Unsupported provisioner: {provisioner_type}"
            )

        command = configuration.get("command")

        if not isinstance(command, str) or not command.strip():
            raise ProvisionerError("Provisioner command is required")

        if len(command) > 2048:
            raise ProvisionerError("Provisioner command is too long")

        if configuration.get("simulate_failure"):
            raise ProvisionerError(
                f"{provisioner_type} execution failed"
            )

        logger.info(
            "Provisioner completed: type=%s",
            provisioner_type
        )


class TerraformEngine:
    """Plans and executes infrastructure state transitions."""

    FORCE_REPLACEMENT_FIELDS = {
        "immutable_identifier",
        "region",
        "disk_encryption_key"
    }

    def __init__(self, state_directory: str = "terraform_states"):
        self.workspaces = WorkspaceManager()
        self.state_directory = Path(state_directory)
        self.configuration: dict[str, Resource] = {}

    def add_resource(self, resource: Resource) -> None:
        if resource.name in self.configuration:
            raise ValidationError(
                f"Duplicate resource: {resource.name}"
            )

        self.configuration[resource.name] = resource

    def validate(self) -> list[str]:
        if not self.configuration:
            raise ValidationError("Infrastructure configuration is empty")

        for resource in self.configuration.values():
            for attribute, value in resource.attributes.items():
                if not attribute or value is None:
                    raise ValidationError(
                        f"Invalid attribute in {resource.name}: {attribute}"
                    )

        return DependencyGraph(self.configuration).execution_order()

    def plan(self) -> list[Change]:
        self.validate()

        state = self.workspaces.current_state()
        changes = []

        configured_names = set(self.configuration)
        existing_names = set(state.resources)

        for name, resource in self.configuration.items():
            current = state.resources.get(name)

            if current is None:
                changes.append(
                    Change(
                        name,
                        Action.CREATE,
                        None,
                        copy.deepcopy(resource.attributes),
                        "Resource does not exist in state"
                    )
                )
                continue

            desired = copy.deepcopy(resource.attributes)

            for ignored in resource.lifecycle.ignore_changes:
                if ignored in current["attributes"]:
                    desired[ignored] = current["attributes"][ignored]

            if current["attributes"] == desired:
                changes.append(
                    Change(
                        name,
                        Action.NO_OP,
                        copy.deepcopy(current["attributes"]),
                        desired,
                        "No configuration changes"
                    )
                )
                continue

            replacement_required = any(
                current["attributes"].get(key) != desired.get(key)
                for key in self.FORCE_REPLACEMENT_FIELDS
                if key in current["attributes"] or key in desired
            )

            changes.append(
                Change(
                    name,
                    Action.REPLACE if replacement_required else Action.UPDATE,
                    copy.deepcopy(current["attributes"]),
                    desired,
                    "Immutable attribute changed"
                    if replacement_required
                    else "Mutable attribute changed"
                )
            )

        for name in sorted(existing_names - configured_names):
            if self.configuration.get(name) is None:
                changes.append(
                    Change(
                        name,
                        Action.DESTROY,
                        copy.deepcopy(state.resources[name]["attributes"]),
                        None,
                        "Resource removed from configuration"
                    )
                )

        return changes

    def apply(self) -> list[Change]:
        changes = self.plan()
        state = self.workspaces.current_state()

        successful = []

        dependency_order = self.validate()
        order_index = {
            name: index for index, name in enumerate(dependency_order)
        }

        def operation_order(change: Change) -> tuple[int, str]:
            index = order_index.get(change.resource_name, -1)

            if change.action == Action.DESTROY:
                index = -index

            return index, change.resource_name

        ordered_changes = sorted(changes, key=operation_order)

        for change in ordered_changes:
            resource = self.configuration.get(change.resource_name)

            if change.action == Action.NO_OP:
                successful.append(change)
                continue

            if change.action == Action.DESTROY:
                if resource and resource.lifecycle.prevent_destroy:
                    raise LifecycleError(
                        f"Cannot destroy protected resource: "
                        f"{change.resource_name}"
                    )

                state.resources.pop(change.resource_name, None)
                successful.append(change)
                continue

            if resource is None:
                raise LifecycleError("Missing resource configuration")

            if change.action == Action.REPLACE:
                if resource.lifecycle.prevent_destroy:
                    raise LifecycleError(
                        f"Replacement blocked by prevent_destroy: "
                        f"{resource.name}"
                    )

                if not resource.lifecycle.create_before_destroy:
                    state.resources.pop(resource.name, None)

            try:
                for provisioner in resource.provisioners:
                    Provisioner.execute(provisioner)

                resource_id = (
                    str(uuid.uuid4())
                    if change.action in {Action.CREATE, Action.REPLACE}
                    else state.resources[resource.name]["id"]
                )

                state.resources[resource.name] = {
                    "id": resource_id,
                    "type": resource.resource_type,
                    "attributes": copy.deepcopy(change.after),
                    "status": (
                        ResourceStatus.CREATED.value
                        if change.action in {Action.CREATE, Action.REPLACE}
                        else ResourceStatus.UPDATED.value
                    )
                }

                successful.append(change)

            except Exception as exc:
                resource.status = ResourceStatus.FAILED
                logger.error(
                    "Operation failed for %s: %s",
                    resource.name,
                    exc
                )
                raise TerraformError(
                    f"Apply failed for {resource.name}"
                ) from exc

        state.version += 1
        state.updated_at = datetime.now(
            timezone.utc
        ).isoformat()

        return successful

    def detect_drift(
        self,
        observed: dict[str, dict[str, Any]]
    ) -> list[str]:
        state = self.workspaces.current_state()
        drifted = []

        for name, actual in observed.items():
            expected = state.resources.get(name)

            if expected is None:
                drifted.append(name)
                continue

            if expected["attributes"] != actual:
                drifted.append(name)

        return sorted(drifted)

    def save_state(self) -> Path:
        state = self.workspaces.current_state()
        self.state_directory.mkdir(
            parents=True,
            exist_ok=True
        )

        destination = (
            self.state_directory / f"{state.workspace}.json"
        )

        temporary = destination.with_suffix(".tmp")

        with temporary.open("w", encoding="utf-8") as file:
            json.dump(state.snapshot(), file, indent=2)

        temporary.replace(destination)
        return destination

    def destroy(self) -> None:
        state = self.workspaces.current_state()

        for name in state.resources:
            resource = self.configuration.get(name)

            if resource and resource.lifecycle.prevent_destroy:
                raise LifecycleError(
                    f"Destroy blocked by protected resource: {name}"
                )

        state.resources.clear()
        state.version += 1
        state.updated_at = datetime.now(
            timezone.utc
        ).isoformat()


def create_infrastructure() -> TerraformEngine:
    engine = TerraformEngine()

    engine.add_resource(
        Resource(
            name="network",
            resource_type="virtual_network",
            attributes={
                "cidr": "10.0.0.0/16",
                "region": "ap-south-1"
            },
            lifecycle=Lifecycle(
                prevent_destroy=True
            )
        )
    )

    engine.add_resource(
        Resource(
            name="application_subnet",
            resource_type="subnet",
            attributes={
                "cidr": "10.0.1.0/24",
                "availability_zone": "ap-south-1a"
            },
            depends_on=["network"]
        )
    )

    engine.add_resource(
        Resource(
            name="application_server",
            resource_type="compute_instance",
            attributes={
                "instance_type": "medium",
                "immutable_identifier": "app-server-v1",
                "encrypted": True
            },
            depends_on=["application_subnet"],
            lifecycle=Lifecycle(
                create_before_destroy=True,
                ignore_changes={"monitoring_tag"}
            ),
            provisioners=[
                {
                    "type": "local-exec",
                    "command": "validate-application-deployment"
                }
            ]
        )
    )

    engine.add_resource(
        Resource(
            name="database",
            resource_type="managed_database",
            attributes={
                "engine": "postgresql",
                "version": "17",
                "disk_encryption_key": "kms-production-key",
                "backup_enabled": True
            },
            depends_on=["network"],
            lifecycle=Lifecycle(
                prevent_destroy=True
            )
        )
    )

    return engine


def run_tests() -> None:
    manager = WorkspaceManager()

    production = manager.select("production")
    production.resources["database"] = {
        "id": "db-production",
        "type": "database",
        "attributes": {"version": "17"},
        "status": "created"
    }

    development = manager.select("development")

    assert not development.resources
    assert manager.select("production").resources
    assert len(manager.list_workspaces()) == 3

    try:
        manager.select("../invalid")
        raise AssertionError("Invalid workspace accepted")
    except ValidationError:
        pass

    try:
        graph = DependencyGraph({
            "a": Resource("a", "network", {}, ["b"]),
            "b": Resource("b", "subnet", {}, ["a"])
        })
        graph.execution_order()
        raise AssertionError("Circular dependency accepted")
    except DependencyError:
        pass


def main() -> None:
    run_tests()

    engine = create_infrastructure()

    engine.workspaces.select("development")

    print("\nWORKSPACE")
    print(engine.workspaces.current)

    print("\nINFRASTRUCTURE PLAN")

    for change in engine.plan():
        print(
            f"{change.action.value.upper():10} "
            f"{change.resource_name:22} "
            f"{change.reason}"
        )

    print("\nAPPLY")

    for change in engine.apply():
        print(
            f"{change.resource_name}: {change.action.value}"
        )

    state = engine.workspaces.current_state()

    print("\nSTATE VERSION")
    print(state.version)

    print("\nDEPENDENCY ORDER")
    print(" -> ".join(engine.validate()))

    print("\nDRIFT DETECTION")

    observed = {
        name: copy.deepcopy(resource["attributes"])
        for name, resource in state.resources.items()
    }

    observed["application_server"]["instance_type"] = "large"

    print(engine.detect_drift(observed))

    print("\nSTATE FILE")
    print(engine.save_state())

    print("\nWORKSPACES")
    print(engine.workspaces.list_workspaces())

    print("\nALL ASSERTIONS PASSED")


if __name__ == "__main__":
    try:
        main()
    except TerraformError as error:
        logger.error("Infrastructure operation failed: %s", error)
        sys.exit(1)
