#!/usr/bin/env python3
"""
ConfigMaps and Secrets Management
==================================
A self-contained configuration management simulator.

Features:
- Application configuration management
- ConfigMap and Secret separation
- Environment-specific configuration
- Environment variable overrides
- Secret masking and redaction
- Versioning and immutable configurations
- Validation and configuration merging
- Deployment configuration snapshots
- Configuration reload and rollback
- Audit events
- File-based configuration loading
- Automated assertions
"""

from __future__ import annotations

import json
import os
import re
import hashlib
import logging
from copy import deepcopy
from dataclasses import dataclass, field
from datetime import datetime, timezone
from enum import Enum
from pathlib import Path
from typing import Any


logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(message)s"
)

logger = logging.getLogger("configuration-manager")


class ConfigurationError(Exception):
    """Base exception for configuration failures."""


class ValidationError(ConfigurationError):
    """Raised when configuration validation fails."""


class ResourceNotFoundError(ConfigurationError):
    """Raised when a requested configuration resource is missing."""


class ImmutableResourceError(ConfigurationError):
    """Raised when an immutable resource is modified."""


class ResourceType(Enum):
    CONFIG_MAP = "ConfigMap"
    SECRET = "Secret"


class Environment(Enum):
    DEVELOPMENT = "development"
    TESTING = "testing"
    STAGING = "staging"
    PRODUCTION = "production"


@dataclass
class AuditEvent:
    timestamp: str
    action: str
    resource_name: str
    resource_type: str
    actor: str
    details: str


@dataclass
class ConfigurationResource:
    name: str
    resource_type: ResourceType
    data: dict[str, str]
    namespace: str = "default"
    immutable: bool = False
    version: int = 1
    created_at: str = field(
        default_factory=lambda: datetime.now(
            timezone.utc
        ).isoformat()
    )

    def __post_init__(self):
        validate_name(self.name)
        validate_name(self.namespace)

        if not isinstance(self.data, dict):
            raise ValidationError("Resource data must be a dictionary.")

        for key, value in self.data.items():
            if not isinstance(key, str) or not key:
                raise ValidationError("Configuration keys must be nonempty strings.")

            if not isinstance(value, str):
                raise ValidationError(
                    f"Value for {key} must be a string."
                )

            if "\x00" in value:
                raise ValidationError("Null characters are not allowed.")

        self.data = deepcopy(self.data)

    @property
    def resource_id(self) -> str:
        return f"{self.namespace}/{self.resource_type.value}/{self.name}"

    def public_data(self) -> dict[str, str]:
        if self.resource_type == ResourceType.SECRET:
            return {
                key: "[REDACTED]"
                for key in self.data
            }

        return deepcopy(self.data)

    def checksum(self) -> str:
        content = json.dumps(
            self.data,
            sort_keys=True,
            separators=(",", ":")
        )
        return hashlib.sha256(
            content.encode("utf-8")
        ).hexdigest()


def validate_name(name: str) -> None:
    if not isinstance(name, str):
        raise ValidationError("Names must be strings.")

    if not re.fullmatch(
        r"[a-z0-9](?:[a-z0-9.-]{0,251}[a-z0-9])?",
        name
    ):
        raise ValidationError(f"Invalid resource name: {name}")


def validate_application_config(config: dict[str, str]) -> None:
    required = {
        "APP_NAME",
        "APP_PORT",
        "LOG_LEVEL",
        "DATABASE_HOST"
    }

    missing = required - config.keys()

    if missing:
        raise ValidationError(
            f"Missing configuration keys: {sorted(missing)}"
        )

    try:
        port = int(config["APP_PORT"])
    except ValueError as exc:
        raise ValidationError("APP_PORT must be an integer.") from exc

    if not 1 <= port <= 65535:
        raise ValidationError("APP_PORT must be between 1 and 65535.")

    if config["LOG_LEVEL"] not in {
        "DEBUG", "INFO", "WARNING", "ERROR", "CRITICAL"
    }:
        raise ValidationError("Invalid LOG_LEVEL.")

    if not config["DATABASE_HOST"].strip():
        raise ValidationError("DATABASE_HOST cannot be empty.")


class ConfigurationManager:

    def __init__(self):
        self.resources: dict[str, ConfigurationResource] = {}
        self.history: dict[str, list[ConfigurationResource]] = {}
        self.audit_log: list[AuditEvent] = []

    def _audit(
        self,
        action: str,
        resource: ConfigurationResource,
        actor: str,
        details: str
    ) -> None:
        self.audit_log.append(
            AuditEvent(
                timestamp=datetime.now(timezone.utc).isoformat(),
                action=action,
                resource_name=resource.name,
                resource_type=resource.resource_type.value,
                actor=actor,
                details=details
            )
        )

    def create(
        self,
        resource: ConfigurationResource,
        actor: str = "system"
    ) -> ConfigurationResource:

        if resource.resource_id in self.resources:
            raise ConfigurationError(
                f"Resource already exists: {resource.resource_id}"
            )

        self.resources[resource.resource_id] = deepcopy(resource)
        self.history[resource.resource_id] = [
            deepcopy(resource)
        ]

        self._audit(
            "CREATE",
            resource,
            actor,
            f"Created version {resource.version}"
        )

        return deepcopy(resource)

    def get(
        self,
        name: str,
        resource_type: ResourceType,
        namespace: str = "default"
    ) -> ConfigurationResource:

        resource_id = (
            f"{namespace}/{resource_type.value}/{name}"
        )

        resource = self.resources.get(resource_id)

        if resource is None:
            raise ResourceNotFoundError(resource_id)

        return deepcopy(resource)

    def update(
        self,
        name: str,
        resource_type: ResourceType,
        new_data: dict[str, str],
        namespace: str = "default",
        actor: str = "system"
    ) -> ConfigurationResource:

        resource = self.get(name, resource_type, namespace)

        if resource.immutable:
            raise ImmutableResourceError(
                f"{resource.resource_id} is immutable."
            )

        replacement = ConfigurationResource(
            name=resource.name,
            resource_type=resource.resource_type,
            data=new_data,
            namespace=resource.namespace,
            immutable=False,
            version=resource.version + 1
        )

        self.resources[resource.resource_id] = replacement

        self.history[resource.resource_id].append(
            deepcopy(replacement)
        )

        self._audit(
            "UPDATE",
            replacement,
            actor,
            f"Updated to version {replacement.version}"
        )

        return deepcopy(replacement)

    def rollback(
        self,
        name: str,
        resource_type: ResourceType,
        target_version: int,
        namespace: str = "default",
        actor: str = "system"
    ) -> ConfigurationResource:

        resource_id = (
            f"{namespace}/{resource_type.value}/{name}"
        )

        current = self.get(name, resource_type, namespace)

        if current.immutable:
            raise ImmutableResourceError(resource_id)

        versions = self.history.get(resource_id, [])

        previous = next(
            (
                item for item in versions
                if item.version == target_version
            ),
            None
        )

        if previous is None:
            raise ResourceNotFoundError(
                f"Version {target_version} not found."
            )

        replacement = ConfigurationResource(
            name=current.name,
            resource_type=current.resource_type,
            data=previous.data,
            namespace=current.namespace,
            version=current.version + 1
        )

        self.resources[resource_id] = replacement
        self.history[resource_id].append(
            deepcopy(replacement)
        )

        self._audit(
            "ROLLBACK",
            replacement,
            actor,
            f"Restored data from version {target_version}"
        )

        return deepcopy(replacement)

    def delete(
        self,
        name: str,
        resource_type: ResourceType,
        namespace: str = "default",
        actor: str = "system"
    ) -> None:

        resource = self.get(name, resource_type, namespace)

        if resource.immutable:
            raise ImmutableResourceError(
                "Immutable resources cannot be deleted in this simulator."
            )

        del self.resources[resource.resource_id]

        self._audit(
            "DELETE",
            resource,
            actor,
            "Resource deleted"
        )

    def list_resources(self) -> list[dict[str, Any]]:
        return [
            {
                "name": resource.name,
                "type": resource.resource_type.value,
                "namespace": resource.namespace,
                "version": resource.version,
                "immutable": resource.immutable,
                "data": resource.public_data()
            }
            for resource in self.resources.values()
        ]


class ApplicationConfiguration:

    def __init__(self, manager: ConfigurationManager):
        self.manager = manager

    def resolve(
        self,
        config_map_name: str,
        secret_name: str,
        namespace: str = "default",
        environment: Environment = Environment.DEVELOPMENT,
        environment_overrides: dict[str, str] | None = None
    ) -> dict[str, str]:

        config_map = self.manager.get(
            config_map_name,
            ResourceType.CONFIG_MAP,
            namespace
        )

        secret = self.manager.get(
            secret_name,
            ResourceType.SECRET,
            namespace
        )

        if config_map.namespace != secret.namespace:
            raise ValidationError(
                "ConfigMap and Secret namespaces must match."
            )

        if set(config_map.data) & set(secret.data):
            raise ValidationError(
                "Duplicate keys across ConfigMap and Secret."
            )

        resolved = {
            **config_map.data,
            **secret.data
        }

        resolved["APP_ENV"] = environment.value

        # Explicit environment overrides have the highest precedence.
        if environment_overrides:
            for key, value in environment_overrides.items():
                if not isinstance(value, str):
                    raise ValidationError(
                        f"Override {key} must be a string."
                    )
                resolved[key] = value

        validate_application_config(resolved)

        return resolved

    @staticmethod
    def redact(config: dict[str, str]) -> dict[str, str]:
        sensitive_terms = (
            "PASSWORD",
            "SECRET",
            "TOKEN",
            "API_KEY",
            "PRIVATE_KEY",
            "CREDENTIAL"
        )

        return {
            key: (
                "[REDACTED]"
                if any(
                    term in key.upper()
                    for term in sensitive_terms
                )
                else value
            )
            for key, value in config.items()
        }


class EnvironmentLoader:

    @staticmethod
    def from_environment(
        prefix: str = "APP_"
    ) -> dict[str, str]:

        return {
            key: value
            for key, value in os.environ.items()
            if key.startswith(prefix)
        }

    @staticmethod
    def load_json(path: str) -> dict[str, str]:
        file_path = Path(path)

        if not file_path.is_file():
            raise ResourceNotFoundError(
                f"Configuration file not found: {path}"
            )

        if file_path.stat().st_size > 1_000_000:
            raise ValidationError("Configuration file is too large.")

        with file_path.open("r", encoding="utf-8") as file:
            content = json.load(file)

        if not isinstance(content, dict):
            raise ValidationError(
                "JSON configuration must be an object."
            )

        return {
            str(key): str(value)
            for key, value in content.items()
        }


def run_demo() -> None:

    manager = ConfigurationManager()

    print("\nCONFIGURATION MANAGEMENT DEMONSTRATION")
    print("=" * 55)

    config_map = ConfigurationResource(
        name="application-config",
        resource_type=ResourceType.CONFIG_MAP,
        namespace="production",
        data={
            "APP_NAME": "payment-service",
            "APP_PORT": "8080",
            "LOG_LEVEL": "INFO",
            "DATABASE_HOST": "postgres.internal",
            "CACHE_HOST": "redis.internal"
        }
    )

    secret = ConfigurationResource(
        name="application-secrets",
        resource_type=ResourceType.SECRET,
        namespace="production",
        data={
            "DATABASE_USERNAME": "payment_user",
            "DATABASE_PASSWORD": "StrongExamplePassword",
            "API_TOKEN": "example-token-value"
        }
    )

    manager.create(config_map, actor="deployment-admin")
    manager.create(secret, actor="security-admin")

    application = ApplicationConfiguration(manager)

    resolved = application.resolve(
        config_map_name="application-config",
        secret_name="application-secrets",
        namespace="production",
        environment=Environment.PRODUCTION,
        environment_overrides={
            "APP_PORT": "8081"
        }
    )

    print("\nResolved application configuration:")
    print(json.dumps(
        application.redact(resolved),
        indent=4
    ))

    print("\nSecret retrieval:")
    retrieved_secret = manager.get(
        "application-secrets",
        ResourceType.SECRET,
        "production"
    )

    print(retrieved_secret.public_data())

    print("\nConfiguration versioning:")

    manager.update(
        "application-config",
        ResourceType.CONFIG_MAP,
        {
            **config_map.data,
            "LOG_LEVEL": "WARNING"
        },
        namespace="production",
        actor="deployment-admin"
    )

    updated = manager.get(
        "application-config",
        ResourceType.CONFIG_MAP,
        "production"
    )

    print(f"Current version: {updated.version}")

    manager.rollback(
        "application-config",
        ResourceType.CONFIG_MAP,
        target_version=1,
        namespace="production",
        actor="deployment-admin"
    )

    rolled_back = manager.get(
        "application-config",
        ResourceType.CONFIG_MAP,
        "production"
    )

    print(f"Rollback version: {rolled_back.version}")
    print(f"Restored log level: {rolled_back.data['LOG_LEVEL']}")

    print("\nResource inventory:")

    for resource in manager.list_resources():
        print(json.dumps(resource, indent=2))

    print("\nAudit history:")

    for event in manager.audit_log:
        print(
            f"{event.action}: {event.resource_name} "
            f"by {event.actor} at {event.timestamp}"
        )

    print("\nValidation tests:")

    try:
        validate_application_config({
            "APP_NAME": "invalid-service",
            "APP_PORT": "70000",
            "LOG_LEVEL": "INFO",
            "DATABASE_HOST": "localhost"
        })
    except ValidationError as exc:
        print(f"Expected validation failure: {exc}")

    try:
        manager.update(
            "missing-config",
            ResourceType.CONFIG_MAP,
            {}
        )
    except ResourceNotFoundError as exc:
        print(f"Expected lookup failure: {exc}")

    # Basic automated assertions.
    assert rolled_back.version == 3
    assert rolled_back.data["LOG_LEVEL"] == "INFO"
    assert resolved["APP_PORT"] == "8081"
    assert resolved["DATABASE_PASSWORD"] == "StrongExamplePassword"
    assert (
        retrieved_secret.public_data()["DATABASE_PASSWORD"]
        == "[REDACTED]"
    )

    print("\nAll assertions passed.")
    print("Configuration management simulation completed.")


if __name__ == "__main__":
    run_demo()
