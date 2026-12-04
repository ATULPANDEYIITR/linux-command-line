#include <algorithm>
#include <cstdint>
#include <exception>
#include <iomanip>
#include <iostream>
#include <map>
#include <memory>
#include <set>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

/*
 * Kubernetes Multi-Service Resource and Scheduling Engine
 *
 * C++17
 * Standard library only.
 *
 * Models:
 * - Cluster capacity
 * - Nodes and resource allocation
 * - Deployments and replicas
 * - Pod scheduling
 * - Readiness and health
 * - Rolling updates
 * - Service discovery
 * - Deployment eligibility
 * - Failure handling
 */

enum class PodStatus {
    Pending,
    Running,
    Ready,
    Failed,
    Terminating
};

enum class DeploymentStatus {
    Created,
    Progressing,
    Available,
    Degraded,
    Failed
};

struct Resources {
    int cpuMillicores = 100;
    int memoryMiB = 128;

    void validate() const {
        if (cpuMillicores <= 0 || memoryMiB <= 0) {
            throw std::invalid_argument(
                "Resource requirements must be positive"
            );
        }
    }
};

struct ResourceCapacity {
    int cpuMillicores = 0;
    int memoryMiB = 0;
};

struct ApplicationDefinition {
    std::string name;
    std::string image;
    int port = 0;
    int replicas = 1;
    Resources resources;
    std::vector<std::string> dependencies;

    void validate() const {
        if (name.empty() || image.empty()) {
            throw std::invalid_argument(
                "Application name and image are required"
            );
        }

        if (port < 1 || port > 65535) {
            throw std::invalid_argument("Invalid application port");
        }

        if (replicas < 1 || replicas > 100) {
            throw std::invalid_argument(
                "Replica count must be between 1 and 100"
            );
        }

        resources.validate();
    }
};

class Node {
private:
    std::string name_;
    ResourceCapacity capacity_;
    ResourceCapacity allocated_;
    std::set<std::string> scheduledPods_;

public:
    Node(
        std::string name,
        ResourceCapacity capacity
    )
        : name_(std::move(name)),
          capacity_(capacity) {

        if (name_.empty() ||
            capacity_.cpuMillicores <= 0 ||
            capacity_.memoryMiB <= 0) {
            throw std::invalid_argument("Invalid node configuration");
        }
    }

    bool canSchedule(const Resources& resources) const {
        return
            allocated_.cpuMillicores + resources.cpuMillicores
                <= capacity_.cpuMillicores
            &&
            allocated_.memoryMiB + resources.memoryMiB
                <= capacity_.memoryMiB;
    }

    bool schedule(
        const std::string& podName,
        const Resources& resources
    ) {
        if (scheduledPods_.count(podName)) {
            return true;
        }

        if (!canSchedule(resources)) {
            return false;
        }

        allocated_.cpuMillicores += resources.cpuMillicores;
        allocated_.memoryMiB += resources.memoryMiB;

        scheduledPods_.insert(podName);

        return true;
    }

    void release(
        const std::string& podName,
        const Resources& resources
    ) {
        if (!scheduledPods_.erase(podName)) {
            return;
        }

        allocated_.cpuMillicores -= resources.cpuMillicores;
        allocated_.memoryMiB -= resources.memoryMiB;
    }

    const std::string& name() const {
        return name_;
    }

    const ResourceCapacity& allocated() const {
        return allocated_;
    }

    const ResourceCapacity& capacity() const {
        return capacity_;
    }
};

struct Pod {
    std::string name;
    std::string application;
    std::string image;
    std::string nodeName;
    PodStatus status = PodStatus::Pending;
    bool ready = false;
    int restartCount = 0;
};

class Scheduler {
private:
    std::vector<std::shared_ptr<Node>> nodes_;

public:
    void addNode(std::shared_ptr<Node> node) {
        if (!node) {
            throw std::invalid_argument("Node cannot be null");
        }

        for (const auto& existing : nodes_) {
            if (existing->name() == node->name()) {
                throw std::invalid_argument("Duplicate node name");
            }
        }

        nodes_.push_back(std::move(node));
    }

    std::string schedule(
        const Pod& pod,
        const Resources& resources
    ) {
        // First-fit scheduling is simple and has O(number of nodes)
        // scheduling complexity.
        for (const auto& node : nodes_) {
            if (node->schedule(pod.name, resources)) {
                return node->name();
            }
        }

        throw std::runtime_error(
            "Insufficient cluster capacity for pod " + pod.name
        );
    }

    void release(
        const Pod& pod,
        const Resources& resources
    ) {
        for (const auto& node : nodes_) {
            if (node->name() == pod.nodeName) {
                node->release(pod.name, resources);
                return;
            }
        }
    }

    const std::vector<std::shared_ptr<Node>>& nodes() const {
        return nodes_;
    }
};

class Deployment {
private:
    ApplicationDefinition definition_;
    std::vector<Pod> pods_;
    Scheduler& scheduler_;
    DeploymentStatus status_ = DeploymentStatus::Created;
    int generation_ = 1;

    void refreshStatus() {
        const int ready = static_cast<int>(
            std::count_if(
                pods_.begin(),
                pods_.end(),
                [](const Pod& pod) {
                    return pod.ready;
                }
            )
        );

        if (ready == static_cast<int>(pods_.size()) && ready > 0) {
            status_ = DeploymentStatus::Available;
        } else if (ready > 0) {
            status_ = DeploymentStatus::Degraded;
        } else {
            status_ = DeploymentStatus::Failed;
        }
    }

    Pod createPod(int index, const std::string& image) {
        Pod pod;

        pod.name = definition_.name + "-" + std::to_string(index);
        pod.application = definition_.name;
        pod.image = image;

        pod.nodeName = scheduler_.schedule(
            pod,
            definition_.resources
        );

        pod.status = PodStatus::Running;

        // The simulation assumes the health and readiness checks pass.
        pod.ready = true;
        pod.status = PodStatus::Ready;

        return pod;
    }

public:
    Deployment(
        ApplicationDefinition definition,
        Scheduler& scheduler
    )
        : definition_(std::move(definition)),
          scheduler_(scheduler) {

        definition_.validate();
    }

    void deploy() {
        if (!pods_.empty()) {
            throw std::runtime_error("Deployment already initialized");
        }

        status_ = DeploymentStatus::Progressing;

        try {
            std::vector<Pod> created;

            for (int i = 0; i < definition_.replicas; ++i) {
                created.push_back(
                    createPod(i, definition_.image)
                );
            }

            pods_ = std::move(created);
            refreshStatus();

        } catch (...) {
            for (const auto& pod : pods_) {
                scheduler_.release(pod, definition_.resources);
            }

            pods_.clear();
            status_ = DeploymentStatus::Failed;

            throw;
        }
    }

    void scale(int replicas) {
        if (replicas < 1 || replicas > 100) {
            throw std::invalid_argument(
                "Invalid replica count"
            );
        }

        const int current = static_cast<int>(pods_.size());

        if (replicas > current) {
            std::vector<Pod> additions;

            try {
                for (int i = current; i < replicas; ++i) {
                    additions.push_back(
                        createPod(i, definition_.image)
                    );
                }
            } catch (...) {
                for (const auto& pod : additions) {
                    scheduler_.release(
                        pod,
                        definition_.resources
                    );
                }

                throw;
            }

            pods_.insert(
                pods_.end(),
                additions.begin(),
                additions.end()
            );

        } else if (replicas < current) {
            for (int i = replicas; i < current; ++i) {
                pods_[i].status = PodStatus::Terminating;
                pods_[i].ready = false;

                scheduler_.release(
                    pods_[i],
                    definition_.resources
                );
            }

            pods_.resize(replicas);
        }

        definition_.replicas = replicas;
        ++generation_;

        refreshStatus();
    }

    void rollingUpdate(const std::string& newImage) {
        if (newImage.empty()) {
            throw std::invalid_argument("Image cannot be empty");
        }

        std::vector<Pod> previous = pods_;
        const std::string oldImage = definition_.image;

        try {
            for (std::size_t i = 0; i < pods_.size(); ++i) {
                const int readyCount = availableReplicas();

                if (readyCount <= 1 && pods_.size() > 1) {
                    throw std::runtime_error(
                        "Insufficient available replicas"
                    );
                }

                Pod replacement = createPod(
                    static_cast<int>(i),
                    newImage
                );

                scheduler_.release(
                    pods_[i],
                    definition_.resources
                );

                pods_[i] = std::move(replacement);
            }

            definition_.image = newImage;
            ++generation_;

            refreshStatus();

        } catch (...) {
            for (const auto& pod : pods_) {
                scheduler_.release(
                    pod,
                    definition_.resources
                );
            }

            pods_.clear();

            try {
                for (const auto& oldPod : previous) {
                    Pod restored = createPod(
                        static_cast<int>(pods_.size()),
                        oldPod.image
                    );

                    pods_.push_back(std::move(restored));
                }

                definition_.image = oldImage;
                refreshStatus();

            } catch (...) {
                status_ = DeploymentStatus::Failed;
                throw;
            }

            throw;
        }
    }

    int availableReplicas() const {
        return static_cast<int>(
            std::count_if(
                pods_.begin(),
                pods_.end(),
                [](const Pod& pod) {
                    return pod.ready;
                }
            )
        );
    }

    int desiredReplicas() const {
        return definition_.replicas;
    }

    const std::string& name() const {
        return definition_.name;
    }

    const std::string& image() const {
        return definition_.image;
    }

    const std::vector<std::string>& dependencies() const {
        return definition_.dependencies;
    }

    DeploymentStatus status() const {
        return status_;
    }

    void print() const {
        std::cout
            << "\nDeployment: " << definition_.name
            << "\nImage: " << definition_.image
            << "\nDesired replicas: " << definition_.replicas
            << "\nAvailable replicas: " << availableReplicas()
            << "\nGeneration: " << generation_
            << "\nPods:\n";

        for (const auto& pod : pods_) {
            std::cout
                << "  " << pod.name
                << " | " << pod.nodeName
                << " | " << pod.image
                << " | " << (pod.ready ? "Ready" : "Not Ready")
                << '\n';
        }
    }
};

class Cluster {
private:
    Scheduler scheduler_;
    std::map<std::string, std::unique_ptr<Deployment>> deployments_;

public:
    void addNode(
        const std::string& name,
        int cpu,
        int memory
    ) {
        scheduler_.addNode(
            std::make_shared<Node>(
                name,
                ResourceCapacity{cpu, memory}
            )
        );
    }

    void addDeployment(ApplicationDefinition definition) {
        definition.validate();

        if (deployments_.count(definition.name)) {
            throw std::invalid_argument(
                "Duplicate deployment: " + definition.name
            );
        }

        const std::string name = definition.name;

        deployments_[name] = std::make_unique<Deployment>(
            std::move(definition),
            scheduler_
        );
    }

    void validateDependencies() const {
        for (const auto& entry : deployments_) {
            for (const auto& dependency :
                 entry.second->dependencies()) {

                if (!deployments_.count(dependency)) {
                    throw std::runtime_error(
                        "Unknown dependency: " + dependency
                    );
                }
            }
        }
    }

    void deployAll() {
        validateDependencies();

        std::set<std::string> completed;
        std::set<std::string> active;

        while (completed.size() < deployments_.size()) {
            bool progress = false;

            for (const auto& entry : deployments_) {
                const std::string& name = entry.first;

                if (completed.count(name)) {
                    continue;
                }

                if (active.count(name)) {
                    throw std::runtime_error(
                        "Circular dependency detected"
                    );
                }

                bool dependenciesReady = true;

                for (const auto& dependency :
                     entry.second->dependencies()) {

                    if (!completed.count(dependency)) {
                        dependenciesReady = false;
                        break;
                    }
                }

                if (!dependenciesReady) {
                    continue;
                }

                active.insert(name);
                entry.second->deploy();
                active.erase(name);

                completed.insert(name);
                progress = true;
            }

            if (!progress) {
                throw std::runtime_error(
                    "Dependency cycle or blocked deployment"
                );
            }
        }
    }

    Deployment& get(const std::string& name) {
        auto iterator = deployments_.find(name);

        if (iterator == deployments_.end()) {
            throw std::runtime_error(
                "Unknown deployment: " + name
            );
        }

        return *iterator->second;
    }

    void printCluster() const {
        std::cout << "\nCLUSTER RESOURCE ALLOCATION\n";

        for (const auto& node : scheduler_.nodes()) {
            std::cout
                << node->name()
                << " CPU: "
                << node->allocated().cpuMillicores
                << "/"
                << node->capacity().cpuMillicores
                << "m, Memory: "
                << node->allocated().memoryMiB
                << "/"
                << node->capacity().memoryMiB
                << "Mi\n";
        }
    }

    void printDeployments() const {
        for (const auto& entry : deployments_) {
            entry.second->print();
        }
    }
};

void runTests() {
    Cluster cluster;

    cluster.addNode("worker-1", 4000, 8192);
    cluster.addNode("worker-2", 4000, 8192);

    ApplicationDefinition test{
        "test-service",
        "nginx:1.27",
        8080,
        2,
        Resources{250, 256},
        {}
    };

    cluster.addDeployment(test);
    cluster.deployAll();

    Deployment& deployment = cluster.get("test-service");

    if (deployment.availableReplicas() != 2) {
        throw std::runtime_error("Initial deployment test failed");
    }

    deployment.scale(4);

    if (deployment.availableReplicas() != 4) {
        throw std::runtime_error("Scaling test failed");
    }

    deployment.scale(2);
    deployment.rollingUpdate("nginx:1.28");

    if (deployment.image() != "nginx:1.28") {
        throw std::runtime_error("Update test failed");
    }

    try {
        deployment.scale(0);
        throw std::runtime_error("Invalid scaling was accepted");
    } catch (const std::invalid_argument&) {
        // Expected validation failure.
    }

    std::cout << "All C++17 tests passed.\n";
}

int main() {
    try {
        runTests();

        Cluster cluster;

        cluster.addNode("worker-1", 4000, 8192);
        cluster.addNode("worker-2", 4000, 8192);
        cluster.addNode("worker-3", 4000, 8192);

        const Resources small{250, 256};
        const Resources medium{500, 512};
        const Resources database{1000, 1024};

        cluster.addDeployment({
            "postgres",
            "postgres:17",
            5432,
            1,
            database,
            {}
        });

        cluster.addDeployment({
            "redis",
            "redis:7.4",
            6379,
            1,
            small,
            {}
        });

        cluster.addDeployment({
            "user-service",
            "nginx:1.27",
            8001,
            2,
            medium,
            {"postgres"}
        });

        cluster.addDeployment({
            "product-service",
            "nginx:1.27",
            8002,
            2,
            medium,
            {"postgres", "redis"}
        });

        cluster.addDeployment({
            "order-service",
            "nginx:1.27",
            8003,
            2,
            medium,
            {"postgres", "redis"}
        });

        cluster.addDeployment({
            "api-gateway",
            "nginx:1.27",
            8080,
            3,
            medium,
            {
                "user-service",
                "product-service",
                "order-service"
            }
        });

        cluster.deployAll();

        cluster.get("user-service").scale(4);

        cluster.get("product-service").rollingUpdate(
            "nginx:1.28"
        );

        cluster.printDeployments();
        cluster.printCluster();

        std::cout << "\nCluster simulation completed.\n";

        return 0;

    } catch (const std::exception& error) {
        std::cerr
            << "Cluster error: "
            << error.what()
            << '\n';

        return 1;
    }
}
