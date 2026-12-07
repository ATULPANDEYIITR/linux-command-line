#include <algorithm>
#include <chrono>
#include <functional>
#include <iomanip>
#include <iostream>
#include <map>
#include <mutex>
#include <optional>
#include <set>
#include <sstream>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

/*
 * Terraform State Management
 * C++17 repository-style state engine.
 *
 * Implements state snapshots, lineage, serial numbers,
 * backend abstractions, locking, resource operations,
 * optimistic concurrency, and merge-style state validation.
 */

using namespace std;

enum class BackendType {
    LOCAL,
    REMOTE
};

enum class LockStatus {
    ACQUIRED,
    RELEASED
};

class StateError : public runtime_error {
public:
    using runtime_error::runtime_error;
};

class LockError : public StateError {
public:
    using StateError::StateError;
};

class ConflictError : public StateError {
public:
    using StateError::StateError;
};

class IntegrityError : public StateError {
public:
    using StateError::StateError;
};

struct Resource {
    string address;
    string type;
    map<string, string> attributes;
    set<string> sensitiveAttributes;

    void validate() const {
        if (address.empty() || type.empty()) {
            throw invalid_argument("Resource address and type are required.");
        }

        for (const auto& key : sensitiveAttributes) {
            if (!attributes.count(key)) {
                throw invalid_argument(
                    "Sensitive attribute does not exist: " + key
                );
            }
        }
    }

    void display() const {
        cout << "  " << address << " (" << type << ")\n";

        for (const auto& [key, value] : attributes) {
            cout << "    " << key << " = ";

            if (sensitiveAttributes.count(key)) {
                cout << "***REDACTED***";
            } else {
                cout << value;
            }

            cout << '\n';
        }
    }
};

struct StateSnapshot {
    string lineage;
    long long serial = 0;
    string terraformVersion = "1.9.0";
    map<string, Resource> resources;
    map<string, string> outputs;

    void validate() const {
        if (lineage.empty()) {
            throw IntegrityError("Missing state lineage.");
        }

        if (serial < 0) {
            throw IntegrityError("Negative state serial.");
        }

        for (const auto& [address, resource] : resources) {
            if (address != resource.address) {
                throw IntegrityError("Resource address mismatch.");
            }

            resource.validate();
        }
    }

    void display() const {
        cout << "\nLineage: " << lineage
             << "\nSerial: " << serial
             << "\nTerraform version: " << terraformVersion
             << "\nResources: " << resources.size() << '\n';

        for (const auto& [address, resource] : resources) {
            resource.display();
        }

        cout << "Outputs:\n";

        for (const auto& [key, value] : outputs) {
            cout << "  " << key << " = " << value << '\n';
        }
    }
};

class LockManager {
private:
    mutex mutex_;
    set<string> lockedKeys;

public:
    void acquire(const string& key) {
        lock_guard<mutex> guard(mutex_);

        if (lockedKeys.count(key)) {
            throw LockError("State already locked: " + key);
        }

        lockedKeys.insert(key);
        cout << "LOCK ACQUIRED: " << key << '\n';
    }

    void release(const string& key) {
        lock_guard<mutex> guard(mutex_);

        if (!lockedKeys.erase(key)) {
            throw LockError("Cannot release an unowned lock.");
        }

        cout << "LOCK RELEASED: " << key << '\n';
    }
};

/*
 * RAII guarantees that the demonstration lock is released
 * when the operation exits, including exceptional exits.
 */
class StateLease {
private:
    LockManager& manager;
    string key;
    bool acquired = false;

public:
    StateLease(LockManager& manager, string key)
        : manager(manager), key(move(key)) {
        manager.acquire(this->key);
        acquired = true;
    }

    StateLease(const StateLease&) = delete;
    StateLease& operator=(const StateLease&) = delete;

    ~StateLease() {
        if (acquired) {
            try {
                manager.release(key);
            } catch (...) {
                // Destructors must not throw.
            }
        }
    }
};

class StateBackend {
public:
    virtual ~StateBackend() = default;

    virtual StateSnapshot read() const = 0;

    virtual void write(
        const StateSnapshot& next,
        long long expectedSerial
    ) = 0;

    virtual string name() const = 0;
};

class LocalBackend : public StateBackend {
private:
    StateSnapshot state;
    mutable mutex mutex_;

public:
    explicit LocalBackend(StateSnapshot initial)
        : state(move(initial)) {
        state.validate();
    }

    StateSnapshot read() const override {
        lock_guard<mutex> guard(mutex_);
        return state;
    }

    void write(
        const StateSnapshot& next,
        long long expectedSerial
    ) override {
        lock_guard<mutex> guard(mutex_);

        next.validate();

        if (state.serial != expectedSerial) {
            throw ConflictError("Local serial mismatch.");
        }

        if (state.lineage != next.lineage) {
            throw ConflictError("Local lineage mismatch.");
        }

        if (next.serial != expectedSerial + 1) {
            throw ConflictError("Invalid serial transition.");
        }

        state = next;
    }

    string name() const override {
        return "local";
    }
};

class RemoteBackend : public StateBackend {
private:
    StateSnapshot state;
    mutable mutex mutex_;
    unsigned long long revision = 0;

public:
    explicit RemoteBackend(StateSnapshot initial)
        : state(move(initial)) {
        state.validate();
    }

    StateSnapshot read() const override {
        lock_guard<mutex> guard(mutex_);
        return state;
    }

    void write(
        const StateSnapshot& next,
        long long expectedSerial
    ) override {
        lock_guard<mutex> guard(mutex_);

        next.validate();

        if (state.serial != expectedSerial) {
            throw ConflictError("Remote state was modified.");
        }

        if (state.lineage != next.lineage) {
            throw ConflictError("Remote lineage mismatch.");
        }

        if (next.serial != expectedSerial + 1) {
            throw ConflictError("Invalid serial transition.");
        }

        state = next;
        ++revision;
    }

    string name() const override {
        return "remote";
    }

    unsigned long long getRevision() const {
        lock_guard<mutex> guard(mutex_);
        return revision;
    }
};

class TerraformStateManager {
private:
    StateBackend& backend;
    LockManager& lockManager;

public:
    TerraformStateManager(
        StateBackend& backend,
        LockManager& lockManager
    )
        : backend(backend), lockManager(lockManager) {}

    StateSnapshot snapshot() const {
        return backend.read();
    }

    void addResource(const Resource& resource) {
        resource.validate();

        StateLease lease(lockManager, backend.name());

        StateSnapshot current = backend.read();

        if (current.resources.count(resource.address)) {
            throw StateError("Duplicate resource: " + resource.address);
        }

        StateSnapshot next = current;
        next.resources.emplace(resource.address, resource);
        next.serial++;

        backend.write(next, current.serial);
    }

    void removeResource(const string& address) {
        StateLease lease(lockManager, backend.name());

        StateSnapshot current = backend.read();

        if (!current.resources.count(address)) {
            throw StateError("Resource not found: " + address);
        }

        StateSnapshot next = current;
        next.resources.erase(address);
        next.serial++;

        backend.write(next, current.serial);
    }

    void setOutput(const string& key, const string& value) {
        if (key.empty()) {
            throw invalid_argument("Output key cannot be empty.");
        }

        StateLease lease(lockManager, backend.name());

        StateSnapshot current = backend.read();
        StateSnapshot next = current;

        next.outputs[key] = value;
        next.serial++;

        backend.write(next, current.serial);
    }

    bool canApply(long long expectedSerial) const {
        return backend.read().serial == expectedSerial;
    }

    void report() const {
        cout << "\nBackend: " << backend.name() << '\n';
        backend.read().display();
    }
};

Resource createResource(
    const string& address,
    const string& type,
    map<string, string> attributes,
    set<string> sensitive = {}
) {
    Resource resource{
        address,
        type,
        move(attributes),
        move(sensitive)
    };

    resource.validate();
    return resource;
}

void runTests() {
    StateSnapshot initial;
    initial.lineage = "test-lineage";

    RemoteBackend backend(initial);
    LockManager lockManager;
    TerraformStateManager manager(backend, lockManager);

    manager.addResource(
        createResource(
            "aws_vpc.main",
            "aws_vpc",
            {{"cidr_block", "10.0.0.0/16"}}
        )
    );

    if (manager.snapshot().serial != 1) {
        throw StateError("Serial test failed.");
    }

    try {
        manager.addResource(
            createResource(
                "aws_vpc.main",
                "aws_vpc",
                {{"cidr_block", "10.1.0.0/16"}}
            )
        );

        throw StateError("Duplicate resource test failed.");
    } catch (const StateError&) {
        // Expected failure.
    }

    StateSnapshot stale = initial;
    stale.serial = 1;

    try {
        backend.write(stale, 0);
        throw StateError("Stale update test failed.");
    } catch (const ConflictError&) {
        // Expected failure.
    }

    if (!manager.canApply(1)) {
        throw StateError("Serial eligibility test failed.");
    }

    cout << "\nAll C++ tests passed.\n";
}

int main() {
    try {
        cout << "TERRAFORM STATE MANAGEMENT\n";
        cout << "==========================\n";

        LockManager locks;

        StateSnapshot localInitial;
        localInitial.lineage = "local-development-lineage";

        LocalBackend localBackend(localInitial);
        TerraformStateManager localManager(localBackend, locks);

        localManager.addResource(
            createResource(
                "aws_vpc.development",
                "aws_vpc",
                {
                    {"cidr_block", "10.0.0.0/16"},
                    {"environment", "development"}
                }
            )
        );

        localManager.setOutput("vpc_id", "vpc-example-001");
        localManager.report();

        StateSnapshot remoteInitial;
        remoteInitial.lineage = "remote-production-lineage";

        RemoteBackend remoteBackend(remoteInitial);
        TerraformStateManager remoteManager(remoteBackend, locks);

        remoteManager.addResource(
            createResource(
                "aws_db_instance.production",
                "aws_db_instance",
                {
                    {"engine", "postgres"},
                    {"password", "example-secret"}
                },
                {"password"}
            )
        );

        remoteManager.addResource(
            createResource(
                "aws_instance.application",
                "aws_instance",
                {
                    {"instance_type", "t3.small"},
                    {"region", "ap-south-1"}
                }
            )
        );

        remoteManager.report();

        cout << "\nRemote object revision: "
             << remoteBackend.getRevision() << '\n';

        runTests();

    } catch (const exception& error) {
        cerr << "Execution error: " << error.what() << '\n';
        return 1;
    }

    return 0;
}
