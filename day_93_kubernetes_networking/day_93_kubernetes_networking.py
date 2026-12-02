#!/usr/bin/env python3
"""
Kubernetes Networking: CNI, Pod Networking, Network Policies,
Ingress, and Service Communication.

A self-contained simulation of Kubernetes networking behavior.
Python 3.10+
"""

from __future__ import annotations

import ipaddress
import json
import logging
import re
from dataclasses import dataclass, field, asdict
from enum import Enum
from typing import Optional


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s"
)
logger = logging.getLogger("kubernetes-networking")


# ============================================================
# 1. DOMAIN TYPES
# ============================================================

class NetworkError(Exception):
    """Base exception for networking failures."""


class ValidationError(NetworkError):
    """Invalid network configuration."""


class ConnectivityError(NetworkError):
    """A network connection is not permitted or available."""


class PodState(Enum):
    PENDING = "Pending"
    RUNNING = "Running"
    FAILED = "Failed"
    TERMINATED = "Terminated"


class ServiceType(Enum):
    CLUSTER_IP = "ClusterIP"
    NODE_PORT = "NodePort"
    LOAD_BALANCER = "LoadBalancer"


class Protocol(Enum):
    TCP = "TCP"
    UDP = "UDP"
    SCTP = "SCTP"


class PolicyAction(Enum):
    ALLOW = "Allow"
    DENY = "Deny"


@dataclass
class Node:
    name: str
    pod_cidr: str
    internal_ip: str

    def __post_init__(self):
        try:
            network = ipaddress.ip_network(self.pod_cidr, strict=True)
            ipaddress.ip_address(self.internal_ip)
            if network.version != 4:
                raise ValidationError("This simulation uses IPv4.")
        except ValueError as exc:
            raise ValidationError(str(exc)) from exc


@dataclass
class Pod:
    name: str
    namespace: str
    node_name: str
    ip: str
    labels: dict[str, str]
    ports: dict[str, int] = field(default_factory=dict)
    state: PodState = PodState.PENDING

    def __post_init__(self):
        try:
            address = ipaddress.ip_address(self.ip)
            if address.version != 4:
                raise ValidationError("Only IPv4 pod addresses are supported.")
        except ValueError as exc:
            raise ValidationError(f"Invalid pod IP: {self.ip}") from exc

        if not self.name or not self.namespace:
            raise ValidationError("Pod name and namespace are required.")

        for name, port in self.ports.items():
            if not 1 <= port <= 65535:
                raise ValidationError(f"Invalid port {port} for {name}.")


@dataclass
class ServicePort:
    name: str
    port: int
    target_port: int
    protocol: Protocol = Protocol.TCP

    def __post_init__(self):
        if not (1 <= self.port <= 65535):
            raise ValidationError("Invalid service port.")
        if not (1 <= self.target_port <= 65535):
            raise ValidationError("Invalid target port.")


@dataclass
class Service:
    name: str
    namespace: str
    selector: dict[str, str]
    ports: list[ServicePort]
    service_type: ServiceType = ServiceType.CLUSTER_IP
    cluster_ip: Optional[str] = None
    external_ip: Optional[str] = None
    node_port: Optional[int] = None

    def __post_init__(self):
        if not self.ports:
            raise ValidationError("A service requires at least one port.")

        if self.cluster_ip:
            try:
                ipaddress.ip_address(self.cluster_ip)
            except ValueError as exc:
                raise ValidationError("Invalid ClusterIP.") from exc

        if self.service_type == ServiceType.NODE_PORT:
            if self.node_port is None or not 30000 <= self.node_port <= 32767:
                raise ValidationError("NodePort must be between 30000 and 32767.")

        if self.service_type == ServiceType.LOAD_BALANCER and not self.external_ip:
            raise ValidationError("LoadBalancer requires an external IP in this simulation.")


@dataclass
class NetworkRule:
    direction: str
    action: PolicyAction
    protocol: Protocol
    port: Optional[int] = None
    peer_namespace: Optional[str] = None
    peer_labels: dict[str, str] = field(default_factory=dict)

    def __post_init__(self):
        if self.direction not in {"Ingress", "Egress"}:
            raise ValidationError("Direction must be Ingress or Egress.")

        if self.port is not None and not 1 <= self.port <= 65535:
            raise ValidationError("Invalid network policy port.")


@dataclass
class NetworkPolicy:
    name: str
    namespace: str
    pod_selector: dict[str, str]
    ingress_rules: list[NetworkRule] = field(default_factory=list)
    egress_rules: list[NetworkRule] = field(default_factory=list)
    policy_types: set[str] = field(
        default_factory=lambda: {"Ingress"}
    )

    def __post_init__(self):
        if not self.name or not self.namespace:
            raise ValidationError("Policy name and namespace are required.")

        if not self.policy_types.issubset({"Ingress", "Egress"}):
            raise ValidationError("Unsupported policy type.")

        if "Ingress" in self.policy_types and any(
            r.direction != "Ingress" for r in self.ingress_rules
        ):
            raise ValidationError("Invalid ingress rule.")

        if "Egress" in self.policy_types and any(
            r.direction != "Egress" for r in self.egress_rules
        ):
            raise ValidationError("Invalid egress rule.")


@dataclass
class IngressRoute:
    host: str
    path: str
    service_name: str
    namespace: str
    service_port: int
    tls_enabled: bool = False


# ============================================================
# 2. LABEL AND ADDRESS MATCHING
# ============================================================

def labels_match(selector: dict[str, str], labels: dict[str, str]) -> bool:
    """Kubernetes-style equality selector matching."""
    return all(labels.get(key) == value for key, value in selector.items())


def valid_dns_name(name: str) -> bool:
    if len(name) > 253:
        return False

    labels = name.rstrip(".").split(".")

    return all(
        0 < len(label) <= 63
        and re.fullmatch(
            r"[a-z0-9](?:[a-z0-9-]*[a-z0-9])?",
            label
        )
        for label in labels
    )


# ============================================================
# 3. CNI AND POD NETWORKING
# ============================================================

class CNIPlugin:
    """
    Simulates a Container Network Interface plugin.

    Responsibilities:
    - Allocate pod IP addresses.
    - Associate pods with nodes.
    - Maintain an IP allocation registry.
    - Validate pod network membership.

    This is a control-plane simulation, not an actual CNI binary.
    """

    def __init__(self, name: str, pod_cidr: str):
        self.name = name
        self.network = ipaddress.ip_network(pod_cidr)
        self.allocated: set[str] = set()
        self.next_address = int(self.network.network_address) + 1

    def allocate_ip(self) -> str:
        while self.next_address < int(self.network.broadcast_address):
            address = ipaddress.ip_address(self.next_address)
            self.next_address += 1

            if str(address) not in self.allocated:
                self.allocated.add(str(address))
                return str(address)

        raise NetworkError("Pod CIDR address pool exhausted.")

    def release_ip(self, ip: str) -> None:
        if ip not in self.allocated:
            raise NetworkError(f"IP {ip} is not allocated.")

        self.allocated.remove(ip)

    def contains(self, ip: str) -> bool:
        return ipaddress.ip_address(ip) in self.network


class PodNetwork:
    def __init__(self):
        self.nodes: dict[str, Node] = {}
        self.pods: dict[str, Pod] = {}
        self.cni_plugins: dict[str, CNIPlugin] = {}

    def add_node(self, node: Node, plugin: CNIPlugin) -> None:
        if node.name in self.nodes:
            raise ValidationError("Node already exists.")

        if ipaddress.ip_network(node.pod_cidr) != plugin.network:
            raise ValidationError("Node CIDR and CNI CIDR do not match.")

        self.nodes[node.name] = node
        self.cni_plugins[node.name] = plugin

    def create_pod(
        self,
        name: str,
        namespace: str,
        node_name: str,
        labels: dict[str, str],
        ports: Optional[dict[str, int]] = None
    ) -> Pod:

        if name in self.pods:
            raise ValidationError("Pod name already exists.")

        if node_name not in self.nodes:
            raise ValidationError("Unknown node.")

        plugin = self.cni_plugins[node_name]
        ip = plugin.allocate_ip()

        pod = Pod(
            name=name,
            namespace=namespace,
            node_name=node_name,
            ip=ip,
            labels=labels,
            ports=ports or {},
            state=PodState.RUNNING
        )

        self.pods[name] = pod
        logger.info("Created pod %s with IP %s", name, ip)
        return pod

    def delete_pod(self, name: str) -> None:
        pod = self.pods.get(name)

        if pod is None:
            raise ValidationError("Pod does not exist.")

        self.cni_plugins[pod.node_name].release_ip(pod.ip)
        pod.state = PodState.TERMINATED
        del self.pods[name]

    def pod_to_pod_reachability(
        self,
        source_name: str,
        destination_name: str
    ) -> bool:

        source = self.pods[source_name]
        destination = self.pods[destination_name]

        if source.state != PodState.RUNNING:
            return False

        if destination.state != PodState.RUNNING:
            return False

        # Cross-node routing requires an operational cluster network.
        return True


# ============================================================
# 4. SERVICE DISCOVERY AND LOAD DISTRIBUTION
# ============================================================

class ServiceRegistry:
    """
    Simulates ClusterIP service discovery and endpoint selection.

    Actual Kubernetes service forwarding is implemented by
    components such as kube-proxy or an eBPF-based dataplane.
    """

    def __init__(self, pod_network: PodNetwork):
        self.pod_network = pod_network
        self.services: dict[str, Service] = {}
        self.endpoints: dict[str, list[str]] = {}
        self.next_ip = int(ipaddress.ip_address("10.96.0.1"))

    def add_service(self, service: Service) -> None:
        key = f"{service.namespace}/{service.name}"

        if key in self.services:
            raise ValidationError("Service already exists.")

        if service.cluster_ip is None:
            service.cluster_ip = str(ipaddress.ip_address(self.next_ip))
            self.next_ip += 1

        self.services[key] = service
        self.refresh_endpoints(key)

    def refresh_endpoints(self, key: str) -> list[str]:
        service = self.services[key]

        selected = [
            pod.ip
            for pod in self.pod_network.pods.values()
            if pod.namespace == service.namespace
            and pod.state == PodState.RUNNING
            and labels_match(service.selector, pod.labels)
        ]

        self.endpoints[key] = sorted(selected)
        return self.endpoints[key]

    def resolve(self, namespace: str, name: str) -> str:
        key = f"{namespace}/{name}"

        if key not in self.services:
            raise ValidationError("Service not found.")

        service = self.services[key]
        return (
            f"{name}.{namespace}.svc.cluster.local"
        )

    def route(
        self,
        namespace: str,
        service_name: str,
        service_port: int
    ) -> str:

        key = f"{namespace}/{service_name}"

        if key not in self.services:
            raise ValidationError("Service not found.")

        service = self.services[key]
        port = next(
            (p for p in service.ports if p.port == service_port),
            None
        )

        if port is None:
            raise ValidationError("Service port not found.")

        endpoints = self.refresh_endpoints(key)

        if not endpoints:
            raise ConnectivityError("Service has no ready endpoints.")

        # Deterministic selection makes the example reproducible.
        return endpoints[0]


# ============================================================
# 5. NETWORK POLICY EVALUATION
# ============================================================

class NetworkPolicyEngine:
    """
    Evaluates additive Kubernetes NetworkPolicy allow rules.

    Important:
    - Policies select destination pods for ingress.
    - Policies select source pods for egress.
    - Multiple policies are additive.
    - If a direction is isolated, only matching allow rules
      from applicable policies permit traffic.
    - An explicit deny rule is not a native Kubernetes
      NetworkPolicy feature.
    """

    def __init__(self):
        self.policies: list[NetworkPolicy] = []

    def add_policy(self, policy: NetworkPolicy) -> None:
        if any(p.name == policy.name and p.namespace == policy.namespace
               for p in self.policies):
            raise ValidationError("Duplicate network policy.")

        self.policies.append(policy)

    @staticmethod
    def rule_matches(
        rule: NetworkRule,
        peer: Pod,
        protocol: Protocol,
        port: int
    ) -> bool:

        if rule.action != PolicyAction.ALLOW:
            return False

        if rule.protocol != protocol:
            return False

        if rule.port is not None and rule.port != port:
            return False

        if rule.peer_namespace is not None:
            if peer.namespace != rule.peer_namespace:
                return False

        return labels_match(rule.peer_labels, peer.labels)

    def allows_ingress(
        self,
        source: Pod,
        destination: Pod,
        protocol: Protocol,
        port: int
    ) -> bool:

        applicable = [
            policy for policy in self.policies
            if policy.namespace == destination.namespace
            and "Ingress" in policy.policy_types
            and labels_match(policy.pod_selector, destination.labels)
        ]

        if not applicable:
            return True

        for policy in applicable:
            for rule in policy.ingress_rules:
                if self.rule_matches(rule, source, protocol, port):
                    return True

        return False

    def allows_egress(
        self,
        source: Pod,
        destination: Pod,
        protocol: Protocol,
        port: int
    ) -> bool:

        applicable = [
            policy for policy in self.policies
            if policy.namespace == source.namespace
            and "Egress" in policy.policy_types
            and labels_match(policy.pod_selector, source.labels)
        ]

        if not applicable:
            return True

        for policy in applicable:
            for rule in policy.egress_rules:
                if self.rule_matches(rule, destination, protocol, port):
                    return True

        return False

    def allows_connection(
        self,
        source: Pod,
        destination: Pod,
        protocol: Protocol,
        port: int
    ) -> bool:

        return (
            self.allows_egress(source, destination, protocol, port)
            and self.allows_ingress(source, destination, protocol, port)
        )


# ============================================================
# 6. INGRESS ROUTING
# ============================================================

class IngressController:
    """
    Simulates HTTP host/path routing to Kubernetes services.

    An actual Ingress requires an installed Ingress controller.
    """

    def __init__(self, registry: ServiceRegistry):
        self.registry = registry
        self.routes: list[IngressRoute] = []

    def add_route(self, route: IngressRoute) -> None:
        if not valid_dns_name(route.host):
            raise ValidationError("Invalid ingress hostname.")

        if not route.path.startswith("/"):
            raise ValidationError("Ingress path must start with '/'.")

        key = (route.host, route.path)

        if any((r.host, r.path) == key for r in self.routes):
            raise ValidationError("Duplicate host and path route.")

        service_key = f"{route.namespace}/{route.service_name}"

        if service_key not in self.registry.services:
            raise ValidationError("Backend service does not exist.")

        self.routes.append(route)

    def resolve_request(
        self,
        host: str,
        path: str
    ) -> tuple[str, int]:

        candidates = [
            route for route in self.routes
            if route.host == host
            and path.startswith(route.path)
        ]

        if not candidates:
            raise ConnectivityError("No matching ingress route.")

        # Longest matching path takes precedence.
        route = max(candidates, key=lambda r: len(r.path))

        endpoint = self.registry.route(
            route.namespace,
            route.service_name,
            route.service_port
        )

        return endpoint, route.service_port


# ============================================================
# 7. CLUSTER SIMULATION
# ============================================================

class KubernetesNetworkCluster:

    def __init__(self):
        self.pod_network = PodNetwork()
        self.services = ServiceRegistry(self.pod_network)
        self.policies = NetworkPolicyEngine()
        self.ingress = IngressController(self.services)

    def test_connection(
        self,
        source_name: str,
        destination_name: str,
        port: int,
        protocol: Protocol = Protocol.TCP
    ) -> bool:

        source = self.pod_network.pods[source_name]
        destination = self.pod_network.pods[destination_name]

        if not self.pod_network.pod_to_pod_reachability(
            source_name, destination_name
        ):
            return False

        permitted = self.policies.allows_connection(
            source, destination, protocol, port
        )

        if not permitted:
            logger.warning(
                "Connection denied: %s -> %s:%s",
                source_name,
                destination.ip,
                port
            )

        return permitted

    def diagnostics(self) -> dict:
        return {
            "nodes": len(self.pod_network.nodes),
            "running_pods": sum(
                pod.state == PodState.RUNNING
                for pod in self.pod_network.pods.values()
            ),
            "services": len(self.services.services),
            "network_policies": len(self.policies.policies),
            "allocated_ips": {
                node: len(plugin.allocated)
                for node, plugin in self.pod_network.cni_plugins.items()
            }
        }


# ============================================================
# 8. REALISTIC EXECUTION SCENARIO
# ============================================================

def run_demo() -> None:

    cluster = KubernetesNetworkCluster()

    # Two nodes with independent pod CIDRs.
    node1_plugin = CNIPlugin("ExampleCNI", "10.244.1.0/24")
    node2_plugin = CNIPlugin("ExampleCNI", "10.244.2.0/24")

    cluster.pod_network.add_node(
        Node("worker-1", "10.244.1.0/24", "192.168.1.10"),
        node1_plugin
    )

    cluster.pod_network.add_node(
        Node("worker-2", "10.244.2.0/24", "192.168.1.11"),
        node2_plugin
    )

    # Application workloads.
    frontend = cluster.pod_network.create_pod(
        "frontend-1",
        "production",
        "worker-1",
        {"app": "frontend"},
        {"http": 8080}
    )

    backend = cluster.pod_network.create_pod(
        "backend-1",
        "production",
        "worker-2",
        {"app": "backend"},
        {"http": 8080}
    )

    database = cluster.pod_network.create_pod(
        "database-1",
        "production",
        "worker-2",
        {"app": "database"},
        {"postgres": 5432}
    )

    # ClusterIP service.
    backend_service = Service(
        name="backend",
        namespace="production",
        selector={"app": "backend"},
        ports=[
            ServicePort("http", 80, 8080)
        ]
    )

    cluster.services.add_service(backend_service)

    # Database isolation: only backend pods can access TCP/5432.
    database_policy = NetworkPolicy(
        name="database-ingress",
        namespace="production",
        pod_selector={"app": "database"},
        policy_types={"Ingress"},
        ingress_rules=[
            NetworkRule(
                direction="Ingress",
                action=PolicyAction.ALLOW,
                protocol=Protocol.TCP,
                port=5432,
                peer_namespace="production",
                peer_labels={"app": "backend"}
            )
        ]
    )

    cluster.policies.add_policy(database_policy)

    # Connectivity checks.
    results = {
        "frontend_to_backend": cluster.test_connection(
            "frontend-1", "backend-1", 8080
        ),
        "backend_to_database": cluster.test_connection(
            "backend-1", "database-1", 5432
        ),
        "frontend_to_database": cluster.test_connection(
            "frontend-1", "database-1", 5432
        )
    }

    # Ingress configuration.
    cluster.ingress.add_route(
        IngressRoute(
            host="api.example.internal",
            path="/api",
            service_name="backend",
            namespace="production",
            service_port=80,
            tls_enabled=True
        )
    )

    endpoint, service_port = cluster.ingress.resolve_request(
        "api.example.internal",
        "/api/users"
    )

    report = {
        "pod_addresses": {
            pod.name: pod.ip
            for pod in [frontend, backend, database]
        },
        "service_dns": cluster.services.resolve(
            "production", "backend"
        ),
        "service_cluster_ip": backend_service.cluster_ip,
        "service_endpoints": cluster.services.endpoints[
            "production/backend"
        ],
        "connectivity": results,
        "ingress": {
            "hostname": "api.example.internal",
            "backend_endpoint": endpoint,
            "service_port": service_port
        },
        "diagnostics": cluster.diagnostics()
    }

    print(json.dumps(report, indent=4))

    # Assertions provide executable verification.
    assert results["frontend_to_backend"] is True
    assert results["backend_to_database"] is True
    assert results["frontend_to_database"] is False

    # Edge case: exhausted or invalid allocations are handled.
    try:
        CNIPlugin("InvalidCNI", "invalid-cidr")
    except ValueError:
        logger.info("Invalid CNI configuration correctly rejected.")

    # Releasing an unknown address must fail.
    try:
        node1_plugin.release_ip("10.244.1.250")
    except NetworkError:
        logger.info("Unknown IP release correctly rejected.")


if __name__ == "__main__":
    run_demo()
