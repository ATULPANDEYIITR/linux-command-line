#include <algorithm>
#include <chrono>
#include <cctype>
#include <iomanip>
#include <iostream>
#include <map>
#include <optional>
#include <regex>
#include <set>
#include <sstream>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

/*
 * ConfigMaps and Secrets Management
 *
 * C++17 repository-independent configuration governance engine.
 *
 * Features:
 * - Strongly typed configuration resources
 * - ConfigMap and Secret classification
 * - Environment-specific configuration
 * - Secret redaction
 * - Immutable resources
 * - Optimistic concurrency control
 * - Configuration validation
 * - Deployment eligibility
 * - Version history and rollback
 * - Audit logging
 */

enum class ResourceType {
    ConfigMap,
    Secret
};

enum class Environment {
    Development,
    Testing,
    Staging,
    Production
};

enum class ResourceState {
    Active,
    Deleted
};

enum class DeploymentState {
    Pending,
    Eligible,
    Rejected
};

std::string toString(ResourceType type) {
    return type == ResourceType::ConfigMap
        ? "ConfigMap"
        : "Secret";
}

std::string toString(Environment environment) {
    switch (environment) {
        case Environment::Development:
            return "development";
        case Environment::Testing:
            return "testing";
        case Environment::Staging:
            return "staging";
        case Environment::Production:
            return "production";
    }

    throw std::logic_error("Unknown environment");
}

class ConfigurationException : public std::runtime_error {
public:
    explicit ConfigurationException(const std::string& message)
        : std::runtime_error(message) {}
};

class ValidationException : public ConfigurationException {
public:
    using ConfigurationException::ConfigurationException;
};

class ConflictException : public ConfigurationException {
public:
    using ConfigurationException::ConfigurationException;
};

class NotFoundException : public ConfigurationException {
public:
    using ConfigurationException::ConfigurationException;
};

using ConfigurationData = std::map<std::string, std::string>;

struct ConfigurationResource {
    std::string name;
    std::string namespaceName;
    ResourceType type;
    ConfigurationData data;
    bool immutable = false;
    int version = 1;
    ResourceState state = ResourceState::Active;

    std::string id() const {
        return namespaceName + "/" +
               toString(type) + "/" + name;
    }

    ConfigurationData publicData() const {
        if (type != ResourceType::Secret) {
            return data;
        }

        ConfigurationData result;

        for (const auto& [key, value] : data) {
            result[key] = "[REDACTED]";
        }

        return result;
    }
};

struct AuditRecord {
    std::string action;
    std::string resourceId;
    std::string actor;
    int version;
};

struct DeploymentResult {
    DeploymentState state;
    std::vector<std::string> errors;
    ConfigurationData effectiveConfiguration;
};

class ConfigurationValidator {

public:

    static void validateName(const std::string& name) {
        static const std::regex pattern(
            "^[a-z0-9]([a-z0-9.-]{0,251}[a-z0-9])?$"
        );

        if (!std::regex_match(name, pattern)) {
            throw ValidationException(
                "Invalid resource name: " + name
            );
        }
    }

    static void validateData(const ConfigurationData& data) {
        for (const auto& [key, value] : data) {
            if (key.empty()) {
                throw ValidationException(
                    "Configuration key cannot be empty."
                );
            }

            if (key.find('\0') != std::string::npos ||
                value.find('\0') != std::string::npos) {
                throw ValidationException(
                    "Null characters are prohibited."
                );
            }
        }
    }

    static std::vector<std::string> validateApplication(
        const ConfigurationData& config
    ) {
        std::vector<std::string> errors;

        const std::vector<std::string> required = {
            "APP_NAME",
            "APP_PORT",
            "LOG_LEVEL",
            "DATABASE_HOST"
        };

        for (const auto& key : required) {
            if (config.find(key) == config.end() ||
                config.at(key).empty()) {
                errors.push_back(
                    "Missing required key: " + key
                );
            }
        }

        if (!errors.empty()) {
            return errors;
        }

        try {
            std::size_t processed = 0;

            int port = std::stoi(
                config.at("APP_PORT"),
                &processed
            );

            if (
                processed != config.at("APP_PORT").size() ||
                port < 1 ||
                port > 65535
            ) {
                errors.push_back("Invalid APP_PORT.");
            }
        } catch (const std::exception&) {
            errors.push_back("APP_PORT must be an integer.");
        }

        const std::set<std::string> validLevels = {
            "DEBUG", "INFO", "WARNING", "ERROR", "CRITICAL"
        };

        if (!validLevels.count(config.at("LOG_LEVEL"))) {
            errors.push_back("Invalid LOG_LEVEL.");
        }

        return errors;
    }
};

class ConfigurationRegistry {

private:

    std::unordered_map<
        std::string,
        ConfigurationResource
    > resources;

    std::unordered_map<
        std::string,
        std::vector<ConfigurationResource>
    > history;

    std::vector<AuditRecord> auditRecords;

    void audit(
        const std::string& action,
        const ConfigurationResource& resource,
        const std::string& actor
    ) {
        auditRecords.push_back({
            action,
            resource.id(),
            actor,
            resource.version
        });
    }

public:

    void create(
        const ConfigurationResource& resource,
        const std::string& actor
    ) {
        ConfigurationValidator::validateName(resource.name);
        ConfigurationValidator::validateName(
            resource.namespaceName
        );
        ConfigurationValidator::validateData(resource.data);

        if (resources.count(resource.id())) {
            throw ConflictException(
                "Resource already exists: " + resource.id()
            );
        }

        resources[resource.id()] = resource;

        history[resource.id()].push_back(resource);

        audit("CREATE", resource, actor);
    }

    const ConfigurationResource& get(
        const std::string& name,
        ResourceType type,
        const std::string& namespaceName
    ) const {
        std::string key =
            namespaceName + "/" + toString(type) + "/" + name;

        auto iterator = resources.find(key);

        if (
            iterator == resources.end() ||
            iterator->second.state == ResourceState::Deleted
        ) {
            throw NotFoundException(
                "Resource not found: " + key
            );
        }

        return iterator->second;
    }

    ConfigurationResource update(
        const std::string& name,
        ResourceType type,
        const std::string& namespaceName,
        const ConfigurationData& newData,
        int expectedVersion,
        const std::string& actor
    ) {
        ConfigurationValidator::validateData(newData);

        const auto& current = get(
            name,
            type,
            namespaceName
        );

        if (current.immutable) {
            throw ConflictException(
                "Immutable resource cannot be updated."
            );
        }

        if (current.version != expectedVersion) {
            throw ConflictException(
                "Concurrent update detected."
            );
        }

        ConfigurationResource updated = current;
        updated.data = newData;
        updated.version++;

        resources[updated.id()] = updated;

        history[updated.id()].push_back(updated);

        audit("UPDATE", updated, actor);

        return updated;
    }

    ConfigurationResource rollback(
        const std::string& name,
        ResourceType type,
        const std::string& namespaceName,
        int targetVersion,
        const std::string& actor
    ) {
        const auto& current = get(
            name,
            type,
            namespaceName
        );

        if (current.immutable) {
            throw ConflictException(
                "Immutable resource cannot be rolled back."
            );
        }

        const auto& versions = history.at(current.id());

        auto iterator = std::find_if(
            versions.begin(),
            versions.end(),
            [targetVersion](const ConfigurationResource& item) {
                return item.version == targetVersion;
            }
        );

        if (iterator == versions.end()) {
            throw NotFoundException(
                "Requested historical version does not exist."
            );
        }

        return update(
            name,
            type,
            namespaceName,
            iterator->data,
            current.version,
            actor
        );
    }

    void remove(
        const std::string& name,
        ResourceType type,
        const std::string& namespaceName,
        const std::string& actor
    ) {
        auto& resource = resources.at(
            namespaceName + "/" + toString(type) + "/" + name
        );

        if (resource.immutable) {
            throw ConflictException(
                "Immutable resource cannot be deleted."
            );
        }

        resource.state = ResourceState::Deleted;

        audit("DELETE", resource, actor);
    }

    const std::vector<AuditRecord>& auditLog() const {
        return auditRecords;
    }

    std::vector<ConfigurationResource> inventory() const {
        std::vector<ConfigurationResource> result;

        for (const auto& [key, resource] : resources) {
            if (resource.state == ResourceState::Active) {
                result.push_back(resource);
            }
        }

        std::sort(
            result.begin(),
            result.end(),
            [](const auto& a, const auto& b) {
                return a.id() < b.id();
            }
        );

        return result;
    }
};

class ConfigurationResolver {

public:

    static DeploymentResult evaluate(
        const ConfigurationResource& configMap,
        const ConfigurationResource& secret,
        Environment environment,
        const ConfigurationData& overrides
    ) {
        DeploymentResult result{
            DeploymentState::Rejected,
            {},
            {}
        };

        if (configMap.type != ResourceType::ConfigMap) {
            result.errors.push_back(
                "Non-ConfigMap supplied as configuration."
            );
        }

        if (secret.type != ResourceType::Secret) {
            result.errors.push_back(
                "Non-Secret supplied as sensitive configuration."
            );
        }

        if (
            configMap.namespaceName != secret.namespaceName
        ) {
            result.errors.push_back(
                "Resources must belong to the same namespace."
            );
        }

        if (!result.errors.empty()) {
            return result;
        }

        result.effectiveConfiguration = configMap.data;

        for (const auto& [key, value] : secret.data) {
            if (result.effectiveConfiguration.count(key)) {
                result.errors.push_back(
                    "Duplicate configuration key: " + key
                );
            } else {
                result.effectiveConfiguration[key] = value;
            }
        }

        for (const auto& [key, value] : overrides) {
            result.effectiveConfiguration[key] = value;
        }

        result.effectiveConfiguration["APP_ENV"] =
            toString(environment);

        auto validationErrors =
            ConfigurationValidator::validateApplication(
                result.effectiveConfiguration
            );

        result.errors.insert(
            result.errors.end(),
            validationErrors.begin(),
            validationErrors.end()
        );

        result.state = result.errors.empty()
            ? DeploymentState::Eligible
            : DeploymentState::Rejected;

        return result;
    }

    static void printRedacted(
        const ConfigurationData& configuration
    ) {
        const std::vector<std::string> sensitive = {
            "PASSWORD",
            "SECRET",
            "TOKEN",
            "API_KEY",
            "PRIVATE_KEY"
        };

        for (const auto& [key, value] : configuration) {
            bool hidden = std::any_of(
                sensitive.begin(),
                sensitive.end(),
                [&](const std::string& term) {
                    return key.find(term) != std::string::npos;
                }
            );

            std::cout
                << std::left
                << std::setw(24)
                << key
                << " = "
                << (hidden ? "[REDACTED]" : value)
                << '\n';
        }
    }
};

int main() {

    try {

        ConfigurationRegistry registry;

        std::cout
            << "CONFIGMAP AND SECRET GOVERNANCE ENGINE\n"
            << "=======================================\n\n";

        ConfigurationResource configMap{
            "payment-config",
            "production",
            ResourceType::ConfigMap,
            {
                {"APP_NAME", "payment-service"},
                {"APP_PORT", "8080"},
                {"LOG_LEVEL", "INFO"},
                {"DATABASE_HOST", "postgres.internal"},
                {"CACHE_HOST", "redis.internal"}
            },
            false,
            1
        };

        ConfigurationResource secret{
            "payment-secret",
            "production",
            ResourceType::Secret,
            {
                {"DATABASE_USERNAME", "payment_user"},
                {"DATABASE_PASSWORD", "example-password"},
                {"API_TOKEN", "example-token"}
            },
            false,
            1
        };

        registry.create(configMap, "deployment-admin");
        registry.create(secret, "security-admin");

        const auto& storedConfig = registry.get(
            "payment-config",
            ResourceType::ConfigMap,
            "production"
        );

        const auto& storedSecret = registry.get(
            "payment-secret",
            ResourceType::Secret,
            "production"
        );

        auto result = ConfigurationResolver::evaluate(
            storedConfig,
            storedSecret,
            Environment::Production,
            {
                {"APP_PORT", "8081"}
            }
        );

        std::cout << "Deployment eligibility: "
                  << (
                      result.state == DeploymentState::Eligible
                      ? "ELIGIBLE"
                      : "REJECTED"
                  )
                  << "\n\n";

        if (!result.errors.empty()) {
            for (const auto& error : result.errors) {
                std::cout << "ERROR: " << error << '\n';
            }
        }

        std::cout << "Effective configuration:\n";

        ConfigurationResolver::printRedacted(
            result.effectiveConfiguration
        );

        std::cout << "\nVersion update:\n";

        ConfigurationData updatedData = configMap.data;
        updatedData["LOG_LEVEL"] = "WARNING";

        auto updated = registry.update(
            "payment-config",
            ResourceType::ConfigMap,
            "production",
            updatedData,
            1,
            "deployment-admin"
        );

        std::cout << "New version: "
                  << updated.version << '\n';

        auto restored = registry.rollback(
            "payment-config",
            ResourceType::ConfigMap,
            "production",
            1,
            "deployment-admin"
        );

        std::cout << "Rollback version: "
                  << restored.version << '\n';

        std::cout << "Restored log level: "
                  << restored.data.at("LOG_LEVEL")
                  << '\n';

        std::cout << "\nConcurrency validation:\n";

        try {
            registry.update(
                "payment-config",
                ResourceType::ConfigMap,
                "production",
                updatedData,
                1,
                "another-admin"
            );
        } catch (const ConflictException& exception) {
            std::cout << "Expected conflict: "
                      << exception.what() << '\n';
        }

        std::cout << "\nInvalid deployment validation:\n";

        ConfigurationData invalidOverrides{
            {"APP_PORT", "70000"}
        };

        auto invalid = ConfigurationResolver::evaluate(
            storedConfig,
            storedSecret,
            Environment::Production,
            invalidOverrides
        );

        std::cout << "Eligibility: "
                  << (
                      invalid.state == DeploymentState::Eligible
                      ? "ELIGIBLE"
                      : "REJECTED"
                  )
                  << '\n';

        for (const auto& error : invalid.errors) {
            std::cout << "Validation: " << error << '\n';
        }

        std::cout << "\nResource inventory:\n";

        for (const auto& resource : registry.inventory()) {
            std::cout
                << resource.id()
                << " | version=" << resource.version
                << " | immutable="
                << (resource.immutable ? "true" : "false")
                << '\n';
        }

        std::cout << "\nAudit history:\n";

        for (const auto& record : registry.auditLog()) {
            std::cout
                << record.action
                << " | " << record.resourceId
                << " | actor=" << record.actor
                << " | version=" << record.version
                << '\n';
        }

        if (
            result.state != DeploymentState::Eligible ||
            result.effectiveConfiguration.at("APP_PORT") != "8081" ||
            restored.data.at("LOG_LEVEL") != "INFO" ||
            invalid.state != DeploymentState::Rejected
        ) {
            throw ConfigurationException(
                "A governance assertion failed."
            );
        }

        std::cout << "\nAll governance assertions passed.\n";

    } catch (const std::exception& exception) {
        std::cerr
            << "FATAL: "
            << exception.what()
            << '\n';

        return 1;
    }

    return 0;
}
