import java.util.HashSet;
import java.util.List;
import java.util.Set;

/**
 * Day 118: Multi-Cloud and Hybrid Cloud
 * Understand cross-cloud infrastructure, portability, interoperability, and hybrid architectures.
 * Deterministic educational assessment; it does not access live infrastructure.
 * Java 17.
 */
class Day118MultiCloudAndHybridCloud {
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
        new Observation("portable_workload_count", 8, 8, "MIN", "workloads", 3, "The agreed workload set must run on the target platform abstraction."),
        new Observation("provider_coverage", 3, 2, "MIN", "providers", 2, "The design must support more than one deployment environment."),
        new Observation("provider_specific_data_transfer", 15, 25, "MAX", "percent", 2, "Provider-specific transfer dependence must remain controlled."),
        new Observation("configuration_parity", 95, 90, "MIN", "percent", 3, "Environment configuration must remain consistent across targets.")
    );

    static void run(boolean strict) {
        Set<String> names = new HashSet<>();
        double totalWeight=0, passedWeight=0; int passed=0;
        System.out.println("DAY 118 | Multi-Cloud and Hybrid Cloud\nA portability assessment evaluates workload coverage and provider-specific dependencies.\n" + "=".repeat(72));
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
