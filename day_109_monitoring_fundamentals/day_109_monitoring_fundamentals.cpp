/*
 * Day 109: Monitoring Fundamentals
 * Understand metrics, monitoring systems, alerts, dashboards, and infrastructure health.
 * Deterministic educational assessment. No live infrastructure is changed.
 * Build: g++ -std=c++17 -O2 -Wall -Wextra -pedantic day_109_monitoring_fundamentals.cpp -o assessment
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
        {"cpu_utilization", 68, 80, "MAX", "percent", 2, "Sustained CPU use should remain below its warning threshold."},
        {"memory_utilization", 72, 85, "MAX", "percent", 2, "Memory headroom reduces out-of-memory risk."},
        {"application_error_rate", 0.4, 1, "MAX", "percent", 3, "Application errors must remain within the service limit."},
        {"service_availability", 99.95, 99.9, "MIN", "percent", 3, "Availability must meet the defined minimum objective."}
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
        std::cout << "DAY 109 | Monitoring Fundamentals\nA monitoring review evaluates infrastructure signals against operational thresholds.\n" << std::string(72, '=') << '\n';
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
