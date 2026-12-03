#include <algorithm>
#include <cmath>
#include <iomanip>
#include <iostream>
#include <map>
#include <numeric>
#include <stdexcept>
#include <string>
#include <vector>

using namespace std;

/*
 * Kubernetes Cluster Governance and Scaling Engine
 *
 * C++17 implementation of:
 * - HPA replica calculations
 * - VPA resource recommendations
 * - Cluster Autoscaling
 * - Resource requests and limits
 * - Pod scheduling
 * - Merge-free reconciliation of cluster state
 * - Capacity and eligibility validation
 */

enum class PodStatus {
    Pending,
    Running,
    Terminated
};

enum class ScalingAction {
    ScaleUp,
    ScaleDown,
    Stable
};

struct Resources {
    double cpuRequest;
    double memoryRequest;
    double cpuLimit;
    double memoryLimit;

    void validate() const {
        if (
            !isfinite(cpuRequest) ||
            !isfinite(memoryRequest) ||
            !isfinite(cpuLimit) ||
            !isfinite(memoryLimit) ||
            cpuRequest <= 0 ||
            memoryRequest <= 0 ||
            cpuLimit <= 0 ||
            memoryLimit <= 0
        ) {
            throw invalid_argument("Invalid resource configuration");
        }

        if (
            cpuRequest > cpuLimit ||
            memoryRequest > memoryLimit
        ) {
            throw invalid_argument(
                "Resource request cannot exceed its limit"
            );
        }
    }
};

class Pod {
private:
    string id;
    Resources resources;
    PodStatus status;
    double cpuUsage;
    double memoryUsage;
    bool ready;
    int restarts;

public:
    Pod(const string& name, const Resources& spec)
        : id(name),
          resources(spec),
          status(PodStatus::Pending),
          cpuUsage(0),
          memoryUsage(0),
          ready(false),
          restarts(0) {
        resources.validate();
    }

    const string& getId() const {
        return id;
    }

    const Resources& getResources() const {
        return resources;
    }

    PodStatus getStatus() const {
        return status;
    }

    bool isReady() const {
        return ready && status == PodStatus::Running;
    }

    void activate() {
        if (status == PodStatus::Terminated) {
            throw runtime_error("Cannot activate terminated pod");
        }

        status = PodStatus::Running;
        ready = true;
    }

    void updateUsage(double cpu, double memory) {
        if (
            !isfinite(cpu) ||
            !isfinite(memory) ||
            cpu < 0 ||
            memory < 0
        ) {
            throw invalid_argument("Invalid resource usage");
        }

        if (status != PodStatus::Running) {
            throw runtime_error("Pod is not running");
        }

        if (memory > resources.memoryLimit) {
            status = PodStatus::Terminated;
            ready = false;
            restarts++;

            cout << "OOMKilled: " << id << '\n';
            return;
        }

        if (cpu > resources.cpuLimit) {
            cout << "CPU throttling: " << id << '\n';
        }

        cpuUsage = min(cpu, resources.cpuLimit);
        memoryUsage = memory;
    }

    double cpuUtilization() const {
        return cpuUsage / resources.cpuRequest * 100.0;
    }

    double memoryUtilization() const {
        return memoryUsage / resources.memoryRequest * 100.0;
    }

    void terminate() {
        status = PodStatus::Terminated;
        ready = false;
    }
};

struct HPAPolicy {
    int minReplicas = 2;
    int maxReplicas = 10;
    double targetCPU = 70;
    double targetMemory = 80;
    double tolerance = 0.10;
    int maximumScaleUp = 4;
    int maximumScaleDown = 2;

    void validate() const {
        if (
            minReplicas < 1 ||
            maxReplicas < minReplicas ||
            targetCPU <= 0 ||
            targetCPU > 100 ||
            targetMemory <= 0 ||
            targetMemory > 100 ||
            tolerance < 0 ||
            tolerance >= 1 ||
            maximumScaleUp < 1 ||
            maximumScaleDown < 1
        ) {
            throw invalid_argument("Invalid HPA policy");
        }
    }
};

class Deployment {
private:
    string name;
    Resources resources;
    HPAPolicy policy;
    vector<Pod> pods;
    int sequence = 0;

public:
    Deployment(
        const string& deploymentName,
        const Resources& spec,
        const HPAPolicy& hpa,
        int initialReplicas
    )
        : name(deploymentName),
          resources(spec),
          policy(hpa) {

        resources.validate();
        policy.validate();

        if (
            initialReplicas < policy.minReplicas ||
            initialReplicas > policy.maxReplicas
        ) {
            throw invalid_argument("Invalid initial replica count");
        }

        scale(initialReplicas);
    }

    const string& getName() const {
        return name;
    }

    const HPAPolicy& getPolicy() const {
        return policy;
    }

    vector<Pod>& getPods() {
        return pods;
    }

    const vector<Pod>& getPods() const {
        return pods;
    }

    int replicaCount() const {
        return static_cast<int>(pods.size());
    }

    int readyCount() const {
        return static_cast<int>(
            count_if(
                pods.begin(),
                pods.end(),
                [](const Pod& pod) {
                    return pod.isReady();
                }
            )
        );
    }

    void scale(int desired) {
        if (
            desired < policy.minReplicas ||
            desired > policy.maxReplicas
        ) {
            throw invalid_argument("Replica count violates HPA bounds");
        }

        while (static_cast<int>(pods.size()) < desired) {
            string id = name + "-pod-" + to_string(++sequence);
            pods.emplace_back(id, resources);
        }

        while (static_cast<int>(pods.size()) > desired) {
            pods.back().terminate();
            pods.pop_back();
        }
    }

    pair<double, double> averageUtilization() const {
        double cpu = 0;
        double memory = 0;
        int count = 0;

        for (const auto& pod : pods) {
            if (!pod.isReady()) continue;

            cpu += pod.cpuUtilization();
            memory += pod.memoryUtilization();
            count++;
        }

        if (count == 0) {
            throw runtime_error("No ready pods available for metrics");
        }

        return {
            cpu / count,
            memory / count
        };
    }
};

class HorizontalAutoscaler {
public:
    ScalingAction reconcile(Deployment& deployment) const {
        const int current = deployment.replicaCount();

        auto [cpu, memory] = deployment.averageUtilization();

        const auto& policy = deployment.getPolicy();

        double cpuRatio = cpu / policy.targetCPU;
        double memoryRatio = memory / policy.targetMemory;

        double ratio = max(cpuRatio, memoryRatio);

        if (abs(ratio - 1.0) <= policy.tolerance) {
            return ScalingAction::Stable;
        }

        int desired = static_cast<int>(
            ceil(current * ratio)
        );

        if (desired > current) {
            desired = min(
                desired,
                current + policy.maximumScaleUp
            );
        } else {
            desired = max(
                desired,
                current - policy.maximumScaleDown
            );
        }

        desired = max(
            policy.minReplicas,
            min(desired, policy.maxReplicas)
        );

        deployment.scale(desired);

        if (desired > current) {
            return ScalingAction::ScaleUp;
        }

        if (desired < current) {
            return ScalingAction::ScaleDown;
        }

        return ScalingAction::Stable;
    }
};

struct VPARecommendation {
    double cpuRequest;
    double memoryRequest;
};

class VerticalAutoscaler {
private:
    static double percentile(
        vector<double> values,
        double p
    ) {
        if (values.empty()) {
            throw invalid_argument("Empty VPA samples");
        }

        sort(values.begin(), values.end());

        size_t index = static_cast<size_t>(
            ceil(values.size() * p) - 1
        );

        return values[index];
    }

public:
    VPARecommendation recommend(
        const vector<pair<double, double>>& samples,
        const Resources& current
    ) const {
        if (samples.empty()) {
            throw invalid_argument("VPA requires samples");
        }

        vector<double> cpu;
        vector<double> memory;

        for (const auto& sample : samples) {
            if (
                !isfinite(sample.first) ||
                !isfinite(sample.second) ||
                sample.first < 0 ||
                sample.second < 0
            ) {
                throw invalid_argument("Invalid VPA sample");
            }

            cpu.push_back(sample.first);
            memory.push_back(sample.second);
        }

        double recommendedCPU = min(
            current.cpuLimit,
            max(0.05, percentile(cpu, 0.90) * 1.20)
        );

        double recommendedMemory = min(
            current.memoryLimit,
            max(32.0, percentile(memory, 0.90) * 1.20)
        );

        return {
            recommendedCPU,
            recommendedMemory
        };
    }
};

class Node {
private:
    string id;
    double cpuCapacity;
    double memoryCapacity;
    vector<Pod*> pods;

public:
    Node(
        const string& nodeId,
        double cpu,
        double memory
    )
        : id(nodeId),
          cpuCapacity(cpu),
          memoryCapacity(memory) {

        if (cpu <= 0 || memory <= 0) {
            throw invalid_argument("Invalid node capacity");
        }
    }

    const string& getId() const {
        return id;
    }

    double allocatedCPU() const {
        double total = 0;

        for (const Pod* pod : pods) {
            if (pod->getStatus() != PodStatus::Terminated) {
                total += pod->getResources().cpuRequest;
            }
        }

        return total;
    }

    double allocatedMemory() const {
        double total = 0;

        for (const Pod* pod : pods) {
            if (pod->getStatus() != PodStatus::Terminated) {
                total += pod->getResources().memoryRequest;
            }
        }

        return total;
    }

    bool canSchedule(const Pod& pod) const {
        return (
            allocatedCPU() + pod.getResources().cpuRequest
                <= cpuCapacity &&
            allocatedMemory() + pod.getResources().memoryRequest
                <= memoryCapacity
        );
    }

    bool schedule(Pod& pod) {
        if (!canSchedule(pod)) {
            return false;
        }

        pods.push_back(&pod);
        pod.activate();

        return true;
    }

    size_t podCount() const {
        return pods.size();
    }
};

class ClusterAutoscaler {
private:
    vector<Node> nodes;
    int maxNodes;
    double nodeCPU;
    double nodeMemory;
    int sequence;

public:
    ClusterAutoscaler(
        vector<Node> initialNodes,
        int maximumNodes,
        double cpu,
        double memory
    )
        : nodes(move(initialNodes)),
          maxNodes(maximumNodes),
          nodeCPU(cpu),
          nodeMemory(memory),
          sequence(static_cast<int>(nodes.size())) {

        if (
            maxNodes < static_cast<int>(nodes.size()) ||
            cpu <= 0 ||
            memory <= 0
        ) {
            throw invalid_argument("Invalid cluster configuration");
        }
    }

    void schedule(Deployment& deployment) {
        vector<Pod*> pending;

        for (auto& pod : deployment.getPods()) {
            if (pod.getStatus() == PodStatus::Pending) {
                pending.push_back(&pod);
            }
        }

        vector<Pod*> unscheduled;

        for (Pod* pod : pending) {
            bool scheduled = false;

            for (auto& node : nodes) {
                if (node.schedule(*pod)) {
                    scheduled = true;
                    break;
                }
            }

            if (!scheduled) {
                unscheduled.push_back(pod);
            }
        }

        while (
            !unscheduled.empty() &&
            static_cast<int>(nodes.size()) < maxNodes
        ) {
            nodes.emplace_back(
                "node-" + to_string(++sequence),
                nodeCPU,
                nodeMemory
            );

            Node& node = nodes.back();

            vector<Pod*> remaining;

            for (Pod* pod : unscheduled) {
                if (!node.schedule(*pod)) {
                    remaining.push_back(pod);
                }
            }

            unscheduled = move(remaining);
        }

        if (!unscheduled.empty()) {
            throw runtime_error(
                "Maximum cluster capacity reached"
            );
        }
    }

    void report() const {
        cout << "\nCLUSTER REPORT\n";

        for (const auto& node : nodes) {
            cout << node.getId()
                 << " | CPU: " << node.allocatedCPU()
                 << " | Memory: " << node.allocatedMemory()
                 << " | Pods: " << node.podCount()
                 << '\n';
        }
    }

    size_t nodeCount() const {
        return nodes.size();
    }
};

string actionName(ScalingAction action) {
    switch (action) {
        case ScalingAction::ScaleUp:
            return "SCALE_UP";
        case ScalingAction::ScaleDown:
            return "SCALE_DOWN";
        default:
            return "STABLE";
    }
}

void runTests() {
    Resources invalid{2, 256, 1, 512};

    try {
        invalid.validate();
        throw runtime_error("Invalid resource test failed");
    } catch (const invalid_argument&) {
        // Expected validation failure.
    }

    Resources resources{0.5, 256, 1.0, 512};

    HPAPolicy policy;
    policy.validate();

    Deployment deployment(
        "test-api",
        resources,
        policy,
        2
    );

    for (auto& pod : deployment.getPods()) {
        pod.activate();
        pod.updateUsage(0.9, 200);
    }

    HorizontalAutoscaler hpa;

    ScalingAction action = hpa.reconcile(deployment);

    if (action != ScalingAction::ScaleUp) {
        throw runtime_error("HPA scale-up test failed");
    }

    VerticalAutoscaler vpa;

    auto recommendation = vpa.recommend(
        {{0.2, 100}, {0.5, 200}, {0.8, 300}},
        resources
    );

    if (
        recommendation.cpuRequest <= 0 ||
        recommendation.memoryRequest <= 0
    ) {
        throw runtime_error("VPA test failed");
    }

    cout << "All C++17 tests passed.\n";
}

int main() {
    try {
        runTests();

        cout << fixed << setprecision(2);
        cout << "\nKUBERNETES SCALING ENGINE\n";
        cout << "========================\n";

        Resources resources{
            0.5,
            256,
            1.0,
            512
        };

        HPAPolicy policy;
        policy.minReplicas = 2;
        policy.maxReplicas = 10;
        policy.targetCPU = 70;
        policy.targetMemory = 80;
        policy.maximumScaleUp = 4;
        policy.maximumScaleDown = 2;

        Deployment deployment(
            "order-api",
            resources,
            policy,
            2
        );

        vector<Node> initialNodes;
        initialNodes.emplace_back(
            "node-1",
            4,
            2048
        );

        ClusterAutoscaler cluster(
            move(initialNodes),
            5,
            4,
            2048
        );

        HorizontalAutoscaler hpa;

        cluster.schedule(deployment);

        vector<pair<double, double>> loads{
            {0.20, 100},
            {0.30, 150},
            {0.55, 220},
            {0.80, 300},
            {0.95, 350},
            {0.30, 150}
        };

        int iteration = 0;

        for (const auto& load : loads) {
            cout << "\nIteration " << ++iteration << '\n';

            for (auto& pod : deployment.getPods()) {
                if (pod.isReady()) {
                    pod.updateUsage(
                        load.first,
                        load.second
                    );
                }
            }

            ScalingAction action = hpa.reconcile(deployment);

            cluster.schedule(deployment);

            auto [cpu, memory] =
                deployment.averageUtilization();

            cout << "Scaling action: "
                 << actionName(action) << '\n';

            cout << "Replicas: "
                 << deployment.replicaCount() << '\n';

            cout << "Ready pods: "
                 << deployment.readyCount() << '\n';

            cout << "CPU utilization: "
                 << cpu << "%\n";

            cout << "Memory utilization: "
                 << memory << "%\n";

            cout << "Cluster nodes: "
                 << cluster.nodeCount() << '\n';
        }

        VerticalAutoscaler vpa;

        auto recommendation = vpa.recommend(
            {
                {0.30, 120},
                {0.40, 180},
                {0.50, 220},
                {0.65, 270},
                {0.80, 320}
            },
            resources
        );

        cout << "\nVPA RECOMMENDATION\n";
        cout << "CPU request: "
             << recommendation.cpuRequest << '\n';

        cout << "Memory request: "
             << recommendation.memoryRequest << '\n';

        cluster.report();

        cout << "\nSimulation completed.\n";

    } catch (const exception& error) {
        cerr << "Execution error: "
             << error.what() << '\n';

        return 1;
    }

    return 0;
}
