#include <algorithm>
#include <chrono>
#include <exception>
#include <functional>
#include <iostream>
#include <map>
#include <optional>
#include <queue>
#include <set>
#include <sstream>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

/*
 * Advanced Terraform Repository Governance and Infrastructure Engine
 *
 * C++17 implementation of infrastructure planning, dependency resolution,
 * lifecycle policies, workspace isolation, provisioning, drift detection,
 * and merge-independent deployment eligibility.
 *
 * Compilation:
 * g++ -std=c++17 -O2 -Wall -Wextra -pedantic terraform_engine.cpp -o terraform_engine
 */

namespace infrastructure {

enum class Action {
    Create,
    Update,
    Replace,
    Destroy,
    NoOp
};

enum class Status {
    Planned,
    Active,
    Failed,
    Drifted
};

std::string toString(Action action) {
    switch (action) {
        case Action::Create: return "CREATE";
        case Action::Update: return "UPDATE";
        case Action::Replace: return "REPLACE";
        case Action::Destroy: return "DESTROY";
        case Action::NoOp: return "NO_OP";
    }

    return "UNKNOWN";
}

class InfrastructureException : public std::runtime_error {
public:
    explicit InfrastructureException(const std::string& message)
        : std::runtime_error(message) {}
};

struct Lifecycle {
    bool createBeforeDestroy = false;
    bool preventDestroy = false;
    std::set<std::string> ignoreChanges;
};

struct Resource {
    std::string name;
    std::string type;
    std::map<std::string, std::string> attributes;
    std::vector<std::string> dependencies;
    Lifecycle lifecycle;
};

struct StateResource {
    std::string id;
    std::string type;
    std::map<std::string, std::string> attributes;
    Status status = Status::Active;
};

struct Change {
    std::string resource;
    Action action;
    std::optional<std::map<std::string, std::string>> before;
    std::optional<std::map<std::string, std::string>> after;
    std::string reason;
};

class WorkspaceManager {
private:
    std::map<
        std::string,
        std::map<std::string, StateResource>
    > states;

    std::string currentWorkspace = "default";

    static bool validName(const std::string& name) {
        if (name.empty() || name.size() > 64) {
            return false;
        }

        return std::all_of(
            name.begin(),
            name.end(),
            [](unsigned char c) {
                return std::isalnum(c) || c == '_' || c == '-';
            }
        );
    }

public:
    WorkspaceManager() {
        select("default");
    }

    void select(const std::string& name) {
        if (!validName(name)) {
            throw InfrastructureException(
                "Invalid workspace identifier"
            );
        }

        currentWorkspace = name;
        states.try_emplace(name);
    }

    const std::string& current() const {
        return currentWorkspace;
    }

    std::map<std::string, StateResource>& state() {
        return states.at(currentWorkspace);
    }

    const std::map<std::string, StateResource>& state() const {
        return states.at(currentWorkspace);
    }

    std::vector<std::string> list() const {
        std::vector<std::string> result;

        for (const auto& entry : states) {
            result.push_back(entry.first);
        }

        return result;
    }
};

class DependencyGraph {
private:
    const std::map<std::string, Resource>& resources;

public:
    explicit DependencyGraph(
        const std::map<std::string, Resource>& input
    ) : resources(input) {}

    std::vector<std::string> sort() const {
        std::map<std::string, int> indegree;
        std::map<std::string, std::vector<std::string>> adjacency;

        for (const auto& entry : resources) {
            indegree[entry.first] = 0;
        }

        for (const auto& entry : resources) {
            const Resource& resource = entry.second;

            for (const auto& dependency : resource.dependencies) {
                if (resources.find(dependency) == resources.end()) {
                    throw InfrastructureException(
                        "Missing dependency: " + dependency
                    );
                }

                if (dependency == resource.name) {
                    throw InfrastructureException(
                        "Self dependency: " + resource.name
                    );
                }

                adjacency[dependency].push_back(resource.name);
                ++indegree[resource.name];
            }
        }

        std::priority_queue<
            std::string,
            std::vector<std::string>,
            std::greater<std::string>
        > ready;

        for (const auto& entry : indegree) {
            if (entry.second == 0) {
                ready.push(entry.first);
            }
        }

        std::vector<std::string> result;

        while (!ready.empty()) {
            std::string current = ready.top();
            ready.pop();

            result.push_back(current);

            for (const auto& dependent : adjacency[current]) {
                if (--indegree[dependent] == 0) {
                    ready.push(dependent);
                }
            }
        }

        if (result.size() != resources.size()) {
            throw InfrastructureException(
                "Circular infrastructure dependency detected"
            );
        }

        return result;
    }
};

class Provisioner {
public:
    static void execute(
        const std::string& type,
        const std::string& command,
        bool simulateFailure = false
    ) {
        if (type != "local-exec" && type != "remote-exec") {
            throw InfrastructureException(
                "Unsupported provisioner type"
            );
        }

        if (command.empty() || command.size() > 2048) {
            throw InfrastructureException(
                "Invalid provisioner command"
            );
        }

        // This model records provisioner intent without executing
        // arbitrary shell commands or accessing external hosts.
        if (simulateFailure) {
            throw InfrastructureException(
                "Provisioner operation failed"
            );
        }
    }
};

class TerraformEngine {
private:
    std::map<std::string, Resource> configuration;
    WorkspaceManager workspaces;

    const std::set<std::string> immutableFields = {
        "region",
        "immutable_identifier",
        "encryption_key"
    };

    static std::string generateId() {
        static unsigned long long counter = 0;

        ++counter;

        return "resource-" + std::to_string(counter);
    }

    static bool isValidResourceName(const std::string& name) {
        if (name.empty() || name.size() > 64) {
            return false;
        }

        return std::isalpha(
            static_cast<unsigned char>(name[0])
        ) || name[0] == '_';
    }

    bool requiresReplacement(
        const std::map<std::string, std::string>& current,
        const std::map<std::string, std::string>& desired
    ) const {
        for (const auto& field : immutableFields) {
            auto oldValue = current.find(field);
            auto newValue = desired.find(field);

            if (
                (oldValue == current.end()) !=
                (newValue == desired.end())
            ) {
                return true;
            }

            if (
                oldValue != current.end() &&
                newValue != desired.end() &&
                oldValue->second != newValue->second
            ) {
                return true;
            }
        }

        return false;
    }

public:
    WorkspaceManager& workspaceManager() {
        return workspaces;
    }

    void addResource(const Resource& resource) {
        if (!isValidResourceName(resource.name)) {
            throw InfrastructureException(
                "Invalid resource name: " + resource.name
            );
        }

        if (
            resource.name.find_first_not_of(
                "abcdefghijklmnopqrstuvwxyz"
                "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
                "0123456789_-"
            ) != std::string::npos
        ) {
            throw InfrastructureException(
                "Resource name contains invalid characters"
            );
        }

        if (resource.type.empty()) {
            throw InfrastructureException(
                "Resource type is required"
            );
        }

        if (configuration.count(resource.name)) {
            throw InfrastructureException(
                "Duplicate resource: " + resource.name
            );
        }

        configuration.emplace(resource.name, resource);
    }

    std::vector<std::string> validate() const {
        if (configuration.empty()) {
            throw InfrastructureException(
                "Infrastructure configuration is empty"
            );
        }

        return DependencyGraph(configuration).sort();
    }

    std::vector<Change> plan() const {
        validate();

        const auto& current = workspaces.state();
        std::vector<Change> changes;

        for (const auto& entry : configuration) {
            const Resource& resource = entry.second;

            auto existing = current.find(resource.name);

            if (existing == current.end()) {
                changes.push_back({
                    resource.name,
                    Action::Create,
                    std::nullopt,
                    resource.attributes,
                    "Resource absent from state"
                });

                continue;
            }

            auto desired = resource.attributes;

            for (
                const auto& ignored :
                resource.lifecycle.ignoreChanges
            ) {
                auto previous = existing->second.attributes.find(ignored);

                if (previous != existing->second.attributes.end()) {
                    desired[ignored] = previous->second;
                }
            }

            if (existing->second.attributes == desired) {
                changes.push_back({
                    resource.name,
                    Action::NoOp,
                    existing->second.attributes,
                    desired,
                    "Configuration matches state"
                });

                continue;
            }

            bool replacement = requiresReplacement(
                existing->second.attributes,
                desired
            );

            changes.push_back({
                resource.name,
                replacement ? Action::Replace : Action::Update,
                existing->second.attributes,
                desired,
                replacement
                    ? "Immutable attribute changed"
                    : "Mutable attribute changed"
            });
        }

        for (const auto& existing : current) {
            if (!configuration.count(existing.first)) {
                changes.push_back({
                    existing.first,
                    Action::Destroy,
                    existing.second.attributes,
                    std::nullopt,
                    "Resource removed from configuration"
                });
            }
        }

        return changes;
    }

    void apply() {
        const auto changes = plan();
        const auto order = validate();

        std::map<std::string, Change> changeMap;

        for (const auto& change : changes) {
            changeMap.emplace(change.resource, change);
        }

        auto& current = workspaces.state();

        // Build and update resources in dependency order.
        for (const auto& name : order) {
            const Change& change = changeMap.at(name);

            if (change.action == Action::NoOp) {
                continue;
            }

            const Resource& resource = configuration.at(name);

            if (
                change.action == Action::Replace &&
                resource.lifecycle.preventDestroy
            ) {
                throw InfrastructureException(
                    "Replacement blocked by prevent_destroy: " + name
                );
            }

            if (change.action == Action::Replace) {
                if (!resource.lifecycle.createBeforeDestroy) {
                    current.erase(name);
                }
            }

            // Validate all provisioning operations before committing
            // the replacement resource into the state map.
            Provisioner::execute(
                "local-exec",
                "validate-resource-" + name
            );

            StateResource updated;

            updated.id =
                change.action == Action::Create ||
                change.action == Action::Replace
                ? generateId()
                : current.at(name).id;

            updated.type = resource.type;
            updated.attributes = *change.after;
            updated.status = Status::Active;

            current[name] = updated;

            std::cout
                << toString(change.action)
                << " " << name
                << '\n';
        }

        // Destroy dependents before their dependencies.
        auto reverseOrder = order;
        std::reverse(reverseOrder.begin(), reverseOrder.end());

        for (const auto& name : reverseOrder) {
            const Change& change = changeMap.at(name);

            if (change.action != Action::Destroy) {
                continue;
            }

            auto resource = configuration.find(name);

            if (
                resource != configuration.end() &&
                resource->second.lifecycle.preventDestroy
            ) {
                throw InfrastructureException(
                    "Deletion blocked by prevent_destroy: " + name
                );
            }

            current.erase(name);

            std::cout << "DESTROY " << name << '\n';
        }
    }

    std::vector<std::string> detectDrift(
        const std::map<
            std::string,
            std::map<std::string, std::string>
        >& observed
    ) const {
        std::vector<std::string> drifted;

        const auto& current = workspaces.state();

        for (const auto& entry : observed) {
            auto expected = current.find(entry.first);

            if (
                expected == current.end() ||
                expected->second.attributes != entry.second
            ) {
                drifted.push_back(entry.first);
            }
        }

        std::sort(drifted.begin(), drifted.end());

        return drifted;
    }

    void destroyAll() {
        auto& current = workspaces.state();

        for (const auto& entry : current) {
            auto resource = configuration.find(entry.first);

            if (
                resource != configuration.end() &&
                resource->second.lifecycle.preventDestroy
            ) {
                throw InfrastructureException(
                    "Destroy blocked by protected resource: " +
                    entry.first
                );
            }
        }

        current.clear();
    }

    const std::map<std::string, StateResource>& state() const {
        return workspaces.state();
    }
};

Resource makeResource(
    const std::string& name,
    const std::string& type,
    std::map<std::string, std::string> attributes,
    std::vector<std::string> dependencies = {},
    Lifecycle lifecycle = {}
) {
    return Resource{
        name,
        type,
        std::move(attributes),
        std::move(dependencies),
        std::move(lifecycle)
    };
}

void runTests() {
    WorkspaceManager manager;

    manager.select("production");
    manager.state()["database"] = {
        "db-1",
        "database",
        {{"version", "17"}},
        Status::Active
    };

    manager.select("development");

    if (!manager.state().empty()) {
        throw InfrastructureException(
            "Workspace isolation test failed"
        );
    }

    std::map<std::string, Resource> cyclic;

    cyclic.emplace(
        "a",
        makeResource("a", "network", {}, {"b"})
    );

    cyclic.emplace(
        "b",
        makeResource("b", "subnet", {}, {"a"})
    );

    bool detected = false;

    try {
        DependencyGraph(cyclic).sort();
    } catch (const InfrastructureException&) {
        detected = true;
    }

    if (!detected) {
        throw InfrastructureException(
            "Circular dependency test failed"
        );
    }

    std::cout << "Unit tests passed\n";
}

TerraformEngine createInfrastructure() {
    TerraformEngine engine;

    Lifecycle protectedLifecycle;
    protectedLifecycle.preventDestroy = true;

    Lifecycle applicationLifecycle;
    applicationLifecycle.createBeforeDestroy = true;
    applicationLifecycle.ignoreChanges.insert("monitoring");

    engine.addResource(
        makeResource(
            "network",
            "virtual_network",
            {
                {"cidr", "10.0.0.0/16"},
                {"region", "ap-south-1"}
            },
            {},
            protectedLifecycle
        )
    );

    engine.addResource(
        makeResource(
            "subnet",
            "subnet",
            {
                {"cidr", "10.0.1.0/24"}
            },
            {"network"}
        )
    );

    engine.addResource(
        makeResource(
            "application",
            "compute_instance",
            {
                {"instance_type", "medium"},
                {"immutable_identifier", "app-v1"},
                {"monitoring", "enabled"}
            },
            {"subnet"},
            applicationLifecycle
        )
    );

    engine.addResource(
        makeResource(
            "database",
            "managed_database",
            {
                {"engine", "postgresql"},
                {"version", "17"},
                {"encryption_key", "production-kms"}
            },
            {"network"},
            protectedLifecycle
        )
    );

    return engine;
}

} // namespace infrastructure

int main() {
    using namespace infrastructure;

    try {
        runTests();

        TerraformEngine engine = createInfrastructure();

        engine.workspaceManager().select("development");

        std::cout << "\nDEPENDENCY ORDER\n";

        for (const auto& name : engine.validate()) {
            std::cout << name << '\n';
        }

        std::cout << "\nINFRASTRUCTURE PLAN\n";

        for (const auto& change : engine.plan()) {
            std::cout
                << toString(change.action)
                << " " << change.resource
                << " : " << change.reason
                << '\n';
        }

        std::cout << "\nAPPLY\n";

        engine.apply();

        std::cout << "\nSTATE\n";

        for (const auto& entry : engine.state()) {
            std::cout
                << entry.first
                << " | " << entry.second.id
                << " | " << entry.second.type
                << '\n';
        }

        std::map<
            std::string,
            std::map<std::string, std::string>
        > observed;

        for (const auto& entry : engine.state()) {
            observed[entry.first] = entry.second.attributes;
        }

        observed["application"]["instance_type"] = "large";

        std::cout << "\nDRIFT DETECTION\n";

        for (const auto& name : engine.detectDrift(observed)) {
            std::cout << "DRIFT: " << name << '\n';
        }

        std::cout << "\nWORKSPACES\n";

        for (
            const auto& workspace :
            engine.workspaceManager().list()
        ) {
            std::cout << workspace << '\n';
        }

        std::cout << "\nALL OPERATIONS COMPLETED\n";

    } catch (const std::exception& error) {
        std::cerr
            << "INFRASTRUCTURE ERROR: "
            << error.what()
            << '\n';

        return 1;
    }

    return 0;
}
