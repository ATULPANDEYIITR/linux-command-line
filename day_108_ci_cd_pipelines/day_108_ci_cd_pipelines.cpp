/*
 * Day 108: CI/CD Pipelines
 * Build automated pipelines for testing, building containers, and deploying applications.
 * Deterministic educational assessment. No live infrastructure is changed.
 * Build: g++ -std=c++17 -O2 -Wall -Wextra -pedantic day_108_ci_cd_pipelines.cpp -o assessment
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
        {"lint_defects", 0, 0, "MAX", "defects", 2, "Blocking static-analysis defects must be eliminated before packaging."},
        {"automated_test_pass_rate", 100, 100, "MIN", "percent", 3, "The required automated test suite must pass."},
        {"artifact_reproducibility", 1, 1, "MIN", "boolean", 2, "The same source revision should produce a traceable artifact."},
        {"deployment_approval", 1, 1, "MIN", "boolean", 3, "Production deployment requires an explicit approval gate."}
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
        std::cout << "DAY 108 | CI/CD Pipelines\nA release pipeline evaluates quality and release gates before an artifact can reach production.\n" << std::string(72, '=') << '\n';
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
