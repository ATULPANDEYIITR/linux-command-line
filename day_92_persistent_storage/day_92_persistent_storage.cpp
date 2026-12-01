#include <algorithm>
#include <iostream>
#include <map>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>
#include <numeric>
#include <optional>
#include <sstream>

using namespace std;

enum class PVState {
    Available,
    Bound,
    Released,
    Failed
};

enum class PVCState {
    Pending,
    Bound,
    Lost
};

enum class ReclaimPolicy {
    Retain,
    Delete
};

enum class BindingMode {
    Immediate,
    WaitForFirstConsumer
};

enum class VolumeMode {
    Filesystem,
    Block
};

enum class AccessMode {
    RWO,
    RWX,
    ROX,
    RWOP
};

string toString(PVState state) {
    switch (state) {
        case PVState::Available: return "Available";
        case PVState::Bound: return "Bound";
        case PVState::Released: return "Released";
        case PVState::Failed: return "Failed";
    }
    throw runtime_error("Unknown PV state");
}

string toString(PVCState state) {
    switch (state) {
        case PVCState::Pending: return "Pending";
        case PVCState::Bound: return "Bound";
        case PVCState::Lost: return "Lost";
    }
    throw runtime_error("Unknown PVC state");
}

string toString(ReclaimPolicy policy) {
    return policy == ReclaimPolicy::Retain ? "Retain" : "Delete";
}

class StorageException : public runtime_error {
public:
    explicit StorageException(const string& message)
        : runtime_error(message) {}
};

void validateName(const string& name) {
    if (name.empty() || name.size() > 63) {
        throw StorageException("Invalid resource name length");
    }

    if (!islower(static_cast<unsigned char>(name.front())) &&
        !isdigit(static_cast<unsigned char>(name.front()))) {
        throw StorageException("Resource name must start with lowercase alphanumeric");
    }

    for (char c : name) {
        if (!islower(static_cast<unsigned char>(c)) &&
            !isdigit(static_cast<unsigned char>(c)) &&
            c != '-') {
            throw StorageException("Invalid resource name character");
        }
    }

    if (!isalnum(static_cast<unsigned char>(name.back()))) {
        throw StorageException("Resource name must end with alphanumeric");
    }
}

void validateCapacity(int capacity) {
    if (capacity <= 0) {
        throw StorageException("Capacity must be positive");
    }
}

struct StorageClass {
    string name;
    string provisioner;
    ReclaimPolicy reclaimPolicy = ReclaimPolicy::Delete;
    BindingMode bindingMode = BindingMode::Immediate;
    bool allowExpansion = false;
    map<string, string> parameters;
};

struct PersistentVolume {
    string name;
    int capacityGiB;
    string storageClass;
    set<AccessMode> accessModes;
    VolumeMode volumeMode = VolumeMode::Filesystem;
    ReclaimPolicy reclaimPolicy = ReclaimPolicy::Retain;
    PVState state = PVState::Available;
    optional<string> claimUID;
    optional<string> nodeAffinity;
};

struct PersistentVolumeClaim {
    string name;
    string nameSpace;
    int requestedGiB;
    string storageClass;
    set<AccessMode> accessModes;
    VolumeMode volumeMode = VolumeMode::Filesystem;
    PVCState state = PVCState::Pending;
    optional<string> volumeName;
    string uid;
};

struct ReviewResult {
    bool eligible = false;
    vector<string> reasons;
};

struct BranchProtection {
    int requiredApprovals = 2;
    set<string> requiredChecks{
        "build",
        "unit-tests",
        "security-scan"
    };
    bool requireResolvedConversations = true;
    bool disallowDirectPush = true;
    bool disallowForcePush = true;
    bool disallowDeletion = true;
    bool requireLinearHistory = true;
    bool administratorBypass = false;
};

struct StatefulPod {
    string name;
    int ordinal;
    string claimName;
    bool running = false;
};

class PersistentStorageEngine {
private:
    map<string, StorageClass> storageClasses;
    map<string, PersistentVolume> volumes;
    map<string, PersistentVolumeClaim> claims;

    int dynamicCounter = 0;

    static string claimKey(
        const string& nameSpace,
        const string& name
    ) {
        return nameSpace + "/" + name;
    }

    bool matches(
        const PersistentVolume& volume,
        const PersistentVolumeClaim& claim,
        const optional<string>& node
    ) const {
        if (volume.state != PVState::Available) return false;

        if (volume.capacityGiB < claim.requestedGiB) return false;

        if (volume.storageClass != claim.storageClass) return false;

        if (volume.volumeMode != claim.volumeMode) return false;

        if (!includes(
            volume.accessModes.begin(),
            volume.accessModes.end(),
            claim.accessModes.begin(),
            claim.accessModes.end()
        )) {
            return false;
        }

        if (
            volume.nodeAffinity &&
            node &&
            volume.nodeAffinity != node
        ) {
            return false;
        }

        return true;
    }

    PersistentVolume provision(
        PersistentVolumeClaim& claim,
        const StorageClass& storageClass,
        const optional<string>& node
    ) {
        if (storageClass.provisioner.empty()) {
            throw StorageException("No CSI provisioner configured");
        }

        string name = "dynamic-pv-" + to_string(++dynamicCounter);

        PersistentVolume volume{
            name,
            claim.requestedGiB,
            storageClass.name,
            claim.accessModes,
            claim.volumeMode,
            storageClass.reclaimPolicy,
            PVState::Bound,
            claim.uid,
            node
        };

        claim.volumeName = name;
        claim.state = PVCState::Bound;

        volumes.emplace(name, volume);

        cout << "DYNAMIC PROVISION: " << name << '\n';

        return volumes.at(name);
    }

public:
    void addStorageClass(const StorageClass& storageClass) {
        validateName(storageClass.name);

        if (storageClass.provisioner.empty()) {
            throw StorageException("Provisioner cannot be empty");
        }

        if (storageClasses.count(storageClass.name)) {
            throw StorageException("Duplicate StorageClass");
        }

        storageClasses.emplace(storageClass.name, storageClass);
    }

    void addVolume(const PersistentVolume& volume) {
        validateName(volume.name);
        validateCapacity(volume.capacityGiB);

        if (!storageClasses.count(volume.storageClass)) {
            throw StorageException("Unknown StorageClass");
        }

        if (volumes.count(volume.name)) {
            throw StorageException("Duplicate PV");
        }

        if (volume.accessModes.empty()) {
            throw StorageException("PV requires access modes");
        }

        volumes.emplace(volume.name, volume);
    }

    void addClaim(const PersistentVolumeClaim& claim) {
        validateName(claim.name);
        validateName(claim.nameSpace);
        validateCapacity(claim.requestedGiB);

        if (claim.accessModes.empty()) {
            throw StorageException("PVC requires access modes");
        }

        if (
            !claim.storageClass.empty() &&
            !storageClasses.count(claim.storageClass)
        ) {
            throw StorageException("Unknown StorageClass");
        }

        const string key = claimKey(claim.nameSpace, claim.name);

        if (claims.count(key)) {
            throw StorageException("Duplicate PVC");
        }

        claims.emplace(key, claim);
    }

    PersistentVolume& bind(
        const string& nameSpace,
        const string& claimName,
        optional<string> node = nullopt
    ) {
        const string key = claimKey(nameSpace, claimName);

        auto claimIt = claims.find(key);

        if (claimIt == claims.end()) {
            throw StorageException("PVC not found");
        }

        PersistentVolumeClaim& claim = claimIt->second;

        if (claim.state != PVCState::Pending) {
            throw StorageException("PVC is not Pending");
        }

        const StorageClass* storageClass = nullptr;

        if (!claim.storageClass.empty()) {
            storageClass = &storageClasses.at(claim.storageClass);
        }

        if (
            storageClass &&
            storageClass->bindingMode == BindingMode::WaitForFirstConsumer &&
            !node
        ) {
            throw StorageException(
                "WaitForFirstConsumer requires a consumer node"
            );
        }

        vector<string> candidates;

        for (const auto& [name, volume] : volumes) {
            if (matches(volume, claim, node)) {
                candidates.push_back(name);
            }
        }

        // Best-fit selection minimizes unused provisioned capacity.
        sort(
            candidates.begin(),
            candidates.end(),
            [&](const string& a, const string& b) {
                if (
                    volumes.at(a).capacityGiB !=
                    volumes.at(b).capacityGiB
                ) {
                    return volumes.at(a).capacityGiB <
                           volumes.at(b).capacityGiB;
                }
                return a < b;
            }
        );

        if (!candidates.empty()) {
            PersistentVolume& volume = volumes.at(candidates.front());

            volume.state = PVState::Bound;
            volume.claimUID = claim.uid;

            claim.volumeName = volume.name;
            claim.state = PVCState::Bound;

            cout << "PVC BOUND: " << key
                 << " -> " << volume.name << '\n';

            return volume;
        }

        if (!storageClass) {
            throw StorageException("No matching static PV");
        }

        provision(claim, *storageClass, node);

        return volumes.at(*claim.volumeName);
    }

    void expandClaim(
        const string& nameSpace,
        const string& claimName,
        int newCapacity
    ) {
        validateCapacity(newCapacity);

        const string key = claimKey(nameSpace, claimName);

        auto it = claims.find(key);

        if (it == claims.end()) {
            throw StorageException("PVC not found");
        }

        PersistentVolumeClaim& claim = it->second;

        if (claim.state != PVCState::Bound) {
            throw StorageException("PVC must be Bound");
        }

        const StorageClass& storageClass =
            storageClasses.at(claim.storageClass);

        if (!storageClass.allowExpansion) {
            throw StorageException("Expansion is disabled");
        }

        if (newCapacity < claim.requestedGiB) {
            throw StorageException("Volume shrinking is unsupported");
        }

        PersistentVolume& volume = volumes.at(*claim.volumeName);

        volume.capacityGiB = newCapacity;
        claim.requestedGiB = newCapacity;

        cout << "VOLUME EXPANDED: " << volume.name
             << " -> " << newCapacity << " GiB\n";
    }

    void deleteClaim(
        const string& nameSpace,
        const string& claimName
    ) {
        const string key = claimKey(nameSpace, claimName);

        auto it = claims.find(key);

        if (it == claims.end()) {
            throw StorageException("PVC not found");
        }

        PersistentVolumeClaim& claim = it->second;

        if (claim.state == PVCState::Bound && claim.volumeName) {
            auto volumeIt = volumes.find(*claim.volumeName);

            if (volumeIt != volumes.end()) {
                PersistentVolume& volume = volumeIt->second;

                volume.claimUID.reset();
                volume.state = PVState::Released;

                if (volume.reclaimPolicy == ReclaimPolicy::Delete) {
                    volumes.erase(volumeIt);
                }
            }
        }

        claims.erase(it);
    }

    void reclaimVolume(
        const string& volumeName,
        bool sanitized
    ) {
        auto it = volumes.find(volumeName);

        if (it == volumes.end()) {
            throw StorageException("PV not found");
        }

        PersistentVolume& volume = it->second;

        if (volume.state != PVState::Released) {
            throw StorageException("PV must be Released");
        }

        if (!sanitized) {
            throw StorageException(
                "Data sanitization must be confirmed"
            );
        }

        volume.state = PVState::Available;
    }

    void printReport() const {
        map<PVState, int> counts;

        for (const auto& [name, volume] : volumes) {
            ++counts[volume.state];
        }

        cout << "\n=== STORAGE REPORT ===\n";
        cout << "StorageClasses: " << storageClasses.size() << '\n';
        cout << "PersistentVolumes: " << volumes.size() << '\n';
        cout << "PersistentVolumeClaims: " << claims.size() << '\n';

        for (const auto& [state, count] : counts) {
            cout << toString(state) << ": " << count << '\n';
        }
    }

    size_t claimCount() const {
        return claims.size();
    }

    size_t volumeCount() const {
        return volumes.size();
    }
};

class StatefulSetController {
private:
    PersistentStorageEngine& engine;
    string name;
    string nameSpace;
    string claimTemplate;
    string storageClass;
    string serviceName;
    int capacityGiB;
    vector<StatefulPod> pods;

public:
    StatefulSetController(
        PersistentStorageEngine& storageEngine,
        string setName,
        string ns,
        string templateName,
        string sc,
        string service,
        int capacity
    )
        : engine(storageEngine),
          name(move(setName)),
          nameSpace(move(ns)),
          claimTemplate(move(templateName)),
          storageClass(move(sc)),
          serviceName(move(service)),
          capacityGiB(capacity) {
        validateName(name);
        validateName(nameSpace);
        validateName(claimTemplate);
        validateName(serviceName);
        validateCapacity(capacityGiB);
    }

    void scale(int desiredReplicas, const string& node) {
        if (desiredReplicas < 0 || desiredReplicas > 100) {
            throw StorageException("Invalid replica count");
        }

        const int oldReplicas = static_cast<int>(pods.size());

        if (desiredReplicas > oldReplicas) {
            vector<string> createdClaims;

            try {
                for (int ordinal = oldReplicas;
                     ordinal < desiredReplicas;
                     ++ordinal) {

                    string podName = name + "-" + to_string(ordinal);

                    string claimName =
                        claimTemplate + "-" + podName;

                    PersistentVolumeClaim claim{
                        claimName,
                        nameSpace,
                        capacityGiB,
                        storageClass,
                        {AccessMode::RWO},
                        VolumeMode::Filesystem,
                        PVCState::Pending,
                        nullopt,
                        "claim-" + podName
                    };

                    engine.addClaim(claim);
                    engine.bind(nameSpace, claimName, node);

                    createdClaims.push_back(claimName);

                    pods.push_back({
                        podName,
                        ordinal,
                        claimName,
                        true
                    });

                    cout << "STATEFUL POD RUNNING: "
                         << podName << '\n';
                }
            } catch (...) {
                for (auto it = createdClaims.rbegin();
                     it != createdClaims.rend();
                     ++it) {
                    engine.deleteClaim(nameSpace, *it);
                }

                pods.resize(oldReplicas);
                throw;
            }
        } else if (desiredReplicas < oldReplicas) {
            // StatefulSet scale-down deletes pods but retains their PVCs.
            for (int i = oldReplicas - 1; i >= desiredReplicas; --i) {
                cout << "POD TERMINATED: "
                     << pods[i].name
                     << "; PVC RETAINED: "
                     << pods[i].claimName << '\n';
            }

            pods.resize(desiredReplicas);
        }
    }

    void printPods() const {
        for (const auto& pod : pods) {
            cout << pod.name
                 << " | ordinal=" << pod.ordinal
                 << " | PVC=" << pod.claimName
                 << " | running=" << boolalpha
                 << pod.running << '\n';
        }
    }
};

void runTests() {
    PersistentStorageEngine engine;

    engine.addStorageClass({
        "fast-ssd",
        "csi.example.com",
        ReclaimPolicy::Retain,
        BindingMode::WaitForFirstConsumer,
        true,
        {{"encrypted", "true"}}
    });

    PersistentVolumeClaim claim{
        "test-data",
        "testing",
        20,
        "fast-ssd",
        {AccessMode::RWO},
        VolumeMode::Filesystem,
        PVCState::Pending,
        nullopt,
        "test-uid"
    };

    engine.addClaim(claim);

    bool failed = false;

    try {
        engine.bind("testing", "test-data");
    } catch (const StorageException&) {
        failed = true;
    }

    if (!failed) {
        throw StorageException("WaitForFirstConsumer test failed");
    }

    engine.bind("testing", "test-data", "worker-1");

    engine.expandClaim("testing", "test-data", 40);

    if (engine.claimCount() != 1) {
        throw StorageException("Claim count test failed");
    }

    engine.deleteClaim("testing", "test-data");

    if (engine.volumeCount() != 1) {
        throw StorageException("Retain policy test failed");
    }

    cout << "C++ storage tests passed.\n";
}

int main() {
    try {
        PersistentStorageEngine engine;

        engine.addStorageClass({
            "fast-ssd",
            "csi.example.com",
            ReclaimPolicy::Retain,
            BindingMode::WaitForFirstConsumer,
            true,
            {
                {"type", "ssd"},
                {"encrypted", "true"}
            }
        });

        engine.addStorageClass({
            "standard-hdd",
            "csi.example.com",
            ReclaimPolicy::Delete,
            BindingMode::Immediate,
            false,
            {{"type", "hdd"}}
        });

        engine.addVolume({
            "database-pv-01",
            100,
            "fast-ssd",
            {AccessMode::RWO},
            VolumeMode::Filesystem,
            ReclaimPolicy::Retain,
            PVState::Available,
            nullopt,
            "worker-1"
        });

        PersistentVolumeClaim claim{
            "postgres-data",
            "production",
            80,
            "fast-ssd",
            {AccessMode::RWO},
            VolumeMode::Filesystem,
            PVCState::Pending,
            nullopt,
            "postgres-claim-001"
        };

        engine.addClaim(claim);
        engine.bind("production", "postgres-data", "worker-1");

        engine.expandClaim(
            "production",
            "postgres-data",
            120
        );

        StatefulSetController postgres(
            engine,
            "postgres",
            "production",
            "data",
            "fast-ssd",
            "postgres-headless",
            25
        );

        cout << "\n=== StatefulSet Scaling ===\n";

        postgres.scale(3, "worker-1");
        postgres.printPods();

        cout << "\n=== Scale Down ===\n";

        postgres.scale(1, "worker-1");
        postgres.printPods();

        engine.printReport();

        cout << "\n=== Automated Tests ===\n";
        runTests();

        return 0;

    } catch (const exception& error) {
        cerr << "Storage failure: " << error.what() << '\n';
        return 1;
    }
}
