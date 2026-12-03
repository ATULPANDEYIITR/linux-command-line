#!/usr/bin/env python3
"""
Kubernetes Scaling and Resource Governance Simulator

Demonstrates:
- Horizontal Pod Autoscaling (HPA)
- Vertical Pod Autoscaling (VPA) recommendations
- Cluster Autoscaling
- CPU and memory requests and limits
- Scheduling constraints
- Pod scaling decisions
- Resource utilization monitoring
- Capacity planning and failure handling

Requires Python 3.10+.
Uses only the Python standard library.
"""

from __future__ import annotations

import json
import logging
import math
import random
from dataclasses import asdict, dataclass, field
from enum import Enum
from typing import Optional


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s"
)
logger = logging.getLogger("kubernetes-scaling")


class ScalingError(Exception):
    """Base exception for scaling operations."""


class ResourceValidationError(ScalingError):
    """Raised when resource configurations are invalid."""


class CapacityError(ScalingError):
    """Raised when cluster capacity is insufficient."""


class PodState(Enum):
    PENDING = "pending"
    RUNNING = "running"
    TERMINATED = "terminated"


class ScalingDirection(Enum):
    UP = "scale_up"
    DOWN = "scale_down"
    STABLE = "stable"


@dataclass(frozen=True)
class ResourceSpec:
    cpu_request: float
    memory_request: float
    cpu_limit: float
    memory_limit: float

    def __post_init__(self):
        values = (
            self.cpu_request,
            self.memory_request,
            self.cpu_limit,
            self.memory_limit
        )

        if any(not math.isfinite(v) or v <= 0 for v in values):
            raise ResourceValidationError(
                "All resource values must be finite and positive."
            )

        if self.cpu_request > self.cpu_limit:
            raise ResourceValidationError(
                "CPU request cannot exceed CPU limit."
            )

        if self.memory_request > self.memory_limit:
            raise ResourceValidationError(
                "Memory request cannot exceed memory limit."
            )


@dataclass
class Pod:
    pod_id: str
    resources: ResourceSpec
    cpu_usage: float = 0.0
    memory_usage: float = 0.0
    state: PodState = PodState.PENDING
    ready: bool = False
    restart_count: int = 0

    def utilization(self) -> dict[str, float]:
        return {
            "cpu": (
                self.cpu_usage / self.resources.cpu_request * 100
            ),
            "memory": (
                self.memory_usage / self.resources.memory_request * 100
            )
        }

    def update_usage(self, cpu: float, memory: float):
        if cpu < 0 or memory < 0:
            raise ResourceValidationError(
                "Resource usage cannot be negative."
            )

        self.cpu_usage = cpu
        self.memory_usage = memory

        if memory > self.resources.memory_limit:
            self.restart_count += 1
            self.state = PodState.TERMINATED
            self.ready = False
            logger.warning(
                "%s exceeded memory limit and was terminated.",
                self.pod_id
            )
            return

        # CPU limits cause throttling rather than container termination.
        if cpu > self.resources.cpu_limit:
            logger.warning(
                "%s exceeded CPU limit. CPU throttling is expected.",
                self.pod_id
            )
            self.cpu_usage = self.resources.cpu_limit

    def activate(self):
        if self.state == PodState.TERMINATED:
            raise ScalingError("Terminated pod cannot be activated.")

        self.state = PodState.RUNNING
        self.ready = True


@dataclass
class Node:
    node_id: str
    cpu_capacity: float
    memory_capacity: float
    pods: list[Pod] = field(default_factory=list)

    def __post_init__(self):
        if self.cpu_capacity <= 0 or self.memory_capacity <= 0:
            raise ResourceValidationError(
                "Node capacities must be positive."
            )

    @property
    def allocated_cpu(self) -> float:
        return sum(
            p.resources.cpu_request
            for p in self.pods
            if p.state != PodState.TERMINATED
        )

    @property
    def allocated_memory(self) -> float:
        return sum(
            p.resources.memory_request
            for p in self.pods
            if p.state != PodState.TERMINATED
        )

    def can_schedule(self, pod: Pod) -> bool:
        return (
            self.allocated_cpu + pod.resources.cpu_request
            <= self.cpu_capacity
            and
            self.allocated_memory + pod.resources.memory_request
            <= self.memory_capacity
        )

    def schedule(self, pod: Pod) -> bool:
        if not self.can_schedule(pod):
            return False

        self.pods.append(pod)
        pod.activate()
        return True


@dataclass
class HPAConfig:
    min_replicas: int = 2
    max_replicas: int = 12
    target_cpu_utilization: float = 70.0
    target_memory_utilization: Optional[float] = None
    scale_up_limit: int = 4
    scale_down_limit: int = 2
    tolerance: float = 10.0

    def __post_init__(self):
        if not 1 <= self.min_replicas <= self.max_replicas:
            raise ResourceValidationError("Invalid replica bounds.")

        if not 0 < self.target_cpu_utilization <= 100:
            raise ResourceValidationError("Invalid CPU target.")

        if self.target_memory_utilization is not None:
            if not 0 < self.target_memory_utilization <= 100:
                raise ResourceValidationError(
                    "Invalid memory target."
                )


class Deployment:
    def __init__(
        self,
        name: str,
        resources: ResourceSpec,
        initial_replicas: int,
        hpa: HPAConfig
    ):
        self.name = name
        self.resources = resources
        self.hpa = hpa
        self.pods: list[Pod] = []
        self.sequence = 0

        if not hpa.min_replicas <= initial_replicas <= hpa.max_replicas:
            raise ResourceValidationError(
                "Initial replicas outside HPA bounds."
            )

        self.scale(initial_replicas)

    def scale(self, replicas: int):
        if not self.hpa.min_replicas <= replicas <= self.hpa.max_replicas:
            raise ScalingError("Requested replicas outside HPA bounds.")

        current = len(self.pods)

        if replicas > current:
            for _ in range(replicas - current):
                self.sequence += 1
                self.pods.append(
                    Pod(
                        pod_id=f"{self.name}-pod-{self.sequence}",
                        resources=self.resources
                    )
                )

        elif replicas < current:
            for pod in self.pods[replicas:]:
                pod.state = PodState.TERMINATED
                pod.ready = False

            self.pods = self.pods[:replicas]

        logger.info(
            "Deployment %s replica count: %d",
            self.name,
            len(self.pods)
        )

    def ready_pods(self) -> list[Pod]:
        return [
            pod for pod in self.pods
            if pod.ready and pod.state == PodState.RUNNING
        ]

    def average_utilization(self) -> dict[str, float]:
        ready = self.ready_pods()

        if not ready:
            return {"cpu": 0.0, "memory": 0.0}

        return {
            key: sum(p.utilization()[key] for p in ready) / len(ready)
            for key in ("cpu", "memory")
        }


class HorizontalPodAutoscaler:
    def __init__(self, deployment: Deployment):
        self.deployment = deployment
        self.config = deployment.hpa

    def calculate_desired_replicas(self) -> int:
        deployment = self.deployment
        current = len(deployment.pods)

        utilization = deployment.average_utilization()

        if not deployment.ready_pods():
            return current

        ratios = [
            utilization["cpu"] / self.config.target_cpu_utilization
        ]

        if self.config.target_memory_utilization is not None:
            ratios.append(
                utilization["memory"]
                / self.config.target_memory_utilization
            )

        # Each resource metric independently proposes a replica count.
        desired = [
            math.ceil(current * ratio)
            for ratio in ratios
        ]

        # The largest recommendation is used.
        target = max(desired)

        if target > current:
            if max(ratios) <= 1 + self.config.tolerance / 100:
                return current

            target = min(
                target,
                current + self.config.scale_up_limit
            )

        elif target < current:
            if min(ratios) >= 1 - self.config.tolerance / 100:
                return current

            target = max(
                target,
                current - self.config.scale_down_limit
            )

        return max(
            self.config.min_replicas,
            min(target, self.config.max_replicas)
        )

    def reconcile(self) -> ScalingDirection:
        current = len(self.deployment.pods)
        desired = self.calculate_desired_replicas()

        self.deployment.scale(desired)

        if desired > current:
            return ScalingDirection.UP
        if desired < current:
            return ScalingDirection.DOWN
        return ScalingDirection.STABLE


@dataclass
class VPARecommendation:
    cpu_request: float
    memory_request: float
    reason: str


class VerticalPodAutoscaler:
    """
    Recommendation-only VPA model.

    It does not automatically restart or resize running pods.
    """

    @staticmethod
    def recommend(
        samples: list[tuple[float, float]],
        current: ResourceSpec
    ) -> VPARecommendation:
        if not samples:
            raise ScalingError("VPA requires usage samples.")

        if any(
            not math.isfinite(cpu)
            or not math.isfinite(memory)
            or cpu < 0
            or memory < 0
            for cpu, memory in samples
        ):
            raise ResourceValidationError("Invalid VPA samples.")

        # A high percentile avoids sizing requests from averages alone.
        cpu_values = sorted(cpu for cpu, _ in samples)
        memory_values = sorted(memory for _, memory in samples)

        index = math.ceil(len(samples) * 0.90) - 1

        cpu_recommendation = max(
            0.05,
            cpu_values[index] * 1.20
        )

        memory_recommendation = max(
            32.0,
            memory_values[index] * 1.20
        )

        return VPARecommendation(
            cpu_request=min(
                cpu_recommendation,
                current.cpu_limit
            ),
            memory_request=min(
                memory_recommendation,
                current.memory_limit
            ),
            reason="90th percentile usage with 20% safety margin"
        )


class ClusterAutoscaler:
    def __init__(
        self,
        nodes: list[Node],
        max_nodes: int,
        node_cpu: float,
        node_memory: float
    ):
        if max_nodes < len(nodes):
            raise ResourceValidationError(
                "Maximum node count cannot be below current count."
            )

        self.nodes = nodes
        self.max_nodes = max_nodes
        self.node_cpu = node_cpu
        self.node_memory = node_memory
        self.node_sequence = len(nodes)

    def schedule_pending(self, deployments: list[Deployment]):
        pending = [
            pod
            for deployment in deployments
            for pod in deployment.pods
            if pod.state == PodState.PENDING
        ]

        unscheduled = []

        for pod in pending:
            # First-fit scheduling.
            scheduled = any(
                node.schedule(pod)
                for node in self.nodes
            )

            if not scheduled:
                unscheduled.append(pod)

        # Add nodes only when pending pods cannot fit existing capacity.
        while unscheduled and len(self.nodes) < self.max_nodes:
            self.node_sequence += 1

            node = Node(
                node_id=f"node-{self.node_sequence}",
                cpu_capacity=self.node_cpu,
                memory_capacity=self.node_memory
            )

            self.nodes.append(node)

            remaining = []

            for pod in unscheduled:
                if not node.schedule(pod):
                    remaining.append(pod)

            unscheduled = remaining

        if unscheduled:
            raise CapacityError(
                f"{len(unscheduled)} pods remain unscheduled. "
                "Maximum cluster capacity reached."
            )

    def remove_underutilized_nodes(
        self,
        deployments: list[Deployment],
        utilization_threshold: float = 0.30
    ):
        """
        Remove empty nodes only.

        Removing nodes containing workloads requires safe rescheduling,
        disruption budgets and workload availability checks.
        """
        if not 0 < utilization_threshold < 1:
            raise ResourceValidationError("Invalid utilization threshold.")

        used_nodes = {
            pod.pod_id
            for deployment in deployments
            for pod in deployment.ready_pods()
        }

        self.nodes = [
            node for node in self.nodes
            if any(p.pod_id in used_nodes for p in node.pods)
            or node == self.nodes[0]
        ]


def generate_load(
    deployment: Deployment,
    cpu_per_pod: float,
    memory_per_pod: float
):
    for pod in deployment.pods:
        if pod.state != PodState.TERMINATED:
            pod.update_usage(cpu_per_pod, memory_per_pod)
            if pod.state == PodState.PENDING:
                continue
            pod.ready = True


def demonstrate():
    print("\nKUBERNETES SCALING SIMULATION")
    print("=" * 55)

    resources = ResourceSpec(
        cpu_request=0.5,
        memory_request=256,
        cpu_limit=1.0,
        memory_limit=512
    )

    hpa_config = HPAConfig(
        min_replicas=2,
        max_replicas=10,
        target_cpu_utilization=70,
        target_memory_utilization=80
    )

    deployment = Deployment(
        name="payment-api",
        resources=resources,
        initial_replicas=2,
        hpa=hpa_config
    )

    nodes = [
        Node("node-1", cpu_capacity=4, memory_capacity=2048)
    ]

    cluster = ClusterAutoscaler(
        nodes=nodes,
        max_nodes=5,
        node_cpu=4,
        node_memory=2048
    )

    hpa = HorizontalPodAutoscaler(deployment)

    # Initial scheduling.
    cluster.schedule_pending([deployment])

    traffic_scenarios = [
        (0.20, 100),
        (0.30, 150),
        (0.55, 220),
        (0.80, 300),
        (0.95, 350),
        (0.30, 150),
    ]

    history = []

    for iteration, (cpu, memory) in enumerate(
        traffic_scenarios, start=1
    ):
        print(f"\nIteration {iteration}")

        generate_load(deployment, cpu, memory)

        direction = hpa.reconcile()

        cluster.schedule_pending([deployment])

        utilization = deployment.average_utilization()

        result = {
            "iteration": iteration,
            "replicas": len(deployment.pods),
            "ready_pods": len(deployment.ready_pods()),
            "cpu_utilization": round(utilization["cpu"], 2),
            "memory_utilization": round(utilization["memory"], 2),
            "scaling_direction": direction.value,
            "nodes": len(cluster.nodes)
        }

        history.append(result)
        print(json.dumps(result, indent=2))

    # VPA recommendations based on historical observations.
    samples = [
        (0.30, 140),
        (0.40, 180),
        (0.50, 200),
        (0.65, 250),
        (0.70, 280),
        (0.80, 310),
        (0.90, 340)
    ]

    recommendation = VerticalPodAutoscaler.recommend(
        samples,
        resources
    )

    print("\nVPA RECOMMENDATION")
    print(json.dumps(asdict(recommendation), indent=2))

    print("\nCLUSTER CAPACITY")
    for node in cluster.nodes:
        print({
            "node": node.node_id,
            "cpu_allocated": node.allocated_cpu,
            "memory_allocated": node.allocated_memory,
            "pods": len(node.pods)
        })

    print("\nSIMULATION COMPLETED")

    return history


def run_tests():
    resources = ResourceSpec(0.5, 256, 1.0, 512)

    assert resources.cpu_request <= resources.cpu_limit

    deployment = Deployment(
        "test-api",
        resources,
        2,
        HPAConfig(2, 8, 70)
    )

    for pod in deployment.pods:
        pod.activate()
        pod.update_usage(0.8, 200)

    hpa = HorizontalPodAutoscaler(deployment)
    assert hpa.calculate_desired_replicas() > 2

    recommendation = VerticalPodAutoscaler.recommend(
        [(0.2, 100), (0.4, 200), (0.6, 250)],
        resources
    )

    assert recommendation.cpu_request > 0
    assert recommendation.memory_request > 0

    try:
        ResourceSpec(2, 256, 1, 512)
        raise AssertionError("Invalid resource specification accepted.")
    except ResourceValidationError:
        pass

    print("All Python tests passed.")


if __name__ == "__main__":
    run_tests()
    demonstrate()
