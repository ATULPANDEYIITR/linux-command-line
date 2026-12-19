/*
 * Day 120: Enterprise Cloud Infrastructure Project
 * Design an enterprise-grade infrastructure using networking, compute, containers, Kubernetes, databases, security, Infrastructure as Code, CI/CD, monitoring, disaster recovery, high availability, and cost optimization.
 * Deterministic educational assessment. No live infrastructure is changed.
 * Build: g++ -std=c++17 -O2 -Wall -Wextra -pedantic day_120_enterprise_cloud_infrastructure_project.cpp -o assessment
 */
#include <cmath>
#include <iomanip>
#include <iostream>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>

struct Observation {
    std::string name; double observed; double threshold;
    std::string rule; std::string unit; double weight; std::string rationale;
    bool passed() const { return rule == "MIN" ? observed >= threshold : observed <= threshold; }
};

std::vector<Observation> makeObservations() {
    return {
        {"architecture_readiness_score", 92, 90, "MIN", "percent", 2, "The architecture review must pass its design-readiness gate."},
        {"security_control_coverage", 100, 100, "MIN", "percent", 3, "All mandatory security controls must be mapped and validated."},
        {"disaster_recovery_time", 24, 30, "MAX", "hours", 2, "Recovery time must remain within the enterprise RTO."},
        {"monthly_cost_variance", 4, 5, "MAX", "percent", 1, "Forecast cost variance must remain controlled."},
        {"observability_coverage", 96, 95, "MIN", "percent", 2, "Critical workloads must emit usable metrics, logs and traces."},
        {"availability_design_target", 99.99, 99.95, "MIN", "percent", 3, "The architecture must meet its stated availability objective."}
    };
}

int main(int argc, char* argv[]) {
    try {
        const auto items = makeObservations();
        if (items.empty()) throw std::invalid_argument("No controls were supplied.");
        std::set<std::string> names;
        double weightTotal = 0.0, weightPassed = 0.0;
        int passedCount = 0;
        const bool strict = argc > 1 && std::string(argv[1]) == "--strict";
        std::cout << "DAY 120 | Enterprise Cloud Infrastructure Project\nA final architecture-readiness assessment checks whether critical enterprise controls meet their acceptance criteria.\n" << std::string(72, '=') << '\n';
        for (const auto& x : items) {
            if (x.name.empty() || !names.insert(x.name).second ||
                (x.rule != "MIN" && x.rule != "MAX") ||
                !std::isfinite(x.observed) || !std::isfinite(x.threshold) ||
                !std::isfinite(x.weight) || x.observed < 0 || x.threshold < 0 || x.weight <= 0)
                throw std::invalid_argument("Invalid or duplicate observation: " + x.name);
            weightTotal += x.weight;
            if (x.passed()) { ++passedCount; weightPassed += x.weight; }
            std::cout << (x.passed() ? "\nPASS " : "\nFAIL ") << x.name
                      << ": " << x.observed << " " << x.unit << " (" << x.rule
                      << " " << x.threshold << ")\n  " << x.rationale << '\n';
        }
        const bool allPassed = passedCount == static_cast<int>(items.size());
        std::cout << "\nOverall: " << (allPassed ? "PASS" : "ATTENTION")
                  << "; weighted coverage: " << std::fixed << std::setprecision(2)
                  << (100.0 * weightPassed / weightTotal) << "%\n";
        return strict && !allPassed ? 1 : 0;
    } catch (const std::exception& e) {
        std::cerr << "Validation error: " << e.what() << '\n'; return 2;
    }
}
