#include <algorithm>
#include <array>
#include <cmath>
#include <iomanip>
#include <iostream>
#include <limits>
#include <stdexcept>
#include <string>
#include <vector>

using namespace std;

struct DevOpsResult {
    array<double, 6> scores;
    double overallScore;
    string maturity;
    vector<string> recommendations;
};

double validateNumber(const string& input, const string& field) {
    size_t position = 0;
    double value;

    try {
        value = stod(input, &position);
    } catch (...) {
        throw invalid_argument(field + " must be numeric.");
    }

    if (position != input.size() ||
        !isfinite(value) ||
        value < 0) {
        throw invalid_argument(
            field + " must be finite and non-negative."
        );
    }

    return value;
}

DevOpsResult assessDevOps(
    double deployments,
    double leadTime,
    double failureRate,
    double mttr,
    double automated,
    double total,
    double practices
) {
    const array<double, 7> inputs = {
        deployments, leadTime, failureRate,
        mttr, automated, total, practices
    };

    const array<string, 7> names = {
        "Deployments", "Lead time", "Failure rate",
        "MTTR", "Automated stages", "Total stages",
        "Shared practices"
    };

    for (size_t i = 0; i < inputs.size(); ++i) {
        if (!isfinite(inputs[i]) || inputs[i] < 0) {
            throw invalid_argument(
                names[i] + " must be finite and non-negative."
            );
        }
    }

    if (failureRate > 100) {
        throw invalid_argument(
            "Failure rate cannot exceed 100%."
        );
    }

    if (automated > total) {
        throw invalid_argument(
            "Automated stages cannot exceed total stages."
        );
    }

    if (practices > 5) {
        throw invalid_argument(
            "Shared practices must be between 0 and 5."
        );
    }

    const double automationScore =
        total == 0 ? 0 : automated / total * 100;

    DevOpsResult result;

    result.scores = {
        min(deployments / 20 * 100, 100.0),

        max(0.0, 100 * (1 - min(leadTime / 168, 1.0))),

        max(0.0, 100 * (1 - min(failureRate / 30, 1.0))),

        max(0.0, 100 * (1 - min(mttr / 72, 1.0))),

        automationScore,

        practices / 5 * 100
    };

    double totalScore = 0;

    for (double score : result.scores) {
        totalScore += score;
    }

    result.overallScore = totalScore / result.scores.size();

    if (result.overallScore >= 85) {
        result.maturity = "Advanced";
    } else if (result.overallScore >= 70) {
        result.maturity = "Established";
    } else if (result.overallScore >= 50) {
        result.maturity = "Developing";
    } else {
        result.maturity = "Initial";
    }

    if (deployments < 5) {
        result.recommendations.push_back(
            "Increase deployment frequency through smaller releases."
        );
    }

    if (leadTime > 24) {
        result.recommendations.push_back(
            "Reduce lead time through continuous integration."
        );
    }

    if (failureRate > 15) {
        result.recommendations.push_back(
            "Improve automated testing and deployment validation."
        );
    }

    if (mttr > 24) {
        result.recommendations.push_back(
            "Introduce monitoring, alerting, and incident runbooks."
        );
    }

    if (automationScore < 80) {
        result.recommendations.push_back(
            "Automate additional pipeline stages."
        );
    }

    if (practices < 4) {
        result.recommendations.push_back(
            "Improve shared ownership and cross-team collaboration."
        );
    }

    if (result.recommendations.empty()) {
        result.recommendations.push_back(
            "Maintain current practices and continuously improve."
        );
    }

    return result;
}

string readInput(const string& prompt) {
    string value;

    cout << prompt;

    if (!getline(cin, value)) {
        throw runtime_error("Unable to read input.");
    }

    if (value.empty()) {
        throw invalid_argument("Input cannot be empty.");
    }

    return value;
}

int main() {
    try {
        cout << "========================================\n";
        cout << "DEVOPS FUNDAMENTALS ASSESSMENT\n";
        cout << "========================================\n";

        double deployments = validateNumber(
            readInput("Deployments per week: "),
            "Deployments"
        );

        double leadTime = validateNumber(
            readInput("Lead time (hours): "),
            "Lead time"
        );

        double failureRate = validateNumber(
            readInput("Change failure rate (%): "),
            "Failure rate"
        );

        double mttr = validateNumber(
            readInput("Mean time to recovery (hours): "),
            "MTTR"
        );

        double automated = validateNumber(
            readInput("Automated pipeline stages: "),
            "Automated stages"
        );

        double total = validateNumber(
            readInput("Total pipeline stages: "),
            "Total stages"
        );

        double practices = validateNumber(
            readInput("Shared DevOps practices (0-5): "),
            "Shared practices"
        );

        DevOpsResult result = assessDevOps(
            deployments, leadTime, failureRate,
            mttr, automated, total, practices
        );

        const array<string, 6> labels = {
            "Deployment frequency",
            "Lead time",
            "Change failure rate",
            "Recovery time",
            "Pipeline automation",
            "Development-operations collaboration"
        };

        cout << "\nDEVOPS ASSESSMENT RESULTS\n";

        cout << fixed << setprecision(2);

        for (size_t i = 0; i < labels.size(); ++i) {
            cout << labels[i] << ": "
                 << result.scores[i] << "/100\n";
        }

        cout << "\nOverall score: "
             << result.overallScore << "/100\n";

        cout << "Maturity level: "
             << result.maturity << "\n";

        cout << "\nRECOMMENDATIONS\n";

        for (size_t i = 0;
             i < result.recommendations.size(); ++i) {
            cout << i + 1 << ". "
                 << result.recommendations[i] << "\n";
        }

    } catch (const exception& error) {
        cerr << "Error: " << error.what() << "\n";
        return 1;
    }

    return 0;
}
