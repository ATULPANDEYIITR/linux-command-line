import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/*
 * Infrastructure Testing and Security Policy Scanner
 *
 * Java version: 17
 *
 * Input format:
 * resource_id|resource_type|public|encrypted|logging|version_pinned|backup|environment
 *
 * Compile:
 * javac InfrastructureTesting.java
 *
 * Run:
 * java InfrastructureTesting infrastructure.txt
 * java InfrastructureTesting
 */

public class InfrastructureTesting {

    private static final int MAX_FILE_SIZE = 5 * 1024 * 1024;
    private static final int MAX_LINE_LENGTH = 4096;
    private static final int MAX_RESOURCES = 10000;

    private static final Set<String> VALID_TYPES = Set.of(
        "storage", "database", "compute", "container", "network"
    );

    private static final Set<String> VALID_ENVIRONMENTS = Set.of(
        "dev", "test", "staging", "prod"
    );

    private static final Set<String> VALID_BOOLEANS = Set.of(
        "true", "false"
    );

    private record Resource(
        String id,
        String type,
        boolean isPublic,
        boolean encrypted,
        boolean logging,
        boolean versionPinned,
        boolean backup,
        String environment
    ) {}

    private record ScanResult(
        String resourceId,
        List<String> violations
    ) {}

    private static class Scanner {

        private final List<Resource> resources = new ArrayList<>();
        private final List<ScanResult> violations = new ArrayList<>();
        private final List<String> errors = new ArrayList<>();
        private final Set<String> identifiers = new HashSet<>();

        private boolean parseBoolean(
            String value,
            String field,
            int lineNumber
        ) {
            String normalized = value.trim().toLowerCase();

            if (!VALID_BOOLEANS.contains(normalized)) {
                throw new IllegalArgumentException(
                    "Line " + lineNumber +
                    ": Invalid boolean value for " + field
                );
            }

            return normalized.equals("true");
        }

        private Resource parseResource(
            String line,
            int lineNumber
        ) {
            String[] fields = line.split("\\|", -1);

            if (fields.length != 8) {
                throw new IllegalArgumentException(
                    "Line " + lineNumber +
                    ": Expected exactly 8 fields"
                );
            }

            String id = fields[0].trim();
            String type = fields[1].trim().toLowerCase();
            String environment = fields[7].trim().toLowerCase();

            if (
                id.isEmpty() ||
                id.length() > 100 ||
                !id.matches("[a-zA-Z0-9._-]+")
            ) {
                throw new IllegalArgumentException(
                    "Line " + lineNumber + ": Invalid resource ID"
                );
            }

            if (!VALID_TYPES.contains(type)) {
                throw new IllegalArgumentException(
                    "Line " + lineNumber + ": Unsupported resource type"
                );
            }

            if (!VALID_ENVIRONMENTS.contains(environment)) {
                throw new IllegalArgumentException(
                    "Line " + lineNumber + ": Invalid environment"
                );
            }

            return new Resource(
                id,
                type,
                parseBoolean(fields[2], "public", lineNumber),
                parseBoolean(fields[3], "encrypted", lineNumber),
                parseBoolean(fields[4], "logging", lineNumber),
                parseBoolean(fields[5], "version_pinned", lineNumber),
                parseBoolean(fields[6], "backup", lineNumber),
                environment
            );
        }

        private List<String> checkPolicies(Resource resource) {
            List<String> findings = new ArrayList<>();

            if (resource.isPublic()) {
                findings.add(
                    "SEC001: Public internet exposure is prohibited"
                );
            }

            if (
                resource.type().equals("storage") ||
                resource.type().equals("database")
            ) {
                if (!resource.encrypted()) {
                    findings.add(
                        "SEC002: Encryption at rest is required"
                    );
                }

                if (!resource.backup()) {
                    findings.add(
                        "OPS001: Backup configuration is required"
                    );
                }
            }

            if (!resource.logging()) {
                findings.add(
                    "SEC003: Audit logging must be enabled"
                );
            }

            if (
                resource.type().equals("compute") ||
                resource.type().equals("container")
            ) {
                if (!resource.versionPinned()) {
                    findings.add(
                        "SEC004: Infrastructure versions must be pinned"
                    );
                }
            }

            return findings;
        }

        public void scan(List<String> lines) {
            for (int i = 0; i < lines.size(); i++) {
                int lineNumber = i + 1;
                String line = lines.get(i).trim();

                if (line.isEmpty() || line.startsWith("#")) {
                    continue;
                }

                if (line.length() > MAX_LINE_LENGTH) {
                    errors.add(
                        "Line " + lineNumber +
                        ": Maximum line length exceeded"
                    );
                    continue;
                }

                if (resources.size() >= MAX_RESOURCES) {
                    errors.add("Maximum resource limit exceeded");
                    break;
                }

                try {
                    Resource resource = parseResource(line, lineNumber);

                    if (!identifiers.add(resource.id())) {
                        throw new IllegalArgumentException(
                            "Line " + lineNumber + ": Duplicate resource ID"
                        );
                    }

                    resources.add(resource);

                    List<String> findings = checkPolicies(resource);

                    if (!findings.isEmpty()) {
                        violations.add(
                            new ScanResult(resource.id(), findings)
                        );
                    }

                } catch (IllegalArgumentException exception) {
                    errors.add(exception.getMessage());
                }
            }
        }

        public boolean isEmpty() {
            return resources.isEmpty() && errors.isEmpty();
        }

        public int report() {
            int violationCount = violations.stream()
                .mapToInt(result -> result.violations().size())
                .sum();

            System.out.println(
                "\n========== INFRASTRUCTURE SECURITY SCAN =========="
            );

            System.out.println("Resources scanned : " + resources.size());
            System.out.println("Policy violations : " + violationCount);
            System.out.println("Input errors      : " + errors.size());

            if (!violations.isEmpty()) {
                System.out.println("\nPOLICY VIOLATIONS");

                for (ScanResult result : violations) {
                    System.out.println(
                        "\nResource: " + result.resourceId()
                    );

                    for (String violation : result.violations()) {
                        System.out.println("  [FAIL] " + violation);
                    }
                }
            }

            if (!errors.isEmpty()) {
                System.out.println("\nINPUT VALIDATION ERRORS");

                for (String error : errors) {
                    System.out.println("  [ERROR] " + error);
                }
            }

            boolean failed =
                !violations.isEmpty() || !errors.isEmpty();

            System.out.println(
                "\nFINAL STATUS: " + (failed ? "FAILED" : "PASSED")
            );

            return failed ? 1 : 0;
        }
    }

    private static List<String> readInput(String[] args)
        throws IOException {

        if (args.length > 1) {
            throw new IllegalArgumentException(
                "Usage: java InfrastructureTesting [input_file]"
            );
        }

        if (args.length == 1) {
            Path path = Path.of(args[0]);

            if (!Files.isRegularFile(path)) {
                throw new IOException("Input path must be a regular file");
            }

            long size = Files.size(path);

            if (size > MAX_FILE_SIZE) {
                throw new IOException("Input file exceeds 5 MB");
            }

            byte[] bytes = Files.readAllBytes(path);

            return new String(bytes, StandardCharsets.UTF_8)
                .lines()
                .toList();
        }

        List<String> lines = new ArrayList<>();
        int totalBytes = 0;

        try (BufferedReader reader = new BufferedReader(
            new InputStreamReader(System.in, StandardCharsets.UTF_8)
        )) {
            String line;

            while ((line = reader.readLine()) != null) {
                totalBytes += line.getBytes(StandardCharsets.UTF_8).length + 1;

                if (totalBytes > MAX_FILE_SIZE) {
                    throw new IOException("Input exceeds 5 MB");
                }

                lines.add(line);
            }
        }

        return lines;
    }

    public static void main(String[] args) {
        try {
            List<String> lines = readInput(args);

            Scanner scanner = new Scanner();
            scanner.scan(lines);

            if (scanner.isEmpty()) {
                System.err.println(
                    "Error: No infrastructure resources supplied"
                );

                System.exit(2);
            }

            int exitCode = scanner.report();

            if (exitCode != 0) {
                System.exit(exitCode);
            }

        } catch (IOException | IllegalArgumentException exception) {
            System.err.println(
                "Processing error: " + exception.getMessage()
            );

            System.exit(2);
        }
    }
}
