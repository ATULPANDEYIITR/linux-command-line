#include <algorithm>
#include <cstdlib>
#include <fstream>
#include <functional>
#include <iostream>
#include <map>
#include <set>
#include <sstream>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

/*
 * Terraform Fundamentals
 *
 * C++17 infrastructure dependency and execution engine.
 *
 * Features:
 * - Provider configuration
 * - Variable validation
 * - Resource domain modeling
 * - Dependency graph and topological sorting
 * - Infrastructure planning
 * - Create, update, delete and no-change operations
 * - State snapshots
 * - Outputs
 * - Drift detection
 * - Protected resource destruction
 */

using namespace std;

enum class Action {
    CREATE,
    UPDATE,
    DELETE,
    NO_CHANGE
};

enum class RunStatus {
    INITIALIZED,
    PLANNED,
    APPLIED,
    DESTROYED,
    FAILED
};

string actionName(Action action) {
    switch (action) {
        case Action::CREATE: return "CREATE";
        case Action::UPDATE: return "UPDATE";
        case Action::DELETE: return "DELETE";
        case Action::NO_CHANGE: return "NO_CHANGE";
    }
    return "UNKNOWN";
}

class TerraformException : public runtime_error {
public:
    explicit TerraformException(const string& message)
        : runtime_error(message) {}
};

struct Provider {
    string name;
    string region;
    string version;

    void validate() const {
        if (name.empty() || region.empty() || version.empty()) {
            throw TerraformException(
                "Provider configuration is incomplete."
            );
        }
    }
};

struct Variable {
    string name;
    string value;
    string description;
    function<bool(const string&)> validator;

    void validate() const {
        if (!validator || !validator(value)) {
            throw TerraformException(
                "Invalid variable: " + name
            );
        }
    }
};

struct Resource {
    string type;
    string name;
    map<string, string> attributes;
    vector<string> dependencies;
    bool preventDestroy = false;

    string address() const {
        return type + "." + name;
    }

    void validate() const {
        if (type.empty() || name.empty()) {
            throw TerraformException(
                "Resource type and name are required."
            );
        }
    }
};

struct Change {
    string address;
    Action action;
    map<string, string> before;
    map<string, string> after;
};

class ResourceGraph {
private:
    map<string, Resource> resources;

    void visit(
        const string& address,
        set<string>& visited,
        set<string>& active,
        vector<string>& order
    ) const {
        if (active.count(address)) {
            throw TerraformException(
                "Circular dependency: " + address
            );
        }

        if (visited.count(address)) {
            return;
        }

        auto it = resources.find(address);

        if (it == resources.end()) {
            throw TerraformException(
                "Unknown resource dependency: " + address
            );
        }

        active.insert(address);

        for (const string& dependency :
             it->second.dependencies) {
            visit(dependency, visited, active, order);
        }

        active.erase(address);
        visited.insert(address);
        order.push_back(address);
    }

public:
    void add(const Resource& resource) {
        resource.validate();

        const string address = resource.address();

        if (resources.count(address)) {
            throw TerraformException(
                "Duplicate resource: " + address
            );
        }

        resources.emplace(address, resource);
    }

    vector<string> topologicalOrder() const {
        set<string> visited;
        set<string> active;
        vector<string> order;

        for (const auto& entry : resources) {
            visit(
                entry.first,
                visited,
                active,
                order
            );
        }

        return order;
    }

    const Resource& get(const string& address) const {
        auto it = resources.find(address);

        if (it == resources.end()) {
            throw TerraformException(
                "Resource not found: " + address
            );
        }

        return it->second;
    }

    bool contains(const string& address) const {
        return resources.count(address) > 0;
    }

    const map<string, Resource>& all() const {
        return resources;
    }
};

class StateStore {
private:
    map<string, map<string, string>> resources;
    unsigned long long serial = 0;
    string lineage = "terraform-cpp-lineage";

public:
    const map<string, map<string, string>>& all() const {
        return resources;
    }

    bool contains(const string& address) const {
        return resources.count(address) > 0;
    }

    const map<string, string>& get(
        const string& address
    ) const {
        auto it = resources.find(address);

        if (it == resources.end()) {
            throw TerraformException(
                "State resource not found: " + address
            );
        }

        return it->second;
    }

    void set(
        const string& address,
        const map<string, string>& attributes
    ) {
        resources[address] = attributes;
    }

    void erase(const string& address) {
        resources.erase(address);
    }

    void save(const string& filename) {
        const string temporary = filename + ".tmp";

        ofstream file(temporary, ios::trunc);

        if (!file) {
            throw TerraformException(
                "Unable to create state file."
            );
        }

        file << "TERRAFORM_CPP_STATE_V1\n";
        file << "lineage=" << lineage << "\n";
        file << "serial=" << serial + 1 << "\n";

        for (const auto& resource : resources) {
            file << "RESOURCE\t"
                 << resource.first << "\n";

            for (const auto& attribute :
                 resource.second) {
                file << "ATTRIBUTE\t"
                     << attribute.first << "\t"
                     << attribute.second << "\n";
            }

            file << "END\n";
        }

        file.flush();

        if (!file) {
            throw TerraformException(
                "State file write failed."
            );
        }

        file.close();

        if (std::rename(
            temporary.c_str(),
            filename.c_str()
        ) != 0) {
            std::remove(temporary.c_str());

            throw TerraformException(
                "Atomic state file replacement failed."
            );
        }

        ++serial;
    }

    void display() const {
        cout << "Lineage: " << lineage << "\n";
        cout << "Serial: " << serial << "\n";

        for (const auto& resource : resources) {
            cout << resource.first << "\n";

            for (const auto& attribute : resource.second) {
                cout << "  " << attribute.first
                     << " = " << attribute.second << "\n";
            }
        }
    }
};

class Infrastructure {
private:
    map<string, map<string, string>> actual;

public:
    void create(
        const string& address,
        const map<string, string>& attributes
    ) {
        if (actual.count(address)) {
            throw TerraformException(
                "Resource already exists: " + address
            );
        }

        actual[address] = attributes;
    }

    void update(
        const string& address,
        const map<string, string>& attributes
    ) {
        if (!actual.count(address)) {
            throw TerraformException(
                "Cannot update missing resource: " + address
            );
        }

        actual[address] = attributes;
    }

    void destroy(const string& address) {
        if (!actual.count(address)) {
            throw TerraformException(
                "Cannot destroy missing resource: " + address
            );
        }

        actual.erase(address);
    }

    const map<string, map<string, string>>& all() const {
        return actual;
    }

    void modifyExternally(
        const string& address,
        const string& key,
        const string& value
    ) {
        if (!actual.count(address)) {
            throw TerraformException(
                "External modification target not found."
            );
        }

        actual[address][key] = value;
    }
};

class TerraformEngine {
private:
    Provider provider;
    vector<Variable> variables;
    ResourceGraph graph;
    StateStore state;
    Infrastructure infrastructure;
    RunStatus status = RunStatus::INITIALIZED;

    string stateFile = "terraform-cpp.tfstate";

public:
    TerraformEngine(
        Provider providerValue,
        vector<Variable> variableValues,
        ResourceGraph resourceGraph
    )
        : provider(move(providerValue)),
          variables(move(variableValues)),
          graph(move(resourceGraph)) {
        validate();
    }

    void validate() const {
        provider.validate();

        for (const Variable& variable : variables) {
            variable.validate();
        }

        graph.topologicalOrder();
    }

    vector<Change> plan() {
        vector<Change> changes;
        const vector<string> order = graph.topologicalOrder();

        for (const string& address : order) {
            const auto& desired = graph.get(address).attributes;

            if (!state.contains(address)) {
                changes.push_back({
                    address,
                    Action::CREATE,
                    {},
                    desired
                });
            } else {
                const auto& previous = state.get(address);

                Action action =
                    previous == desired
                    ? Action::NO_CHANGE
                    : Action::UPDATE;

                changes.push_back({
                    address,
                    action,
                    previous,
                    desired
                });
            }
        }

        for (const auto& entry : state.all()) {
            if (!graph.contains(entry.first)) {
                changes.push_back({
                    entry.first,
                    Action::DELETE,
                    entry.second,
                    {}
                });
            }
        }

        status = RunStatus::PLANNED;
        return changes;
    }

    void apply(const vector<Change>& changes) {
        if (status != RunStatus::PLANNED) {
            throw TerraformException(
                "A plan is required before apply."
            );
        }

        StateStore previousState = state;
        Infrastructure previousInfrastructure = infrastructure;

        try {
            for (const Change& change : changes) {
                if (change.action == Action::NO_CHANGE) {
                    continue;
                }

                if (change.action == Action::CREATE) {
                    infrastructure.create(
                        change.address,
                        change.after
                    );

                    state.set(
                        change.address,
                        change.after
                    );
                } else if (change.action == Action::UPDATE) {
                    infrastructure.update(
                        change.address,
                        change.after
                    );

                    state.set(
                        change.address,
                        change.after
                    );
                } else if (change.action == Action::DELETE) {
                    if (graph.contains(change.address) &&
                        graph.get(change.address).preventDestroy) {
                        throw TerraformException(
                            "Deletion blocked by prevent_destroy: " +
                            change.address
                        );
                    }

                    infrastructure.destroy(change.address);
                    state.erase(change.address);
                }
            }

            state.save(stateFile);
            status = RunStatus::APPLIED;

        } catch (...) {
            state = previousState;
            infrastructure = previousInfrastructure;
            status = RunStatus::FAILED;
            throw;
        }
    }

    map<string, string> outputs() const {
        map<string, string> result;

        for (const auto& entry : state.all()) {
            auto ip = entry.second.find("public_ip");

            if (ip != entry.second.end()) {
                result[entry.first + "_public_ip"] =
                    ip->second;
            }
        }

        return result;
    }

    vector<string> detectDrift() const {
        vector<string> differences;

        for (const auto& entry : state.all()) {
            auto actual = infrastructure.all().find(entry.first);

            if (actual == infrastructure.all().end()) {
                differences.push_back(
                    entry.first + ": missing"
                );
            } else if (actual->second != entry.second) {
                differences.push_back(
                    entry.first + ": attributes changed"
                );
            }
        }

        return differences;
    }

    void destroy() {
        vector<string> order = graph.topologicalOrder();

        reverse(order.begin(), order.end());

        for (const string& address : order) {
            if (!state.contains(address)) {
                continue;
            }

            if (graph.get(address).preventDestroy) {
                throw TerraformException(
                    "Deletion blocked by prevent_destroy: " +
                    address
                );
            }

            infrastructure.destroy(address);
            state.erase(address);
        }

        state.save(stateFile);
        status = RunStatus::DESTROYED;
    }

    void externalModification(
        const string& address,
        const string& key,
        const string& value
    ) {
        infrastructure.modifyExternally(address, key, value);
    }

    void showState() const {
        state.display();
    }

    RunStatus getStatus() const {
        return status;
    }

    static string statusName(RunStatus value) {
        switch (value) {
            case RunStatus::INITIALIZED:
                return "INITIALIZED";
            case RunStatus::PLANNED:
                return "PLANNED";
            case RunStatus::APPLIED:
                return "APPLIED";
            case RunStatus::DESTROYED:
                return "DESTROYED";
            case RunStatus::FAILED:
                return "FAILED";
        }
        return "UNKNOWN";
    }
};

void runTests() {
    Provider provider{"aws", "ap-south-1", "5.80.0"};
    provider.validate();

    Variable variable{
        "environment",
        "development",
        "Deployment environment",
        [](const string& value) {
            return value == "development" ||
                   value == "production";
        }
    };

    variable.validate();

    ResourceGraph graph;

    graph.add({
        "aws_vpc",
        "main",
        {{"cidr_block", "10.0.0.0/16"}},
        {},
        false
    });

    graph.add({
        "aws_subnet",
        "public",
        {{"cidr_block", "10.0.1.0/24"}},
        {"aws_vpc.main"},
        false
    });

    const auto order = graph.topologicalOrder();

    if (order.size() != 2 ||
        order[0] != "aws_vpc.main" ||
        order[1] != "aws_subnet.public") {
        throw TerraformException(
            "Dependency ordering test failed."
        );
    }

    ResourceGraph cyclic;

    cyclic.add({
        "aws_vpc", "a", {}, {"aws_vpc.b"}, false
    });

    cyclic.add({
        "aws_vpc", "b", {}, {"aws_vpc.a"}, false
    });

    bool rejected = false;

    try {
        cyclic.topologicalOrder();
    } catch (const TerraformException&) {
        rejected = true;
    }

    if (!rejected) {
        throw TerraformException(
            "Circular dependency test failed."
        );
    }

    cout << "C++ validation tests passed.\n";
}

int main() {
    try {
        runTests();

        Provider provider{
            "aws",
            "ap-south-1",
            "5.80.0"
        };

        vector<Variable> variables = {
            {
                "environment",
                "development",
                "Deployment environment",
                [](const string& value) {
                    return value == "development" ||
                           value == "staging" ||
                           value == "production";
                }
            },
            {
                "instance_type",
                "t3.micro",
                "Compute instance size",
                [](const string& value) {
                    return value == "t3.micro" ||
                           value == "t3.small" ||
                           value == "t3.medium";
                }
            }
        };

        ResourceGraph graph;

        graph.add({
            "aws_vpc",
            "main",
            {
                {"name", "development-vpc"},
                {"cidr_block", "10.0.0.0/16"}
            },
            {},
            false
        });

        graph.add({
            "aws_subnet",
            "public",
            {
                {"name", "public-subnet"},
                {"cidr_block", "10.0.1.0/24"}
            },
            {"aws_vpc.main"},
            false
        });

        graph.add({
            "aws_instance",
            "web",
            {
                {"instance_type", "t3.micro"},
                {"public_ip", "203.0.113.30"}
            },
            {"aws_subnet.public"},
            false
        });

        TerraformEngine engine(
            provider,
            variables,
            graph
        );

        cout << "\n=== TERRAFORM INITIALIZATION ===\n";
        cout << "Provider: " << provider.name << "\n";
        cout << "Region: " << provider.region << "\n";

        cout << "\n=== PLAN ===\n";

        const vector<Change> changes = engine.plan();

        for (const Change& change : changes) {
            cout << actionName(change.action)
                 << " " << change.address << "\n";
        }

        cout << "\n=== APPLY ===\n";

        engine.apply(changes);

        cout << "Status: "
             << TerraformEngine::statusName(
                 engine.getStatus()
             ) << "\n";

        cout << "\n=== OUTPUTS ===\n";

        for (const auto& output : engine.outputs()) {
            cout << output.first << " = "
                 << output.second << "\n";
        }

        cout << "\n=== STATE ===\n";
        engine.showState();

        cout << "\n=== DRIFT DETECTION ===\n";

        engine.externalModification(
            "aws_instance.web",
            "instance_type",
            "t3.small"
        );

        for (const string& difference :
             engine.detectDrift()) {
            cout << difference << "\n";
        }

        cout << "\n=== UPDATED PLAN ===\n";

        const vector<Change> updated = engine.plan();

        for (const Change& change : updated) {
            cout << actionName(change.action)
                 << " " << change.address << "\n";
        }

        cout << "\n=== DESTROY ===\n";

        engine.destroy();

        cout << "Status: "
             << TerraformEngine::statusName(
                 engine.getStatus()
             ) << "\n";

        cout << "\nInfrastructure workflow completed.\n";

    } catch (const exception& error) {
        cerr << "Terraform error: "
             << error.what() << "\n";

        return EXIT_FAILURE;
    }

    return EXIT_SUCCESS;
}
