/*
 * Day 113: High Availability Architecture
 * Design systems that tolerate failures through redundancy, replication, and automated recovery.
 * Deterministic educational assessment. No live infrastructure is changed.
 * Build: g++ -std=c++17 -O2 -Wall -Wextra -pedantic day_113_high_availability_architecture.cpp -o assessment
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
        {"healthy_availability_zones", 2, 2, "MIN", "zones", 3, "At least two independent zones must remain healthy."},
        {"replicas_per_zone", 3, 2, "MIN", "replicas", 2, "Each active zone must have sufficient replica capacity."},
        {"automated_failover_time", 18, 30, "MAX", "seconds", 3, "Failover must complete within the recovery target."},
        {"durability_target", 99.999, 99.99, "MIN", "percent", 2, "The data durability design must meet the stated target."}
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
        std::cout << "DAY 113 | High Availability Architecture\nA multi-zone service is assessed for redundancy, replica capacity and failover readiness.\n" << std::string(72, '=') << '\n';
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
