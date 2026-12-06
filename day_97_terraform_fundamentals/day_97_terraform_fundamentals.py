#!/usr/bin/env python3
"""
Terraform Fundamentals: Infrastructure as Code Workflow Simulator.

Demonstrates:
- Providers and provider configuration
- Variables, validation, and defaults
- Resources and dependency relationships
- Outputs
- Terraform-like execution lifecycle
- State management and drift detection
- Plan, apply, refresh, and destroy operations
- JSON state persistence
- Error handling and dependency ordering

Uses only the Python standard library.
"""

from __future__ import annotations

import json
import logging
import os
import tempfile
import uuid
from dataclasses import dataclass, field, asdict
from enum import Enum
from pathlib import Path
from typing import Any


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s"
)
logger = logging.getLogger("terraform_simulator")


class TerraformError(Exception):
    """Base exception for infrastructure workflow failures."""


class ValidationError(TerraformError):
    pass


class StateError(TerraformError):
    pass


class ResourceNotFoundError(TerraformError):
    pass


class Action(str, Enum):
    CREATE = "create"
    UPDATE = "update"
    DELETE = "delete"
    NO_CHANGE = "no_change"


class RunStatus(str, Enum):
    INITIALIZED = "initialized"
    PLANNED = "planned"
    APPLIED = "applied"
    DESTROYED = "destroyed"
    FAILED = "failed"


@dataclass(frozen=True)
class Variable:
    name: str
    value: Any
    description: str
    validator: Any = field(default=None, compare=False)

    def validate(self) -> None:
        if self.validator and not self.validator(self.value):
            raise ValidationError(
                f"Invalid value for variable '{self.name}': {self.value}"
            )


@dataclass
class Provider:
    name: str
    region: str
    version: str

    def validate(self) -> None:
        if not self.name or not self.region or not self.version:
            raise ValidationError("Provider configuration is incomplete.")


@dataclass
class Resource:
    resource_type: str
    name: str
    attributes: dict[str, Any]
    dependencies: list[str] = field(default_factory=list)

    @property
    def address(self) -> str:
        return f"{self.resource_type}.{self.name}"

    def validate(self) -> None:
        if not self.name or not self.resource_type:
            raise ValidationError("Resource type and name are required.")

        if not isinstance(self.attributes, dict):
            raise ValidationError("Resource attributes must be a dictionary.")

        for dependency in self.dependencies:
            if not isinstance(dependency, str) or not dependency:
                raise ValidationError("Invalid resource dependency.")


@dataclass
class Change:
    address: str
    action: Action
    before: dict[str, Any] | None
    after: dict[str, Any] | None


class TerraformState:
    """Local state representation with atomic JSON persistence."""

    def __init__(self, path: Path):
        self.path = path
        self.resources: dict[str, dict[str, Any]] = {}
        self.lineage = str(uuid.uuid4())
        self.serial = 0
        self.load()

    def load(self) -> None:
        if not self.path.exists():
            return

        try:
            data = json.loads(self.path.read_text(encoding="utf-8"))

            if data.get("format_version") != 1:
                raise StateError("Unsupported state format.")

            resources = data.get("resources")
            if not isinstance(resources, dict):
                raise StateError("Invalid resource state.")

            self.resources = resources
            self.lineage = data["lineage"]
            self.serial = int(data["serial"])

        except (OSError, json.JSONDecodeError, KeyError, TypeError, ValueError) as exc:
            raise StateError(f"Unable to load state: {exc}") from exc

    def save(self) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)

        data = {
            "format_version": 1,
            "lineage": self.lineage,
            "serial": self.serial + 1,
            "resources": self.resources,
        }

        temporary = self.path.with_name(
            f".{self.path.name}.{uuid.uuid4().hex}.tmp"
        )

        try:
            with temporary.open("x", encoding="utf-8") as file:
                json.dump(data, file, indent=2, sort_keys=True)
                file.flush()
                os.fsync(file.fileno())

            os.replace(temporary, self.path)
            self.serial += 1

        except OSError as exc:
            temporary.unlink(missing_ok=True)
            raise StateError(f"Unable to save state: {exc}") from exc

    def get(self, address: str) -> dict[str, Any] | None:
        return self.resources.get(address)


class Infrastructure:
    """Simulated provider-managed infrastructure."""

    def __init__(self):
        self.resources: dict[str, dict[str, Any]] = {}

    def create(self, resource: Resource) -> None:
        if resource.address in self.resources:
            raise TerraformError(
                f"Resource already exists: {resource.address}"
            )

        self.resources[resource.address] = dict(resource.attributes)

    def update(self, resource: Resource) -> None:
        if resource.address not in self.resources:
            raise ResourceNotFoundError(resource.address)

        self.resources[resource.address] = dict(resource.attributes)

    def delete(self, address: str) -> None:
        if address not in self.resources:
            raise ResourceNotFoundError(address)

        del self.resources[address]


class TerraformProject:

    def __init__(
        self,
        provider: Provider,
        variables: list[Variable],
        resources: list[Resource],
        state: TerraformState,
        infrastructure: Infrastructure,
    ):
        self.provider = provider
        self.variables = {v.name: v for v in variables}
        self.resources = {r.address: r for r in resources}
        self.state = state
        self.infrastructure = infrastructure
        self.status = RunStatus.INITIALIZED
        self.outputs: dict[str, Any] = {}

        if len(self.resources) != len(resources):
            raise ValidationError("Duplicate resource addresses.")

        self.validate_configuration()

    def validate_configuration(self) -> None:
        self.provider.validate()

        for variable in self.variables.values():
            variable.validate()

        for resource in self.resources.values():
            resource.validate()

            for dependency in resource.dependencies:
                if dependency not in self.resources:
                    raise ValidationError(
                        f"Unknown dependency {dependency} for {resource.address}"
                    )

        self.dependency_order()

    def dependency_order(self) -> list[str]:
        """Topological ordering detects cycles and missing dependencies."""

        visited: set[str] = set()
        active: set[str] = set()
        result: list[str] = []

        def visit(address: str) -> None:
            if address in active:
                raise ValidationError(
                    f"Circular dependency detected at {address}"
                )

            if address in visited:
                return

            active.add(address)

            for dependency in self.resources[address].dependencies:
                visit(dependency)

            active.remove(address)
            visited.add(address)
            result.append(address)

        for address in self.resources:
            visit(address)

        return result

    def plan(self) -> list[Change]:
        """Compare desired configuration with recorded state."""

        changes: list[Change] = []

        for address in self.dependency_order():
            resource = self.resources[address]
            previous = self.state.get(address)
            desired = resource.attributes

            if previous is None:
                action = Action.CREATE
            elif previous != desired:
                action = Action.UPDATE
            else:
                action = Action.NO_CHANGE

            changes.append(
                Change(address, action, previous, dict(desired))
            )

        for address, previous in self.state.resources.items():
            if address not in self.resources:
                changes.append(
                    Change(address, Action.DELETE, previous, None)
                )

        self.status = RunStatus.PLANNED
        return changes

    def apply(self, changes: list[Change]) -> None:
        """Execute a plan and persist the resulting state."""

        if self.status != RunStatus.PLANNED:
            raise TerraformError("A successful plan is required before apply.")

        original_state = json.loads(json.dumps(self.state.resources))
        original_infrastructure = json.loads(
            json.dumps(self.infrastructure.resources)
        )

        try:
            for change in changes:
                if change.action == Action.CREATE:
                    self.infrastructure.create(self.resources[change.address])
                    self.state.resources[change.address] = dict(change.after)

                elif change.action == Action.UPDATE:
                    self.infrastructure.update(self.resources[change.address])
                    self.state.resources[change.address] = dict(change.after)

                elif change.action == Action.DELETE:
                    self.infrastructure.delete(change.address)
                    self.state.resources.pop(change.address, None)

            self.state.save()
            self.status = RunStatus.APPLIED

        except Exception:
            # Restore the simulator's in-memory snapshot.
            self.state.resources = original_state
            self.infrastructure.resources = original_infrastructure
            self.status = RunStatus.FAILED
            raise

    def refresh(self) -> dict[str, str]:
        """Compare recorded state with actual simulated infrastructure."""

        differences = {}

        for address, recorded in self.state.resources.items():
            actual = self.infrastructure.resources.get(address)

            if actual is None:
                differences[address] = "missing_from_infrastructure"
            elif actual != recorded:
                differences[address] = "attribute_drift"

        return differences

    def calculate_outputs(self) -> dict[str, Any]:
        """Evaluate outputs only from resources recorded in state."""

        outputs = {}

        for address, attributes in self.state.resources.items():
            if address not in self.resources:
                continue

            if "public_ip" in attributes:
                outputs[f"{address}_ip"] = attributes["public_ip"]

            if "name" in attributes:
                outputs[f"{address}_name"] = attributes["name"]

        self.outputs = outputs
        return outputs

    def destroy(self) -> None:
        """Delete managed resources in reverse dependency order."""

        order = self.dependency_order()

        for address in reversed(order):
            if address in self.state.resources:
                self.infrastructure.delete(address)
                del self.state.resources[address]

        self.state.save()
        self.status = RunStatus.DESTROYED


def demonstrate() -> None:
    with tempfile.TemporaryDirectory() as directory:
        state_path = Path(directory) / "terraform.tfstate"

        provider = Provider(
            name="aws",
            region="ap-south-1",
            version="5.80.0"
        )

        variables = [
            Variable(
                "environment",
                "development",
                "Deployment environment",
                lambda value: value in {
                    "development", "staging", "production"
                }
            ),
            Variable(
                "instance_type",
                "t3.micro",
                "Compute instance size",
                lambda value: value in {"t3.micro", "t3.small", "t3.medium"}
            ),
            Variable(
                "instance_count",
                2,
                "Number of compute instances",
                lambda value: isinstance(value, int)
                and not isinstance(value, bool)
                and 1 <= value <= 10
            ),
        ]

        resources = [
            Resource(
                "aws_vpc",
                "main",
                {
                    "name": "development-vpc",
                    "cidr_block": "10.0.0.0/16"
                }
            ),
            Resource(
                "aws_subnet",
                "public",
                {
                    "name": "public-subnet",
                    "cidr_block": "10.0.1.0/24"
                },
                ["aws_vpc.main"]
            ),
            Resource(
                "aws_instance",
                "web",
                {
                    "name": "web-server",
                    "instance_type": variables[1].value,
                    "count": variables[2].value,
                    "public_ip": "203.0.113.10"
                },
                ["aws_subnet.public"]
            ),
        ]

        state = TerraformState(state_path)
        infrastructure = Infrastructure()

        project = TerraformProject(
            provider,
            variables,
            resources,
            state,
            infrastructure
        )

        print("\n=== TERRAFORM INITIALIZATION ===")
        print(f"Provider: {provider.name}")
        print(f"Region: {provider.region}")
        print(f"Status: {project.status.value}")

        print("\n=== VARIABLE VALUES ===")
        for name, variable in project.variables.items():
            print(f"{name} = {variable.value}")

        print("\n=== RESOURCE DEPENDENCY ORDER ===")
        for address in project.dependency_order():
            print(address)

        print("\n=== TERRAFORM PLAN ===")
        changes = project.plan()

        for change in changes:
            print(f"{change.action.value.upper():10} {change.address}")

        print("\n=== TERRAFORM APPLY ===")
        project.apply(changes)
        print(f"Status: {project.status.value}")

        print("\n=== TERRAFORM OUTPUTS ===")
        print(json.dumps(project.calculate_outputs(), indent=2))

        print("\n=== STATE FILE ===")
        print(state_path.read_text(encoding="utf-8"))

        print("\n=== DRIFT DETECTION ===")
        infrastructure.resources["aws_instance.web"]["instance_type"] = (
            "t3.small"
        )
        print(json.dumps(project.refresh(), indent=2))

        print("\n=== UPDATED PLAN ===")
        updated_plan = project.plan()

        for change in updated_plan:
            print(f"{change.action.value.upper():10} {change.address}")

        print("\n=== DESTROY ===")
        project.destroy()
        print(f"Status: {project.status.value}")
        print(f"Remaining resources: {len(state.resources)}")


def run_tests() -> None:
    assert Action.CREATE.value == "create"

    provider = Provider("aws", "ap-south-1", "5.80.0")
    provider.validate()

    valid_variable = Variable(
        "environment",
        "production",
        "Environment",
        lambda value: value in {"development", "production"}
    )
    valid_variable.validate()

    invalid_variable = Variable(
        "instance_count",
        -1,
        "Instance count",
        lambda value: isinstance(value, int) and value > 0
    )

    try:
        invalid_variable.validate()
        raise AssertionError("Invalid variable was accepted.")
    except ValidationError:
        pass

    resources = {
        "aws_vpc.main": Resource(
            "aws_vpc", "main", {}
        ),
        "aws_subnet.public": Resource(
            "aws_subnet", "public", {}, ["aws_vpc.main"]
        ),
    }

    project = TerraformProject(
        provider,
        [],
        list(resources.values()),
        TerraformState(Path(tempfile.gettempdir()) / (
            f"terraform-test-{uuid.uuid4().hex}.json"
        )),
        Infrastructure()
    )

    assert project.dependency_order() == [
        "aws_vpc.main",
        "aws_subnet.public"
    ]

    try:
        TerraformProject(
            provider,
            [],
            [
                Resource("aws_vpc", "a", {}, ["aws_vpc.b"]),
                Resource("aws_vpc", "b", {}, ["aws_vpc.a"]),
            ],
            TerraformState(Path(tempfile.gettempdir()) / (
                f"terraform-cycle-{uuid.uuid4().hex}.json"
            )),
            Infrastructure()
        )
        raise AssertionError("Dependency cycle was accepted.")
    except ValidationError:
        pass

    print("All Python validation tests passed.")


if __name__ == "__main__":
    run_tests()
    demonstrate()
