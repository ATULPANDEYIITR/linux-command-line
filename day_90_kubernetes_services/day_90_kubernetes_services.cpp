#include <algorithm>
#include <cassert>
#include <cstdint>
#include <iostream>
#include <map>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>

/*
 * Kubernetes Service and Traffic Routing Engine.
 *
 * C++17 implementation of:
 * - Repository-independent cluster domain modeling
 * - ClusterIP
 * - NodePort
 * - LoadBalancer
 * - Pod selectors
 * - Endpoint reconciliation
 * - Readiness filtering
 * - Round-robin routing
 * - Session affinity
 * - Service discovery
 * - Network policy evaluation
 * - Merge-like service eligibility decisions
 *
 * Compile:
 * g++ -std=c++17 -O2 -Wall -Wextra -pedantic kubernetes.cpp -o kubernetes
 */

enum class ServiceType {
    ClusterIP,
    NodePort,
    LoadBalancer
};

enum class PodStatus {
    Pending,
    Running,
    Terminating,
    Failed
};

enum class Protocol {
    TCP,
    UDP
};

std::string toString(ServiceType type) {
    switch (type) {
        case ServiceType::ClusterIP: return "ClusterIP";
        case ServiceType::NodePort: return "NodePort";
        case ServiceType::LoadBalancer: return "LoadBalancer";
    }
    throw std::runtime_error("Unknown service type");
}

struct Pod {
    std::string name;
    std::string namespaceName;
    std::map<std::string, std::string> labels;
    std::string ip;
    std::set<int> ports;
    PodStatus status = PodStatus::Running;
    bool ready = true;
};

struct Node {
    std::string name;
    std::string ip;
};

struct Endpoint {
    std::string podName;
    std::string ip;
    int port;
    bool ready;
};

struct NetworkRule {
    std::string sourceNamespace;
    std::string destinationNamespace;
    std::set<int> deniedPorts;
};

struct Service {
    std::string name;
    std::string namespaceName;
    ServiceType type;
    std::map<std::string, std::string> selector;

    int port;
    int targetPort;

    std::optional<int> nodePort;
    std::optional<std::string> clusterIP;
    std::optional<std::string> externalIP;

    Protocol protocol = Protocol::TCP;
    bool sessionAffinity = false;

    std::vector<Endpoint> endpoints;
    std::unordered_map<std::string, std::string> affinity;

    std::size_t cursor = 0;

    std::string key() const {
        return namespaceName + "/" + name;
    }
};

class KubernetesException : public std::runtime_error {
public:
    explicit KubernetesException(const std::string& message)
        : std::runtime_error(message) {}
};

class KubernetesCluster {
private:
    std::string clusterName;

    std::map<std::string, Pod> pods;
    std::map<std::string, Node> nodes;
    std::map<std::string, Service> services;

    std::set<std::string> allocatedClusterIPs;
    std::set<int> allocatedNodePorts;
    std::set<std::string> allocatedExternalIPs;

    std::vector<NetworkRule> networkRules;

    static bool validIPv4(const std::string& ip) {
        int parts = 0;
        std::size_t start = 0;

        while (start < ip.size()) {
            std::size_t end = ip.find('.', start);

            if (end == std::string::npos) {
                end = ip.size();
            }

            if (end == start) return false;

            std::string segment = ip.substr(start, end - start);

            if (segment.size() > 3) return false;

            for (char c : segment) {
                if (c < '0' || c > '9') return false;
            }

            try {
                int value = std::stoi(segment);
                if (value < 0 || value > 255) return false;
            } catch (...) {
                return false;
            }

            ++parts;
            start = end + 1;
        }

        return parts == 4 && ip.back() != '.';
    }

    static bool matches(
        const std::map<std::string, std::string>& labels,
        const std::map<std::string, std::string>& selector
    ) {
        for (const auto& [key, value] : selector) {
            auto it = labels.find(key);

            if (it == labels.end() || it->second != value) {
                return false;
            }
        }

        return true;
    }

    bool networkAllowed(
        const std::string& source,
        const std::string& destination,
        int port
    ) const {
        for (const auto& rule : networkRules) {
            if (
                rule.sourceNamespace == source &&
                rule.destinationNamespace == destination &&
                rule.deniedPorts.count(port)
            ) {
                return false;
            }
        }

        return true;
    }

public:
    explicit KubernetesCluster(std::string name)
        : clusterName(std::move(name)) {
        if (clusterName.empty()) {
            throw KubernetesException("Cluster name is required");
        }
    }

    void addNode(const Node& node) {
        if (node.name.empty() || !validIPv4(node.ip)) {
            throw KubernetesException("Invalid node configuration");
        }

        if (nodes.count(node.name)) {
            throw KubernetesException("Node already exists");
        }

        nodes.emplace(node.name, node);
    }

    void addPod(const Pod& pod) {
        if (pod.name.empty() || pod.namespaceName.empty()) {
            throw KubernetesException("Invalid pod identity");
        }

        if (!validIPv4(pod.ip)) {
            throw KubernetesException("Invalid pod IP");
        }

        if (pods.count(pod.name)) {
            throw KubernetesException("Pod already exists");
        }

        for (const auto& [name, existing] : pods) {
            if (existing.ip == pod.ip) {
                throw KubernetesException("Duplicate pod IP");
            }
        }

        for (int port : pod.ports) {
            if (port < 1 || port > 65535) {
                throw KubernetesException("Invalid pod port");
            }
        }

        pods.emplace(pod.name, pod);
        reconcileNamespace(pod.namespaceName);
    }

    void addService(Service service) {
        if (service.name.empty() ||
            service.namespaceName.empty()) {
            throw KubernetesException("Invalid service identity");
        }

        if (service.selector.empty()) {
            throw KubernetesException("Service selector is empty");
        }

        if (service.port < 1 || service.port > 65535 ||
            service.targetPort < 1 ||
            service.targetPort > 65535) {
            throw KubernetesException("Invalid service port");
        }

        if (service.type == ServiceType::ClusterIP &&
            service.nodePort.has_value()) {
            throw KubernetesException(
                "ClusterIP cannot expose NodePort"
            );
        }

        if (
            service.type == ServiceType::NodePort ||
            service.type == ServiceType::LoadBalancer
        ) {
            if (!service.nodePort ||
                *service.nodePort < 30000 ||
                *service.nodePort > 32767) {
                throw KubernetesException("Invalid NodePort");
            }
        }

        if (service.type == ServiceType::LoadBalancer &&
            !service.externalIP) {
            throw KubernetesException(
                "LoadBalancer requires an external IP"
            );
        }

        if (service.clusterIP &&
            !validIPv4(*service.clusterIP)) {
            throw KubernetesException("Invalid ClusterIP");
        }

        if (service.externalIP &&
            !validIPv4(*service.externalIP)) {
            throw KubernetesException("Invalid external IP");
        }

        if (services.count(service.key())) {
            throw KubernetesException("Duplicate service");
        }

        if (service.clusterIP &&
            allocatedClusterIPs.count(*service.clusterIP)) {
            throw KubernetesException("ClusterIP conflict");
        }

        if (service.nodePort &&
            allocatedNodePorts.count(*service.nodePort)) {
            throw KubernetesException("NodePort conflict");
        }

        if (service.externalIP &&
            allocatedExternalIPs.count(*service.externalIP)) {
            throw KubernetesException("External IP conflict");
        }

        if (service.clusterIP) {
            allocatedClusterIPs.insert(*service.clusterIP);
        }

        if (service.nodePort) {
            allocatedNodePorts.insert(*service.nodePort);
        }

        if (service.externalIP) {
            allocatedExternalIPs.insert(*service.externalIP);
        }

        services.emplace(service.key(), std::move(service));

        reconcileService(services.at(service.key()));
    }

    void reconcileService(Service& service) {
        std::vector<Endpoint> updated;

        for (const auto& [name, pod] : pods) {
            if (pod.namespaceName != service.namespaceName) {
                continue;
            }

            if (pod.status != PodStatus::Running) {
                continue;
            }

            if (!matches(pod.labels, service.selector)) {
                continue;
            }

            if (!pod.ports.count(service.targetPort)) {
                continue;
            }

            updated.push_back({
                pod.name,
                pod.ip,
                service.targetPort,
                pod.ready
            });
        }

        service.endpoints = std::move(updated);
        service.cursor = 0;
    }

    void reconcileNamespace(const std::string& namespaceName) {
        for (auto& [key, service] : services) {
            if (service.namespaceName == namespaceName) {
                reconcileService(service);
            }
        }
    }

    void setReadiness(const std::string& podName, bool ready) {
        auto it = pods.find(podName);

        if (it == pods.end()) {
            throw KubernetesException("Pod not found");
        }

        it->second.ready = ready;
        reconcileNamespace(it->second.namespaceName);
    }

    void removePod(const std::string& podName) {
        auto it = pods.find(podName);

        if (it == pods.end()) {
            throw KubernetesException("Pod not found");
        }

        std::string ns = it->second.namespaceName;
        pods.erase(it);

        reconcileNamespace(ns);
    }

    void denyTraffic(
        const std::string& source,
        const std::string& destination,
        const std::set<int>& ports
    ) {
        networkRules.push_back({
            source,
            destination,
            ports
        });
    }

    std::pair<std::string, std::string> resolveDNS(
        const std::string& name,
        const std::string& namespaceName
    ) const {
        std::string key = namespaceName + "/" + name;
        auto it = services.find(key);

        if (it == services.end()) {
            throw KubernetesException("Service DNS not found");
        }

        if (!it->second.clusterIP) {
            throw KubernetesException("Service has no ClusterIP");
        }

        return {
            name + "." + namespaceName +
                ".svc.cluster.local",
            *it->second.clusterIP
        };
    }

    Endpoint route(
        const std::string& serviceName,
        const std::string& namespaceName,
        ServiceType entryType,
        const std::string& sourceNamespace,
        const std::string& clientIP = "",
        const std::string& nodeName = ""
    ) {
        auto it = services.find(namespaceName + "/" + serviceName);

        if (it == services.end()) {
            throw KubernetesException("Service not found");
        }

        Service& service = it->second;

        if (service.type == ServiceType::ClusterIP &&
            entryType != ServiceType::ClusterIP) {
            throw KubernetesException("Invalid ClusterIP entry");
        }

        if (service.type == ServiceType::NodePort &&
            entryType != ServiceType::NodePort) {
            throw KubernetesException("NodePort entry required");
        }

        if (service.type == ServiceType::LoadBalancer &&
            entryType != ServiceType::LoadBalancer &&
            entryType != ServiceType::NodePort) {
            throw KubernetesException("Invalid LoadBalancer entry");
        }

        if (entryType == ServiceType::NodePort &&
            !nodes.count(nodeName)) {
            throw KubernetesException("Unknown node");
        }

        if (!networkAllowed(
            sourceNamespace,
            namespaceName,
            service.port
        )) {
            throw KubernetesException("Network policy denied traffic");
        }

        std::vector<Endpoint> ready;

        for (const auto& endpoint : service.endpoints) {
            if (endpoint.ready) {
                ready.push_back(endpoint);
            }
        }

        if (ready.empty()) {
            throw KubernetesException("No ready endpoints");
        }

        if (service.sessionAffinity && !clientIP.empty()) {
            auto previous = service.affinity.find(clientIP);

            if (previous != service.affinity.end()) {
                auto endpoint = std::find_if(
                    ready.begin(),
                    ready.end(),
                    [&](const Endpoint& ep) {
                        return ep.podName == previous->second;
                    }
                );

                if (endpoint != ready.end()) {
                    return *endpoint;
                }
            }
        }

        const std::size_t index =
            service.cursor % ready.size();

        Endpoint selected = ready[index];

        service.cursor = (service.cursor + 1) % ready.size();

        if (service.sessionAffinity && !clientIP.empty()) {
            service.affinity[clientIP] = selected.podName;
        }

        return selected;
    }

    void printReport() const {
        std::cout << "\nKubernetes Cluster: "
                  << clusterName << "\n\n";

        for (const auto& [key, service] : services) {
            std::size_t ready = 0;

            for (const auto& endpoint : service.endpoints) {
                if (endpoint.ready) ++ready;
            }

            std::cout
                << "Service: " << key
                << "\nType: " << toString(service.type)
                << "\nClusterIP: "
                << service.clusterIP.value_or("None")
                << "\nNodePort: ";

            if (service.nodePort) {
                std::cout << *service.nodePort;
            } else {
                std::cout << "None";
            }

            std::cout
                << "\nExternal IP: "
                << service.externalIP.value_or("None")
                << "\nEndpoints: "
                << service.endpoints.size()
                << "\nReady endpoints: "
                << ready
                << "\n-------------------------\n";
        }
    }
};

int main() {
    try {
        KubernetesCluster cluster("production-cluster");

        cluster.addNode({"worker-1", "192.168.1.11"});
        cluster.addNode({"worker-2", "192.168.1.12"});

        cluster.addPod({
            "api-1",
            "production",
            {{"app", "api"}, {"version", "v1"}},
            "10.244.1.10",
            {8080},
            PodStatus::Running,
            true
        });

        cluster.addPod({
            "api-2",
            "production",
            {{"app", "api"}, {"version", "v1"}},
            "10.244.2.10",
            {8080},
            PodStatus::Running,
            true
        });

        cluster.addPod({
            "api-3",
            "production",
            {{"app", "api"}, {"version", "v2"}},
            "10.244.3.10",
            {8080},
            PodStatus::Running,
            true
        });

        Service clusterIPService{
            "api",
            "production",
            ServiceType::ClusterIP,
            {{"app", "api"}},
            80,
            8080
        };

        clusterIPService.clusterIP = "10.96.0.10";
        clusterIPService.sessionAffinity = true;

        cluster.addService(clusterIPService);

        Service nodePortService{
            "api-nodeport",
            "production",
            ServiceType::NodePort,
            {{"app", "api"}},
            80,
            8080
        };

        nodePortService.clusterIP = "10.96.0.11";
        nodePortService.nodePort = 30080;

        cluster.addService(nodePortService);

        Service loadBalancerService{
            "api-public",
            "production",
            ServiceType::LoadBalancer,
            {{"app", "api"}, {"version", "v1"}},
            443,
            8080
        };

        loadBalancerService.clusterIP = "10.96.0.12";
        loadBalancerService.nodePort = 30443;
        loadBalancerService.externalIP = "203.0.113.20";

        cluster.addService(loadBalancerService);

        cluster.printReport();

        auto dns = cluster.resolveDNS("api", "production");

        std::cout << "\nService Discovery:\n"
                  << dns.first << " -> "
                  << dns.second << "\n";

        std::cout << "\nClusterIP Routing:\n";

        Endpoint first = cluster.route(
            "api",
            "production",
            ServiceType::ClusterIP,
            "production",
            "10.0.0.5"
        );

        std::cout << first.podName
                  << " -> " << first.ip
                  << ":" << first.port << "\n";

        std::cout << "\nNodePort Routing:\n";

        Endpoint second = cluster.route(
            "api-nodeport",
            "production",
            ServiceType::NodePort,
            "production",
            "",
            "worker-1"
        );

        std::cout << second.podName
                  << " -> " << second.ip << "\n";

        std::cout << "\nLoadBalancer Routing:\n";

        Endpoint third = cluster.route(
            "api-public",
            "production",
            ServiceType::LoadBalancer,
            "production"
        );

        std::cout << third.podName
                  << " -> " << third.ip << "\n";

        // Readiness changes automatically update endpoints.
        cluster.setReadiness("api-1", false);

        Endpoint afterFailure = cluster.route(
            "api",
            "production",
            ServiceType::ClusterIP,
            "production",
            "10.0.0.5"
        );

        assert(afterFailure.podName != "api-1");

        // A denied network path must not reach the backend.
        cluster.denyTraffic(
            "frontend",
            "production",
            {80}
        );

        bool denied = false;

        try {
            cluster.route(
                "api",
                "production",
                ServiceType::ClusterIP,
                "frontend"
            );
        } catch (const KubernetesException&) {
            denied = true;
        }

        assert(denied);

        // No endpoint is a valid failure state.
        cluster.setReadiness("api-2", false);
        cluster.setReadiness("api-3", false);

        bool unavailable = false;

        try {
            cluster.route(
                "api",
                "production",
                ServiceType::ClusterIP,
                "production"
            );
        } catch (const KubernetesException&) {
            unavailable = true;
        }

        assert(unavailable);

        std::cout << "\nAll governance and routing assertions passed.\n";

    } catch (const std::exception& error) {
        std::cerr << "Execution failed: "
                  << error.what() << "\n";

        return 1;
    }

    return 0;
}
