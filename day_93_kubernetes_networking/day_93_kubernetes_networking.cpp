#include <algorithm>
#include <cstdint>
#include <exception>
#include <iomanip>
#include <iostream>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <sstream>
#include <stdexcept>
#include <string>
#include <tuple>
#include <unordered_map>
#include <utility>
#include <vector>

using namespace std;

// ============================================================
// 1. DOMAIN TYPES
// ============================================================

class NetworkError : public runtime_error {
public:
    using runtime_error::runtime_error;
};

class ValidationError : public NetworkError {
public:
    using NetworkError::NetworkError;
};

enum class Protocol {
    TCP,
    UDP
};

enum class PodPhase {
    Pending,
    Running,
    Failed,
    Terminated
};

enum class PolicyDirection {
    Ingress,
    Egress
};

enum class PolicyAction {
    Allow
};

string toString(Protocol protocol) {
    return protocol == Protocol::TCP ? "TCP" : "UDP";
}

string toString(PodPhase phase) {
    switch (phase) {
        case PodPhase::Pending: return "Pending";
        case PodPhase::Running: return "Running";
        case PodPhase::Failed: return "Failed";
        case PodPhase::Terminated: return "Terminated";
    }
    throw NetworkError("Unknown pod phase.");
}

void validateName(const string& name) {
    if (name.empty() || name.size() > 63) {
        throw ValidationError("Invalid resource name.");
    }

    for (unsigned char c : name) {
        if (!((c >= 'a' && c <= 'z') ||
              (c >= '0' && c <= '9') || c == '-')) {
            throw ValidationError("Resource names must be lowercase DNS labels.");
        }
    }

    if (name.front() == '-' || name.back() == '-') {
        throw ValidationError("Invalid resource name boundary.");
    }
}

void validatePort(int port) {
    if (port < 1 || port > 65535) {
        throw ValidationError("Port must be between 1 and 65535.");
    }
}

// ============================================================
// 2. IPV4 AND CIDR UTILITIES
// ============================================================

uint32_t parseIPv4(const string& address) {
    stringstream stream(address);
    string part;
    uint32_t result = 0;
    int count = 0;

    while (getline(stream, part, '.')) {
        if (part.empty() || part.size() > 3) {
            throw ValidationError("Invalid IPv4 address.");
        }

        size_t consumed = 0;
        int octet;

        try {
            octet = stoi(part, &consumed);
        } catch (...) {
            throw ValidationError("Invalid IPv4 octet.");
        }

        if (consumed != part.size() || octet < 0 || octet > 255) {
            throw ValidationError("IPv4 octet outside range.");
        }

        result = (result << 8) | static_cast<uint32_t>(octet);
        count++;
    }

    if (count != 4) {
        throw ValidationError("IPv4 requires four octets.");
    }

    return result;
}

string formatIPv4(uint32_t address) {
    return to_string((address >> 24) & 255) + "." +
           to_string((address >> 16) & 255) + "." +
           to_string((address >> 8) & 255) + "." +
           to_string(address & 255);
}

class CIDRPool {
private:
    uint32_t network;
    uint32_t broadcast;
    uint32_t nextAddress;
    set<uint32_t> allocated;
    vector<uint32_t> released;

public:
    explicit CIDRPool(const string& cidr) {
        size_t slash = cidr.find('/');

        if (slash == string::npos) {
            throw ValidationError("CIDR prefix is missing.");
        }

        uint32_t address = parseIPv4(cidr.substr(0, slash));
        int prefix = stoi(cidr.substr(slash + 1));

        if (prefix < 16 || prefix > 30) {
            throw ValidationError("Supported CIDR range is /16 to /30.");
        }

        uint32_t mask = 0xFFFFFFFFu << (32 - prefix);

        network = address & mask;
        broadcast = network | ~mask;

        if (network != address) {
            throw ValidationError("CIDR contains host bits.");
        }

        nextAddress = network + 1;
    }

    string allocate() {
        if (!released.empty()) {
            uint32_t address = released.back();
            released.pop_back();
            allocated.insert(address);
            return formatIPv4(address);
        }

        while (nextAddress < broadcast) {
            uint32_t address = nextAddress++;

            if (allocated.insert(address).second) {
                return formatIPv4(address);
            }
        }

        throw NetworkError("Pod IP address pool exhausted.");
    }

    void release(const string& address) {
        uint32_t parsed = parseIPv4(address);

        if (!allocated.erase(parsed)) {
            throw NetworkError("Cannot release an unallocated address.");
        }

        released.push_back(parsed);
    }

    size_t used() const {
        return allocated.size();
    }
};

// ============================================================
// 3. POD AND NODE MODELS
// ============================================================

struct Node {
    string name;
    string podCIDR;
    string internalIP;
    CIDRPool pool;

    Node(
        string nodeName,
        string cidr,
        string ip
    ) :
        name(move(nodeName)),
        podCIDR(move(cidr)),
        internalIP(move(ip)),
        pool(podCIDR) {

        validateName(name);
        parseIPv4(internalIP);
    }
};

struct Pod {
    string name;
    string namespaceName;
    string nodeName;
    string ip;
    map<string, string> labels;
    map<string, int> ports;
    PodPhase phase = PodPhase::Pending;

    Pod(
        string podName,
        string ns,
        string node,
        map<string, string> podLabels,
        map<string, int> podPorts
    ) :
        name(move(podName)),
        namespaceName(move(ns)),
        nodeName(move(node)),
        labels(move(podLabels)),
        ports(move(podPorts)) {

        validateName(name);
        validateName(namespaceName);

        for (const auto& [portName, port] : ports) {
            validateName(portName);
            validatePort(port);
        }
    }
};

bool matchesLabels(
    const map<string, string>& selector,
    const map<string, string>& labels
) {
    return all_of(
        selector.begin(),
        selector.end(),
        [&](const auto& item) {
            auto it = labels.find(item.first);
            return it != labels.end() && it->second == item.second;
        }
    );
}

// ============================================================
// 4. CNI AND POD NETWORK LIFECYCLE
// ============================================================

class CNIPlugin {
private:
    string pluginName;

public:
    explicit CNIPlugin(string name) : pluginName(move(name)) {
        validateName(pluginName);
    }

    void setupPod(Pod& pod, Node& node) {
        if (pod.phase != PodPhase::Pending) {
            throw NetworkError("Pod cannot be configured in this state.");
        }

        pod.ip = node.pool.allocate();
        pod.phase = PodPhase::Running;
    }

    void teardownPod(Pod& pod, Node& node) {
        if (pod.phase != PodPhase::Running || pod.ip.empty()) {
            throw NetworkError("Pod networking is not active.");
        }

        node.pool.release(pod.ip);
        pod.ip.clear();
        pod.phase = PodPhase::Terminated;
    }
};

// ============================================================
// 5. SERVICE AND ENDPOINT MANAGEMENT
// ============================================================

struct ServicePort {
    int port;
    int targetPort;
    Protocol protocol;

    ServicePort(int p, int target, Protocol proto) :
        port(p), targetPort(target), protocol(proto) {
        validatePort(port);
        validatePort(targetPort);
    }
};

struct Service {
    string name;
    string namespaceName;
    map<string, string> selector;
    ServicePort port;
    string clusterIP;

    Service(
        string serviceName,
        string ns,
        map<string, string> serviceSelector,
        ServicePort servicePort
    ) :
        name(move(serviceName)),
        namespaceName(move(ns)),
        selector(move(serviceSelector)),
        port(servicePort) {

        validateName(name);
        validateName(namespaceName);
    }
};

class ServiceRegistry {
private:
    vector<Pod*> pods;
    map<string, Service> services;
    uint32_t nextIP = parseIPv4("10.96.0.1");

    static string key(const string& ns, const string& name) {
        return ns + "/" + name;
    }

public:
    void registerPod(Pod& pod) {
        pods.push_back(&pod);
    }

    void registerService(Service service) {
        string serviceKey = key(service.namespaceName, service.name);

        if (services.count(serviceKey)) {
            throw ValidationError("Service already exists.");
        }

        service.clusterIP = formatIPv4(nextIP++);
        services.emplace(serviceKey, move(service));
    }

    vector<Pod*> endpoints(const Service& service) const {
        vector<Pod*> result;

        for (Pod* pod : pods) {
            if (
                pod->phase == PodPhase::Running &&
                pod->namespaceName == service.namespaceName &&
                matchesLabels(service.selector, pod->labels)
            ) {
                result.push_back(pod);
            }
        }

        sort(
            result.begin(),
            result.end(),
            [](const Pod* a, const Pod* b) {
                return a->name < b->name;
            }
        );

        return result;
    }

    Pod& selectEndpoint(
        const string& ns,
        const string& name
    ) const {

        auto it = services.find(key(ns, name));

        if (it == services.end()) {
            throw ValidationError("Service does not exist.");
        }

        auto available = endpoints(it->second);

        if (available.empty()) {
            throw NetworkError("Service has no available endpoints.");
        }

        return *available.front();
    }

    const Service& get(
        const string& ns,
        const string& name
    ) const {

        auto it = services.find(key(ns, name));

        if (it == services.end()) {
            throw ValidationError("Unknown service.");
        }

        return it->second;
    }
};

// ============================================================
// 6. NETWORK POLICY MODEL
// ============================================================

struct PolicyRule {
    PolicyDirection direction;
    Protocol protocol;
    optional<int> port;
    optional<string> peerNamespace;
    map<string, string> peerSelector;

    bool matches(
        const Pod& peer,
        Protocol requestedProtocol,
        int requestedPort
    ) const {

        if (protocol != requestedProtocol) return false;

        if (port && *port != requestedPort) return false;

        if (
            peerNamespace &&
            *peerNamespace != peer.namespaceName
        ) {
            return false;
        }

        return matchesLabels(peerSelector, peer.labels);
    }
};

struct NetworkPolicy {
    string name;
    string namespaceName;
    map<string, string> podSelector;
    set<PolicyDirection> isolatedDirections;
    vector<PolicyRule> rules;

    bool appliesTo(const Pod& pod) const {
        return namespaceName == pod.namespaceName &&
               matchesLabels(podSelector, pod.labels);
    }
};

class PolicyEngine {
private:
    vector<NetworkPolicy> policies;

    bool allowedDirection(
        const Pod& selectedPod,
        const Pod& peer,
        PolicyDirection direction,
        Protocol protocol,
        int port
    ) const {

        vector<const NetworkPolicy*> applicable;

        for (const auto& policy : policies) {
            if (
                policy.appliesTo(selectedPod) &&
                policy.isolatedDirections.count(direction)
            ) {
                applicable.push_back(&policy);
            }
        }

        // No applicable isolation means unrestricted traffic
        // for that direction.
        if (applicable.empty()) return true;

        // NetworkPolicies are additive.
        for (const auto* policy : applicable) {
            for (const auto& rule : policy->rules) {
                if (
                    rule.direction == direction &&
                    rule.matches(peer, protocol, port)
                ) {
                    return true;
                }
            }
        }

        return false;
    }

public:
    void addPolicy(NetworkPolicy policy) {
        auto duplicate = find_if(
            policies.begin(),
            policies.end(),
            [&](const NetworkPolicy& existing) {
                return existing.name == policy.name &&
                       existing.namespaceName == policy.namespaceName;
            }
        );

        if (duplicate != policies.end()) {
            throw ValidationError("Duplicate network policy.");
        }

        policies.push_back(move(policy));
    }

    bool allows(
        const Pod& source,
        const Pod& destination,
        Protocol protocol,
        int port
    ) const {

        validatePort(port);

        if (
            source.phase != PodPhase::Running ||
            destination.phase != PodPhase::Running
        ) {
            return false;
        }

        return allowedDirection(
            destination,
            source,
            PolicyDirection::Ingress,
            protocol,
            port
        ) && allowedDirection(
            source,
            destination,
            PolicyDirection::Egress,
            protocol,
            port
        );
    }

    size_t size() const {
        return policies.size();
    }
};

// ============================================================
// 7. INGRESS ROUTING
// ============================================================

struct IngressRoute {
    string host;
    string path;
    string namespaceName;
    string serviceName;
    int servicePort;
    bool tlsEnabled;
};

class IngressController {
private:
    const ServiceRegistry& registry;
    vector<IngressRoute> routes;

public:
    explicit IngressController(const ServiceRegistry& serviceRegistry)
        : registry(serviceRegistry) {}

    void addRoute(IngressRoute route) {
        validatePort(route.servicePort);

        if (
            route.host.empty() ||
            route.host.find(' ') != string::npos ||
            route.path.empty() ||
            route.path.front() != '/'
        ) {
            throw ValidationError("Invalid ingress route.");
        }

        const auto& service = registry.get(
            route.namespaceName,
            route.serviceName
        );

        if (service.port.port != route.servicePort) {
            throw ValidationError("Ingress backend port mismatch.");
        }

        auto duplicate = find_if(
            routes.begin(),
            routes.end(),
            [&](const IngressRoute& existing) {
                return existing.host == route.host &&
                       existing.path == route.path;
            }
        );

        if (duplicate != routes.end()) {
            throw ValidationError("Duplicate ingress route.");
        }

        routes.push_back(move(route));
    }

    pair<Pod*, int> resolve(
        const string& host,
        const string& path,
        bool https
    ) const {

        vector<const IngressRoute*> matches;

        for (const auto& route : routes) {
            if (
                route.host == host &&
                path.compare(0, route.path.size(), route.path) == 0
            ) {
                matches.push_back(&route);
            }
        }

        if (matches.empty()) {
            throw NetworkError("No matching ingress route.");
        }

        auto selected = *max_element(
            matches.begin(),
            matches.end(),
            [](const auto* a, const auto* b) {
                return a->path.size() < b->path.size();
            }
        );

        if (https && !selected->tlsEnabled) {
            throw NetworkError("TLS is not configured for this route.");
        }

        Pod& endpoint = registry.selectEndpoint(
            selected->namespaceName,
            selected->serviceName
        );

        return {&endpoint, selected->servicePort};
    }
};

// ============================================================
// 8. GOVERNANCE AND NETWORKING ENGINE
// ============================================================

class KubernetesNetwork {
private:
    map<string, unique_ptr<Node>> nodes;
    vector<unique_ptr<Pod>> pods;
    CNIPlugin cni{"example-cni"};
    ServiceRegistry serviceRegistry;
    PolicyEngine policyEngine;

public:
    void addNode(
        const string& name,
        const string& cidr,
        const string& internalIP
    ) {
        if (nodes.count(name)) {
            throw ValidationError("Duplicate node.");
        }

        nodes.emplace(
            name,
            make_unique<Node>(name, cidr, internalIP)
        );
    }

    Pod& createPod(
        const string& name,
        const string& ns,
        const string& nodeName,
        map<string, string> labels,
        map<string, int> ports
    ) {
        auto it = nodes.find(nodeName);

        if (it == nodes.end()) {
            throw ValidationError("Unknown node.");
        }

        auto pod = make_unique<Pod>(
            name, ns, nodeName, move(labels), move(ports)
        );

        cni.setupPod(*pod, *it->second);

        Pod& reference = *pod;
        serviceRegistry.registerPod(reference);
        pods.push_back(move(pod));

        return reference;
    }

    void addService(Service service) {
        serviceRegistry.registerService(move(service));
    }

    void addPolicy(NetworkPolicy policy) {
        policyEngine.addPolicy(move(policy));
    }

    bool connect(
        const string& sourceName,
        const string& destinationName,
        Protocol protocol,
        int port
    ) const {

        Pod* source = nullptr;
        Pod* destination = nullptr;

        for (const auto& pod : pods) {
            if (pod->name == sourceName) source = pod.get();
            if (pod->name == destinationName) destination = pod.get();
        }

        if (!source || !destination) {
            throw ValidationError("Unknown pod.");
        }

        return policyEngine.allows(
            *source,
            *destination,
            protocol,
            port
        );
    }

    ServiceRegistry& services() {
        return serviceRegistry;
    }

    size_t runningPods() const {
        return count_if(
            pods.begin(),
            pods.end(),
            [](const auto& pod) {
                return pod->phase == PodPhase::Running;
            }
        );
    }

    void printReport() const {
        cout << "\nPOD NETWORK REPORT\n";

        for (const auto& pod : pods) {
            cout << left << setw(15) << pod->name
                 << setw(18) << pod->ip
                 << setw(15) << pod->nodeName
                 << toString(pod->phase) << '\n';
        }

        cout << "Running pods: " << runningPods() << '\n';
        cout << "Policies: " << policyEngine.size() << '\n';
    }
};

// ============================================================
// 9. EXECUTABLE SCENARIO
// ============================================================

int main() {
    try {
        KubernetesNetwork cluster;

        cluster.addNode(
            "worker-1",
            "10.244.1.0/24",
            "192.168.1.10"
        );

        cluster.addNode(
            "worker-2",
            "10.244.2.0/24",
            "192.168.1.11"
        );

        Pod& frontend = cluster.createPod(
            "frontend",
            "production",
            "worker-1",
            {{"app", "frontend"}},
            {{"http", 8080}}
        );

        Pod& backend = cluster.createPod(
            "backend",
            "production",
            "worker-2",
            {{"app", "backend"}},
            {{"http", 8080}}
        );

        Pod& database = cluster.createPod(
            "database",
            "production",
            "worker-2",
            {{"app", "database"}},
            {{"postgres", 5432}}
        );

        cluster.addService(Service(
            "backend",
            "production",
            {{"app", "backend"}},
            ServicePort(80, 8080, Protocol::TCP)
        ));

        NetworkPolicy databasePolicy{
            "database-ingress",
            "production",
            {{"app", "database"}},
            {PolicyDirection::Ingress},
            {
                PolicyRule{
                    PolicyDirection::Ingress,
                    Protocol::TCP,
                    5432,
                    string("production"),
                    {{"app", "backend"}}
                }
            }
        };

        cluster.addPolicy(move(databasePolicy));

        bool frontendBackend = cluster.connect(
            frontend.name,
            backend.name,
            Protocol::TCP,
            8080
        );

        bool backendDatabase = cluster.connect(
            backend.name,
            database.name,
            Protocol::TCP,
            5432
        );

        bool frontendDatabase = cluster.connect(
            frontend.name,
            database.name,
            Protocol::TCP,
            5432
        );

        IngressController ingress(cluster.services());

        ingress.addRoute({
            "api.example.internal",
            "/api",
            "production",
            "backend",
            80,
            true
        });

        auto [endpoint, servicePort] = ingress.resolve(
            "api.example.internal",
            "/api/orders",
            true
        );

        cout << "\nCONNECTIVITY TESTS\n";

        cout << "Frontend -> Backend: "
             << (frontendBackend ? "ALLOWED" : "DENIED") << '\n';

        cout << "Backend -> Database: "
             << (backendDatabase ? "ALLOWED" : "DENIED") << '\n';

        cout << "Frontend -> Database: "
             << (frontendDatabase ? "ALLOWED" : "DENIED") << '\n';

        cout << "\nINGRESS\n";
        cout << "Backend pod: " << endpoint->name << '\n';
        cout << "Service port: " << servicePort << '\n';

        cluster.printReport();

        if (
            !frontendBackend ||
            !backendDatabase ||
            frontendDatabase
        ) {
            throw NetworkError("Connectivity assertions failed.");
        }

        // Empty endpoint failure.
        try {
            Service missing(
                "missing",
                "production",
                {{"app", "nonexistent"}},
                ServicePort(80, 8080, Protocol::TCP)
            );

            cluster.addService(missing);
            cluster.services().selectEndpoint(
                "production", "missing"
            );
        } catch (const NetworkError& error) {
            cout << "\nExpected endpoint failure: "
                 << error.what() << '\n';
        }

    } catch (const exception& error) {
        cerr << "Cluster failure: " << error.what() << '\n';
        return 1;
    }

    return 0;
}
