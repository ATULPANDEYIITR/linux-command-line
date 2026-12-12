#include <algorithm>
#include <cctype>
#include <fstream>
#include <iostream>
#include <sstream>
#include <string>
#include <unordered_set>
#include <vector>

/*
 * Infrastructure Testing and Security Policy Scanner
 *
 * Standard: C++17
 *
 * Input format:
 * resource_id|resource_type|public|encrypted|logging|version_pinned|backup|environment
 *
 * Compile:
 * g++ -std=c++17 -O2 -Wall -Wextra -pedantic infrastructure_testing.cpp -o infrastructure_testing
 *
 * Run:
 * ./infrastructure_testing infrastructure.txt
 * ./infrastructure_testing
 */

namespace Infrastructure {

constexpr std::size_t MAX_FILE_SIZE = 5 * 1024 * 1024;
constexpr std::size_t MAX_LINE_LENGTH = 4096;
constexpr std::size_t MAX_RESOURCES = 10000;

const std::unordered_set<std::string> VALID_TYPES = {
    "storage", "database", "compute", "container", "network"
};

const std::unordered_set<std::string> VALID_ENVIRONMENTS = {
    "dev", "test", "staging", "prod"
};

struct Resource {
    std::string id;
    std::string type;
    bool isPublic;
    bool encrypted;
    bool logging;
    bool versionPinned;
    bool backup;
    std::string environment;
};

struct ScanResult {
    std::string resourceId;
    std::vector<std::string> violations;
};

std::string trim(const std::string& value) {
    const auto first = value.find_first_not_of(" \t\r\n");

    if (first == std::string::npos) {
        return "";
    }

    const auto last = value.find_last_not_of(" \t\r\n");

    return value.substr(first, last - first + 1);
}

std::string lowercase(std::string value) {
    std::transform(
        value.begin(),
        value.end(),
        value.begin(),
        [](unsigned char c) {
            return static_cast<char>(std::tolower(c));
        }
    );

    return value;
}

bool validIdentifier(const std::string& id) {
    if (id.empty() || id.size() > 100) {
        return false;
    }

    return std::all_of(
        id.begin(),
        id.end(),
        [](unsigned char c) {
            return std::isalnum(c) || c == '-' || c == '_' || c == '.';
        }
    );
}

bool parseBoolean(
    const std::string& value,
    bool& result
) {
    const std::string normalized = lowercase(trim(value));

    if (normalized == "true") {
        result = true;
        return true;
    }

    if (normalized == "false") {
        result = false;
        return true;
    }

    return false;
}

std::vector<std::string> split(const std::string& line) {
    std::vector<std::string> fields;
    std::stringstream stream(line);
    std::string field;

    while (std::getline(stream, field, '|')) {
        fields.push_back(trim(field));
    }

    if (!line.empty() && line.back() == '|') {
        fields.emplace_back("");
    }

    return fields;
}

bool parseResource(
    const std::string& line,
    std::size_t lineNumber,
    Resource& resource,
    std::string& error
) {
    const auto fields = split(line);

    if (fields.size() != 8) {
        error = "Line " + std::to_string(lineNumber) +
                ": Expected exactly 8 fields";
        return false;
    }

    resource.id = fields[0];
    resource.type = lowercase(fields[1]);
    resource.environment = lowercase(fields[7]);

    if (!validIdentifier(resource.id)) {
        error = "Line " + std::to_string(lineNumber) +
                ": Invalid resource ID";
        return false;
    }

    if (VALID_TYPES.count(resource.type) == 0) {
        error = "Line " + std::to_string(lineNumber) +
                ": Unsupported resource type";
        return false;
    }

    if (VALID_ENVIRONMENTS.count(resource.environment) == 0) {
        error = "Line " + std::to_string(lineNumber) +
                ": Invalid environment";
        return false;
    }

    if (
        !parseBoolean(fields[2], resource.isPublic) ||
        !parseBoolean(fields[3], resource.encrypted) ||
        !parseBoolean(fields[4], resource.logging) ||
        !parseBoolean(fields[5], resource.versionPinned) ||
        !parseBoolean(fields[6], resource.backup)
    ) {
        error = "Line " + std::to_string(lineNumber) +
                ": Invalid boolean value";
        return false;
    }

    return true;
}

std::vector<std::string> checkPolicies(const Resource& resource) {
    std::vector<std::string> violations;

    if (resource.isPublic) {
        violations.push_back(
            "SEC001: Public internet exposure is prohibited"
        );
    }

    if (
        resource.type == "storage" ||
        resource.type == "database"
    ) {
        if (!resource.encrypted) {
            violations.push_back(
                "SEC002: Encryption at rest is required"
            );
        }

        if (!resource.backup) {
            violations.push_back(
                "OPS001: Backup configuration is required"
            );
        }
    }

    if (!resource.logging) {
        violations.push_back(
            "SEC003: Audit logging must be enabled"
        );
    }

    if (
        resource.type == "compute" ||
        resource.type == "container"
    ) {
        if (!resource.versionPinned) {
            violations.push_back(
                "SEC004: Infrastructure versions must be pinned"
            );
        }
    }

    return violations;
}

class Scanner {
private:
    std::vector<Resource> resources;
    std::vector<ScanResult> violations;
    std::vector<std::string> errors;
    std::unordered_set<std::string> identifiers;

public:
    void scan(const std::vector<std::string>& lines) {
        for (std::size_t i = 0; i < lines.size(); ++i) {
            const std::size_t lineNumber = i + 1;
            const std::string line = trim(lines[i]);

            if (line.empty() || line[0] == '#') {
                continue;
            }

            if (line.size() > MAX_LINE_LENGTH) {
                errors.push_back(
                    "Line " + std::to_string(lineNumber) +
                    ": Maximum line length exceeded"
                );
                continue;
            }

            if (resources.size() >= MAX_RESOURCES) {
                errors.push_back("Maximum resource limit exceeded");
                break;
            }

            Resource resource{};
            std::string error;

            if (!parseResource(line, lineNumber, resource, error)) {
                errors.push_back(error);
                continue;
            }

            if (!identifiers.insert(resource.id).second) {
                errors.push_back(
                    "Line " + std::to_string(lineNumber) +
                    ": Duplicate resource ID"
                );
                continue;
            }

            resources.push_back(resource);

            auto findings = checkPolicies(resource);

            if (!findings.empty()) {
                violations.push_back({
                    resource.id,
                    std::move(findings)
                });
            }
        }
    }

    int report() const {
        std::size_t violationCount = 0;

        for (const auto& result : violations) {
            violationCount += result.violations.size();
        }

        std::cout
            << "\n========== INFRASTRUCTURE SECURITY SCAN ==========\n"
            << "Resources scanned : " << resources.size() << '\n'
            << "Policy violations : " << violationCount << '\n'
            << "Input errors      : " << errors.size() << '\n';

        if (!violations.empty()) {
            std::cout << "\nPOLICY VIOLATIONS\n";

            for (const auto& result : violations) {
                std::cout << "\nResource: " << result.resourceId << '\n';

                for (const auto& violation : result.violations) {
                    std::cout << "  [FAIL] " << violation << '\n';
                }
            }
        }

        if (!errors.empty()) {
            std::cout << "\nINPUT VALIDATION ERRORS\n";

            for (const auto& error : errors) {
                std::cout << "  [ERROR] " << error << '\n';
            }
        }

        const bool failed = !violations.empty() || !errors.empty();

        std::cout << "\nFINAL STATUS: "
                  << (failed ? "FAILED" : "PASSED") << '\n';

        return failed ? 1 : 0;
    }

    bool empty() const {
        return resources.empty() && errors.empty();
    }
};

} // namespace Infrastructure

int main(int argc, char* argv[]) {
    using namespace Infrastructure;

    if (argc > 2) {
        std::cerr
            << "Usage: infrastructure_testing [input_file]\n";
        return 2;
    }

    std::vector<std::string> lines;
    std::size_t totalBytes = 0;

    if (argc == 2) {
        std::ifstream file(argv[1], std::ios::binary);

        if (!file) {
            std::cerr << "Error: Cannot open input file\n";
            return 2;
        }

        std::string line;

        while (std::getline(file, line)) {
            totalBytes += line.size() + 1;

            if (totalBytes > MAX_FILE_SIZE) {
                std::cerr << "Error: Input exceeds 5 MB\n";
                return 2;
            }

            lines.push_back(line);
        }

        if (file.bad()) {
            std::cerr << "Error: Failed while reading input file\n";
            return 2;
        }
    } else {
        std::string line;

        while (std::getline(std::cin, line)) {
            totalBytes += line.size() + 1;

            if (totalBytes > MAX_FILE_SIZE) {
                std::cerr << "Error: Input exceeds 5 MB\n";
                return 2;
            }

            lines.push_back(line);
        }

        if (std::cin.bad()) {
            std::cerr << "Error: Failed while reading standard input\n";
            return 2;
        }
    }

    Scanner scanner;
    scanner.scan(lines);

    if (scanner.empty()) {
        std::cerr << "Error: No infrastructure resources supplied\n";
        return 2;
    }

    return scanner.report();
}
