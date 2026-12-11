#include <algorithm>
#include <cctype>
#include <functional>
#include <iomanip>
#include <iostream>
#include <map>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

/*
 * Ansible Repository Infrastructure Automation Engine
 *
 * A C++17 model of inventory resolution, task execution,
 * variable precedence, idempotency, handlers, check mode,
 * host failures, and play-level reporting.
 *
 * No external dependencies.
 */

enum class TaskStatus {
    OK,
    Changed,
    Failed,
    Skipped
};

enum class TaskModule {
    Package,
    Service,
    Template,
    Assertion
};

enum class DesiredState {
    Present,
    Absent,
    Started,
    Stopped,
    Restarted
};

std::string toString(TaskStatus status) {
    switch (status) {
        case TaskStatus::OK: return "OK";
        case TaskStatus::Changed: return "CHANGED";
        case TaskStatus::Failed: return "FAILED";
        case TaskStatus::Skipped: return "SKIPPED";
    }
    return "UNKNOWN";
}

class AutomationError : public std::runtime_error {
public:
    explicit AutomationError(const std::string& message)
        : std::runtime_error(message) {}
};

struct TaskResult {
    std::string host;
    std::string task;
    TaskStatus status;
    std::string message;
};

struct Host {
    std::string name;
    std::string address;
    std::set<std::string> groups;
    std::map<std::string, std::string> variables;

    std::set<std::string> packages;
    std::map<std::string, std::string> files;
    std::map<std::string, bool> services;

    bool reachable = true;
};

struct Task {
    std::string name;
    TaskModule module;
    std::map<std::string, std::string> parameters;
    std::set<std::string> tags;
    std::vector<std::string> notify;
};

struct Play {
    std::string name;
    std::vector<std::string> hostPatterns;
    std::map<std::string, std::string> variables;
    std::vector<Task> tasks;
    std::map<std::string, Task> handlers;
    std::size_t serial = 0;
};

class Inventory {
private:
    std::map<std::string, Host> hosts;
    std::map<std::string, std::map<std::string, std::string>>
        groupVariables;

public:
    static void validateName(const std::string& name) {
        if (name.empty() || name.size() > 128) {
            throw AutomationError("Invalid name");
        }

        for (unsigned char c : name) {
            if (!std::isalnum(c) && c != '_' && c != '-' && c != '.') {
                throw AutomationError("Invalid name: " + name);
            }
        }
    }

    void addGroup(
        const std::string& name,
        const std::map<std::string, std::string>& variables
    ) {
        validateName(name);

        if (groupVariables.count(name)) {
            throw AutomationError("Duplicate group: " + name);
        }

        groupVariables[name] = variables;
    }

    void addHost(const Host& host) {
        validateName(host.name);

        if (host.address.empty()) {
            throw AutomationError("Host address cannot be empty");
        }

        if (hosts.count(host.name)) {
            throw AutomationError("Duplicate host: " + host.name);
        }

        if (host.groups.empty()) {
            throw AutomationError("Host requires at least one group");
        }

        for (const auto& group : host.groups) {
            if (!groupVariables.count(group)) {
                throw AutomationError("Unknown group: " + group);
            }
        }

        hosts.emplace(host.name, host);
    }

    std::vector<std::string> select(
        const std::string& pattern
    ) const {
        std::vector<std::string> result;

        if (pattern == "all") {
            for (const auto& [name, host] : hosts) {
                result.push_back(name);
            }
            return result;
        }

        if (hosts.count(pattern)) {
            result.push_back(pattern);
            return result;
        }

        for (const auto& [name, host] : hosts) {
            if (host.groups.count(pattern)) {
                result.push_back(name);
            }
        }

        if (result.empty()) {
            throw AutomationError(
                "Inventory pattern matched no hosts: " + pattern
            );
        }

        return result;
    }

    std::map<std::string, std::string> resolveVariables(
        const Host& host,
        const std::map<std::string, std::string>& playVariables
    ) const {
        std::map<std::string, std::string> result;

        // Group variables are applied in deterministic order.
        for (const auto& group : host.groups) {
            const auto& values = groupVariables.at(group);
            result.insert(values.begin(), values.end());

            // Explicit assignment allows later groups to override earlier ones.
            for (const auto& [key, value] : values) {
                result[key] = value;
            }
        }

        for (const auto& [key, value] : host.variables) {
            result[key] = value;
        }

        for (const auto& [key, value] : playVariables) {
            result[key] = value;
        }

        return result;
    }

    Host& getHost(const std::string& name) {
        auto it = hosts.find(name);

        if (it == hosts.end()) {
            throw AutomationError("Unknown host: " + name);
        }

        return it->second;
    }

    const std::map<std::string, Host>& getHosts() const {
        return hosts;
    }
};

class TemplateEngine {
public:
    static std::string render(
        const std::string& content,
        const std::map<std::string, std::string>& variables
    ) {
        std::string output;
        std::size_t position = 0;

        while (position < content.size()) {
            std::size_t start = content.find("{{", position);

            if (start == std::string::npos) {
                output += content.substr(position);
                break;
            }

            output += content.substr(position, start - position);

            std::size_t end = content.find("}}", start + 2);

            if (end == std::string::npos) {
                throw AutomationError("Unclosed template expression");
            }

            std::string key = content.substr(
                start + 2,
                end - start - 2
            );

            auto trim = [](std::string& value) {
                const auto first = value.find_first_not_of(" \t\n\r");
                if (first == std::string::npos) {
                    value.clear();
                    return;
                }

                const auto last = value.find_last_not_of(" \t\n\r");
                value = value.substr(first, last - first + 1);
            };

            trim(key);

            if (key.empty()) {
                throw AutomationError("Empty template variable");
            }

            auto it = variables.find(key);

            if (it == variables.end()) {
                throw AutomationError(
                    "Undefined template variable: " + key
                );
            }

            output += it->second;
            position = end + 2;
        }

        return output;
    }
};

class AutomationEngine {
private:
    Inventory& inventory;
    bool checkMode;
    std::set<std::string> selectedTags;

    std::vector<TaskResult> results;

    std::map<std::string, std::set<std::string>>
        pendingHandlers;

    TaskResult record(
        const std::string& host,
        const std::string& task,
        TaskStatus status,
        const std::string& message
    ) {
        TaskResult result{host, task, status, message};
        results.push_back(result);
        return result;
    }

    static std::string parameter(
        const Task& task,
        const std::string& key,
        const std::string& fallback = ""
    ) {
        auto it = task.parameters.find(key);
        return it == task.parameters.end() ? fallback : it->second;
    }

    TaskResult executeTask(
        Host& host,
        const Task& task,
        const std::map<std::string, std::string>& variables
    ) {
        if (!selectedTags.empty() && task.tags.count("always") == 0) {
            bool matched = false;

            for (const auto& tag : task.tags) {
                if (selectedTags.count(tag)) {
                    matched = true;
                    break;
                }
            }

            if (!matched) {
                return record(
                    host.name, task.name,
                    TaskStatus::Skipped, "Tag not selected"
                );
            }
        }

        if (!host.reachable) {
            return record(
                host.name, task.name,
                TaskStatus::Failed, "Host unreachable"
            );
        }

        TaskStatus status = TaskStatus::OK;
        std::string message;

        switch (task.module) {
            case TaskModule::Package: {
                const std::string name = parameter(task, "name");
                const std::string state = parameter(
                    task, "state", "present"
                );

                if (name.empty() ||
                    (state != "present" && state != "absent")) {
                    return record(
                        host.name, task.name,
                        TaskStatus::Failed, "Invalid package arguments"
                    );
                }

                bool exists = host.packages.count(name) > 0;
                bool desired = state == "present";

                if (exists == desired) {
                    message = "Package already configured";
                } else {
                    status = TaskStatus::Changed;
                    message = "Package " + name + ": " + state;

                    if (!checkMode) {
                        if (desired) host.packages.insert(name);
                        else host.packages.erase(name);
                    }
                }

                break;
            }

            case TaskModule::Service: {
                const std::string name = parameter(task, "name");
                const std::string state = parameter(
                    task, "state", "started"
                );

                if (name.empty() ||
                    (state != "started" && state != "stopped" &&
                     state != "restarted")) {
                    return record(
                        host.name, task.name,
                        TaskStatus::Failed, "Invalid service arguments"
                    );
                }

                bool desired = state != "stopped";
                bool enabled = parameter(task, "enabled", "true") == "true";

                const bool previous = host.services[name];
                bool changed = previous != desired ||
                    state == "restarted";

                if (changed) {
                    status = TaskStatus::Changed;
                    message = "Service " + name + " updated";

                    if (!checkMode) {
                        host.services[name] = desired;
                    }
                } else {
                    message = "Service already configured";
                }

                (void)enabled;
                break;
            }

            case TaskModule::Template: {
                const std::string destination = parameter(
                    task, "destination"
                );
                const std::string content = parameter(task, "content");

                if (destination.empty() || destination.front() != '/') {
                    return record(
                        host.name, task.name,
                        TaskStatus::Failed,
                        "Destination must be absolute"
                    );
                }

                std::string rendered =
                    TemplateEngine::render(content, variables);

                auto it = host.files.find(destination);

                if (it != host.files.end() && it->second == rendered) {
                    message = "Template unchanged";
                } else {
                    status = TaskStatus::Changed;
                    message = "Template updated";

                    if (!checkMode) {
                        host.files[destination] = rendered;
                    }
                }

                break;
            }

            case TaskModule::Assertion: {
                const std::string key = parameter(task, "variable");
                const std::string expected = parameter(task, "expected");
                auto it = variables.find(key);

                if (it == variables.end() || it->second != expected) {
                    return record(
                        host.name, task.name,
                        TaskStatus::Failed, "Variable assertion failed"
                    );
                }

                message = "Assertion passed";
                break;
            }
        }

        TaskResult result = record(
            host.name, task.name, status, message
        );

        if (status == TaskStatus::Changed) {
            for (const auto& handler : task.notify) {
                pendingHandlers[host.name].insert(handler);
            }
        }

        return result;
    }

    void executeHandlers(
        Host& host,
        const Play& play,
        const std::map<std::string, std::string>& variables
    ) {
        auto pending = pendingHandlers.find(host.name);

        if (pending == pendingHandlers.end()) {
            return;
        }

        for (const auto& name : pending->second) {
            auto handler = play.handlers.find(name);

            if (handler == play.handlers.end()) {
                record(
                    host.name, name,
                    TaskStatus::Failed, "Handler not defined"
                );
                continue;
            }

            executeTask(host, handler->second, variables);
        }

        pendingHandlers.erase(pending);
    }

public:
    AutomationEngine(
        Inventory& source,
        bool dryRun = false,
        std::set<std::string> tags = {}
    )
        : inventory(source),
          checkMode(dryRun),
          selectedTags(std::move(tags)) {}

    void run(const Play& play) {
        std::vector<std::string> selected;

        for (const auto& pattern : play.hostPatterns) {
            auto matches = inventory.select(pattern);

            selected.insert(
                selected.end(),
                matches.begin(),
                matches.end()
            );
        }

        // Remove duplicates when multiple patterns select the same host.
        std::sort(selected.begin(), selected.end());
        selected.erase(
            std::unique(selected.begin(), selected.end()),
            selected.end()
        );

        if (selected.empty()) {
            throw AutomationError("Play selected no hosts");
        }

        for (std::size_t offset = 0;
             offset < selected.size();) {

            std::size_t batchSize = play.serial == 0
                ? selected.size()
                : play.serial;

            if (batchSize == 0) {
                throw AutomationError("Invalid serial value");
            }

            std::size_t end = std::min(
                selected.size(), offset + batchSize
            );

            // A batch completes before the next batch starts.
            for (std::size_t index = offset; index < end; ++index) {
                Host& host = inventory.getHost(selected[index]);

                auto variables = inventory.resolveVariables(
                    host, play.variables
                );

                std::cout << "\nHost: " << host.name << '\n';

                bool failed = false;

                for (const auto& task : play.tasks) {
                    auto result = executeTask(
                        host, task, variables
                    );

                    std::cout << "  "
                              << std::setw(8)
                              << toString(result.status)
                              << " " << result.task
                              << " - " << result.message << '\n';

                    if (result.status == TaskStatus::Failed) {
                        failed = true;
                        break;
                    }
                }

                if (!failed) {
                    executeHandlers(host, play, variables);
                }
            }

            offset = end;
        }
    }

    void report() const {
        std::map<std::string, std::map<std::string, int>> summary;

        for (const auto& result : results) {
            summary[result.host][toString(result.status)]++;
        }

        std::cout << "\n========== EXECUTION REPORT ==========\n";
        std::cout << "Check mode: "
                  << (checkMode ? "enabled" : "disabled") << '\n';

        for (const auto& [host, counts] : summary) {
            std::cout << host << '\n';

            for (const auto& [status, count] : counts) {
                std::cout << "  " << status << ": "
                          << count << '\n';
            }
        }

        std::cout << "======================================\n";
    }

    bool hasFailures() const {
        return std::any_of(
            results.begin(),
            results.end(),
            [](const TaskResult& result) {
                return result.status == TaskStatus::Failed;
            }
        );
    }
};

int main(int argc, char* argv[]) {
    try {
        bool checkMode = false;
        std::set<std::string> tags;

        for (int i = 1; i < argc; ++i) {
            const std::string argument = argv[i];

            if (argument == "--check") {
                checkMode = true;
            } else if (argument.rfind("--tag=", 0) == 0) {
                tags.insert(argument.substr(6));
            } else {
                throw AutomationError("Unknown argument: " + argument);
            }
        }

        Inventory inventory;

        inventory.addGroup(
            "webservers",
            {
                {"environment", "production"},
                {"http_port", "8080"}
            }
        );

        inventory.addGroup(
            "databases",
            {
                {"database_port", "5432"}
            }
        );

        Host web01;
        web01.name = "web01";
        web01.address = "192.0.2.10";
        web01.groups = {"webservers"};
        web01.variables = {
            {"server_name", "web01.internal"}
        };

        Host web02;
        web02.name = "web02";
        web02.address = "192.0.2.11";
        web02.groups = {"webservers"};
        web02.variables = {
            {"server_name", "web02.internal"}
        };

        Host db01;
        db01.name = "db01";
        db01.address = "192.0.2.20";
        db01.groups = {"databases"};

        Host unavailable;
        unavailable.name = "web03";
        unavailable.address = "192.0.2.12";
        unavailable.groups = {"webservers"};
        unavailable.reachable = false;

        inventory.addHost(web01);
        inventory.addHost(web02);
        inventory.addHost(db01);
        inventory.addHost(unavailable);

        Task restart;
        restart.name = "Restart Nginx";
        restart.module = TaskModule::Service;
        restart.parameters = {
            {"name", "nginx"},
            {"state", "restarted"},
            {"enabled", "true"}
        };

        Task install;
        install.name = "Install Nginx";
        install.module = TaskModule::Package;
        install.parameters = {
            {"name", "nginx"},
            {"state", "present"}
        };
        install.tags = {"packages"};

        Task configure;
        configure.name = "Configure virtual host";
        configure.module = TaskModule::Template;
        configure.parameters = {
            {"destination", "/etc/nginx/conf.d/app.conf"},
            {
                "content",
                "server_name {{ server_name }};\n"
                "listen {{ http_port }};\n"
                "environment {{ environment }};\n"
            }
        };
        configure.tags = {"configuration"};
        configure.notify = {"Restart Nginx"};

        Task assertion;
        assertion.name = "Validate environment";
        assertion.module = TaskModule::Assertion;
        assertion.parameters = {
            {"variable", "environment"},
            {"expected", "production"}
        };
        assertion.tags = {"validation"};

        Play play;
        play.name = "Production web deployment";
        play.hostPatterns = {"webservers"};
        play.variables = {
            {"http_port", "8080"}
        };
        play.tasks = {
            assertion,
            install,
            configure
        };
        play.handlers = {
            {"Restart Nginx", restart}
        };
        play.serial = 2;

        AutomationEngine engine(
            inventory, checkMode, tags
        );

        engine.run(play);
        engine.report();

        return engine.hasFailures() ? 1 : 0;

    } catch (const std::exception& error) {
        std::cerr << "Automation error: "
                  << error.what() << '\n';
        return 2;
    }
}
