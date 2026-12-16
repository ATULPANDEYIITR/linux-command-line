#include <algorithm>
#include <chrono>
#include <cstdlib>
#include <iomanip>
#include <iostream>
#include <regex>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

/*
 * CI/CD Fundamentals: Pipeline Simulator
 *
 * Demonstrates:
 * 1. Source checkout
 * 2. Automated builds
 * 3. Automated testing
 * 4. Artifact packaging
 * 5. Deployment gates
 * 6. Pipeline reporting
 *
 * C++17 compatible.
 */

enum class Status {
    PENDING,
    RUNNING,
    SUCCESS,
    FAILED,
    SKIPPED
};

std::string statusToString(Status status) {
    switch (status) {
        case Status::PENDING: return "PENDING";
        case Status::RUNNING: return "RUNNING";
        case Status::SUCCESS: return "SUCCESS";
        case Status::FAILED: return "FAILED";
        case Status::SKIPPED: return "SKIPPED";
    }

    return "UNKNOWN";
}

struct Stage {
    std::string name;
    Status status = Status::PENDING;
    std::string message;
};

struct PipelineResult {
    std::string pipelineId;
    std::string commit;
    std::string branch;
    Status status = Status::PENDING;
    std::string artifact;
    std::vector<Stage> stages;
    std::string startedAt;
    std::string completedAt;
};

std::string timestamp() {
    const auto now = std::chrono::system_clock::now();
    const auto time = std::chrono::system_clock::to_time_t(now);

    std::tm utc{};

#ifdef _WIN32
    gmtime_s(&utc, &time);
#else
    gmtime_r(&time, &utc);
#endif

    std::ostringstream output;
    output << std::put_time(&utc, "%Y-%m-%dT%H:%M:%SZ");

    return output.str();
}

std::string generateId() {
    static unsigned long long counter = 0;

    const auto now = std::chrono::steady_clock::now()
                         .time_since_epoch()
                         .count();

    std::ostringstream output;
    output << std::hex << now << ++counter;

    return output.str();
}

bool validCommit(const std::string& commit) {
    static const std::regex pattern("^[a-fA-F0-9]{7,40}$");

    return std::regex_match(commit, pattern);
}

bool validBranch(const std::string& branch) {
    static const std::regex pattern(
        "^[a-zA-Z0-9._/-]{1,100}$"
    );

    if (!std::regex_match(branch, pattern)) {
        return false;
    }

    return branch.find("..") == std::string::npos;
}

class CICDPipeline {
private:
    PipelineResult result;

    bool buildSuccess;
    bool testsSuccess;
    bool deployRequested;

    bool executeStage(
        Stage& stage,
        bool success,
        const std::string& message
    ) {
        stage.status = Status::RUNNING;

        std::cout << "[INFO] Executing: " << stage.name << '\n';

        if (!success) {
            stage.status = Status::FAILED;
            stage.message = message;

            std::cerr << "[ERROR] " << message << '\n';
            return false;
        }

        stage.status = Status::SUCCESS;
        stage.message = message;

        std::cout << "[SUCCESS] " << stage.name << '\n';

        return true;
    }

    void skipRemaining(
        std::size_t start,
        const std::string& reason
    ) {
        for (std::size_t i = start; i < result.stages.size(); ++i) {
            if (result.stages[i].status == Status::PENDING) {
                result.stages[i].status = Status::SKIPPED;
                result.stages[i].message = reason;
            }
        }
    }

public:
    CICDPipeline(
        std::string commit,
        std::string branch,
        bool build,
        bool tests,
        bool deploy
    ) : buildSuccess(build),
        testsSuccess(tests),
        deployRequested(deploy) {

        if (!validCommit(commit)) {
            throw std::invalid_argument(
                "Commit must contain 7-40 hexadecimal characters."
            );
        }

        if (!validBranch(branch)) {
            throw std::invalid_argument("Invalid branch name.");
        }

        std::transform(
            commit.begin(),
            commit.end(),
            commit.begin(),
            [](unsigned char c) {
                return static_cast<char>(std::tolower(c));
            }
        );

        result.pipelineId = generateId();
        result.commit = commit;
        result.branch = branch;

        result.stages = {
            {"checkout"},
            {"build"},
            {"test"},
            {"package"},
            {"deploy"}
        };
    }

    const PipelineResult& run() {
        result.status = Status::RUNNING;
        result.startedAt = timestamp();

        auto& stages = result.stages;

        if (!executeStage(
            stages[0],
            true,
            "Source code checked out: " + result.commit
        )) {
            skipRemaining(1, "Checkout failure.");
            result.status = Status::FAILED;
            result.completedAt = timestamp();
            return result;
        }

        if (!executeStage(
            stages[1],
            buildSuccess,
            buildSuccess
                ? "Application build completed."
                : "Build command failed."
        )) {
            skipRemaining(2, "Build failure.");
            result.status = Status::FAILED;
            result.completedAt = timestamp();
            return result;
        }

        if (!executeStage(
            stages[2],
            testsSuccess,
            testsSuccess
                ? "All automated tests passed."
                : "Automated tests failed."
        )) {
            skipRemaining(3, "Test failure.");
            result.status = Status::FAILED;
            result.completedAt = timestamp();
            return result;
        }

        result.artifact =
            "application-" + result.commit.substr(0, 12) + ".tar.gz";

        if (!executeStage(
            stages[3],
            true,
            "Created artifact: " + result.artifact
        )) {
            skipRemaining(4, "Packaging failure.");
            result.status = Status::FAILED;
            result.completedAt = timestamp();
            return result;
        }

        if (!deployRequested) {
            stages[4].status = Status::SKIPPED;
            stages[4].message = "Deployment not requested.";
            result.status = Status::SUCCESS;
            result.completedAt = timestamp();
            return result;
        }

        if (result.branch != "main") {
            stages[4].status = Status::SKIPPED;
            stages[4].message =
                "Deployment restricted to the main branch.";

            result.status = Status::SUCCESS;
            result.completedAt = timestamp();
            return result;
        }

        if (!executeStage(
            stages[4],
            true,
            "Deployment completed: " + result.artifact
        )) {
            result.status = Status::FAILED;
            result.completedAt = timestamp();
            return result;
        }

        result.status = Status::SUCCESS;
        result.completedAt = timestamp();

        return result;
    }
};

void printReport(const PipelineResult& result) {
    std::cout << "\n========== CI/CD PIPELINE REPORT ==========\n";

    std::cout << "Pipeline ID : " << result.pipelineId << '\n';
    std::cout << "Commit      : " << result.commit << '\n';
    std::cout << "Branch      : " << result.branch << '\n';

    std::cout << "Status      : "
              << statusToString(result.status) << '\n';

    std::cout << "Artifact    : "
              << (result.artifact.empty()
                    ? "Not generated"
                    : result.artifact)
              << '\n';

    std::cout << "\nStage Results:\n";

    for (const auto& stage : result.stages) {
        std::cout << std::left
                  << std::setw(12) << stage.name
                  << std::setw(10) << statusToString(stage.status)
                  << stage.message << '\n';
    }

    std::cout << "\nStarted   : " << result.startedAt << '\n';
    std::cout << "Completed : " << result.completedAt << '\n';
}

void printUsage() {
    std::cout
        << "Usage: cicd [--commit HASH] [--branch NAME] "
        << "[--build-fail] [--test-fail] [--no-deploy]\n";
}

int main(int argc, char* argv[]) {
    std::string commit = "a1b2c3d4e5f6";
    std::string branch = "main";

    bool buildSuccess = true;
    bool testsSuccess = true;
    bool deployRequested = true;

    try {
        for (int i = 1; i < argc; ++i) {
            const std::string arg = argv[i];

            if (arg == "--commit" || arg == "--branch") {
                if (i + 1 >= argc) {
                    throw std::invalid_argument(
                        "Missing value for " + arg
                    );
                }

                const std::string value = argv[++i];

                if (arg == "--commit") {
                    commit = value;
                } else {
                    branch = value;
                }
            } else if (arg == "--build-fail") {
                buildSuccess = false;
            } else if (arg == "--test-fail") {
                testsSuccess = false;
            } else if (arg == "--no-deploy") {
                deployRequested = false;
            } else if (arg == "--help") {
                printUsage();
                return 0;
            } else {
                throw std::invalid_argument(
                    "Unknown argument: " + arg
                );
            }
        }

        CICDPipeline pipeline(
            commit,
            branch,
            buildSuccess,
            testsSuccess,
            deployRequested
        );

        const PipelineResult& result = pipeline.run();

        printReport(result);

        return result.status == Status::SUCCESS ? 0 : 1;

    } catch (const std::exception& error) {
        std::cerr << "[ERROR] " << error.what() << '\n';
        return 2;
    }
}
