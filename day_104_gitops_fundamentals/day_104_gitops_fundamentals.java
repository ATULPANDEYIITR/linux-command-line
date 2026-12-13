import java.util.ArrayList;
import java.util.List;

/*
 * GitOps Fundamentals: Deployment Gate and Reconciliation Simulator.
 *
 * Compile:
 * javac GitOps.java
 *
 * Run:
 * java GitOps true true true true true 2 2 false
 */

public class GitOps {

    private record GitOpsInput(
        boolean manifestValid,
        boolean testsPassed,
        boolean imagePinned,
        boolean protectedBranch,
        boolean prMerged,
        int approvals,
        int requiredApprovals,
        boolean driftDetected
    ) {}

    private record GitOpsResult(
        String status,
        String action,
        List<String> blockers
    ) {}

    private static boolean parseBoolean(
        String value,
        String field
    ) {
        if ("true".equals(value)) {
            return true;
        }

        if ("false".equals(value)) {
            return false;
        }

        throw new IllegalArgumentException(
            field + " must be either true or false."
        );
    }

    private static int parseNonNegativeInteger(
        String value,
        String field
    ) {
        if (!value.matches("[0-9]+")) {
            throw new IllegalArgumentException(
                field + " must be a non-negative integer."
            );
        }

        try {
            return Integer.parseInt(value);
        } catch (NumberFormatException exception) {
            throw new IllegalArgumentException(
                field + " exceeds the supported integer range."
            );
        }
    }

    private static GitOpsResult evaluateGitOps(
        GitOpsInput input
    ) {
        List<String> blockers = new ArrayList<>();

        if (!input.manifestValid()) {
            blockers.add(
                "Infrastructure manifest validation failed."
            );
        }

        if (!input.testsPassed()) {
            blockers.add(
                "Automated CI tests failed."
            );
        }

        if (!input.imagePinned()) {
            blockers.add(
                "Container image must use an immutable version or digest."
            );
        }

        if (!input.protectedBranch()) {
            blockers.add(
                "Target branch must have branch protection enabled."
            );
        }

        if (!input.prMerged()) {
            blockers.add(
                "Pull request must be merged before deployment."
            );
        }

        if (input.approvals() < input.requiredApprovals()) {
            blockers.add(
                "Required pull request approvals have not been obtained."
            );
        }

        String status;
        String action;

        if (!blockers.isEmpty()) {
            status = "BLOCKED";
            action = "NONE";
        } else if (input.driftDetected()) {
            status = "DRIFT_RECONCILIATION";
            action = "RECONCILE_DESIRED_STATE";
        } else {
            status = "APPROVED_TO_DEPLOY";
            action = "SYNC_DESIRED_STATE";
        }

        return new GitOpsResult(
            status,
            action,
            List.copyOf(blockers)
        );
    }

    private static String escapeJson(String value) {
        return value
            .replace("\\", "\\\\")
            .replace("\"", "\\\"")
            .replace("\n", "\\n")
            .replace("\r", "\\r")
            .replace("\t", "\\t");
    }

    private static void printResult(
        GitOpsInput input,
        GitOpsResult result
    ) {
        System.out.println("{");
        System.out.println("  \"workflow\": \"GitOps\",");
        System.out.println(
            "  \"status\": \"" + result.status() + "\","
        );
        System.out.println(
            "  \"action\": \"" + result.action() + "\","
        );
        System.out.println(
            "  \"deployment_allowed\": "
                + result.blockers().isEmpty() + ","
        );

        System.out.println("  \"approvals\": {");
        System.out.println(
            "    \"received\": " + input.approvals() + ","
        );
        System.out.println(
            "    \"required\": " + input.requiredApprovals()
        );
        System.out.println("  },");

        System.out.println(
            "  \"drift_detected\": " + input.driftDetected() + ","
        );

        System.out.println("  \"blockers\": [");

        for (int i = 0; i < result.blockers().size(); i++) {
            String blocker = escapeJson(result.blockers().get(i));

            System.out.print("    \"" + blocker + "\"");

            if (i < result.blockers().size() - 1) {
                System.out.print(",");
            }

            System.out.println();
        }

        System.out.println("  ]");
        System.out.println("}");
    }

    public static void main(String[] args) {
        try {
            if (args.length != 8) {
                throw new IllegalArgumentException(
                    "Expected 8 arguments: manifest_valid "
                    + "tests_passed image_pinned protected_branch "
                    + "pr_merged approvals required_approvals "
                    + "drift_detected."
                );
            }

            GitOpsInput input = new GitOpsInput(
                parseBoolean(args[0], "manifest_valid"),
                parseBoolean(args[1], "tests_passed"),
                parseBoolean(args[2], "image_pinned"),
                parseBoolean(args[3], "protected_branch"),
                parseBoolean(args[4], "pr_merged"),
                parseNonNegativeInteger(args[5], "approvals"),
                parseNonNegativeInteger(args[6], "required_approvals"),
                parseBoolean(args[7], "drift_detected")
            );

            GitOpsResult result = evaluateGitOps(input);

            printResult(input, result);

        } catch (IllegalArgumentException exception) {
            System.err.println(
                "{\"error\": \""
                + escapeJson(exception.getMessage())
                + "\"}"
            );

            System.exit(2);
        }
    }
}
