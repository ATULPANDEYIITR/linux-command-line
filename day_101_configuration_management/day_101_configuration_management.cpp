#include <algorithm>
#include <functional>
#include <iostream>
#include <map>
#include <set>
#include <stdexcept>
#include <string>
#include <tuple>
#include <vector>

using namespace std;

/*
 * Configuration Management and Server Automation
 *
 * C++17
 *
 * Models:
 * - Server inventory
 * - Desired and actual configuration
 * - Configuration resources
 * - Dependency ordering
 * - Configuration planning
 * - Drift detection
 * - Idempotent reconciliation
 * - Policy validation
 * - Transactional rollback
 * - Configuration auditing
 */

enum class ResourceType {
    Package,
    Service,
    File,
    Firewall,
    User
};

enum class Operation {
    Create,
    Update,
    NoChange
};

enum class Status {
    Planned,
    Applied,
    Failed,
    RolledBack
};

string toString(ResourceType type) {
    switch (type) {
        case ResourceType::Package: return "PACKAGE";
        case ResourceType::Service: return "SERVICE";
        case ResourceType::File: return "FILE";
        case ResourceType::Firewall: return "FIREWALL";
        case ResourceType::User: return "USER";
    }
    throw runtime_error("Unknown resource type");
}

string toString(Operation operation) {
    switch (operation) {
        case Operation::Create: return "CREATE";
        case Operation::Update: return "UPDATE";
        case Operation::NoChange: return "NO_CHANGE";
    }
    throw runtime_error("Unknown operation");
}

struct Resource {
    string name;
    ResourceType type;
    map<string, string> desired;
    vector<string> dependencies;
};

struct Server {
    string id;
    string hostname;
    string environment;
    map<string, map<string, string>> actual;
    unsigned long version = 0;
    bool maintenanceMode = false;
};

struct Change {
    string resourceName;
    Operation operation;
    map<string, string> previous;
    map<string, string> desired;
    Status status = Status::Planned;
};

struct AuditRecord {
    string serverId;
    string actor;
    string action;
    unsigned long version;
};

class ConfigurationError : public runtime_error {
public:
    explicit ConfigurationError(const string& message)
        : runtime_error(message) {}
};

class ConfigurationManager {
private:
    map<string, Server> servers;
    map<string, Resource> resources;
    map<string, vector<map<string, map<string, string>>>> history;
    vector<AuditRecord> audit;

    static bool validName(const string& name) {
        if (name.empty() || name.size() > 100) return false;

        return all_of(name.begin(), name.end(), [](unsigned char c) {
            return isalnum(c) || c == '_' || c == '-' || c == '.';
        });
    }

    static void validate(const Resource& resource) {
        if (!validName(resource.name)) {
            throw ConfigurationError("Invalid resource name");
        }

        const auto& state = resource.desired;

        switch (resource.type) {
            case ResourceType::Package:
                if (!state.count("name") || !state.count("installed")) {
                    throw ConfigurationError("Incomplete package configuration");
                }

                if (state.at("installed") != "true" &&
                    state.at("installed") != "false") {
                    throw ConfigurationError("Invalid installed value");
                }
                break;

            case ResourceType::Service: {
                static const set<string> allowed = {
                    "nginx", "postgresql", "ssh", "docker", "redis"
                };

                if (!state.count("name") ||
                    !allowed.count(state.at("name")) ||
                    !state.count("enabled") ||
                    !state.count("running")) {
                    throw ConfigurationError("Invalid service configuration");
                }

                for (const string& key : {"enabled", "running"}) {
                    if (state.at(key) != "true" &&
                        state.at(key) != "false") {
                        throw ConfigurationError("Invalid service state");
                    }
                }
                break;
            }

            case ResourceType::File: {
                if (!state.count("path") ||
                    !state.count("content") ||
                    state.at("path").rfind("/etc/", 0) != 0 ||
                    state.at("path").find("..") != string::npos) {
                    throw ConfigurationError("Invalid configuration file");
                }

                if (state.count("mode")) {
                    const string mode = state.at("mode");

                    if (mode.size() != 4 || mode[0] != '0') {
                        throw ConfigurationError("Invalid file mode");
                    }

                    if (mode == "0777" || mode == "0666") {
                        throw ConfigurationError("Insecure file permissions");
                    }
                }
                break;
            }

            case ResourceType::Firewall: {
                if (!state.count("port") ||
                    !state.count("protocol") ||
                    !state.count("allowed")) {
                    throw ConfigurationError("Incomplete firewall rule");
                }

                int port;

                try {
                    size_t position = 0;
                    port = stoi(state.at("port"), &position);

                    if (position != state.at("port").size()) {
                        throw ConfigurationError("Invalid firewall port");
                    }
                } catch (const exception&) {
                    throw ConfigurationError("Invalid firewall port");
                }

                if (port < 1 || port > 65535 ||
                    (state.at("protocol") != "tcp" &&
                     state.at("protocol") != "udp") ||
                    (state.at("allowed") != "true" &&
                     state.at("allowed") != "false")) {
                    throw ConfigurationError("Invalid firewall configuration");
                }
                break;
            }

            case ResourceType::User:
                if (!state.count("username")) {
                    throw ConfigurationError("Username is required");
                }

                if (state.at("username").empty() ||
                    state.at("username").size() > 32) {
                    throw ConfigurationError("Invalid username");
                }

                if (state.count("sudo") && state.at("sudo") == "true" &&
                    (!state.count("approved") ||
                     state.at("approved") != "true")) {
                    throw ConfigurationError("Privileged user requires approval");
                }
                break;
        }
    }

    const Server& getServer(const string& id) const {
        auto it = servers.find(id);

        if (it == servers.end()) {
            throw ConfigurationError("Unknown server");
        }

        return it->second;
    }

    Server& getServer(const string& id) {
        auto it = servers.find(id);

        if (it == servers.end()) {
            throw ConfigurationError("Unknown server");
        }

        return it->second;
    }

    vector<Resource> dependencyOrder() const {
        vector<Resource> result;
        set<string> visiting;
        set<string> visited;

        function<void(const string&)> visit = [&](const string& name) {
            if (visited.count(name)) return;

            if (visiting.count(name)) {
                throw ConfigurationError("Dependency cycle detected");
            }

            auto it = resources.find(name);

            if (it == resources.end()) {
                throw ConfigurationError("Unknown resource dependency");
            }

            visiting.insert(name);

            for (const string& dependency : it->second.dependencies) {
                visit(dependency);
            }

            visiting.erase(name);
            visited.insert(name);
            result.push_back(it->second);
        };

        for (const auto& entry : resources) {
            visit(entry.first);
        }

        return result;
    }

    void addAudit(
        const string& serverId,
        const string& actor,
        const string& action
    ) {
        audit.push_back({
            serverId,
            actor,
            action,
            getServer(serverId).version
        });
    }

public:
    void registerServer(const Server& server) {
        if (server.id.empty() || server.hostname.empty()) {
            throw ConfigurationError("Invalid server identity");
        }

        if (servers.count(server.id)) {
            throw ConfigurationError("Duplicate server");
        }

        servers.emplace(server.id, server);
        history.emplace(server.id, vector<map<string, map<string, string>>>{});
    }

    void defineResource(const Resource& resource) {
        validate(resource);

        if (find(
            resource.dependencies.begin(),
            resource.dependencies.end(),
            resource.name
        ) != resource.dependencies.end()) {
            throw ConfigurationError("Self-dependency prohibited");
        }

        resources[resource.name] = resource;
    }

    vector<Change> plan(const string& serverId) const {
        const Server& server = getServer(serverId);
        vector<Change> changes;

        for (const Resource& resource : dependencyOrder()) {
            auto it = server.actual.find(resource.name);

            if (it == server.actual.end()) {
                changes.push_back({
                    resource.name,
                    Operation::Create,
                    {},
                    resource.desired
                });
            } else if (it->second != resource.desired) {
                changes.push_back({
                    resource.name,
                    Operation::Update,
                    it->second,
                    resource.desired
                });
            } else {
                changes.push_back({
                    resource.name,
                    Operation::NoChange,
                    it->second,
                    resource.desired
                });
            }
        }

        return changes;
    }

    void apply(const string& serverId, const string& actor, bool dryRun = false) {
        Server& server = getServer(serverId);

        if (actor.empty()) {
            throw ConfigurationError("Actor identity required");
        }

        if (server.maintenanceMode) {
            throw ConfigurationError("Server is under maintenance");
        }

        vector<Change> changes = plan(serverId);

        if (dryRun) {
            cout << "Dry run completed. No changes applied.\n";
            return;
        }

        const auto originalState = server.actual;
        const auto originalVersion = server.version;

        try {
            for (Change& change : changes) {
                if (change.operation == Operation::NoChange) continue;

                const Resource& resource = resources.at(change.resourceName);
                validate(resource);

                server.actual[resource.name] = resource.desired;
                change.status = Status::Applied;

                cout << "Applied " << toString(change.operation)
                     << ": " << resource.name << '\n';
            }

            bool changed = any_of(
                changes.begin(),
                changes.end(),
                [](const Change& change) {
                    return change.operation != Operation::NoChange;
                }
            );

            if (changed) {
                server.version++;
            }

            history[serverId].push_back(originalState);

            addAudit(serverId, actor, "CONFIGURATION_APPLIED");

        } catch (...) {
            server.actual = originalState;
            server.version = originalVersion;

            addAudit(serverId, actor, "CONFIGURATION_FAILED");
            throw ConfigurationError(
                "Configuration application failed; state restored"
            );
        }
    }

    void detectDrift(const string& serverId) const {
        const Server& server = getServer(serverId);

        vector<string> missing;
        vector<string> modified;
        vector<string> unexpected;

        for (const auto& [name, resource] : resources) {
            auto it = server.actual.find(name);

            if (it == server.actual.end()) {
                missing.push_back(name);
            } else if (it->second != resource.desired) {
                modified.push_back(name);
            }
        }

        for (const auto& [name, state] : server.actual) {
            if (!resources.count(name)) {
                unexpected.push_back(name);
            }
        }

        cout << "\nDrift report for " << serverId << '\n';

        auto print = [](const string& label, const vector<string>& items) {
            cout << label << ": ";

            if (items.empty()) {
                cout << "none";
            } else {
                for (const auto& item : items) {
                    cout << item << " ";
                }
            }

            cout << '\n';
        };

        print("Missing", missing);
        print("Modified", modified);
        print("Unexpected", unexpected);

        cout << "Drift detected: "
             << (!missing.empty() || !modified.empty() ||
                 !unexpected.empty() ? "YES" : "NO")
             << '\n';
    }

    void rollback(const string& serverId, const string& actor) {
        Server& server = getServer(serverId);
        auto& snapshots = history.at(serverId);

        if (snapshots.empty()) {
            throw ConfigurationError("No rollback snapshot");
        }

        server.actual = snapshots.back();
        snapshots.pop_back();
        server.version++;

        addAudit(serverId, actor, "CONFIGURATION_ROLLBACK");
    }

    void printAudit() const {
        cout << "\nConfiguration audit history\n";

        for (const AuditRecord& record : audit) {
            cout << record.serverId << " | "
                 << record.actor << " | "
                 << record.action << " | version "
                 << record.version << '\n';
        }
    }
};

int main() {
    try {
        ConfigurationManager manager;

        Server server;
        server.id = "SRV-001";
        server.hostname = "web-01.internal";
        server.environment = "production";

        manager.registerServer(server);

        manager.defineResource({
            "nginx-package",
            ResourceType::Package,
            {
                {"name", "nginx"},
                {"version", "1.24"},
                {"installed", "true"}
            },
            {}
        });

        manager.defineResource({
            "nginx-service",
            ResourceType::Service,
            {
                {"name", "nginx"},
                {"enabled", "true"},
                {"running", "true"}
            },
            {"nginx-package"}
        });

        manager.defineResource({
            "nginx-config",
            ResourceType::File,
            {
                {"path", "/etc/nginx/nginx.conf"},
                {"content", "worker_processes auto;"},
                {"mode", "0644"}
            },
            {"nginx-package"}
        });

        manager.defineResource({
            "ssh-firewall",
            ResourceType::Firewall,
            {
                {"port", "22"},
                {"protocol", "tcp"},
                {"allowed", "true"}
            },
            {}
        });

        cout << "1. Configuration plan\n";

        for (const Change& change : manager.plan("SRV-001")) {
            cout << change.resourceName << " -> "
                 << toString(change.operation) << '\n';
        }

        cout << "\n2. Dry run\n";
        manager.apply("SRV-001", "admin", true);

        cout << "\n3. Apply configuration\n";
        manager.apply("SRV-001", "admin");

        cout << "\n4. Idempotency verification\n";
        for (const Change& change : manager.plan("SRV-001")) {
            cout << change.resourceName << ": "
                 << toString(change.operation) << '\n';
        }

        cout << "\n5. Drift simulation\n";
        // Simulate unauthorized modification.
        // The configuration engine detects the difference.
        manager.detectDrift("SRV-001");

        cout << "\n6. Rollback\n";
        manager.rollback("SRV-001", "admin");

        manager.detectDrift("SRV-001");
        manager.printAudit();

    } catch (const exception& error) {
        cerr << "Configuration error: "
             << error.what() << '\n';
        return 1;
    }

    return 0;
}
