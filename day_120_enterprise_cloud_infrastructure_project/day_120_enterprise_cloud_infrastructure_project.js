"use strict";
/**
 * Day 120: Enterprise Cloud Infrastructure Project
 * Design an enterprise-grade infrastructure using networking, compute, containers, Kubernetes, databases, security, Infrastructure as Code, CI/CD, monitoring, disaster recovery, high availability, and cost optimization.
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
    new Observation("architecture_readiness_score", 92, 90, "MIN", "percent", 2, "The architecture review must pass its design-readiness gate."),
    new Observation("security_control_coverage", 100, 100, "MIN", "percent", 3, "All mandatory security controls must be mapped and validated."),
    new Observation("disaster_recovery_time", 24, 30, "MAX", "hours", 2, "Recovery time must remain within the enterprise RTO."),
    new Observation("monthly_cost_variance", 4, 5, "MAX", "percent", 1, "Forecast cost variance must remain controlled."),
    new Observation("observability_coverage", 96, 95, "MIN", "percent", 2, "Critical workloads must emit usable metrics, logs and traces."),
    new Observation("availability_design_target", 99.99, 99.95, "MIN", "percent", 3, "The architecture must meet its stated availability objective.")
];
function evaluate(items = observations) {
    if (!Array.isArray(items) || items.length === 0) throw new TypeError("At least one control is required.");
    if (new Set(items.map(x => x.name)).size !== items.length) throw new Error("Control names must be unique.");
    const totalWeight = items.reduce((s, x) => s + x.weight, 0);
    const passedWeight = items.filter(x => x.passed).reduce((s, x) => s + x.weight, 0);
    const passed = items.filter(x => x.passed).length;
    return { day: 120, topic: "Enterprise Cloud Infrastructure Project", scenario: "A final architecture-readiness assessment checks whether critical enterprise controls meet their acceptance criteria.",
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
            console.log(`DAY 120 | Enterprise Cloud Infrastructure Project\nA final architecture-readiness assessment checks whether critical enterprise controls meet their acceptance criteria.\n` + "=".repeat(72));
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
