import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * Infrastructure Automation Preflight Validator
 *
 * Java 17 implementation.
 * Validates Terraform, Ansible and Git repository structure
 * and generates a JSON execution plan.
 *
 * No infrastructure changes are executed automatically.
 */
public class InfrastructureAutomation {

    record ValidationResult(
        String component,
        String status,
        String message
    ) {}

    record PipelineStep(
        int number,
        String component,
        List<String> command,
        String description
    ) {}

    private final Path root;
    private final Path terraformDir;
    private final Path ansibleDir;
    private final Path playbook;
    private final Path inventory;

    private final List<ValidationResult> results = new ArrayList<>();
    private final List<PipelineStep> steps = new ArrayList<>();

    public InfrastructureAutomation(
        String repository,
        String terraform,
        String ansible,
        String playbookName,
        String inventoryName
    ) {
        root = Paths.get(repository).toAbsolutePath().normalize();

        terraformDir = root.resolve(terraform).normalize();
        ansibleDir = root.resolve(ansible).normalize();
        playbook = ansibleDir.resolve(playbookName).normalize();
        inventory = ansibleDir.resolve(inventoryName).normalize();
    }

    private void record(
        String component,
        String status,
        String message
    ) {
        results.add(
            new ValidationResult(component, status, message)
        );
    }

    private boolean safePath(Path path) {
        return path.startsWith(root) && !path.equals(root);
    }

    private boolean executableExists(String command) {
        try {
            ProcessBuilder builder = new ProcessBuilder(
                isWindows() ? "where" : "which",
                command
            );

            builder.redirectErrorStream(true);

            Process process = builder.start();

            return process.waitFor() == 0;

        } catch (IOException e) {
            return false;
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            return false;
        }
    }

    private boolean isWindows() {
        return System.getProperty("os.name")
            .toLowerCase()
            .contains("win");
    }

    private void addStep(
        String component,
        List<String> command,
        String description
    ) {
        steps.add(
            new PipelineStep(
                steps.size() + 1,
                component,
                List.copyOf(command),
                description
            )
        );
    }

    private boolean validateGit() {
        if (!Files.exists(root.resolve(".git"))) {
            record("Git", "FAILED", "Git repository not found.");
            return false;
        }

        if (!executableExists("git")) {
            record("Git", "FAILED", "Git executable unavailable.");
            return false;
        }

        record("Git", "PASSED", "Git repository detected.");

        addStep(
            "Git",
            Arrays.asList(
                "git",
                "-C",
                root.toString(),
                "status",
                "--short"
            ),
            "Inspect repository changes."
        );

        return true;
    }

    private boolean validateTerraform() {
        if (!Files.isDirectory(terraformDir)) {
            record(
                "Terraform",
                "FAILED",
                "Terraform directory missing."
            );
            return false;
        }

        long count;

        try (var files = Files.walk(terraformDir)) {
            count = files
                .filter(Files::isRegularFile)
                .filter(file ->
                    file.getFileName().toString().endsWith(".tf")
                )
                .count();

        } catch (IOException e) {
            record(
                "Terraform",
                "FAILED",
                "Cannot inspect Terraform files: " + e.getMessage()
            );
            return false;
        }

        if (count == 0) {
            record("Terraform", "FAILED", "No Terraform files found.");
            return false;
        }

        if (!executableExists("terraform")) {
            record(
                "Terraform",
                "FAILED",
                "Terraform executable unavailable."
            );
            return false;
        }

        record(
            "Terraform",
            "PASSED",
            count + " Terraform files detected."
        );

        String directory = "-chdir=" + terraformDir;

        addStep(
            "Terraform",
            Arrays.asList(
                "terraform", directory, "fmt", "-check", "-recursive"
            ),
            "Check Terraform formatting."
        );

        addStep(
            "Terraform",
            Arrays.asList(
                "terraform", directory, "init",
                "-backend=false", "-input=false"
            ),
            "Initialize Terraform without remote backend configuration."
        );

        addStep(
            "Terraform",
            Arrays.asList(
                "terraform", directory, "validate"
            ),
            "Validate Terraform configuration."
        );

        addStep(
            "Terraform",
            Arrays.asList(
                "terraform", directory, "plan",
                "-input=false", "-lock-timeout=30s"
            ),
            "Generate infrastructure execution plan."
        );

        return true;
    }

    private boolean validateAnsible() {
        if (!Files.isDirectory(ansibleDir)) {
            record("Ansible", "FAILED", "Ansible directory missing.");
            return false;
        }

        if (!Files.isRegularFile(playbook)) {
            record("Ansible", "FAILED", "Ansible playbook missing.");
            return false;
        }

        if (!Files.isRegularFile(inventory)) {
            record("Ansible", "FAILED", "Ansible inventory missing.");
            return false;
        }

        if (!executableExists("ansible-playbook")) {
            record(
                "Ansible",
                "FAILED",
                "Ansible executable unavailable."
            );
            return false;
        }

        record(
            "Ansible",
            "PASSED",
            "Playbook and inventory detected."
        );

        addStep(
            "Ansible",
            Arrays.asList(
                "ansible-playbook",
                "-i",
                inventory.toString(),
                playbook.toString(),
                "--syntax-check"
            ),
            "Validate Ansible playbook syntax."
        );

        return true;
    }

    public boolean validate() {
        if (!Files.isDirectory(root)) {
            record("Repository", "FAILED", "Invalid repository directory.");
            return false;
        }

        if (!safePath(terraformDir) ||
            !safePath(ansibleDir) ||
            !safePath(playbook) ||
            !safePath(inventory)) {
            record("Security", "FAILED", "Path traversal detected.");
            return false;
        }

        boolean git = validateGit();
        boolean terraform = validateTerraform();
        boolean ansible = validateAnsible();

        return git && terraform && ansible;
    }

    private static String escapeJson(String value) {
        StringBuilder output = new StringBuilder();

        for (char c : value.toCharArray()) {
            switch (c) {
                case '"':
                    output.append("\\\"");
                    break;
                case '\\':
                    output.append("\\\\");
                    break;
                case '\n':
                    output.append("\\n");
                    break;
                case '\r':
                    output.append("\\r");
                    break;
                case '\t':
                    output.append("\\t");
                    break;
                default:
                    if (c < 0x20) {
                        output.append('?');
                    } else {
                        output.append(c);
                    }
            }
        }

        return output.toString();
    }

    public String generateReport() {
        long passed = results.stream()
            .filter(r -> r.status().equals("PASSED"))
            .count();

        long failed = results.size() - passed;

        StringBuilder json = new StringBuilder();

        json.append("{\n");
        json.append("  \"repository\": \"")
            .append(escapeJson(root.toString()))
            .append("\",\n");

        json.append("  \"overall_status\": \"")
            .append(failed == 0 ? "PASSED" : "FAILED")
            .append("\",\n");

        json.append("  \"summary\": {\n");
        json.append("    \"total\": ").append(results.size()).append(",\n");
        json.append("    \"passed\": ").append(passed).append(",\n");
        json.append("    \"failed\": ").append(failed).append("\n");
        json.append("  },\n");

        json.append("  \"validations\": [\n");

        for (int i = 0; i < results.size(); i++) {
            ValidationResult result = results.get(i);

            json.append("    {")
                .append("\"component\": \"")
                .append(escapeJson(result.component()))
                .append("\", \"status\": \"")
                .append(result.status())
                .append("\", \"message\": \"")
                .append(escapeJson(result.message()))
                .append("\"}");

            if (i < results.size() - 1) {
                json.append(",");
            }

            json.append("\n");
        }

        json.append("  ],\n");
        json.append("  \"execution_plan\": [\n");

        for (int i = 0; i < steps.size(); i++) {
            PipelineStep step = steps.get(i);

            json.append("    {\n");
            json.append("      \"number\": ")
                .append(step.number()).append(",\n");

            json.append("      \"component\": \"")
                .append(escapeJson(step.component()))
                .append("\",\n");

            json.append("      \"description\": \"")
                .append(escapeJson(step.description()))
                .append("\",\n");

            json.append("      \"command\": [");

            for (int j = 0; j < step.command().size(); j++) {
                json.append("\"")
                    .append(escapeJson(step.command().get(j)))
                    .append("\"");

                if (j < step.command().size() - 1) {
                    json.append(", ");
                }
            }

            json.append("]\n");
            json.append("    }");

            if (i < steps.size() - 1) {
                json.append(",");
            }

            json.append("\n");
        }

        json.append("  ]\n");
        json.append("}\n");

        return json.toString();
    }

    public void printResults() {
        for (ValidationResult result : results) {
            System.out.printf(
                "[%s] %s: %s%n",
                result.status(),
                result.component(),
                result.message()
            );
        }

        System.out.println("\nExecution plan:");

        for (PipelineStep step : steps) {
            System.out.println(
                step.number() + ". " + step.description()
            );

            System.out.println(
                "   " + String.join(" ", step.command())
            );
        }
    }

    private static Map<String, String> parseArguments(
        String[] args
    ) {
        Map<String, String> options = new LinkedHashMap<>();

        options.put("--root", ".");
        options.put("--terraform-dir", "terraform");
        options.put("--ansible-dir", "ansible");
        options.put("--playbook", "site.yml");
        options.put("--inventory", "inventory.ini");
        options.put("--output", "infrastructure-report.json");

        if (args.length % 2 != 0) {
            throw new IllegalArgumentException(
                "Every option requires a value."
            );
        }

        for (int i = 0; i < args.length; i += 2) {
            String key = args[i];

            if (!options.containsKey(key)) {
                throw new IllegalArgumentException(
                    "Unknown argument: " + key
                );
            }

            options.put(key, args[i + 1]);
        }

        return options;
    }

    public static void main(String[] args) {
        try {
            Map<String, String> options = parseArguments(args);

            for (String key : List.of(
                "--terraform-dir",
                "--ansible-dir",
                "--playbook",
                "--inventory"
            )) {
                Path path = Paths.get(options.get(key));

                if (path.isAbsolute() ||
                    path.normalize().startsWith("..")) {
                    throw new IllegalArgumentException(
                        "Unsafe path: " + options.get(key)
                    );
                }
            }

            InfrastructureAutomation application =
                new InfrastructureAutomation(
                    options.get("--root"),
                    options.get("--terraform-dir"),
                    options.get("--ansible-dir"),
                    options.get("--playbook"),
                    options.get("--inventory")
                );

            boolean valid = application.validate();

            application.printResults();

            String report = application.generateReport();

            Path output = Paths.get(
                options.get("--output")
            ).toAbsolutePath().normalize();

            Files.writeString(
                output,
                report,
                StandardCharsets.UTF_8
            );

            System.out.println(
                "\nReport saved to: " + output
            );

            System.exit(valid ? 0 : 1);

        } catch (IOException | IllegalArgumentException e) {
            System.err.println("Error: " + e.getMessage());
            System.exit(2);
        }
    }
}
