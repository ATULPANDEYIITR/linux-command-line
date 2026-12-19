import java.util.HashSet;
import java.util.List;
import java.util.Set;

/**
 * Day 120: Enterprise Cloud Infrastructure Project
 * Design an enterprise-grade infrastructure using networking, compute, containers, Kubernetes, databases, security, Infrastructure as Code, CI/CD, monitoring, disaster recovery, high availability, and cost optimization.
 * Deterministic educational assessment; it does not access live infrastructure.
 * Java 17.
 */
class Day120EnterpriseCloudInfrastructureProject {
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
        new Observation("architecture_readiness_score", 92, 90, "MIN", "percent", 2, "The architecture review must pass its design-readiness gate."),
        new Observation("security_control_coverage", 100, 100, "MIN", "percent", 3, "All mandatory security controls must be mapped and validated."),
        new Observation("disaster_recovery_time", 24, 30, "MAX", "hours", 2, "Recovery time must remain within the enterprise RTO."),
        new Observation("monthly_cost_variance", 4, 5, "MAX", "percent", 1, "Forecast cost variance must remain controlled."),
        new Observation("observability_coverage", 96, 95, "MIN", "percent", 2, "Critical workloads must emit usable metrics, logs and traces."),
        new Observation("availability_design_target", 99.99, 99.95, "MIN", "percent", 3, "The architecture must meet its stated availability objective.")
    );

    static void run(boolean strict) {
        Set<String> names = new HashSet<>();
        double totalWeight=0, passedWeight=0; int passed=0;
        System.out.println("DAY 120 | Enterprise Cloud Infrastructure Project\nA final architecture-readiness assessment checks whether critical enterprise controls meet their acceptance criteria.\n" + "=".repeat(72));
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
