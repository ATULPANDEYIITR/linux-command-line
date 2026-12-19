"use strict";
/**
 * Day 111: Distributed Tracing
 * Understand request tracing, microservice observability, latency analysis, and dependency tracking.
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
    new Observation("p95_end_to_end_latency", 142, 200, "MAX", "milliseconds", 3, "The 95th percentile latency must stay below the objective."),
    new Observation("trace_sampling_coverage", 98, 95, "MIN", "percent", 2, "Sampling must retain enough requests for diagnosis."),
    new Observation("context_propagation_success", 100, 99, "MIN", "percent", 3, "Trace context must propagate across service boundaries."),
    new Observation("dependency_error_rate", 0.2, 1, "MAX", "percent", 2, "Downstream dependency failures must stay within tolerance.")
];
function evaluate(items = observations) {
    if (!Array.isArray(items) || items.length === 0) throw new TypeError("At least one control is required.");
    if (new Set(items.map(x => x.name)).size !== items.length) throw new Error("Control names must be unique.");
    const totalWeight = items.reduce((s, x) => s + x.weight, 0);
    const passedWeight = items.filter(x => x.passed).reduce((s, x) => s + x.weight, 0);
    const passed = items.filter(x => x.passed).length;
    return { day: 111, topic: "Distributed Tracing", scenario: "A trace-quality review evaluates end-to-end latency and service dependency visibility.",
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
            console.log(`DAY 111 | Distributed Tracing\nA trace-quality review evaluates end-to-end latency and service dependency visibility.\n` + "=".repeat(72));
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
