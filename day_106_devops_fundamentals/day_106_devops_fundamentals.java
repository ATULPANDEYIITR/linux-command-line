import java.util.ArrayList;
import java.util.List;
import java.util.Scanner;

/**
 * DevOps Fundamentals Assessment.
 *
 * Measures collaboration, automation, delivery performance,
 * and operational reliability.
 */
public class DevOpsAssessment {

    private record Result(
        double[] scores,
        double overallScore,
        String maturity,
        List<String> recommendations
    ) {}

    private static double validateNumber(
        String input,
        String field
    ) {
        if (input == null || input.isBlank()) {
            throw new IllegalArgumentException(
                field + " cannot be empty."
            );
        }

        final double value;

        try {
            value = Double.parseDouble(input.trim());
        } catch (NumberFormatException exception) {
            throw new IllegalArgumentException(
                field + " must be numeric."
            );
        }

        if (!Double.isFinite(value) || value < 0) {
            throw new IllegalArgumentException(
                field + " must be finite and non-negative."
            );
        }

        return value;
    }

    private static Result assessDevOps(
        double deployments,
        double leadTime,
        double failureRate,
        double mttr,
        double automated,
        double total,
        double practices
    ) {
        if (failureRate > 100) {
            throw new IllegalArgumentException(
                "Failure rate cannot exceed 100%."
            );
        }

        if (automated > total) {
            throw new IllegalArgumentException(
                "Automated stages cannot exceed total stages."
            );
        }

        if (practices > 5) {
            throw new IllegalArgumentException(
                "Shared practices must be between 0 and 5."
            );
        }

        double automationScore = total == 0
            ? 0
            : automated / total * 100;

        double[] scores = {
            Math.min(deployments / 20 * 100, 100),

            Math.max(
                0,
                100 * (1 - Math.min(leadTime / 168, 1))
            ),

            Math.max(
                0,
                100 * (1 - Math.min(failureRate / 30, 1))
            ),

            Math.max(
                0,
                100 * (1 - Math.min(mttr / 72, 1))
            ),

            automationScore,

            practices / 5 * 100
        };

        double sum = 0;

        for (double score : scores) {
            sum += score;
        }

        double overallScore = sum / scores.length;

        String maturity;

        if (overallScore >= 85) {
            maturity = "Advanced";
        } else if (overallScore >= 70) {
            maturity = "Established";
        } else if (overallScore >= 50) {
            maturity = "Developing";
        } else {
            maturity = "Initial";
        }

        List<String> recommendations = new ArrayList<>();

        if (deployments < 5) {
            recommendations.add(
                "Increase deployment frequency through smaller releases."
            );
        }

        if (leadTime > 24) {
            recommendations.add(
                "Reduce lead time through continuous integration."
            );
        }

        if (failureRate > 15) {
            recommendations.add(
                "Improve automated testing and deployment validation."
            );
        }

        if (mttr > 24) {
            recommendations.add(
                "Introduce monitoring, alerting, and incident runbooks."
            );
        }

        if (automationScore < 80) {
            recommendations.add(
                "Automate additional pipeline stages."
            );
        }

        if (practices < 4) {
            recommendations.add(
                "Improve shared ownership and cross-team collaboration."
            );
        }

        if (recommendations.isEmpty()) {
            recommendations.add(
                "Maintain current practices and continuously improve."
            );
        }

        return new Result(
            scores,
            overallScore,
            maturity,
            List.copyOf(recommendations)
        );
    }

    private static double readValue(
        Scanner scanner,
        String prompt,
        String field
    ) {
        System.out.print(prompt);

        if (!scanner.hasNextLine()) {
            throw new IllegalArgumentException(
                "Input ended unexpectedly."
            );
        }

        return validateNumber(scanner.nextLine(), field);
    }

    public static void main(String[] args) {
        try (Scanner scanner = new Scanner(System.in)) {

            System.out.println(
                "========================================"
            );

            System.out.println("DEVOPS FUNDAMENTALS ASSESSMENT");

            System.out.println(
                "========================================"
            );

            double deployments = readValue(
                scanner,
                "Deployments per week: ",
                "Deployments"
            );

            double leadTime = readValue(
                scanner,
                "Lead time (hours): ",
                "Lead time"
            );

            double failureRate = readValue(
                scanner,
                "Change failure rate (%): ",
                "Failure rate"
            );

            double mttr = readValue(
                scanner,
                "Mean time to recovery (hours): ",
                "MTTR"
            );

            double automated = readValue(
                scanner,
                "Automated pipeline stages: ",
                "Automated stages"
            );

            double total = readValue(
                scanner,
                "Total pipeline stages: ",
                "Total stages"
            );

            double practices = readValue(
                scanner,
                "Shared DevOps practices (0-5): ",
                "Shared practices"
            );

            Result result = assessDevOps(
                deployments,
                leadTime,
                failureRate,
                mttr,
                automated,
                total,
                practices
            );

            String[] labels = {
                "Deployment frequency",
                "Lead time",
                "Change failure rate",
                "Recovery time",
                "Pipeline automation",
                "Development-operations collaboration"
            };

            System.out.println("\nDEVOPS ASSESSMENT RESULTS");

            for (int i = 0; i < labels.length; i++) {
                System.out.printf(
                    "%s: %.2f/100%n",
                    labels[i],
                    result.scores()[i]
                );
            }

            System.out.printf(
                "%nOverall score: %.2f/100%n",
                result.overallScore()
            );

            System.out.println(
                "Maturity level: " + result.maturity()
            );

            System.out.println("\nRECOMMENDATIONS");

            for (int i = 0;
                 i < result.recommendations().size(); i++) {
                System.out.printf(
                    "%d. %s%n",
                    i + 1,
                    result.recommendations().get(i)
                );
            }

        } catch (IllegalArgumentException exception) {
            System.err.println(
                "Input error: " + exception.getMessage()
            );

            System.exit(1);
        }
    }
}
