"use strict";
/**
 * Day 118: Multi-Cloud and Hybrid Cloud
 * Understand cross-cloud infrastructure, portability, interoperability, and hybrid architectures.
 * Deterministic, dependency-free operational assessment; sample data only.
 * Requires Node.js 18+.
 */
class Observation {
    constructor(name, observed, threshold, rule, unit, weight, rationale) {
        if (!name || !["MIN", "MAX"].includes(rule)) throw new TypeError("Invalid control name or rule.");
        for (const value of [observed, threshold, weight]) {
            if (typeof value !== "number" || !Number.isFinite(value)) throw new TypeError("Values must be finite numbers.");
        }
        if (observed < 0 || threshold < 0 || weight <= 0) throw new RangeError("Values must be non-negative and weight positive.");
        Object.assign(this, { name, observed, threshold, rule, unit, weight, rationale });
    }
    get passed() { return this.rule === "MIN" ? this.observed >= this.threshold : this.observed <= this.threshold; }
    toJSON() { return { ...this, result: this.passed ? "PASS" : "FAIL" }; }
}
const observations = [
    new Observation("portable_workload_count", 8, 8, "MIN", "workloads", 3, "The agreed workload set must run on the target platform abstraction."),
    new Observation("provider_coverage", 3, 2, "MIN", "providers", 2, "The design must support more than one deployment environment."),
    new Observation("provider_specific_data_transfer", 15, 25, "MAX", "percent", 2, "Provider-specific transfer dependence must remain controlled."),
    new Observation("configuration_parity", 95, 90, "MIN", "percent", 3, "Environment configuration must remain consistent across targets.")
];
function evaluate(items = observations) {
    if (!Array.isArray(items) || items.length === 0) throw new TypeError("At least one control is required.");
    if (new Set(items.map(x => x.name)).size !== items.length) throw new Error("Control names must be unique.");
    const totalWeight = items.reduce((s, x) => s + x.weight, 0);
    const passedWeight = items.filter(x => x.passed).reduce((s, x) => s + x.weight, 0);
    const passed = items.filter(x => x.passed).length;
    return { day: 118, topic: "Multi-Cloud and Hybrid Cloud", scenario: "A portability assessment evaluates workload coverage and provider-specific dependencies.",
        status: passed === items.length ? "PASS" : "ATTENTION", passed, total: items.length,
        weightedPassPercent: Number((100 * passedWeight / totalWeight).toFixed(2)),
        controls: items.map(x => x.toJSON()) };
}
function main() {
    const json = process.argv.includes("--json");
    const strict = process.argv.includes("--strict");
    try {
        const report = evaluate();
        if (json) console.log(JSON.stringify(report, null, 2));
        else {
            console.log(`DAY 118 | Multi-Cloud and Hybrid Cloud\nA portability assessment evaluates workload coverage and provider-specific dependencies.\n` + "=".repeat(72));
            for (const x of report.controls) {
                console.log(`\n${x.result} ${x.name}: ${x.observed} ${x.unit} (${x.rule} ${x.threshold})`);
                console.log(`  ${x.rationale}`);
            }
            console.log(`\nOverall: ${report.status}; weighted coverage: ${report.weightedPassPercent}%`);
        }
        if (strict && report.status !== "PASS") process.exitCode = 1;
    } catch (error) {
        console.error("Validation error:", error.message);
        process.exitCode = 2;
    }
}
if (require.main === module) main();
module.exports = { Observation, evaluate, observations };
