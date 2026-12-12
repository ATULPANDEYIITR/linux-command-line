"use strict";

/*
 * Infrastructure Testing and Security Policy Scanner
 *
 * Node.js 18+
 *
 * Input format:
 * resource_id|resource_type|public|encrypted|logging|version_pinned|backup|environment
 *
 * Run:
 * node infrastructure_testing.js
 * node infrastructure_testing.js infrastructure.txt
 */

const fs = require("node:fs");
const process = require("node:process");

const VALID_TYPES = new Set([
    "storage",
    "database",
    "compute",
    "container",
    "network"
]);

const VALID_ENVIRONMENTS = new Set([
    "dev",
    "test",
    "staging",
    "prod"
]);

const VALID_BOOLEANS = new Set(["true", "false"]);

const MAX_FILE_SIZE = 5 * 1024 * 1024;
const MAX_LINE_LENGTH = 4096;
const MAX_RESOURCES = 10000;

class InfrastructureScanner {
    constructor() {
        this.resources = [];
        this.violations = [];
        this.errors = [];
        this.identifiers = new Set();
    }

    parseBoolean(value, field, lineNumber) {
        const normalized = value.trim().toLowerCase();

        if (!VALID_BOOLEANS.has(normalized)) {
            throw new Error(
                `Line ${lineNumber}: Invalid boolean value for ${field}`
            );
        }

        return normalized === "true";
    }

    validateIdentifier(value, lineNumber) {
        const id = value.trim();

        if (!id || id.length > 100) {
            throw new Error(
                `Line ${lineNumber}: Resource ID must contain 1-100 characters`
            );
        }

        if (!/^[a-zA-Z0-9._-]+$/.test(id)) {
            throw new Error(
                `Line ${lineNumber}: Resource ID contains invalid characters`
            );
        }

        return id;
    }

    parseResource(line, lineNumber) {
        const fields = line.split("|");

        if (fields.length !== 8) {
            throw new Error(
                `Line ${lineNumber}: Expected exactly 8 fields`
            );
        }

        const resource = {
            id: this.validateIdentifier(fields[0], lineNumber),
            type: fields[1].trim().toLowerCase(),
            public: this.parseBoolean(fields[2], "public", lineNumber),
            encrypted: this.parseBoolean(fields[3], "encrypted", lineNumber),
            logging: this.parseBoolean(fields[4], "logging", lineNumber),
            versionPinned: this.parseBoolean(
                fields[5],
                "version_pinned",
                lineNumber
            ),
            backup: this.parseBoolean(fields[6], "backup", lineNumber),
            environment: fields[7].trim().toLowerCase()
        };

        if (!VALID_TYPES.has(resource.type)) {
            throw new Error(
                `Line ${lineNumber}: Unsupported resource type`
            );
        }

        if (!VALID_ENVIRONMENTS.has(resource.environment)) {
            throw new Error(
                `Line ${lineNumber}: Invalid environment`
            );
        }

        return resource;
    }

    checkPolicies(resource) {
        const violations = [];

        if (resource.public) {
            violations.push(
                "SEC001: Public internet exposure is prohibited"
            );
        }

        if (
            resource.type === "storage" ||
            resource.type === "database"
        ) {
            if (!resource.encrypted) {
                violations.push(
                    "SEC002: Encryption at rest is required"
                );
            }

            if (!resource.backup) {
                violations.push(
                    "OPS001: Backup configuration is required"
                );
            }
        }

        if (!resource.logging) {
            violations.push(
                "SEC003: Audit logging must be enabled"
            );
        }

        if (
            resource.type === "compute" ||
            resource.type === "container"
        ) {
            if (!resource.versionPinned) {
                violations.push(
                    "SEC004: Infrastructure versions must be pinned"
                );
            }
        }

        return violations;
    }

    scan(lines) {
        for (let index = 0; index < lines.length; index++) {
            const lineNumber = index + 1;
            const line = lines[index].trim();

            if (!line || line.startsWith("#")) {
                continue;
            }

            if (line.length > MAX_LINE_LENGTH) {
                this.errors.push(
                    `Line ${lineNumber}: Maximum line length exceeded`
                );
                continue;
            }

            if (this.resources.length >= MAX_RESOURCES) {
                this.errors.push("Maximum resource limit exceeded");
                break;
            }

            try {
                const resource = this.parseResource(line, lineNumber);

                if (this.identifiers.has(resource.id)) {
                    throw new Error(
                        `Line ${lineNumber}: Duplicate resource ID`
                    );
                }

                this.identifiers.add(resource.id);
                this.resources.push(resource);

                const violations = this.checkPolicies(resource);

                if (violations.length > 0) {
                    this.violations.push({
                        resourceId: resource.id,
                        violations
                    });
                }
            } catch (error) {
                this.errors.push(error.message);
            }
        }
    }

    report() {
        const violationCount = this.violations.reduce(
            (total, item) => total + item.violations.length,
            0
        );

        console.log("\n========== INFRASTRUCTURE SECURITY SCAN ==========");
        console.log(`Resources scanned : ${this.resources.length}`);
        console.log(`Policy violations : ${violationCount}`);
        console.log(`Input errors      : ${this.errors.length}`);

        if (this.violations.length > 0) {
            console.log("\nPOLICY VIOLATIONS");

            for (const item of this.violations) {
                console.log(`\nResource: ${item.resourceId}`);

                for (const violation of item.violations) {
                    console.log(`  [FAIL] ${violation}`);
                }
            }
        }

        if (this.errors.length > 0) {
            console.log("\nINPUT VALIDATION ERRORS");

            for (const error of this.errors) {
                console.log(`  [ERROR] ${error}`);
            }
        }

        const failed =
            this.violations.length > 0 || this.errors.length > 0;

        console.log(
            "\nFINAL STATUS:",
            failed ? "FAILED" : "PASSED"
        );

        return failed ? 1 : 0;
    }
}

function main() {
    try {
        let content;

        if (process.argv.length > 3) {
            console.error("Usage: node infrastructure_testing.js [file]");
            return 2;
        }

        if (process.argv.length === 3) {
            const filePath = process.argv[2];

            const stats = fs.statSync(filePath);

            if (!stats.isFile()) {
                throw new Error("Input path must reference a file");
            }

            if (stats.size > MAX_FILE_SIZE) {
                throw new Error("Input file exceeds 5 MB");
            }

            content = fs.readFileSync(filePath, "utf8");
        } else {
            content = fs.readFileSync(0, "utf8");

            if (Buffer.byteLength(content, "utf8") > MAX_FILE_SIZE) {
                throw new Error("Input exceeds 5 MB");
            }
        }

        const scanner = new InfrastructureScanner();

        scanner.scan(content.split(/\r?\n/));

        if (
            scanner.resources.length === 0 &&
            scanner.errors.length === 0
        ) {
            console.error("Error: No infrastructure resources supplied");
            return 2;
        }

        return scanner.report();
    } catch (error) {
        console.error(`Processing error: ${error.message}`);
        return 2;
    }
}

process.exitCode = main();
