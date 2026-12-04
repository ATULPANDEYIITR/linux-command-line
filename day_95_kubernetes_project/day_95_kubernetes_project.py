#!/usr/bin/env python3
"""
Kubernetes Multi-Service Application Deployment Simulator

Models a scalable application consisting of:
- API Gateway
- User Service
- Product Service
- Order Service
- PostgreSQL
- Redis

Features:
- Kubernetes resource modeling
- Deployment and Service configuration
- Replica scaling
- Health and readiness checks
- Rolling update simulation
- Resource validation
- Configuration and secret handling
- Kubernetes YAML manifest generation
- Deployment status reporting

Python 3.10+
Standard library only.
"""

from __future__ import annotations

import json
import logging
import os
import re
import sys
from dataclasses import dataclass, field
from enum import Enum
from pathlib import Path
from typing import Optional


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s"
)

LOGGER = logging.getLogger("kubernetes-project")


class DeploymentError(Exception):
    """Raised when a deployment operation fails."""


class ValidationError(DeploymentError):
    """Raised when Kubernetes configuration is invalid."""


class PodStatus(Enum):
    PENDING = "Pending"
    RUNNING = "Running"
    READY = "Ready"
    FAILED = "Failed"
    TERMINATING = "Terminating"


class DeploymentStatus(Enum):
    CREATED = "Created"
    PROGRESSING = "Progressing"
    AVAILABLE = "Available"
    FAILED = "Failed"


@dataclass(frozen=True)
class ResourceRequirements:
    cpu_request: str = "100m"
    cpu_limit: str = "500m"
    memory_request: str = "128Mi"
    memory_limit: str = "512Mi"


@dataclass
class ApplicationConfig:
    name: str
    image: str
    port: int
    replicas: int = 2
    environment: dict[str, str] = field(default_factory=dict)
    resources: ResourceRequirements = field(
        default_factory=ResourceRequirements
    )
    health_path: str = "/health"
    readiness_path: str = "/ready"

    def validate(self) -> None:
        if not re.fullmatch(r"[a-z0-9]([-a-z0-9]*[a-z0-9])?", self.name):
            raise ValidationError(f"Invalid application name: {self.name}")

        if not self.image or any(c.isspace() for c in self.image):
            raise ValidationError("Container image must be a valid nonempty reference")

        if not 1 <= self.port <= 65535:
            raise ValidationError("Container port must be between 1 and 65535")

        if not 1 <= self.replicas <= 100:
            raise ValidationError("Replica count must be between 1 and 100")

        if not self.health_path.startswith("/"):
            raise ValidationError("Health path must begin with /")

        if not self.readiness_path.startswith("/"):
            raise ValidationError("Readiness path must begin with /")

        for key, value in self.environment.items():
            if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", key):
                raise ValidationError(f"Invalid environment variable: {key}")

            if not isinstance(value, str):
                raise ValidationError("Environment values must be strings")


@dataclass
class Pod:
    name: str
    application: str
    status: PodStatus = PodStatus.PENDING
    ready: bool = False
    restart_count: int = 0
    version: str = "v1"

    def start(self) -> None:
        if self.status == PodStatus.FAILED:
            self.restart_count += 1

        self.status = PodStatus.RUNNING

    def pass_readiness(self) -> None:
        if self.status != PodStatus.RUNNING:
            raise DeploymentError("A pod must be running before readiness succeeds")

        self.ready = True
        self.status = PodStatus.READY

    def fail(self) -> None:
        self.ready = False
        self.status = PodStatus.FAILED


@dataclass
class Deployment:
    config: ApplicationConfig
    pods: list[Pod] = field(default_factory=list)
    generation: int = 1
    status: DeploymentStatus = DeploymentStatus.CREATED

    def create(self) -> None:
        self.config.validate()

        self.pods = [
            Pod(
                name=f"{self.config.name}-{index}",
                application=self.config.name
            )
            for index in range(self.config.replicas)
        ]

        self.status = DeploymentStatus.PROGRESSING
        LOGGER.info("Created deployment %s", self.config.name)

    def start(self) -> None:
        for pod in self.pods:
            pod.start()
            pod.pass_readiness()

        self.refresh_status()

    def refresh_status(self) -> None:
        available = sum(pod.ready for pod in self.pods)

        if available == len(self.pods) and self.pods:
            self.status = DeploymentStatus.AVAILABLE
        elif available > 0:
            self.status = DeploymentStatus.PROGRESSING
        else:
            self.status = DeploymentStatus.FAILED

    def scale(self, replicas: int) -> None:
        if not 1 <= replicas <= 100:
            raise ValidationError("Replica count must be between 1 and 100")

        current = len(self.pods)

        if replicas > current:
            for index in range(current, replicas):
                pod = Pod(
                    name=f"{self.config.name}-{index}",
                    application=self.config.name
                )
                pod.start()
                pod.pass_readiness()
                self.pods.append(pod)

        elif replicas < current:
            for pod in self.pods[replicas:]:
                pod.status = PodStatus.TERMINATING
                pod.ready = False

            self.pods = self.pods[:replicas]

        self.config.replicas = replicas
        self.generation += 1
        self.refresh_status()

    def rolling_update(
        self,
        new_image: str,
        new_version: str
    ) -> None:
        if not new_image or any(c.isspace() for c in new_image):
            raise ValidationError("Invalid replacement image")

        if not new_version:
            raise ValidationError("Version cannot be empty")

        previous_image = self.config.image
        previous_version = {
            pod.name: pod.version for pod in self.pods
        }

        try:
            # Replace one pod at a time, maintaining at least one ready pod.
            for pod in self.pods:
                if len(self.pods) > 1:
                    ready_count = sum(p.ready for p in self.pods)

                    if ready_count <= 1:
                        raise DeploymentError(
                            "Cannot update without an available replica"
                        )

                pod.ready = False
                pod.status = PodStatus.TERMINATING

                pod.version = new_version
                pod.status = PodStatus.RUNNING
                pod.ready = True
                pod.status = PodStatus.READY

            self.config.image = new_image
            self.generation += 1
            self.refresh_status()

        except Exception:
            self.config.image = previous_image

            for pod in self.pods:
                pod.version = previous_version[pod.name]
                pod.status = PodStatus.READY
                pod.ready = True

            self.refresh_status()
            raise

    def available_replicas(self) -> int:
        return sum(pod.ready for pod in self.pods)


@dataclass
class KubernetesService:
    name: str
    selector: str
    port: int
    target_port: int
    service_type: str = "ClusterIP"

    def validate(self) -> None:
        if not 1 <= self.port <= 65535:
            raise ValidationError("Invalid service port")

        if not 1 <= self.target_port <= 65535:
            raise ValidationError("Invalid target port")

        if self.service_type not in {
            "ClusterIP", "NodePort", "LoadBalancer"
        }:
            raise ValidationError("Unsupported service type")


class Cluster:
    def __init__(self, namespace: str):
        self.namespace = namespace
        self.deployments: dict[str, Deployment] = {}
        self.services: dict[str, KubernetesService] = {}

    def add_application(
        self,
        config: ApplicationConfig,
        service: KubernetesService
    ) -> None:
        if config.name in self.deployments:
            raise DeploymentError("Application already exists")

        config.validate()
        service.validate()

        if service.selector != config.name:
            raise ValidationError("Service selector does not match deployment")

        deployment = Deployment(config)
        deployment.create()

        self.deployments[config.name] = deployment
        self.services[service.name] = service

    def start_all(self) -> None:
        for deployment in self.deployments.values():
            deployment.start()

    def scale_application(self, name: str, replicas: int) -> None:
        self._get_deployment(name).scale(replicas)

    def update_application(
        self,
        name: str,
        image: str,
        version: str
    ) -> None:
        self._get_deployment(name).rolling_update(image, version)

    def _get_deployment(self, name: str) -> Deployment:
        if name not in self.deployments:
            raise DeploymentError(f"Unknown application: {name}")

        return self.deployments[name]

    def report(self) -> dict:
        return {
            name: {
                "image": deployment.config.image,
                "desired_replicas": deployment.config.replicas,
                "available_replicas": deployment.available_replicas(),
                "status": deployment.status.value,
                "generation": deployment.generation,
                "pods": [
                    {
                        "name": pod.name,
                        "status": pod.status.value,
                        "ready": pod.ready,
                        "version": pod.version,
                        "restarts": pod.restart_count
                    }
                    for pod in deployment.pods
                ]
            }
            for name, deployment in self.deployments.items()
        }


def render_deployment(config: ApplicationConfig) -> str:
    """Generate a Kubernetes Deployment manifest."""

    config.validate()

    env_lines = []

    for key, value in config.environment.items():
        env_lines.extend([
            f"        - name: {key}",
            f"          value: {json.dumps(value)}"
        ])

    env_section = (
        "\n".join(env_lines)
        if env_lines
        else "        []"
    )

    r = config.resources

    return f"""apiVersion: apps/v1
kind: Deployment
metadata:
  name: {config.name}
  namespace: application
  labels:
    app: {config.name}
spec:
  replicas: {config.replicas}
  selector:
    matchLabels:
      app: {config.name}
  strategy:
    type: RollingUpdate
    rollingUpdate:
      maxSurge: 1
      maxUnavailable: 0
  template:
    metadata:
      labels:
        app: {config.name}
    spec:
      containers:
      - name: {config.name}
        image: {config.image}
        ports:
        - containerPort: {config.port}
        env:
{env_section}
        resources:
          requests:
            cpu: {r.cpu_request}
            memory: {r.memory_request}
          limits:
            cpu: {r.cpu_limit}
            memory: {r.memory_limit}
        livenessProbe:
          httpGet:
            path: {config.health_path}
            port: {config.port}
          initialDelaySeconds: 10
          periodSeconds: 10
        readinessProbe:
          httpGet:
            path: {config.readiness_path}
            port: {config.port}
          initialDelaySeconds: 5
          periodSeconds: 5
"""


def render_service(service: KubernetesService, namespace: str) -> str:
    service.validate()

    return f"""apiVersion: v1
kind: Service
metadata:
  name: {service.name}
  namespace: {namespace}
spec:
  type: {service.service_type}
  selector:
    app: {service.selector}
  ports:
  - name: http
    port: {service.port}
    targetPort: {service.target_port}
    protocol: TCP
"""


def create_application_configs() -> list[tuple[ApplicationConfig, KubernetesService]]:
    definitions = [
        ("api-gateway", "nginx:1.27", 8080, 3),
        ("user-service", "nginx:1.27", 8001, 2),
        ("product-service", "nginx:1.27", 8002, 2),
        ("order-service", "nginx:1.27", 8003, 2),
        ("postgres", "postgres:17", 5432, 1),
        ("redis", "redis:7.4", 6379, 1)
    ]

    result = []

    for name, image, port, replicas in definitions:
        config = ApplicationConfig(
            name=name,
            image=image,
            port=port,
            replicas=replicas,
            environment={
                "APPLICATION_ENV": "production"
            }
        )

        service = KubernetesService(
            name=name,
            selector=name,
            port=port,
            target_port=port
        )

        result.append((config, service))

    return result


def generate_manifests(
    cluster: Cluster,
    output_directory: Path
) -> None:
    output_directory.mkdir(parents=True, exist_ok=True)

    manifests = [
        """apiVersion: v1
kind: Namespace
metadata:
  name: application
""",
        """apiVersion: v1
kind: ConfigMap
metadata:
  name: application-config
  namespace: application
data:
  APPLICATION_ENV: production
"""
    ]

    for deployment in cluster.deployments.values():
        manifests.append(render_deployment(deployment.config))

    for service in cluster.services.values():
        manifests.append(
            render_service(service, cluster.namespace)
        )

    manifests.append("""apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: application-ingress
  namespace: application
spec:
  ingressClassName: nginx
  rules:
  - host: application.example.com
    http:
      paths:
      - path: /
        pathType: Prefix
        backend:
          service:
            name: api-gateway
            port:
              number: 8080
""")

    output_file = output_directory / "application.yaml"

    output_file.write_text(
        "---\n".join(manifests),
        encoding="utf-8"
    )

    LOGGER.info("Manifest written to %s", output_file)


def run_tests() -> None:
    config = ApplicationConfig(
        name="test-service",
        image="nginx:1.27",
        port=8080,
        replicas=2
    )

    deployment = Deployment(config)
    deployment.create()
    deployment.start()

    assert deployment.available_replicas() == 2

    deployment.scale(4)
    assert deployment.available_replicas() == 4

    deployment.scale(1)
    assert deployment.available_replicas() == 1

    try:
        deployment.scale(0)
        raise AssertionError("Zero replicas should fail")
    except ValidationError:
        pass

    deployment.scale(2)
    deployment.rolling_update("nginx:1.28", "v2")

    assert deployment.config.image == "nginx:1.28"
    assert deployment.available_replicas() == 2

    LOGGER.info("All tests passed")


def main() -> int:
    try:
        run_tests()

        cluster = Cluster("application")

        for config, service in create_application_configs():
            cluster.add_application(config, service)

        cluster.start_all()

        cluster.scale_application("user-service", 4)

        cluster.update_application(
            "product-service",
            "nginx:1.28",
            "v2"
        )

        generate_manifests(
            cluster,
            Path("kubernetes-manifests")
        )

        print("\nKUBERNETES APPLICATION STATUS")
        print(json.dumps(cluster.report(), indent=2))

        print("\nDeployment simulation completed.")

        return 0

    except (DeploymentError, OSError, ValueError) as error:
        LOGGER.error("Execution failed: %s", error)
        return 1


if __name__ == "__main__":
    sys.exit(main())
