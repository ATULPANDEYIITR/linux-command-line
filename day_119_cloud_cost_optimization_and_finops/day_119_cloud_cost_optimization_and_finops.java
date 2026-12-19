import java.util.HashSet;
import java.util.List;
import java.util.Set;

/**
 * Day 119: Cloud Cost Optimization and FinOps
 * Learn cloud billing models, resource optimization, tagging, rightsizing, reserved capacity, and cost governance.
 * Deterministic educational assessment; it does not access live infrastructure.
 * Java 17.
 */
class Day119CloudCostOptimizationAndFinOps {
    static final class Observation {
        final String name, rule, unit, rationale;
        final double observed, threshold, weight;
        Observation(String name, double observed, double threshold, String rule,
                    String unit, double weight, String rationale) {
            if (name == null || name.isBlank() || !(rule.equals("MIN") || rule.equals("MAX")))
                throw new IllegalArgumentException("Invalid name or comparison rule.");
            if (!Double.isFinite(observed) || !Double.isFinite(threshold) ||
                !Double.isFinite(weight) || observed < 0 || threshold < 0 || weight <= 0)
                throw new IllegalArgumentException("Measurements must be finite and weights positive.");
            this.name=name; this.observed=observed; this.threshold=threshold;
            this.rule=rule; this.unit=unit; this.weight=weight; this.rationale=rationale;
        }
        boolean passed() { return rule.equals("MIN") ? observed >= threshold : observed <= threshold; }
    }

    static final List<Observation> CONTROLS = List.of(
        new Observation("monthly_cloud_spend", 8200, 9000, "MAX", "currency_units", 3, "Forecast monthly spend must remain within the approved budget."),
        new Observation("idle_resource_cost", 350, 500, "MAX", "currency_units", 2, "Idle capacity should be identified and reduced."),
        new Observation("estimated_rightsizing_savings", 12, 10, "MIN", "percent", 2, "The optimization backlog should contain meaningful savings opportunities."),
        new Observation("untagged_spend_ratio", 1.5, 2, "MAX", "percent", 3, "Unallocated spend must remain below the governance threshold.")
    );

    static void run(boolean strict) {
        Set<String> names = new HashSet<>();
        double totalWeight=0, passedWeight=0; int passed=0;
        System.out.println("DAY 119 | Cloud Cost Optimization and FinOps\nA monthly FinOps review compares spend and waste indicators against budget and governance thresholds.\n" + "=".repeat(72));
        for (Observation x : CONTROLS) {
            if (!names.add(x.name)) throw new IllegalArgumentException("Duplicate control: " + x.name);
            totalWeight += x.weight;
            if (x.passed()) { passed++; passedWeight += x.weight; }
            System.out.printf("%n%s %s: %.3f %s (%s %.3f)%n",
                x.passed() ? "PASS" : "FAIL", x.name, x.observed, x.unit, x.rule, x.threshold);
            System.out.println("  " + x.rationale);
        }
        boolean allPassed = passed == CONTROLS.size();
        System.out.printf("%nOverall: %s; weighted coverage: %.2f%%%n",
            allPassed ? "PASS" : "ATTENTION", 100.0 * passedWeight / totalWeight);
        if (strict && !allPassed) throw new IllegalStateException("Strict mode rejected the assessment.");
    }

    public static void main(String[] args) {
        boolean strict = args.length > 0 && args[0].equals("--strict");
        try { run(strict); }
        catch (IllegalArgumentException | IllegalStateException ex) {
            System.err.println("Assessment error: " + ex.getMessage()); System.exit(1);
        }
    }
}
