#include <algorithm>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>
#include <cstdlib>

#ifdef _WIN32
#include <windows.h>
#else
#include <unistd.h>
#endif

namespace fs = std::filesystem;

struct ValidationResult {
    std::string component;
    std::string status;
    std::string message;
};

struct PipelineStep {
    int number;
    std::string component;
    std::vector<std::string> command;
    std::string description;
};

class InfrastructureValidator {
private:
    fs::path root;
    fs::path terraformDir;
    fs::path ansibleDir;
    fs::path playbook;
    fs::path inventory;

    std::vector<ValidationResult> results;
    std::vector<PipelineStep> steps;

    void record(
        const std::string& component,
        const std::string& status,
        const std::string& message
    ) {
        results.push_back({component, status, message});
    }

    bool executableExists(const std::string& command) const {
#ifdef _WIN32
        std::string check = "where " + command + " >nul 2>&1";
#else
        std::string check = "command -v " + command + " >/dev/null 2>&1";
#endif
        return std::system(check.c_str()) == 0;
    }

    bool safePath(const fs::path& target) const {
        fs::path relative = target.lexically_relative(root);

        if (relative.empty() || relative.is_absolute()) {
            return false;
        }

        for (const auto& part : relative) {
            if (part == "..") {
                return false;
            }
        }

        return true;
    }

    void addStep(
        const std::string& component,
        const std::vector<std::string>& command,
        const std::string& description
    ) {
        steps.push_back({
            static_cast<int>(steps.size() + 1),
            component,
            command,
            description
        });
    }

    bool validateGit() {
        if (!fs::exists(root / ".git")) {
            record("Git", "FAILED", "Git repository not found.");
            return false;
        }

        if (!executableExists("git")) {
            record("Git", "FAILED", "Git executable unavailable.");
            return false;
        }

        record("Git", "PASSED", "Git repository detected.");

        addStep(
            "Git",
            {"git", "-C", root.string(), "status", "--short"},
            "Inspect repository changes."
        );

        return true;
    }

    bool validateTerraform() {
        if (!fs::is_directory(terraformDir)) {
            record("Terraform", "FAILED", "Terraform directory missing.");
            return false;
        }

        std::size_t count = 0;

        try {
            for (const auto& entry :
                 fs::recursive_directory_iterator(
                     terraformDir,
                     fs::directory_options::skip_permission_denied
                 )) {

                if (entry.is_directory()) {
                    const std::string name =
                        entry.path().filename().string();

                    if (name == ".terraform" || name == ".git") {
                        // Do not descend into generated directories.
                        continue;
                    }
                }

                if (entry.is_regular_file() &&
                    entry.path().extension() == ".tf") {
                    ++count;
                }
            }
        } catch (const fs::filesystem_error& error) {
            record(
                "Terraform",
                "FAILED",
                std::string("Filesystem error: ") + error.what()
            );
            return false;
        }

        if (count == 0) {
            record("Terraform", "FAILED", "No Terraform files found.");
            return false;
        }

        if (!executableExists("terraform")) {
            record("Terraform", "FAILED", "Terraform executable unavailable.");
            return false;
        }

        record(
            "Terraform",
            "PASSED",
            "Found " + std::to_string(count) + " Terraform files."
        );

        const std::string directory =
            "-chdir=" + terraformDir.string();

        addStep(
            "Terraform",
            {"terraform", directory, "fmt", "-check", "-recursive"},
            "Check Terraform formatting."
        );

        addStep(
            "Terraform",
            {"terraform", directory, "init", "-backend=false", "-input=false"},
            "Initialize Terraform without remote backend configuration."
        );

        addStep(
            "Terraform",
            {"terraform", directory, "validate"},
            "Validate Terraform configuration."
        );

        addStep(
            "Terraform",
            {"terraform", directory, "plan", "-input=false",
             "-lock-timeout=30s"},
            "Generate infrastructure execution plan."
        );

        return true;
    }

    bool validateAnsible() {
        if (!fs::is_directory(ansibleDir)) {
            record("Ansible", "FAILED", "Ansible directory missing.");
            return false;
        }

        if (!fs::is_regular_file(playbook)) {
            record("Ansible", "FAILED", "Ansible playbook missing.");
            return false;
        }

        if (!fs::is_regular_file(inventory)) {
            record("Ansible", "FAILED", "Ansible inventory missing.");
            return false;
        }

        if (!executableExists("ansible-playbook")) {
            record("Ansible", "FAILED", "Ansible executable unavailable.");
            return false;
        }

        record("Ansible", "PASSED", "Playbook and inventory detected.");

        addStep(
            "Ansible",
            {
                "ansible-playbook",
                "-i",
                inventory.string(),
                playbook.string(),
                "--syntax-check"
            },
            "Validate Ansible playbook syntax."
        );

        return true;
    }

    static std::string escapeJson(const std::string& value) {
        std::string output;

        for (unsigned char c : value) {
            switch (c) {
                case '"': output += "\\\""; break;
                case '\\': output += "\\\\"; break;
                case '\n': output += "\\n"; break;
                case '\r': output += "\\r"; break;
                case '\t': output += "\\t"; break;
                default:
                    if (c < 0x20) {
                        output += '?';
                    } else {
                        output += static_cast<char>(c);
                    }
            }
        }

        return output;
    }

public:
    InfrastructureValidator(
        const fs::path& repository,
        const std::string& terraform,
        const std::string& ansible,
        const std::string& playbookName,
        const std::string& inventoryName
    ) {
        root = fs::absolute(repository).lexically_normal();

        terraformDir = (root / terraform).lexically_normal();
        ansibleDir = (root / ansible).lexically_normal();
        playbook = (ansibleDir / playbookName).lexically_normal();
        inventory = (ansibleDir / inventoryName).lexically_normal();
    }

    bool validate() {
        if (!fs::is_directory(root)) {
            record("Repository", "FAILED", "Invalid repository directory.");
            return false;
        }

        if (!safePath(terraformDir) ||
            !safePath(ansibleDir) ||
            !safePath(playbook) ||
            !safePath(inventory)) {
            record("Security", "FAILED", "Path traversal detected.");
            return false;
        }

        bool git = validateGit();
        bool terraform = validateTerraform();
        bool ansible = validateAnsible();

        return git && terraform && ansible;
    }

    void generateReport(const fs::path& output) const {
        std::ofstream file(output, std::ios::out | std::ios::trunc);

        if (!file.is_open()) {
            throw std::runtime_error("Cannot write report file.");
        }

        int passed = 0;

        for (const auto& result : results) {
            if (result.status == "PASSED") {
                ++passed;
            }
        }

        const int failed =
            static_cast<int>(results.size()) - passed;

        file << "{\n";
        file << "  \"repository\": \""
             << escapeJson(root.string()) << "\",\n";

        file << "  \"overall_status\": \""
             << (failed == 0 ? "PASSED" : "FAILED") << "\",\n";

        file << "  \"summary\": {\n";
        file << "    \"total\": " << results.size() << ",\n";
        file << "    \"passed\": " << passed << ",\n";
        file << "    \"failed\": " << failed << "\n";
        file << "  },\n";

        file << "  \"validations\": [\n";

        for (std::size_t i = 0; i < results.size(); ++i) {
            const auto& r = results[i];

            file << "    {\"component\": \""
                 << escapeJson(r.component)
                 << "\", \"status\": \""
                 << r.status
                 << "\", \"message\": \""
                 << escapeJson(r.message)
                 << "\"}";

            file << (i + 1 == results.size() ? "\n" : ",\n");
        }

        file << "  ],\n";
        file << "  \"execution_plan\": [\n";

        for (std::size_t i = 0; i < steps.size(); ++i) {
            const auto& step = steps[i];

            file << "    {\n";
            file << "      \"number\": " << step.number << ",\n";
            file << "      \"component\": \""
                 << escapeJson(step.component) << "\",\n";

            file << "      \"description\": \""
                 << escapeJson(step.description) << "\",\n";

            file << "      \"command\": [";

            for (std::size_t j = 0; j < step.command.size(); ++j) {
                file << "\"" << escapeJson(step.command[j]) << "\"";

                if (j + 1 < step.command.size()) {
                    file << ", ";
                }
            }

            file << "]\n";
            file << "    }";

            file << (i + 1 == steps.size() ? "\n" : ",\n");
        }

        file << "  ]\n";
        file << "}\n";

        if (!file.good()) {
            throw std::runtime_error("Failed while writing JSON report.");
        }
    }

    void printResults() const {
        for (const auto& result : results) {
            std::cout
                << "[" << result.status << "] "
                << result.component << ": "
                << result.message << '\n';
        }

        std::cout << "\nExecution plan:\n";

        for (const auto& step : steps) {
            std::cout << step.number << ". "
                      << step.description << "\n   ";

            for (const auto& argument : step.command) {
                std::cout << argument << " ";
            }

            std::cout << '\n';
        }
    }
};

int main(int argc, char* argv[]) {
    try {
        std::string repository = ".";
        std::string terraform = "terraform";
        std::string ansible = "ansible";
        std::string playbook = "site.yml";
        std::string inventory = "inventory.ini";
        std::string output = "infrastructure-report.json";

        for (int i = 1; i < argc; ++i) {
            std::string argument = argv[i];

            if (i + 1 >= argc) {
                throw std::invalid_argument(
                    "Missing value for " + argument
                );
            }

            std::string value = argv[++i];

            if (argument == "--root") repository = value;
            else if (argument == "--terraform-dir") terraform = value;
            else if (argument == "--ansible-dir") ansible = value;
            else if (argument == "--playbook") playbook = value;
            else if (argument == "--inventory") inventory = value;
            else if (argument == "--output") output = value;
            else {
                throw std::invalid_argument(
                    "Unknown argument: " + argument
                );
            }
        }

        auto safeRelative = [](const std::string& value) {
            fs::path p(value);

            if (p.is_absolute()) return false;

            for (const auto& part : p) {
                if (part == "..") return false;
            }

            return true;
        };

        if (!safeRelative(terraform) ||
            !safeRelative(ansible) ||
            !safeRelative(playbook) ||
            !safeRelative(inventory)) {
            throw std::invalid_argument("Unsafe relative path.");
        }

        InfrastructureValidator validator(
            repository,
            terraform,
            ansible,
            playbook,
            inventory
        );

        bool success = validator.validate();

        validator.printResults();

        validator.generateReport(output);

        std::cout << "\nReport saved to: " << output << '\n';

        return success ? 0 : 1;

    } catch (const std::exception& error) {
        std::cerr << "Error: " << error.what() << '\n';
        return 2;
    }
}
