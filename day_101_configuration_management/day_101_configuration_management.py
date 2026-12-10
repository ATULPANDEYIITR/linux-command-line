#!/usr/bin/env python3
"""
Configuration Management and Server Automation

Implements:
- Server inventory management
- Desired-state configuration
- Configuration validation
- Configuration planning
- Configuration drift detection
- Idempotent configuration application
- Dependency ordering
- Configuration versioning
- Change auditing
- Rollback
- Security and failure handling

Python 3.10+
Standard library only.
"""

from __future__ import annotations

import copy
import hashlib
import json
import logging
import re
import sys
from dataclasses import asdict, dataclass, field
from datetime import datetime, timezone
from enum import Enum
from pathlib import Path
from typing import Any


logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(message)s"
)
logger = logging.getLogger("configuration-management")


class ConfigurationError(Exception):
    """Base exception for configuration management."""


class ValidationError(ConfigurationError):
    """Raised when configuration data is invalid."""


class ApplicationError(ConfigurationError):
    """Raised when configuration application fails."""


class ResourceType(str, Enum):
    PACKAGE = "package"
    SERVICE = "service"
    FILE = "file"
    FIREWALL = "firewall"
    USER = "user"
    SYSTEM = "system"


class Operation(str, Enum):
    CREATE = "create"
    UPDATE = "update"
    DELETE = "delete"
    NO_CHANGE = "no_change"


class ChangeStatus(str, Enum):
    PLANNED = "planned"
    APPLIED = "applied"
    FAILED = "failed"
    ROLLED_BACK = "rolled_back"


@dataclass(frozen=True)
class Resource:
    name: str
    resource_type: ResourceType
    desired_state: dict[str, Any]
    dependencies: tuple[str, ...] = ()

    def __post_init__(self) -> None:
        if not re.fullmatch(r"[a-zA-Z0-9_.-]{1,100}", self.name):
            raise ValidationError(f"Invalid resource name: {self.name}")

        if not isinstance(self.desired_state, dict):
            raise ValidationError("Desired state must be a dictionary")

        if self.name in self.dependencies:
            raise ValidationError("A resource cannot depend on itself")


@dataclass
class Server:
    server_id: str
    hostname: str
    environment: str
    operating_system: str
    resources: dict[str, dict[str, Any]] = field(default_factory=dict)
    configuration_version: int = 0
    maintenance_mode: bool = False


@dataclass
class Change:
    resource_name: str
    operation: Operation
    previous_state: dict[str, Any] | None
    desired_state: dict[str, Any] | None
    status: ChangeStatus = ChangeStatus.PLANNED


@dataclass
class AuditEvent:
    timestamp: str
    server_id: str
    actor: str
    action: str
    details: dict[str, Any]


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def canonical_json(value: Any) -> str:
    return json.dumps(
        value,
        sort_keys=True,
        separators=(",", ":"),
        default=str
    )


def fingerprint(value: Any) -> str:
    return hashlib.sha256(
        canonical_json(value).encode("utf-8")
    ).hexdigest()


class ConfigurationValidator:
    """Validates resource-specific configuration requirements."""

    ALLOWED_SERVICES = {
        "nginx", "postgresql", "ssh", "docker", "redis"
    }

    @staticmethod
    def validate(resource: Resource) -> None:
        state = resource.desired_state
        kind = resource.resource_type

        if kind == ResourceType.PACKAGE:
            package = state.get("name")
            version = state.get("version")

            if not package or not isinstance(package, str):
                raise ValidationError("Package name is required")

            if version is not None and not isinstance(version, str):
                raise ValidationError("Package version must be a string")

            if state.get("installed") not in (True, False):
                raise ValidationError("Package installed must be boolean")

        elif kind == ResourceType.SERVICE:
            if state.get("name") not in ConfigurationValidator.ALLOWED_SERVICES:
                raise ValidationError("Service is not allowlisted")

            if state.get("enabled") not in (True, False):
                raise ValidationError("Service enabled must be boolean")

            if state.get("running") not in (True, False):
                raise ValidationError("Service running must be boolean")

        elif kind == ResourceType.FILE:
            path = state.get("path")
            content = state.get("content")

            if not isinstance(path, str) or not path.startswith("/etc/"):
                raise ValidationError("Configuration files must be under /etc/")

            if ".." in Path(path).parts:
                raise ValidationError("Path traversal is not allowed")

            if not isinstance(content, str):
                raise ValidationError("File content must be a string")

            mode = state.get("mode", "0644")

            if not re.fullmatch(r"0[0-7]{3}", mode):
                raise ValidationError("Invalid file permission mode")

            if mode in {"0777", "0666"}:
                raise ValidationError("Insecure file permissions rejected")

        elif kind == ResourceType.FIREWALL:
            port = state.get("port")
            protocol = state.get("protocol")
            allowed = state.get("allowed")

            if not isinstance(port, int) or not 1 <= port <= 65535:
                raise ValidationError("Invalid firewall port")

            if protocol not in {"tcp", "udp"}:
                raise ValidationError("Unsupported firewall protocol")

            if not isinstance(allowed, bool):
                raise ValidationError("Firewall allowed must be boolean")

        elif kind == ResourceType.USER:
            username = state.get("username")

            if not isinstance(username, str):
                raise ValidationError("Username is required")

            if not re.fullmatch(r"[a-z_][a-z0-9_-]{0,31}", username):
                raise ValidationError("Invalid username")

            if state.get("sudo", False) and state.get("approved") is not True:
                raise ValidationError("Privileged user requires approval")

        elif kind == ResourceType.SYSTEM:
            if "timezone" in state:
                if not isinstance(state["timezone"], str):
                    raise ValidationError("Timezone must be a string")


class ConfigurationManager:
    """
    In-memory configuration management engine.

    Production integrations should replace the simulated resource
    operations with authenticated SSH, APIs, or configuration agents.
    """

    def __init__(self, audit_path: str = "configuration_audit.jsonl"):
        self.servers: dict[str, Server] = {}
        self.desired: dict[str, Resource] = {}
        self.audit_path = Path(audit_path)
        self.history: dict[str, list[dict[str, Any]]] = {}

    def register_server(self, server: Server) -> None:
        if server.server_id in self.servers:
            raise ConfigurationError("Server already registered")

        if not server.server_id or not server.hostname:
            raise ValidationError("Server identity is required")

        self.servers[server.server_id] = server
        self.history[server.server_id] = []

    def define_resource(self, resource: Resource) -> None:
        ConfigurationValidator.validate(resource)
        self.desired[resource.name] = resource

    def ordered_resources(self) -> list[Resource]:
        """Topologically sort resources and detect dependency cycles."""

        result: list[Resource] = []
        temporary: set[str] = set()
        permanent: set[str] = set()

        def visit(name: str) -> None:
            if name in permanent:
                return

            if name in temporary:
                raise ValidationError(
                    f"Dependency cycle detected at {name}"
                )

            if name not in self.desired:
                raise ValidationError(
                    f"Unknown dependency: {name}"
                )

            temporary.add(name)
            resource = self.desired[name]

            for dependency in resource.dependencies:
                visit(dependency)

            temporary.remove(name)
            permanent.add(name)
            result.append(resource)

        for name in sorted(self.desired):
            visit(name)

        return result

    def plan(self, server_id: str) -> list[Change]:
        server = self._get_server(server_id)
        changes: list[Change] = []

        for resource in self.ordered_resources():
            previous = server.resources.get(resource.name)
            desired = copy.deepcopy(resource.desired_state)

            if previous is None:
                operation = Operation.CREATE
            elif previous != desired:
                operation = Operation.UPDATE
            else:
                operation = Operation.NO_CHANGE

            changes.append(
                Change(
                    resource_name=resource.name,
                    operation=operation,
                    previous_state=copy.deepcopy(previous),
                    desired_state=desired
                )
            )

        return changes

    def apply(
        self,
        server_id: str,
        actor: str,
        dry_run: bool = False
    ) -> list[Change]:
        server = self._get_server(server_id)

        if server.maintenance_mode:
            raise ApplicationError("Server is in maintenance mode")

        if not actor or len(actor) > 100:
            raise ValidationError("Invalid actor identity")

        changes = self.plan(server_id)
        actionable = [
            change for change in changes
            if change.operation != Operation.NO_CHANGE
        ]

        if dry_run:
            return changes

        original_state = copy.deepcopy(server.resources)
        original_version = server.configuration_version

        try:
            for change in actionable:
                resource = self.desired[change.resource_name]

                ConfigurationValidator.validate(resource)

                # Simulated resource application.
                # Actual infrastructure changes require an external adapter.
                if change.operation in {
                    Operation.CREATE, Operation.UPDATE
                }:
                    server.resources[change.resource_name] = copy.deepcopy(
                        change.desired_state
                    )

                elif change.operation == Operation.DELETE:
                    server.resources.pop(change.resource_name, None)

                change.status = ChangeStatus.APPLIED

            if actionable:
                server.configuration_version += 1

            self.history[server_id].append(
                copy.deepcopy(original_state)
            )

            for change in actionable:
                self._audit(
                    server_id,
                    actor,
                    "configuration_applied",
                    {
                        "resource": change.resource_name,
                        "operation": change.operation.value
                    }
                )

            return changes

        except Exception as exc:
            # Restore the complete in-memory state on failure.
            server.resources = original_state
            server.configuration_version = original_version

            for change in actionable:
                if change.status == ChangeStatus.APPLIED:
                    change.status = ChangeStatus.ROLLED_BACK

            self._audit(
                server_id,
                actor,
                "configuration_failed",
                {"error": str(exc)}
            )

            raise ApplicationError(
                "Configuration transaction failed and was restored"
            ) from exc

    def detect_drift(self, server_id: str) -> dict[str, Any]:
        server = self._get_server(server_id)
        expected = {
            name: resource.desired_state
            for name, resource in self.desired.items()
        }

        actual = server.resources

        missing = sorted(set(expected) - set(actual))
        unexpected = sorted(set(actual) - set(expected))

        modified = sorted(
            name for name in set(expected) & set(actual)
            if fingerprint(expected[name]) != fingerprint(actual[name])
        )

        return {
            "server_id": server_id,
            "missing": missing,
            "unexpected": unexpected,
            "modified": modified,
            "drift_detected": bool(missing or unexpected or modified)
        }

    def rollback(self, server_id: str, actor: str) -> None:
        server = self._get_server(server_id)

        if not self.history[server_id]:
            raise ApplicationError("No rollback snapshot available")

        previous = self.history[server_id].pop()

        server.resources = copy.deepcopy(previous)
        server.configuration_version += 1

        self._audit(
            server_id,
            actor,
            "configuration_rollback",
            {"version": server.configuration_version}
        )

    def export_state(self, server_id: str, output: str) -> None:
        server = self._get_server(server_id)

        data = {
            "server_id": server.server_id,
            "hostname": server.hostname,
            "environment": server.environment,
            "operating_system": server.operating_system,
            "configuration_version": server.configuration_version,
            "resources": server.resources
        }

        Path(output).write_text(
            json.dumps(data, indent=2),
            encoding="utf-8"
        )

    def _get_server(self, server_id: str) -> Server:
        if server_id not in self.servers:
            raise ConfigurationError("Unknown server")

        return self.servers[server_id]

    def _audit(
        self,
        server_id: str,
        actor: str,
        action: str,
        details: dict[str, Any]
    ) -> None:
        event = AuditEvent(
            timestamp=utc_now(),
            server_id=server_id,
            actor=actor,
            action=action,
            details=details
        )

        with self.audit_path.open("a", encoding="utf-8") as file:
            file.write(json.dumps(asdict(event)) + "\n")


def demonstration() -> None:
    manager = ConfigurationManager()

    server = Server(
        server_id="SRV-001",
        hostname="web-01.internal",
        environment="production",
        operating_system="Ubuntu 24.04"
    )

    manager.register_server(server)

    manager.define_resource(
        Resource(
            name="nginx-package",
            resource_type=ResourceType.PACKAGE,
            desired_state={
                "name": "nginx",
                "version": "1.24",
                "installed": True
            }
        )
    )

    manager.define_resource(
        Resource(
            name="nginx-service",
            resource_type=ResourceType.SERVICE,
            desired_state={
                "name": "nginx",
                "enabled": True,
                "running": True
            },
            dependencies=("nginx-package",)
        )
    )

    manager.define_resource(
        Resource(
            name="nginx-config",
            resource_type=ResourceType.FILE,
            desired_state={
                "path": "/etc/nginx/nginx.conf",
                "content": "worker_processes auto;",
                "mode": "0644"
            },
            dependencies=("nginx-package",)
        )
    )

    manager.define_resource(
        Resource(
            name="ssh-firewall",
            resource_type=ResourceType.FIREWALL,
            desired_state={
                "port": 22,
                "protocol": "tcp",
                "allowed": True
            }
        )
    )

    print("\n1. Configuration plan")
    for change in manager.plan("SRV-001"):
        print(change.resource_name, change.operation.value)

    print("\n2. Applying configuration")
    manager.apply("SRV-001", actor="configuration-admin")

    print("Applied version:", server.configuration_version)

    print("\n3. Idempotency verification")
    second_run = manager.apply("SRV-001", actor="configuration-admin")
    print(
        "Changes required:",
        sum(c.operation != Operation.NO_CHANGE for c in second_run)
    )

    print("\n4. Drift detection")
    server.resources["nginx-service"]["running"] = False
    print(json.dumps(manager.detect_drift("SRV-001"), indent=2))

    print("\n5. Configuration correction")
    manager.apply("SRV-001", actor="configuration-admin")
    print(manager.detect_drift("SRV-001"))

    print("\n6. Rollback")
    manager.rollback("SRV-001", actor="configuration-admin")
    print("Current version:", server.configuration_version)

    print("\n7. Configuration fingerprint")
    print(fingerprint(server.resources))


if __name__ == "__main__":
    try:
        demonstration()
    except (ConfigurationError, OSError) as error:
        logger.error("Execution failed: %s", error)
        sys.exit(1)
