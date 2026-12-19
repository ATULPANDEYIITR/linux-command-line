import java.util.HashSet;
import java.util.List;
import java.util.Set;

/**
 * Day 112: Site Reliability Engineering
 * Learn SLIs, SLOs, SLAs, error budgets, incident response, and reliability engineering.
 * Deterministic educational assessment; it does not access live infrastructure.
 * Java 17.
 */
class Day112SiteReliabilityEngineering {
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
        new Observation("successful_request_ratio", 99.94, 99.9, "MIN", "percent", 3, "The request success SLI must meet the availability SLO."),
        new Observation("measurement_window", 30, 30, "MIN", "days", 1, "The evaluation window must match the published SLO window."),
        new Observation("error_budget_burn_rate", 0.7, 1, "MAX", "ratio", 3, "A burn rate above one consumes budget faster than planned."),
        new Observation("major_incidents", 2, 3, "MAX", "incidents", 2, "Incident volume is reviewed against the operational tolerance.")
    );

    static void run(boolean strict) {
        Set<String> names = new HashSet<>();
        double totalWeight=0, passedWeight=0; int passed=0;
        System.out.println("DAY 112 | Site Reliability Engineering\nAn SRE review compares observed service performance with a monthly objective and burn-rate policy.\n" + "=".repeat(72));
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
