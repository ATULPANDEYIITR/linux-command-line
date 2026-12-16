import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;
import java.util.regex.Pattern;

/**
 * CI/CD Fundamentals: Pipeline Simulator.
 *
 * Demonstrates:
 * - Continuous integration
 * - Automated builds
 * - Automated testing
 * - Artifact packaging
 * - Deployment gates
 * - Pipeline reporting
 *
 * Compatible with Java 17.
 */
public class CICDPipeline {

    enum Status {
        PENDING,
        RUNNING,
        SUCCESS,
        FAILED,
        SKIPPED
    }

    static class Stage {
        private final String name;
        private Status status;
        private String message;

        Stage(String name) {
            this.name = name;
            this.status = Status.PENDING;
            this.message = "";
        }
    }

    static class PipelineResult {
        private final String pipelineId;
        private final String commit;
        private final String branch;

        private Status status;
        private String artifact;

        private final List<Stage> stages;

        private String startedAt;
        private String completedAt;

        PipelineResult(String commit, String branch) {
            this.pipelineId = UUID.randomUUID().toString();
            this.commit = commit;
            this.branch = branch;
            this.status = Status.PENDING;
            this.artifact = null;
            this.stages = new ArrayList<>();

            for (String name : List.of(
                    "checkout",
                    "build",
                    "test",
                    "package",
                    "deploy"
            )) {
                stages.add(new Stage(name));
            }
        }
    }

    private static final Pattern COMMIT_PATTERN =
            Pattern.compile("^[a-fA-F0-9]{7,40}$");

    private static final Pattern BRANCH_PATTERN =
            Pattern.compile("^[a-zA-Z0-9._/-]{1,100}$");

    private final boolean buildSuccess;
    private final boolean testsSuccess;
    private final boolean deployRequested;

    private final PipelineResult result;

    public CICDPipeline(
            String commit,
            String branch,
            boolean buildSuccess,
            boolean testsSuccess,
            boolean deployRequested
    ) {
        if (commit == null ||
                !COMMIT_PATTERN.matcher(commit).matches()) {
            throw new IllegalArgumentException(
                    "Commit must contain 7-40 hexadecimal characters."
            );
        }

        if (branch == null ||
                !BRANCH_PATTERN.matcher(branch).matches() ||
                branch.contains("..")) {
            throw new IllegalArgumentException("Invalid branch name.");
        }

        this.buildSuccess = buildSuccess;
        this.testsSuccess = testsSuccess;
        this.deployRequested = deployRequested;

        this.result = new PipelineResult(
                commit.toLowerCase(),
                branch
        );
    }

    private boolean executeStage(
            Stage stage,
            boolean success,
            String message
    ) {
        stage.status = Status.RUNNING;

        System.out.println(
                "[INFO] Executing stage: " + stage.name
        );

        if (!success) {
            stage.status = Status.FAILED;
            stage.message = message;

            System.err.println("[ERROR] " + message);
            return false;
        }

        stage.status = Status.SUCCESS;
        stage.message = message;

        System.out.println("[SUCCESS] " + stage.name);

        return true;
    }

    private void skipRemaining(int startIndex, String reason) {
        for (int i = startIndex; i < result.stages.size(); i++) {
            Stage stage = result.stages.get(i);

            if (stage.status == Status.PENDING) {
                stage.status = Status.SKIPPED;
                stage.message = reason;
            }
        }
    }

    private PipelineResult finish(Status status) {
        result.status = status;
        result.completedAt = Instant.now().toString();

        return result;
    }

    public PipelineResult run() {
        result.status = Status.RUNNING;
        result.startedAt = Instant.now().toString();

        try {
            List<Stage> stages = result.stages;

            if (!executeStage(
                    stages.get(0),
                    true,
                    "Checked out commit " + result.commit
            )) {
                skipRemaining(1, "Checkout failure.");
                return finish(Status.FAILED);
            }

            if (!executeStage(
                    stages.get(1),
                    buildSuccess,
                    buildSuccess
                            ? "Application build completed."
                            : "Build command failed."
            )) {
                skipRemaining(2, "Build failure.");
                return finish(Status.FAILED);
            }

            if (!executeStage(
                    stages.get(2),
                    testsSuccess,
                    testsSuccess
                            ? "All automated tests passed."
                            : "Automated tests failed."
            )) {
                skipRemaining(3, "Test failure.");
                return finish(Status.FAILED);
            }

            String artifact =
                    "application-" +
                    result.commit.substring(0, 12) +
                    ".tar.gz";

            if (!executeStage(
                    stages.get(3),
                    true,
                    "Created artifact: " + artifact
            )) {
                skipRemaining(4, "Packaging failure.");
                return finish(Status.FAILED);
            }

            result.artifact = artifact;

            if (!deployRequested) {
                stages.get(4).status = Status.SKIPPED;
                stages.get(4).message =
                        "Deployment not requested.";

                return finish(Status.SUCCESS);
            }

            if (!result.branch.equals("main")) {
                stages.get(4).status = Status.SKIPPED;
                stages.get(4).message =
                        "Deployment restricted to the main branch.";

                return finish(Status.SUCCESS);
            }

            if (!executeStage(
                    stages.get(4),
                    true,
                    "Successfully deployed " + artifact
            )) {
                return finish(Status.FAILED);
            }

            return finish(Status.SUCCESS);

        } catch (RuntimeException exception) {
            System.err.println(
                    "[ERROR] Pipeline exception: " +
                    exception.getMessage()
            );

            skipRemaining(0, "Unexpected pipeline failure.");

            return finish(Status.FAILED);
        }
    }

    private static void printReport(PipelineResult result) {
        System.out.println(
                "\n========== CI/CD PIPELINE REPORT =========="
        );

        System.out.println("Pipeline ID : " + result.pipelineId);
        System.out.println("Commit      : " + result.commit);
        System.out.println("Branch      : " + result.branch);
        System.out.println("Status      : " + result.status);

        System.out.println(
                "Artifact    : " +
                (result.artifact == null
                        ? "Not generated"
                        : result.artifact)
        );

        System.out.println("\nStage Results:");

        for (Stage stage : result.stages) {
            System.out.printf(
                    "%-12s %-10s %s%n",
                    stage.name,
                    stage.status,
                    stage.message
            );
        }

        System.out.println("\nStarted   : " + result.startedAt);
        System.out.println("Completed : " + result.completedAt);
    }

    private static void printUsage() {
        System.out.println(
                "Usage: java CICDPipeline " +
                "[--commit HASH] [--branch NAME] " +
                "[--build-fail] [--test-fail] [--no-deploy]"
        );
    }

    public static void main(String[] args) {
        String commit = "a1b2c3d4e5f6";
        String branch = "main";

        boolean buildSuccess = true;
        boolean testsSuccess = true;
        boolean deployRequested = true;

        try {
            for (int i = 0; i < args.length; i++) {
                switch (args[i]) {
                    case "--commit":
                        if (++i >= args.length) {
                            throw new IllegalArgumentException(
                                    "Missing commit value."
                            );
                        }
                        commit = args[i];
                        break;

                    case "--branch":
                        if (++i >= args.length) {
                            throw new IllegalArgumentException(
                                    "Missing branch value."
                            );
                        }
                        branch = args[i];
                        break;

                    case "--build-fail":
                        buildSuccess = false;
                        break;

                    case "--test-fail":
                        testsSuccess = false;
                        break;

                    case "--no-deploy":
                        deployRequested = false;
                        break;

                    case "--help":
                        printUsage();
                        return;

                    default:
                        throw new IllegalArgumentException(
                                "Unknown argument: " + args[i]
                        );
                }
            }

            CICDPipeline pipeline = new CICDPipeline(
                    commit,
                    branch,
                    buildSuccess,
                    testsSuccess,
                    deployRequested
            );

            PipelineResult result = pipeline.run();

            printReport(result);

            if (result.status != Status.SUCCESS) {
                System.exit(1);
            }

        } catch (IllegalArgumentException exception) {
            System.err.println(
                    "[ERROR] " + exception.getMessage()
            );
            System.exit(2);
        }
    }
}
