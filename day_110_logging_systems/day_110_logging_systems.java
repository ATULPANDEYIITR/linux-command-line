import java.util.HashSet;
import java.util.List;
import java.util.Set;

/**
 * Day 110: Logging Systems
 * Learn centralized logging, log aggregation, log analysis, and structured logs.
 * Deterministic educational assessment; it does not access live infrastructure.
 * Java 17.
 */
class Day110LoggingSystems {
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
        new Observation("parse_failure_rate", 0, 0.5, "MAX", "percent", 2, "Malformed records must remain below the ingestion tolerance."),
        new Observation("indexed_event_coverage", 98, 95, "MIN", "percent", 3, "Accepted events should become searchable after ingestion."),
        new Observation("retention_period", 30, 30, "MIN", "days", 2, "Retention must meet the documented policy."),
        new Observation("sensitive_data_leak_count", 0, 0, "MAX", "events", 3, "Secrets and personal data must not appear in application logs.")
    );

    static void run(boolean strict) {
        Set<String> names = new HashSet<>();
        double totalWeight=0, passedWeight=0; int passed=0;
        System.out.println("DAY 110 | Logging Systems\nA centralized logging pipeline checks ingestion quality, retention and data protection controls.\n" + "=".repeat(72));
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
