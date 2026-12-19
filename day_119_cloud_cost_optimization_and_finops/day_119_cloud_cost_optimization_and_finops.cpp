/*
 * Day 119: Cloud Cost Optimization and FinOps
 * Learn cloud billing models, resource optimization, tagging, rightsizing, reserved capacity, and cost governance.
 * Deterministic educational assessment. No live infrastructure is changed.
 * Build: g++ -std=c++17 -O2 -Wall -Wextra -pedantic day_119_cloud_cost_optimization_and_finops.cpp -o assessment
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
        {"monthly_cloud_spend", 8200, 9000, "MAX", "currency_units", 3, "Forecast monthly spend must remain within the approved budget."},
        {"idle_resource_cost", 350, 500, "MAX", "currency_units", 2, "Idle capacity should be identified and reduced."},
        {"estimated_rightsizing_savings", 12, 10, "MIN", "percent", 2, "The optimization backlog should contain meaningful savings opportunities."},
        {"untagged_spend_ratio", 1.5, 2, "MAX", "percent", 3, "Unallocated spend must remain below the governance threshold."}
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
        std::cout << "DAY 119 | Cloud Cost Optimization and FinOps\nA monthly FinOps review compares spend and waste indicators against budget and governance thresholds.\n" << std::string(72, '=') << '\n';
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
