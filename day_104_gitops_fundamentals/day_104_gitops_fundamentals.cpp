#include <iostream>
#include <string>
#include <vector>
#include <stdexcept>
#include <regex>
#include <limits>

using namespace std;

/*
 * GitOps Fundamentals: Deployment Gate and Reconciliation Simulator.
 *
 * Compile:
 * g++ -std=c++17 -O2 -Wall -Wextra -pedantic gitops.cpp -o gitops
 *
 * Usage:
 * ./gitops true true true true true 2 2 false
 */

bool parseBoolean(const string& value, const string& field) {
    if (value == "true") {
        return true;
    }

    if (value == "false") {
        return false;
    }

    throw invalid_argument(
        field + " must be either true or false."
    );
}

int parseNonNegativeInteger(
    const string& value,
    const string& field
) {
    if (!regex_match(value, regex("[0-9]+"))) {
        throw invalid_argument(
            field + " must be a non-negative integer."
        );
    }

    try {
        size_t processed = 0;
        unsigned long long parsed = stoull(value, &processed);

        if (processed != value.size() ||
            parsed > static_cast<unsigned long long>(
                numeric_limits<int>::max()
            )) {
            throw out_of_range("Integer out of range.");
        }

        return static_cast<int>(parsed);

    } catch (const exception&) {
        throw invalid_argument(
            field + " exceeds the supported integer range."
        );
    }
}

struct GitOpsInput {
    bool manifestValid;
    bool testsPassed;
    bool imagePinned;
    bool protectedBranch;
    bool prMerged;
    int approvals;
    int requiredApprovals;
    bool driftDetected;
};

struct GitOpsResult {
    string status;
    string action;
    vector<string> blockers;
};

GitOpsResult evaluateGitOps(const GitOpsInput& input) {
    GitOpsResult result;

    if (!input.manifestValid) {
        result.blockers.push_back(
            "Infrastructure manifest validation failed."
        );
    }

    if (!input.testsPassed) {
        result.blockers.push_back(
            "Automated CI tests failed."
        );
    }

    if (!input.imagePinned) {
        result.blockers.push_back(
            "Container image must use an immutable version or digest."
        );
    }

    if (!input.protectedBranch) {
        result.blockers.push_back(
            "Target branch must have branch protection enabled."
        );
    }

    if (!input.prMerged) {
        result.blockers.push_back(
            "Pull request must be merged before deployment."
        );
    }

    if (input.approvals < input.requiredApprovals) {
        result.blockers.push_back(
            "Required pull request approvals have not been obtained."
        );
    }

    if (!result.blockers.empty()) {
        result.status = "BLOCKED";
        result.action = "NONE";
    } else if (input.driftDetected) {
        result.status = "DRIFT_RECONCILIATION";
        result.action = "RECONCILE_DESIRED_STATE";
    } else {
        result.status = "APPROVED_TO_DEPLOY";
        result.action = "SYNC_DESIRED_STATE";
    }

    return result;
}

string jsonEscape(const string& value) {
    string escaped;

    for (char character : value) {
        switch (character) {
            case '"':
                escaped += "\\\"";
                break;
            case '\\':
                escaped += "\\\\";
                break;
            case '\n':
                escaped += "\\n";
                break;
            case '\r':
                escaped += "\\r";
                break;
            case '\t':
                escaped += "\\t";
                break;
            default:
                escaped += character;
        }
    }

    return escaped;
}

void printResult(
    const GitOpsInput& input,
    const GitOpsResult& result
) {
    cout << "{\n";
    cout << "  \"workflow\": \"GitOps\",\n";
    cout << "  \"status\": \"" << result.status << "\",\n";
    cout << "  \"action\": \"" << result.action << "\",\n";
    cout << "  \"deployment_allowed\": "
         << (result.blockers.empty() ? "true" : "false") << ",\n";

    cout << "  \"approvals\": {\n";
    cout << "    \"received\": " << input.approvals << ",\n";
    cout << "    \"required\": " << input.requiredApprovals << "\n";
    cout << "  },\n";

    cout << "  \"drift_detected\": "
         << (input.driftDetected ? "true" : "false") << ",\n";

    cout << "  \"blockers\": [";

    for (size_t i = 0; i < result.blockers.size(); ++i) {
        if (i > 0) {
            cout << ",";
        }

        cout << "\n    \""
             << jsonEscape(result.blockers[i])
             << "\"";
    }

    if (!result.blockers.empty()) {
        cout << "\n  ";
    }

    cout << "]\n";
    cout << "}\n";
}

int main(int argc, char* argv[]) {
    try {
        if (argc != 9) {
            throw invalid_argument(
                "Expected 8 arguments: manifest_valid tests_passed "
                "image_pinned protected_branch pr_merged "
                "approvals required_approvals drift_detected."
            );
        }

        GitOpsInput input{
            parseBoolean(argv[1], "manifest_valid"),
            parseBoolean(argv[2], "tests_passed"),
            parseBoolean(argv[3], "image_pinned"),
            parseBoolean(argv[4], "protected_branch"),
            parseBoolean(argv[5], "pr_merged"),
            parseNonNegativeInteger(argv[6], "approvals"),
            parseNonNegativeInteger(argv[7], "required_approvals"),
            parseBoolean(argv[8], "drift_detected")
        };

        GitOpsResult result = evaluateGitOps(input);

        printResult(input, result);

        return 0;

    } catch (const exception& error) {
        cerr << "{\"error\": \""
             << jsonEscape(error.what())
             << "\"}\n";

        return 2;
    }
}
