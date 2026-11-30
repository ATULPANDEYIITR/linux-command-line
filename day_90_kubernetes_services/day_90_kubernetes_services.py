#!/usr/bin/env python3
"""
Kubernetes Services: Service Discovery, Networking and Traffic Routing.

A self-contained simulator covering:
- ClusterIP
- NodePort
- LoadBalancer
- Service selectors and EndpointSlices
- Pod discovery and readiness
- DNS-based service discovery
- ClusterIP and NodePort routing
- Load-balancer routing
- Session affinity
- Traffic distribution
- Rolling pod replacement
- Network policy checks
- Validation and failure handling

Python 3.10+
No external dependencies.
"""

from __future__ import annotations

import ipaddress
import random
import unittest

from dataclasses import dataclass, field
from enum import Enum
from typing import Optional


class ServiceType(Enum):
    CLUSTER_IP = "ClusterIP"
    NODE_PORT = "NodePort"
    LOAD_BALANCER = "LoadBalancer"


class Protocol(Enum):
    TCP = "TCP"
    UDP = "UDP"


class PodStatus(Enum):
    PENDING = "Pending"
    RUNNING = "Running"
    TERMINATING = "Terminating"
    FAILED = "Failed"


@dataclass
class Pod:
    name: str
    namespace: str
    labels: dict[str, str]
    ip: str
    ports: dict[str, int]
    status: PodStatus = PodStatus.RUNNING
    ready: bool = True

    def __post_init__(self):
        ipaddress.ip_address(self.ip)

        if not self.name or not self.namespace:
            raise ValueError("Pod name and namespace are required")

        for name, port in self.ports.items():
            if not name or not 1 <= port <= 65535:
                raise ValueError("Invalid container port")


@dataclass
class Node:
    name: str
    ip: str

    def __post_init__(self):
        ipaddress.ip_address(self.ip)


@dataclass
class Endpoint:
    pod_name: str
    pod_ip: str
    port: int
    ready: bool


@dataclass
class Service:
    name: str
    namespace: str
    service_type: ServiceType
    selector: dict[str, str]
    port: int
    target_port: int
    protocol: Protocol = Protocol.TCP
    cluster_ip: Optional[str] = None
    node_port: Optional[int] = None
    external_ip: Optional[str] = None
    session_affinity: bool = False
    endpoints: list[Endpoint] = field(default_factory=list)
    affinity: dict[str, str] = field(default_factory=dict)

    def __post_init__(self):
        if not self.name or not self.namespace:
            raise ValueError("Service name and namespace are required")

        if not 1 <= self.port <= 65535:
            raise ValueError("Invalid service port")

        if not 1 <= self.target_port <= 65535:
            raise ValueError("Invalid target port")

        if self.service_type == ServiceType.NODE_PORT:
            if self.node_port is None:
                raise ValueError("NodePort service requires a node port")

        if self.node_port is not None and not 30000 <= self.node_port <= 32767:
            raise ValueError("NodePort must be in the configured 30000-32767 range")


class KubernetesCluster:
    def __init__(self, name: str):
        self.name = name
        self.pods: dict[str, Pod] = {}
        self.nodes: dict[str, Node] = {}
        self.services: dict[str, Service] = {}
        self.cluster_ips: set[str] = set()
        self.node_ports: set[int] = set()
        self.external_ips: set[str] = set()
        self.network_policies: list[dict] = []
        self.random = random.Random(42)

    @staticmethod
    def service_key(namespace: str, name: str) -> str:
        return f"{namespace}/{name}"

    def add_node(self, node: Node):
        if node.name in self.nodes:
            raise ValueError("Node already exists")

        self.nodes[node.name] = node

    def add_pod(self, pod: Pod):
        if pod.name in self.pods:
            raise ValueError("Pod already exists")

        if any(existing.ip == pod.ip for existing in self.pods.values()):
            raise ValueError("Duplicate pod IP")

        self.pods[pod.name] = pod
        self.reconcile_services(pod.namespace)

    def add_service(self, service: Service):
        key = self.service_key(service.namespace, service.name)

        if key in self.services:
            raise ValueError("Service already exists")

        if service.cluster_ip is not None:
            address = ipaddress.ip_address(service.cluster_ip)

            if address.version != 4:
                raise ValueError("This simulator supports IPv4 service addresses")

            if service.cluster_ip in self.cluster_ips:
                raise ValueError("ClusterIP already allocated")

        if service.service_type == ServiceType.CLUSTER_IP:
            if service.node_port is not None:
                raise ValueError("ClusterIP service cannot expose a NodePort")

        if service.node_port is not None:
            if service.node_port in self.node_ports:
                raise ValueError("NodePort already allocated")

        if service.external_ip is not None:
            ipaddress.ip_address(service.external_ip)

            if service.external_ip in self.external_ips:
                raise ValueError("External IP already allocated")

        if service.service_type == ServiceType.LOAD_BALANCER:
            if not service.external_ip:
                raise ValueError("LoadBalancer requires an external IP")

        if service.cluster_ip:
            self.cluster_ips.add(service.cluster_ip)

        if service.node_port:
            self.node_ports.add(service.node_port)

        if service.external_ip:
            self.external_ips.add(service.external_ip)

        self.services[key] = service
        self.reconcile_service(service)

    def reconcile_service(self, service: Service):
        """
        Reconcile desired selectors with currently existing pods.

        This models the controller behavior that maintains service
        endpoints as matching pods are created, removed or updated.
        """
        endpoints = []

        for pod in self.pods.values():
            if pod.namespace != service.namespace:
                continue

            matches = all(
                pod.labels.get(key) == value
                for key, value in service.selector.items()
            )

            if not matches:
                continue

            if pod.status != PodStatus.RUNNING:
                continue

            target_port = service.target_port

            if target_port not in pod.ports.values():
                continue

            endpoints.append(
                Endpoint(
                    pod_name=pod.name,
                    pod_ip=pod.ip,
                    port=target_port,
                    ready=pod.ready
                )
            )

        service.endpoints = endpoints

    def reconcile_services(self, namespace: Optional[str] = None):
        for service in self.services.values():
            if namespace is None or service.namespace == namespace:
                self.reconcile_service(service)

    def update_pod_readiness(self, pod_name: str, ready: bool):
        pod = self.pods[pod_name]
        pod.ready = ready
        self.reconcile_services(pod.namespace)

    def delete_pod(self, pod_name: str):
        pod = self.pods.pop(pod_name)
        self.reconcile_services(pod.namespace)

    def dns_lookup(self, service_name: str, namespace: str = "default"):
        key = self.service_key(namespace, service_name)

        service = self.services.get(key)

        if service is None:
            raise LookupError("Service DNS name not found")

        return (
            f"{service.name}.{service.namespace}.svc.cluster.local",
            service.cluster_ip
        )

    def resolve_endpoint(self, service: Service) -> Endpoint:
        available = [
            endpoint for endpoint in service.endpoints
            if endpoint.ready
        ]

        if not available:
            raise ConnectionError("No ready service endpoints")

        return self.random.choice(available)

    def check_network_policy(self, source_namespace: str,
                             destination_namespace: str,
                             service_port: int) -> bool:
        """
        Policies are modeled as explicit deny rules.

        An empty policy list allows traffic. Production Kubernetes
        requires an actual network-policy-capable CNI implementation.
        """
        for policy in self.network_policies:
            if (
                policy["source"] == source_namespace
                and policy["destination"] == destination_namespace
                and service_port in policy["ports"]
            ):
                return False

        return True

    def route(self, service_name: str,
              namespace: str = "default",
              source_namespace: str = "default",
              entry_type: ServiceType = ServiceType.CLUSTER_IP,
              node_name: Optional[str] = None,
              client_ip: Optional[str] = None):

        key = self.service_key(namespace, service_name)
        service = self.services.get(key)

        if service is None:
            raise LookupError("Service does not exist")

        if service.service_type == ServiceType.CLUSTER_IP:
            if entry_type != ServiceType.CLUSTER_IP:
                raise ConnectionError("Unsupported service entry point")

        elif service.service_type == ServiceType.NODE_PORT:
            if entry_type != ServiceType.NODE_PORT:
                raise ConnectionError("Use NodePort entry point")

            if node_name not in self.nodes:
                raise LookupError("Unknown node")

        elif service.service_type == ServiceType.LOAD_BALANCER:
            if entry_type not in (
                ServiceType.LOAD_BALANCER,
                ServiceType.NODE_PORT
            ):
                raise ConnectionError("Unsupported load-balancer entry point")

        if not self.check_network_policy(
            source_namespace,
            namespace,
            service.port
        ):
            raise PermissionError("Network policy denied traffic")

        if service.session_affinity and client_ip:
            previous = service.affinity.get(client_ip)

            if previous:
                endpoint = next(
                    (
                        ep for ep in service.endpoints
                        if ep.pod_name == previous and ep.ready
                    ),
                    None
                )

                if endpoint:
                    return endpoint

        endpoint = self.resolve_endpoint(service)

        if service.session_affinity and client_ip:
            service.affinity[client_ip] = endpoint.pod_name

        return endpoint

    def merge_configuration_report(self):
        report = []

        for service in self.services.values():
            ready = sum(ep.ready for ep in service.endpoints)

            report.append({
                "service": service.name,
                "namespace": service.namespace,
                "type": service.service_type.value,
                "cluster_ip": service.cluster_ip,
                "node_port": service.node_port,
                "external_ip": service.external_ip,
                "total_endpoints": len(service.endpoints),
                "ready_endpoints": ready,
                "available": ready > 0
            })

        return report


def build_demo_cluster():
    cluster = KubernetesCluster("production-cluster")

    cluster.add_node(Node("worker-1", "192.168.1.11"))
    cluster.add_node(Node("worker-2", "192.168.1.12"))

    cluster.add_pod(Pod(
        name="api-1",
        namespace="production",
        labels={"app": "api", "version": "v1"},
        ip="10.244.1.10",
        ports={"http": 8080}
    ))

    cluster.add_pod(Pod(
        name="api-2",
        namespace="production",
        labels={"app": "api", "version": "v1"},
        ip="10.244.2.10",
        ports={"http": 8080}
    ))

    cluster.add_pod(Pod(
        name="api-3",
        namespace="production",
        labels={"app": "api", "version": "v2"},
        ip="10.244.3.10",
        ports={"http": 8080}
    ))

    cluster.add_pod(Pod(
        name="database-1",
        namespace="production",
        labels={"app": "database"},
        ip="10.244.4.10",
        ports={"postgres": 5432}
    ))

    cluster.add_service(Service(
        name="api",
        namespace="production",
        service_type=ServiceType.CLUSTER_IP,
        selector={"app": "api"},
        port=80,
        target_port=8080,
        session_affinity=True,
        cluster_ip="10.96.0.10"
    ))

    cluster.add_service(Service(
        name="api-nodeport",
        namespace="production",
        service_type=ServiceType.NODE_PORT,
        selector={"app": "api"},
        port=80,
        target_port=8080,
        node_port=30080,
        cluster_ip="10.96.0.11"
    ))

    cluster.add_service(Service(
        name="api-public",
        namespace="production",
        service_type=ServiceType.LOAD_BALANCER,
        selector={"app": "api", "version": "v1"},
        port=443,
        target_port=8080,
        cluster_ip="10.96.0.12",
        node_port=30443,
        external_ip="203.0.113.20"
    ))

    cluster.add_service(Service(
        name="database",
        namespace="production",
        service_type=ServiceType.CLUSTER_IP,
        selector={"app": "database"},
        port=5432,
        target_port=5432,
        cluster_ip="10.96.0.13"
    ))

    return cluster


class KubernetesServiceTests(unittest.TestCase):

    def setUp(self):
        self.cluster = build_demo_cluster()

    def test_service_discovery(self):
        dns, ip = self.cluster.dns_lookup("api", "production")
        self.assertEqual(dns, "api.production.svc.cluster.local")
        self.assertEqual(ip, "10.96.0.10")

    def test_selector(self):
        service = self.cluster.services["production/api"]
        self.assertEqual(len(service.endpoints), 3)

    def test_readiness(self):
        self.cluster.update_pod_readiness("api-1", False)
        service = self.cluster.services["production/api"]
        self.assertEqual(
            sum(ep.ready for ep in service.endpoints), 2
        )

    def test_nodeport(self):
        endpoint = self.cluster.route(
            "api-nodeport",
            namespace="production",
            entry_type=ServiceType.NODE_PORT,
            node_name="worker-1"
        )
        self.assertTrue(endpoint.ready)

    def test_load_balancer(self):
        endpoint = self.cluster.route(
            "api-public",
            namespace="production",
            entry_type=ServiceType.LOAD_BALANCER
        )
        self.assertIn(endpoint.pod_name, {"api-1", "api-2"})

    def test_no_endpoints(self):
        for name in ["api-1", "api-2", "api-3"]:
            self.cluster.update_pod_readiness(name, False)

        with self.assertRaises(ConnectionError):
            self.cluster.route("api", "production")

    def test_network_policy(self):
        self.cluster.network_policies.append({
            "source": "frontend",
            "destination": "production",
            "ports": [80]
        })

        with self.assertRaises(PermissionError):
            self.cluster.route(
                "api",
                "production",
                source_namespace="frontend"
            )

    def test_duplicate_service(self):
        with self.assertRaises(ValueError):
            self.cluster.add_service(
                self.cluster.services["production/api"]
            )


def main():
    cluster = build_demo_cluster()

    print("KUBERNETES SERVICE SIMULATOR")
    print("=" * 60)

    for service in cluster.merge_configuration_report():
        print(service)

    print("\nDNS discovery:")
    print(cluster.dns_lookup("api", "production"))

    print("\nClusterIP request:")
    print(cluster.route("api", "production", client_ip="10.0.0.5"))

    print("\nNodePort request:")
    print(cluster.route(
        "api-nodeport",
        "production",
        entry_type=ServiceType.NODE_PORT,
        node_name="worker-1"
    ))

    print("\nLoadBalancer request:")
    print(cluster.route(
        "api-public",
        "production",
        entry_type=ServiceType.LOAD_BALANCER
    ))

    print("\nRunning tests:")
    unittest.main(argv=["kubernetes_services.py"], exit=False)


if __name__ == "__main__":
    main()
