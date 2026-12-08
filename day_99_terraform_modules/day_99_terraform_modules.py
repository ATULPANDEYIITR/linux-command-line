from __future__ import annotations

from dataclasses import dataclass, field
from enum import Enum
from typing import Any
from collections import defaultdict, deque
import json
import re


class ModuleError(Exception):
    """Base exception for infrastructure module errors."""


class ValidationError(ModuleError):
    pass


class DependencyError(ModuleError):
    pass


class VersionError(ModuleError):
    pass


class DeploymentError(ModuleError):
    pass


class ResourceAction(Enum):
    CREATE = "create"
    UPDATE = "update"
    REPLACE = "replace"
    DELETE = "delete"
    NO_CHANGE = "no_change"


@dataclass(frozen=True)
class Variable:
    name: str
    value_type: str
    description: str
    required: bool = True
    default: Any = None
    sensitive: bool = False
    allowed_values: tuple = ()

    def validate(self, value: Any) -> None:
        if value is None:
            if self.required and self.default is None:
                raise ValidationError(f"Required variable '{self.name}' is missing.")
            return

        validators = {
            "string": lambda x: isinstance(x, str),
            "integer": lambda x: isinstance(x, int) and not isinstance(x, bool),
            "boolean": lambda x: isinstance(x, bool),
            "number": lambda x: isinstance(x, (int, float)) and not isinstance(x, bool),
            "list": lambda x: isinstance(x, list),
            "map": lambda x: isinstance(x, dict),
        }

        validator = validators.get(self.value_type)
        if validator is None:
            raise ValidationError(f"Unsupported type: {self.value_type}")

        if not validator(value):
            raise ValidationError(
                f"Variable '{self.name}' must have type {self.value_type}."
            )

        if self.allowed_values and value not in self.allowed_values:
            raise ValidationError(
                f"Variable '{self.name}' has an unsupported value."
            )

        if isinstance(value, str) and not value.strip():
            raise ValidationError(f"Variable '{self.name}' cannot be empty.")


@dataclass(frozen=True)
class Output:
    name: str
    description: str
    sensitive: bool = False


@dataclass
class Resource:
    name: str
    resource_type: str
    configuration: dict[str, Any]
    immutable_fields: tuple[str, ...] = ()


@dataclass
class Module:
    name: str
    version: str
    description: str
    variables: dict[str, Variable] = field(default_factory=dict)
    outputs: dict[str, Output] = field(default_factory=dict)
    resources: dict[str, Resource] = field(default_factory=dict)
    dependencies: list[str] = field(default_factory=list)

    def validate(self, supplied: dict[str, Any]) -> dict[str, Any]:
        validated = {}

        unknown = set(supplied) - set(self.variables)
        if unknown:
            raise ValidationError(
                f"Unknown variables in {self.name}: {sorted(unknown)}"
            )

        for name, variable in self.variables.items():
            value = supplied.get(name, variable.default)
            variable.validate(value)
            validated[name] = value

        return validated


@dataclass
class ModuleInstance:
    instance_name: str
    module_name: str
    inputs: dict[str, Any]


@dataclass
class PlannedChange:
    resource_address: str
    action: ResourceAction
    before: dict[str, Any] | None
    after: dict[str, Any] | None
    reason: str


class VersionConstraint:
    VERSION_PATTERN = re.compile(r"^(\d+)\.(\d+)\.(\d+)$")

    @classmethod
    def parse(cls, version: str) -> tuple[int, int, int]:
        match = cls.VERSION_PATTERN.fullmatch(version)
        if not match:
            raise VersionError(f"Invalid semantic version: {version}")
        return tuple(map(int, match.groups()))

    @classmethod
    def satisfies(cls, version: str, constraint: str) -> bool:
        actual = cls.parse(version)

        if constraint.startswith("~>"):
            requested = cls.parse(constraint[2:].strip())
            return (
                actual >= requested
                and actual[0] == requested[0]
                and actual[1] == requested[1]
            )

        if constraint.startswith(">="):
            return actual >= cls.parse(constraint[2:].strip())

        if constraint.startswith("="):
            return actual == cls.parse(constraint[1:].strip())

        raise VersionError(f"Unsupported constraint: {constraint}")


class ModuleRegistry:
    def __init__(self):
        self.modules: dict[str, Module] = {}

    def register(self, module: Module) -> None:
        if module.name in self.modules:
            raise ValidationError(f"Module '{module.name}' already exists.")

        VersionConstraint.parse(module.version)
        self.modules[module.name] = module

    def get(self, name: str) -> Module:
        try:
            return self.modules[name]
        except KeyError:
            raise ModuleError(f"Module '{name}' does not exist.") from None


class InfrastructureProject:
    def __init__(self, registry: ModuleRegistry):
        self.registry = registry
        self.instances: dict[str, ModuleInstance] = {}
        self.previous_state: dict[str, dict[str, Any]] = {}

    def add_module(
        self,
        instance_name: str,
        module_name: str,
        inputs: dict[str, Any],
    ) -> None:
        if instance_name in self.instances:
            raise ValidationError(
                f"Instance '{instance_name}' already exists."
            )

        self.instances[instance_name] = ModuleInstance(
            instance_name, module_name, inputs
        )

    def dependency_order(self) -> list[str]:
        graph = defaultdict(list)
        indegree = {name: 0 for name in self.instances}

        for name, instance in self.instances.items():
            module = self.registry.get(instance.module_name)

            for dependency in module.dependencies:
                if dependency not in self.instances:
                    raise DependencyError(
                        f"Instance '{name}' requires missing instance "
                        f"'{dependency}'."
                    )

                graph[dependency].append(name)
                indegree[name] += 1

        queue = deque(
            sorted(name for name, degree in indegree.items() if degree == 0)
        )
        result = []

        while queue:
            current = queue.popleft()
            result.append(current)

            for dependent in sorted(graph[current]):
                indegree[dependent] -= 1
                if indegree[dependent] == 0:
                    queue.append(dependent)

        if len(result) != len(self.instances):
            raise DependencyError("Circular module dependency detected.")

        return result

    def render(self) -> dict[str, dict[str, Any]]:
        rendered = {}

        for instance_name in self.dependency_order():
            instance = self.instances[instance_name]
            module = self.registry.get(instance.module_name)
            variables = module.validate(instance.inputs)

            for resource_name, resource in module.resources.items():
                address = f"{instance_name}.{resource_name}"

                if address in rendered:
                    raise ValidationError(
                        f"Duplicate resource address: {address}"
                    )

                rendered[address] = {
                    "type": resource.resource_type,
                    "configuration": {
                        **resource.configuration,
                        "module_inputs": variables,
                    },
                    "immutable_fields": resource.immutable_fields,
                }

        return rendered

    def plan(self) -> list[PlannedChange]:
        desired = self.render()
        changes = []

        for address, target in desired.items():
            before = self.previous_state.get(address)

            if before is None:
                action = ResourceAction.CREATE
                reason = "Resource does not exist in current state."

            elif before == target:
                action = ResourceAction.NO_CHANGE
                reason = "Configuration matches current state."

            else:
                immutable = target["immutable_fields"]
                replacement = any(
                    before.get("configuration", {}).get(field)
                    != target["configuration"].get(field)
                    for field in immutable
                )

                action = (
                    ResourceAction.REPLACE
                    if replacement
                    else ResourceAction.UPDATE
                )
                reason = (
                    "An immutable field changed."
                    if replacement
                    else "Mutable configuration changed."
                )

            changes.append(
                PlannedChange(address, action, before, target, reason)
            )

        for address, before in self.previous_state.items():
            if address not in desired:
                changes.append(
                    PlannedChange(
                        address,
                        ResourceAction.DELETE,
                        before,
                        None,
                        "Resource is no longer declared."
                    )
                )

        return changes

    def apply(self, approved: bool = False) -> list[PlannedChange]:
        if not approved:
            raise DeploymentError(
                "Applying infrastructure changes requires explicit approval."
            )

        changes = self.plan()
        desired = self.render()

        # State changes only after the complete plan has been validated.
        self.previous_state = desired
        return changes

    def show_outputs(self) -> dict[str, dict[str, Any]]:
        outputs = {}

        for instance_name, instance in self.instances.items():
            module = self.registry.get(instance.module_name)
            outputs[instance_name] = {
                name: (
                    "[REDACTED]"
                    if output.sensitive
                    else output.description
                )
                for name, output in module.outputs.items()
            }

        return outputs


def build_example() -> InfrastructureProject:
    registry = ModuleRegistry()

    network = Module(
        name="network",
        version="1.2.0",
        description="Reusable network infrastructure.",
        variables={
            "cidr": Variable(
                "cidr", "string", "Network CIDR."
            ),
            "environment": Variable(
                "environment",
                "string",
                "Deployment environment.",
                allowed_values=("dev", "staging", "production"),
            ),
        },
        outputs={
            "network_id": Output(
                "network_id", "Generated network identifier."
            ),
        },
        resources={
            "vpc": Resource(
                "vpc",
                "aws_vpc",
                {"enable_dns_support": True},
                ("cidr_block",),
            ),
        },
    )

    compute = Module(
        name="compute",
        version="2.1.0",
        description="Reusable compute infrastructure.",
        dependencies=["network"],
        variables={
            "instance_type": Variable(
                "instance_type",
                "string",
                "Compute instance size.",
                allowed_values=("t3.micro", "t3.small", "t3.medium"),
            ),
            "instance_count": Variable(
                "instance_count",
                "integer",
                "Number of instances.",
                default=1,
                required=False,
            ),
        },
        outputs={
            "instance_ids": Output(
                "instance_ids", "Compute instance identifiers."
            ),
            "admin_password": Output(
                "admin_password",
                "Sensitive administration credential.",
                sensitive=True,
            ),
        },
        resources={
            "server": Resource(
                "server",
                "aws_instance",
                {"monitoring": True},
                ("ami",),
            ),
        },
    )

    registry.register(network)
    registry.register(compute)

    project = InfrastructureProject(registry)

    project.add_module(
        "production_network",
        "network",
        {"cidr": "10.0.0.0/16", "environment": "production"},
    )

    project.add_module(
        "production_compute",
        "compute",
        {"instance_type": "t3.small", "instance_count": 2},
    )

    return project


def main() -> None:
    project = build_example()

    print("MODULE DEPENDENCY ORDER")
    print(project.dependency_order())

    print("\nINFRASTRUCTURE PLAN")
    for change in project.plan():
        print(
            change.resource_address,
            change.action.value,
            change.reason,
        )

    print("\nMODULE OUTPUT DEFINITIONS")
    print(json.dumps(project.show_outputs(), indent=2))

    print("\nAPPLYING APPROVED PLAN")
    changes = project.apply(approved=True)

    for change in changes:
        print(f"{change.resource_address}: {change.action.value}")

    print("\nSECOND PLAN")
    for change in project.plan():
        print(f"{change.resource_address}: {change.action.value}")

    print("\nVERSION CONSTRAINT")
    print(
        VersionConstraint.satisfies("1.2.5", "~> 1.2.0")
    )

    print("\nVALIDATION TESTS")
    assert VersionConstraint.satisfies("1.2.5", "~> 1.2.0")
    assert not VersionConstraint.satisfies("1.3.0", "~> 1.2.0")

    try:
        project.registry.get("missing")
    except ModuleError as error:
        print("Expected failure:", error)

    print("\nAll demonstrations completed.")


if __name__ == "__main__":
    main()
