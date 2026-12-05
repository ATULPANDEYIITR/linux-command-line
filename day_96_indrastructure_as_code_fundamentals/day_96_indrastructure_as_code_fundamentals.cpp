#include <algorithm>
#include <chrono>
#include <cstdint>
#include <exception>
#include <functional>
#include <iomanip>
#include <iostream>
#include <map>
#include <optional>
#include <queue>
#include <set>
#include <sstream>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

/*
 * Infrastructure as Code: Repository and Governance Engine
 *
 * C++17
 * Standard library only.
 *
 * Models:
 * - Declarative infrastructure
 * - Resource dependency graphs
 * - Infrastructure plans
 * - Resource state
 * - Configuration drift
 * - Security policies
 * - Deployment eligibility
 * - Safe deployment ordering
 * - Change auditing
 */

enum class ResourceType {
    Network,
    Firewall,
    Server,
    Database,
    Storage
};

enum class Action {
    Create,
    Update,
    Delete,
    NoChange
};

enum class CheckStatus {
    Passed,
    Failed,
    Missing
};

enum class DeploymentStatus {
    Pending,
    Running,
    Succeeded,
    Failed
};

std::string toString(ResourceType type) {
    switch (type) {
        case ResourceType::Network: return "Network";
        case ResourceType::Firewall: return "Firewall";
        case ResourceType::Server: return "Server";
        case ResourceType::Database: return "Database";
        case ResourceType::Storage: return "Storage";
    }

    throw std::logic_error("Unknown resource type.");
}

std::string toString(Action action) {
    switch (action) {
        case Action::Create: return "CREATE";
        case Action::Update: return "UPDATE";
        case Action::Delete: return "DELETE";
        case Action::NoChange: return "NO_CHANGE";
    }

    throw std::logic_error("Unknown action.");
}


// ============================================================
// 1. Domain structures
// ============================================================

struct Resource {
    std::string id;
    ResourceType type;
    std::map<std::string, std::string> properties;
    std::vector<std::string> dependencies;

    void validate() const {
        if (id.empty()) {
            throw std::invalid_argument(
                "Resource identifier cannot be empty."
            );
        }

        if (properties.empty()) {
            throw std::invalid_argument(
                "Resource must contain configuration properties."
            );
        }

        std::unordered_set<std::string> unique;

        for (const auto& dependency : dependencies) {
            if (dependency == id) {
                throw std::invalid_argument(
                    "Self-dependency is prohibited."
                );
            }

            if (!unique.insert(dependency).second) {
                throw std::invalid_argument(
                    "Duplicate dependency detected."
                );
            }
        }
    }

    bool operator==(const Resource& other) const {
        return id == other.id
            && type == other.type
            && properties == other.properties
            && dependencies == other.dependencies;
    }
};

struct StatusCheck {
    std::string name;
    CheckStatus status;
};

struct ProtectionPolicy {
    bool protectedBranch = true;
    bool directPushAllowed = false;
    bool forcePushAllowed = false;
    bool deletionAllowed = false;
    bool requireEncryption = true;
    bool requireMonitoring = true;
    bool requirePassedChecks = true;
    bool requireApprovedPlan = true;
};

struct PlanEntry {
    std::string resourceId;
    Action action;
    std::optional<Resource> desired;
    std::optional<Resource> current;
};

struct DeploymentReport {
    DeploymentStatus status = DeploymentStatus::Pending;
    int created = 0;
    int updated = 0;
    int deleted = 0;
    int unchanged = 0;
    std::vector<std::string> violations;
};


// ============================================================
// 2. Resource configuration helpers
// ============================================================

std::string getProperty(
    const Resource& resource,
    const std::string& key
) {
    auto it = resource.properties.find(key);

    if (it == resource.properties.end()) {
        return "";
    }

    return it->second;
}

bool propertyIsTrue(
    const Resource& resource,
    const std::string& key
) {
    return getProperty(resource, key) == "true";
}


// ============================================================
// 3. Dependency graph
// ============================================================

class DependencyGraph {

private:
    std::map<std::string, Resource> resources;

public:

    void addResource(const Resource& resource) {
        resource.validate();

        if (resources.count(resource.id)) {
            throw std::invalid_argument(
                "Duplicate resource: " + resource.id
            );
        }

        resources.emplace(resource.id, resource);
    }

    const std::map<std::string, Resource>& getResources() const {
        return resources;
    }

    void validateReferences() const {
        for (const auto& [id, resource] : resources) {
            for (const auto& dependency : resource.dependencies) {
                if (!resources.count(dependency)) {
                    throw std::invalid_argument(
                        id + " depends on missing resource " + dependency
                    );
                }
            }
        }
    }

    std::vector<std::string> topologicalSort() const {
        validateReferences();

        std::map<std::string, int> indegree;
        std::map<std::string, std::vector<std::string>> children;

        for (const auto& [id, resource] : resources) {
            indegree[id] = 0;
            children[id] = {};
        }

        for (const auto& [id, resource] : resources) {
            for (const auto& dependency : resource.dependencies) {
                ++indegree[id];
                children[dependency].push_back(id);
            }
        }

        std::priority_queue<
            std::string,
            std::vector<std::string>,
            std::greater<std::string>
        > ready;

        for (const auto& [id, degree] : indegree) {
            if (degree == 0) {
                ready.push(id);
            }
        }

        std::vector<std::string> result;

        while (!ready.empty()) {
            std::string current = ready.top();
            ready.pop();

            result.push_back(current);

            for (const auto& child : children[current]) {
                --indegree[child];

                if (indegree[child] == 0) {
                    ready.push(child);
                }
            }
        }

        if (result.size() != resources.size()) {
            throw std::runtime_error(
                "Infrastructure dependency cycle detected."
            );
        }

        return result;
    }
};


// ============================================================
// 4. Configuration validation and governance
// ============================================================

class GovernanceEngine {

private:
    ProtectionPolicy policy;

public:

    explicit GovernanceEngine(ProtectionPolicy configuration)
        : policy(configuration) {}

    std::vector<std::string> evaluate(
        const DependencyGraph& graph
    ) const {

        std::vector<std::string> errors;

        for (const auto& [id, resource] : graph.getResources()) {

            if (
                resource.type == ResourceType::Server &&
                getProperty(resource, "size") != "small" &&
                getProperty(resource, "size") != "medium" &&
                getProperty(resource, "size") != "large"
            ) {
                errors.push_back(
                    id + ": Invalid server size."
                );
            }

            if (
                resource.type == ResourceType::Server &&
                propertyIsTrue(resource, "public_ip")
            ) {
                errors.push_back(
                    id + ": Public IP is not permitted."
                );
            }

            if (
                resource.type == ResourceType::Database &&
                policy.requireEncryption &&
                !propertyIsTrue(resource, "encryption")
            ) {
                errors.push_back(
                    id + ": Database encryption is required."
                );
            }

            if (
                resource.type == ResourceType::Database &&
                propertyIsTrue(resource, "public_access")
            ) {
                errors.push_back(
                    id + ": Public database access is prohibited."
                );
            }

            if (
                resource.type == ResourceType::Storage &&
                propertyIsTrue(resource, "public_access")
            ) {
                errors.push_back(
                    id + ": Public storage access is prohibited."
                );
            }

            if (
                policy.requireMonitoring &&
                resource.type == ResourceType::Server &&
                !propertyIsTrue(resource, "monitoring")
            ) {
                errors.push_back(
                    id + ": Monitoring must be enabled."
                );
            }
        }

        return errors;
    }

    const ProtectionPolicy& getPolicy() const {
        return policy;
    }
};


// ============================================================
// 5. Infrastructure planning
// ============================================================

class Planner {

public:

    static std::vector<PlanEntry> generate(
        const DependencyGraph& desired,
        const std::map<std::string, Resource>& current
    ) {
        std::vector<PlanEntry> plan;

        std::set<std::string> ids;

        for (const auto& [id, resource] : desired.getResources()) {
            ids.insert(id);
        }

        for (const auto& [id, resource] : current) {
            ids.insert(id);
        }

        for (const auto& id : ids) {
            auto target = desired.getResources().find(id);
            auto existing = current.find(id);

            bool hasTarget =
                target != desired.getResources().end();

            bool hasCurrent =
                existing != current.end();

            PlanEntry entry;
            entry.resourceId = id;

            if (hasTarget) {
                entry.desired = target->second;
            }

            if (hasCurrent) {
                entry.current = existing->second;
            }

            if (hasTarget && !hasCurrent) {
                entry.action = Action::Create;

            } else if (!hasTarget && hasCurrent) {
                entry.action = Action::Delete;

            } else if (!(target->second == existing->second)) {
                entry.action = Action::Update;

            } else {
                entry.action = Action::NoChange;
            }

            plan.push_back(std::move(entry));
        }

        return plan;
    }
};


// ============================================================
// 6. Automated status checks
// ============================================================

class CheckEngine {

public:

    static std::vector<StatusCheck> evaluate(
        const DependencyGraph& graph
    ) {
        std::vector<StatusCheck> checks;

        checks.push_back({
            "dependency-validation",
            CheckStatus::Passed
        });

        checks.push_back({
            "resource-configuration-validation",
            CheckStatus::Passed
        });

        for (const auto& [id, resource] : graph.getResources()) {

            if (resource.type == ResourceType::Database) {
                checks.push_back({
                    "database-encryption-" + id,
                    propertyIsTrue(resource, "encryption")
                        ? CheckStatus::Passed
                        : CheckStatus::Failed
                });
            }

            if (resource.type == ResourceType::Server) {
                checks.push_back({
                    "server-monitoring-" + id,
                    propertyIsTrue(resource, "monitoring")
                        ? CheckStatus::Passed
                        : CheckStatus::Failed
                });
            }
        }

        return checks;
    }

    static bool allPassed(
        const std::vector<StatusCheck>& checks
    ) {
        return std::all_of(
            checks.begin(),
            checks.end(),
            [](const StatusCheck& check) {
                return check.status == CheckStatus::Passed;
            }
        );
    }
};


// ============================================================
// 7. Merge-eligibility-style deployment enforcement
// ============================================================

class DeploymentEligibility {

public:

    static std::vector<std::string> evaluate(
        const ProtectionPolicy& policy,
        const std::vector<StatusCheck>& checks,
        bool planApproved,
        bool directPush,
        bool forcePush
    ) {
        std::vector<std::string> failures;

        if (policy.protectedBranch && directPush &&
            !policy.directPushAllowed) {
            failures.push_back(
                "Direct deployment to protected infrastructure is denied."
            );
        }

        if (forcePush && !policy.forcePushAllowed) {
            failures.push_back(
                "Force deployment is prohibited."
            );
        }

        if (policy.requireApprovedPlan && !planApproved) {
            failures.push_back(
                "An approved infrastructure plan is required."
            );
        }

        if (
            policy.requirePassedChecks &&
            !CheckEngine::allPassed(checks)
        ) {
            failures.push_back(
                "One or more required validation checks failed."
            );
        }

        return failures;
    }
};


// ============================================================
// 8. Infrastructure state and execution
// ============================================================

class InfrastructureManager {

private:
    std::map<std::string, Resource> state;
    std::uint64_t revision = 0;

public:

    const std::map<std::string, Resource>& getState() const {
        return state;
    }

    std::uint64_t getRevision() const {
        return revision;
    }

    DeploymentReport deploy(
        const DependencyGraph& desired,
        const ProtectionPolicy& policy,
        bool approvedPlan,
        std::uint64_t expectedRevision
    ) {

        DeploymentReport report;

        if (expectedRevision != revision) {
            throw std::runtime_error(
                "State revision conflict."
            );
        }

        GovernanceEngine governance(policy);

        auto violations = governance.evaluate(desired);

        if (!violations.empty()) {
            report.status = DeploymentStatus::Failed;
            report.violations = violations;
            return report;
        }

        auto checks = CheckEngine::evaluate(desired);

        auto eligibility = DeploymentEligibility::evaluate(
            policy,
            checks,
            approvedPlan,
            false,
            false
        );

        if (!eligibility.empty()) {
            report.status = DeploymentStatus::Failed;
            report.violations = eligibility;
            return report;
        }

        const auto order = desired.topologicalSort();

        auto plan = Planner::generate(desired, state);

        std::map<std::string, PlanEntry> indexed;

        for (const auto& entry : plan) {
            indexed.emplace(entry.resourceId, entry);
        }

        // Work on a copy so failed operations do not corrupt
        // the in-memory state.
        auto candidate = state;

        report.status = DeploymentStatus::Running;

        try {
            for (const auto& id : order) {
                const auto& entry = indexed.at(id);

                switch (entry.action) {
                    case Action::Create:
                        candidate[id] = *entry.desired;
                        ++report.created;
                        break;

                    case Action::Update:
                        candidate[id] = *entry.desired;
                        ++report.updated;
                        break;

                    case Action::NoChange:
                        ++report.unchanged;
                        break;

                    case Action::Delete:
                        break;
                }
            }

            for (
                auto iterator = order.rbegin();
                iterator != order.rend();
                ++iterator
            ) {
                const auto& entry = indexed.at(*iterator);

                if (entry.action == Action::Delete) {
                    candidate.erase(*iterator);
                    ++report.deleted;
                }
            }

            state.swap(candidate);
            ++revision;

            report.status = DeploymentStatus::Succeeded;

        } catch (const std::exception& error) {
            report.status = DeploymentStatus::Failed;
            report.violations.push_back(error.what());
        }

        return report;
    }
};


// ============================================================
// 9. Drift detection
// ============================================================

class DriftDetector {

public:

    static std::vector<std::string> detect(
        const DependencyGraph& desired,
        const std::map<std::string, Resource>& actual
    ) {
        std::vector<std::string> differences;

        for (const auto& [id, expected] : desired.getResources()) {
            auto current = actual.find(id);

            if (current == actual.end()) {
                differences.push_back(
                    id + ": MISSING"
                );

            } else if (!(expected == current->second)) {
                differences.push_back(
                    id + ": MODIFIED"
                );
            }
        }

        for (const auto& [id, resource] : actual) {
            if (!desired.getResources().count(id)) {
                differences.push_back(
                    id + ": UNMANAGED"
                );
            }
        }

        return differences;
    }
};


// ============================================================
// 10. Configuration builder
// ============================================================

DependencyGraph buildProductionInfrastructure() {

    DependencyGraph graph;

    graph.addResource({
        "network",
        ResourceType::Network,
        {
            {"cidr", "10.40.0.0/16"},
            {"region", "ap-south-1"}
        },
        {}
    });

    graph.addResource({
        "firewall",
        ResourceType::Firewall,
        {
            {"https_only", "true"},
            {"ssh_restricted", "true"}
        },
        {"network"}
    });

    graph.addResource({
        "application-server",
        ResourceType::Server,
        {
            {"size", "medium"},
            {"public_ip", "false"},
            {"monitoring", "true"}
        },
        {"network", "firewall"}
    });

    graph.addResource({
        "database",
        ResourceType::Database,
        {
            {"encryption", "true"},
            {"public_access", "false"}
        },
        {"network"}
    });

    graph.addResource({
        "storage",
        ResourceType::Storage,
        {
            {"encryption", "true"},
            {"public_access", "false"}
        },
        {}
    });

    return graph;
}


// ============================================================
// 11. Application
// ============================================================

int main() {

    try {
        std::cout
            << "\nINFRASTRUCTURE AS CODE GOVERNANCE ENGINE\n"
            << "=========================================\n";

        auto desired = buildProductionInfrastructure();

        ProtectionPolicy policy;

        InfrastructureManager manager;

        std::cout << "\n1. Resource dependency order\n";

        for (const auto& id : desired.topologicalSort()) {
            std::cout << "  " << id << '\n';
        }

        std::cout << "\n2. Governance validation\n";

        GovernanceEngine governance(policy);

        auto violations = governance.evaluate(desired);

        if (!violations.empty()) {
            for (const auto& error : violations) {
                std::cout << "REJECTED: " << error << '\n';
            }

            return 1;
        }

        std::cout << "All resource policies passed.\n";

        std::cout << "\n3. Infrastructure plan\n";

        auto plan = Planner::generate(
            desired,
            manager.getState()
        );

        for (const auto& entry : plan) {
            std::cout
                << std::setw(22) << std::left
                << entry.resourceId
                << toString(entry.action)
                << '\n';
        }

        std::cout << "\n4. Automated checks\n";

        auto checks = CheckEngine::evaluate(desired);

        for (const auto& check : checks) {
            std::cout
                << check.name
                << ": "
                << (
                    check.status == CheckStatus::Passed
                        ? "PASSED"
                        : "FAILED"
                )
                << '\n';
        }

        std::cout << "\n5. Deployment authorization\n";

        auto eligibility = DeploymentEligibility::evaluate(
            policy,
            checks,
            true,
            false,
            false
        );

        if (!eligibility.empty()) {
            for (const auto& failure : eligibility) {
                std::cout << failure << '\n';
            }

            return 1;
        }

        std::cout << "Deployment is eligible.\n";

        std::cout << "\n6. Infrastructure deployment\n";

        auto report = manager.deploy(
            desired,
            policy,
            true,
            0
        );

        std::cout
            << "Created: " << report.created << '\n'
            << "Updated: " << report.updated << '\n'
            << "Deleted: " << report.deleted << '\n'
            << "Unchanged: " << report.unchanged << '\n'
            << "Revision: " << manager.getRevision() << '\n';

        if (report.status != DeploymentStatus::Succeeded) {
            for (const auto& error : report.violations) {
                std::cerr << error << '\n';
            }

            return 1;
        }

        std::cout << "\n7. Idempotency check\n";

        auto repeated = Planner::generate(
            desired,
            manager.getState()
        );

        bool unchanged = std::all_of(
            repeated.begin(),
            repeated.end(),
            [](const PlanEntry& entry) {
                return entry.action == Action::NoChange;
            }
        );

        std::cout
            << "Configuration unchanged: "
            << std::boolalpha
            << unchanged
            << '\n';

        if (!unchanged) {
            throw std::runtime_error(
                "Idempotency verification failed."
            );
        }

        std::cout << "\n8. Drift detection\n";

        auto actual = manager.getState();

        Resource modified = actual.at("application-server");

        modified.properties["size"] = "large";

        actual["application-server"] = modified;

        actual["manual-server"] = {
            "manual-server",
            ResourceType::Server,
            {
                {"size", "small"},
                {"public_ip", "false"},
                {"monitoring", "true"}
            },
            {}
        };

        auto drift = DriftDetector::detect(
            desired,
            actual
        );

        for (const auto& difference : drift) {
            std::cout << difference << '\n';
        }

        std::cout << "\n9. Revision conflict handling\n";

        try {
            manager.deploy(
                desired,
                policy,
                true,
                0
            );

        } catch (const std::exception& error) {
            std::cout
                << "Deployment rejected: "
                << error.what()
                << '\n';
        }

        std::cout << "\n10. Direct deployment restriction\n";

        auto directPushFailure =
            DeploymentEligibility::evaluate(
                policy,
                checks,
                true,
                true,
                false
            );

        for (const auto& error : directPushFailure) {
            std::cout << error << '\n';
        }

        std::cout
            << "\nInfrastructure governance demonstration completed.\n";

    } catch (const std::exception& error) {
        std::cerr
            << "Fatal error: "
            << error.what()
            << '\n';

        return 1;
    }

    return 0;
}
