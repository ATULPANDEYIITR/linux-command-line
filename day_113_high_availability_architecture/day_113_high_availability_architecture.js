"use strict";
/**
 * Day 113: High Availability Architecture
 * Design systems that tolerate failures through redundancy, replication, and automated recovery.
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
    new Observation("healthy_availability_zones", 2, 2, "MIN", "zones", 3, "At least two independent zones must remain healthy."),
    new Observation("replicas_per_zone", 3, 2, "MIN", "replicas", 2, "Each active zone must have sufficient replica capacity."),
    new Observation("automated_failover_time", 18, 30, "MAX", "seconds", 3, "Failover must complete within the recovery target."),
    new Observation("durability_target", 99.999, 99.99, "MIN", "percent", 2, "The data durability design must meet the stated target.")
];
function evaluate(items = observations) {
    if (!Array.isArray(items) || items.length === 0) throw new TypeError("At least one control is required.");
    if (new Set(items.map(x => x.name)).size !== items.length) throw new Error("Control names must be unique.");
    const totalWeight = items.reduce((s, x) => s + x.weight, 0);
    const passedWeight = items.filter(x => x.passed).reduce((s, x) => s + x.weight, 0);
    const passed = items.filter(x => x.passed).length;
    return { day: 113, topic: "High Availability Architecture", scenario: "A multi-zone service is assessed for redundancy, replica capacity and failover readiness.",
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
            console.log(`DAY 113 | High Availability Architecture\nA multi-zone service is assessed for redundancy, replica capacity and failover readiness.\n` + "=".repeat(72));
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
