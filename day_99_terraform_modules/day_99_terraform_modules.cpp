#include <algorithm>
#include <functional>
#include <iostream>
#include <map>
#include <queue>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>

using namespace std;

class InfrastructureError : public runtime_error {
public:
    using runtime_error::runtime_error;
};

enum class Action {
    CREATE,
    UPDATE,
    REPLACE,
    DELETE,
    NO_CHANGE
};

string actionName(Action action) {
    switch (action) {
        case Action::CREATE: return "CREATE";
        case Action::UPDATE: return "UPDATE";
        case Action::REPLACE: return "REPLACE";
        case Action::DELETE: return "DELETE";
        case Action::NO_CHANGE: return "NO_CHANGE";
    }
    return "UNKNOWN";
}

struct Variable {
    string name;
    string type;
    bool required = true;
    string defaultValue;
    set<string> allowedValues;

    void validate(const string& value) const {
        if (value.empty()) {
            if (required && defaultValue.empty()) {
                throw InfrastructureError(
                    "Required variable missing: " + name
                );
            }
            return;
        }

        if (!allowedValues.empty() &&
            allowedValues.find(value) == allowedValues.end()) {
            throw InfrastructureError(
                "Invalid value for variable: " + name
            );
        }

        if (type == "integer") {
            try {
                size_t position = 0;
                stoi(value, &position);
                if (position != value.size()) {
                    throw InfrastructureError(
                        "Invalid integer: " + name
                    );
                }
            } catch (const exception&) {
                throw InfrastructureError(
                    "Invalid integer: " + name
                );
            }
        } else if (type == "boolean") {
            if (value != "true" && value != "false") {
                throw InfrastructureError(
                    "Invalid boolean: " + name
                );
            }
        }
    }
};

struct Resource {
    string name;
    string type;
    map<string, string> configuration;
    set<string> immutableFields;
};

struct Module {
    string name;
    string version;
    map<string, Variable> variables;
    vector<Resource> resources;
    vector<string> dependencies;
    map<string, string> outputs;
};

struct ModuleInstance {
    string name;
    string moduleName;
    map<string, string> inputs;
    vector<string> dependencies;
};

struct ResourceState {
    string type;
    map<string, string> configuration;
    set<string> immutableFields;

    bool operator==(const ResourceState& other) const {
        return type == other.type &&
               configuration == other.configuration &&
               immutableFields == other.immutableFields;
    }
};

struct Change {
    string address;
    Action action;
    string reason;
};

class ModuleRegistry {
private:
    map<string, Module> modules;

public:
    void registerModule(const Module& module) {
        if (modules.count(module.name)) {
            throw InfrastructureError(
                "Duplicate module: " + module.name
            );
        }

        modules.emplace(module.name, module);
    }

    const Module& get(const string& name) const {
        auto iterator = modules.find(name);

        if (iterator == modules.end()) {
            throw InfrastructureError(
                "Module not found: " + name
            );
        }

        return iterator->second;
    }
};

class GovernanceEngine {
private:
    const ModuleRegistry& registry;
    map<string, ModuleInstance> instances;
    map<string, ResourceState> currentState;

    map<string, string> validateInputs(
        const Module& module,
        const map<string, string>& supplied
    ) const {
        for (const auto& [name, value] : supplied) {
            if (!module.variables.count(name)) {
                throw InfrastructureError(
                    "Unknown variable: " + name
                );
            }
        }

        map<string, string> result;

        for (const auto& [name, variable] : module.variables) {
            auto iterator = supplied.find(name);

            string value = iterator == supplied.end()
                ? variable.defaultValue
                : iterator->second;

            variable.validate(value);
            result[name] = value;
        }

        return result;
    }

    vector<string> dependencyOrder() const {
        map<string, int> indegree;
        map<string, vector<string>> graph;

        for (const auto& [name, instance] : instances) {
            indegree[name] = 0;
        }

        for (const auto& [name, instance] : instances) {
            for (const string& dependency : instance.dependencies) {
                if (!instances.count(dependency)) {
                    throw InfrastructureError(
                        "Missing dependency: " + dependency
                    );
                }

                graph[dependency].push_back(name);
                indegree[name]++;
            }
        }

        priority_queue<
            string,
            vector<string>,
            greater<string>
        > ready;

        for (const auto& [name, degree] : indegree) {
            if (degree == 0) {
                ready.push(name);
            }
        }

        vector<string> order;

        while (!ready.empty()) {
            string current = ready.top();
            ready.pop();

            order.push_back(current);

            for (const string& dependent : graph[current]) {
                if (--indegree[dependent] == 0) {
                    ready.push(dependent);
                }
            }
        }

        if (order.size() != instances.size()) {
            throw InfrastructureError(
                "Circular dependency detected."
            );
        }

        return order;
    }

    map<string, ResourceState> desiredState() const {
        map<string, ResourceState> desired;

        for (const string& instanceName : dependencyOrder()) {
            const auto& instance = instances.at(instanceName);
            const auto& module = registry.get(instance.moduleName);

            auto inputs = validateInputs(module, instance.inputs);

            for (const Resource& resource : module.resources) {
                string address =
                    instanceName + "." + resource.name;

                if (desired.count(address)) {
                    throw InfrastructureError(
                        "Duplicate resource address: " + address
                    );
                }

                ResourceState state;
                state.type = resource.type;
                state.configuration = resource.configuration;
                state.immutableFields = resource.immutableFields;

                for (const auto& [name, value] : inputs) {
                    state.configuration["input." + name] = value;
                }

                desired.emplace(address, state);
            }
        }

        return desired;
    }

public:
    explicit GovernanceEngine(const ModuleRegistry& moduleRegistry)
        : registry(moduleRegistry) {}

    void addInstance(const ModuleInstance& instance) {
        if (instances.count(instance.name)) {
            throw InfrastructureError(
                "Duplicate module instance: " + instance.name
            );
        }

        registry.get(instance.moduleName);
        instances.emplace(instance.name, instance);
    }

    vector<Change> createPlan() const {
        auto desired = desiredState();
        vector<Change> plan;

        for (const auto& [address, after] : desired) {
            auto existing = currentState.find(address);

            if (existing == currentState.end()) {
                plan.push_back({
                    address,
                    Action::CREATE,
                    "Resource does not exist."
                });
                continue;
            }

            const ResourceState& before = existing->second;

            if (before == after) {
                plan.push_back({
                    address,
                    Action::NO_CHANGE,
                    "Configuration unchanged."
                });
                continue;
            }

            bool immutableChanged = false;

            for (const string& field : after.immutableFields) {
                string oldValue = "";
                string newValue = "";

                auto oldField =
                    before.configuration.find(field);
                auto newField =
                    after.configuration.find(field);

                if (oldField != before.configuration.end()) {
                    oldValue = oldField->second;
                }

                if (newField != after.configuration.end()) {
                    newValue = newField->second;
                }

                if (oldValue != newValue) {
                    immutableChanged = true;
                    break;
                }
            }

            plan.push_back({
                address,
                immutableChanged
                    ? Action::REPLACE
                    : Action::UPDATE,
                immutableChanged
                    ? "Immutable configuration changed."
                    : "Mutable configuration changed."
            });
        }

        for (const auto& [address, before] : currentState) {
            if (!desired.count(address)) {
                plan.push_back({
                    address,
                    Action::DELETE,
                    "Resource removed from configuration."
                });
            }
        }

        return plan;
    }

    void apply(bool approved, size_t maximumChanges = 100) {
        if (!approved) {
            throw InfrastructureError(
                "Deployment requires explicit approval."
            );
        }

        auto plan = createPlan();

        if (plan.size() > maximumChanges) {
            throw InfrastructureError(
                "Deployment exceeds change limit."
            );
        }

        for (const auto& change : plan) {
            if (change.action == Action::DELETE) {
                throw InfrastructureError(
                    "Deletion requires a separate approval policy."
                );
            }
        }

        auto desired = desiredState();

        // Construct a separate state and commit it only after validation.
        auto nextState = currentState;

        for (const auto& change : plan) {
            if (change.action == Action::CREATE ||
                change.action == Action::UPDATE ||
                change.action == Action::REPLACE) {
                nextState[change.address] =
                    desired.at(change.address);
            }
        }

        currentState.swap(nextState);
    }

    void printPlan() const {
        auto plan = createPlan();

        cout << "\nINFRASTRUCTURE PLAN\n";

        for (const Change& change : plan) {
            cout << change.address << " | "
                 << actionName(change.action) << " | "
                 << change.reason << '\n';
        }

        cout << "Total changes: " << plan.size() << '\n';
    }

    void printDependencyOrder() const {
        cout << "\nMODULE EXECUTION ORDER\n";

        for (const string& name : dependencyOrder()) {
            cout << name << '\n';
        }
    }

    void printOutputs() const {
        cout << "\nDECLARED MODULE OUTPUTS\n";

        for (const auto& [name, instance] : instances) {
            const auto& module = registry.get(instance.moduleName);

            for (const auto& [output, description] : module.outputs) {
                cout << name << "." << output
                     << " : " << description << '\n';
            }
        }
    }
};

Variable stringVariable(
    const string& name,
    bool required = true,
    set<string> allowed = {}
) {
    return Variable{
        name,
        "string",
        required,
        "",
        allowed
    };
}

int main() {
    try {
        ModuleRegistry registry;

        Module network;
        network.name = "network";
        network.version = "1.2.0";

        network.variables["cidr"] =
            stringVariable("cidr");

        network.variables["environment"] =
            stringVariable(
                "environment",
                true,
                {"dev", "staging", "production"}
            );

        network.resources.push_back({
            "vpc",
            "aws_vpc",
            {
                {"enable_dns_support", "true"}
            },
            {"input.cidr"}
        });

        network.outputs["network_id"] =
            "Network identifier";

        registry.registerModule(network);

        Module compute;
        compute.name = "compute";
        compute.version = "2.1.0";

        compute.variables["instance_type"] =
            stringVariable(
                "instance_type",
                true,
                {"t3.micro", "t3.small", "t3.medium"}
            );

        compute.variables["instance_count"] = Variable{
            "instance_count",
            "integer",
            false,
            "1",
            {}
        };

        compute.resources.push_back({
            "server",
            "aws_instance",
            {
                {"monitoring", "true"}
            },
            {}
        });

        compute.outputs["instance_ids"] =
            "Compute instance identifiers";

        registry.registerModule(compute);

        GovernanceEngine engine(registry);

        engine.addInstance({
            "production_network",
            "network",
            {
                {"cidr", "10.0.0.0/16"},
                {"environment", "production"}
            },
            {}
        });

        engine.addInstance({
            "production_compute",
            "compute",
            {
                {"instance_type", "t3.small"},
                {"instance_count", "3"}
            },
            {"production_network"}
        });

        engine.printDependencyOrder();
        engine.printPlan();
        engine.printOutputs();

        cout << "\nAPPLYING APPROVED PLAN\n";
        engine.apply(true, 20);

        engine.printPlan();

        cout << "\nREJECTED DEPLOYMENT TEST\n";

        try {
            engine.apply(false);
        } catch (const InfrastructureError& error) {
            cout << "Expected failure: "
                 << error.what() << '\n';
        }

        cout << "\nINVALID VARIABLE TEST\n";

        try {
            GovernanceEngine invalidEngine(registry);

            invalidEngine.addInstance({
                "invalid_network",
                "network",
                {
                    {"cidr", "10.1.0.0/16"},
                    {"environment", "unknown"}
                },
                {}
            });

            invalidEngine.printPlan();

        } catch (const InfrastructureError& error) {
            cout << "Validation failure: "
                 << error.what() << '\n';
        }

        cout << "\nExecution completed successfully.\n";

    } catch (const exception& error) {
        cerr << "Fatal error: " << error.what() << '\n';
        return 1;
    }

    return 0;
}
