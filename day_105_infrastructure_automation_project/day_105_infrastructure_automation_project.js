#!/usr/bin/env node
"use strict";

/**
 * Infrastructure Automation Preflight Validator
 * Terraform + Ansible + Git
 *
 * Requires Node.js 18 or later.
 * Generates an execution plan without automatically
 * provisioning infrastructure or modifying systems.
 */

const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const { spawnSync } = require("node:child_process");

class InfrastructureValidator {
    constructor(options) {
        this.root = path.resolve(options.root);
        this.terraformDir = path.resolve(this.root, options.terraformDir);
        this.ansibleDir = path.resolve(this.root, options.ansibleDir);
        this.playbook = path.resolve(this.ansibleDir, options.playbook);
        this.inventory = path.resolve(this.ansibleDir, options.inventory);

        this.results = [];
        this.steps = [];
    }

    record(component, status, message) {
        this.results.push({ component, status, message });
    }

    safePath(target) {
        const relative = path.relative(this.root, target);

        return relative !== "" &&
            relative !== ".." &&
            !relative.startsWith(`..${path.sep}`) &&
            !path.isAbsolute(relative);
    }

    executableExists(command) {
        const checker = os.platform() === "win32" ? "where" : "which";

        const result = spawnSync(
            checker,
            [command],
            { encoding: "utf8", shell: false }
        );

        return result.status === 0;
    }

    addStep(component, command, description) {
        this.steps.push({
            number: this.steps.length + 1,
            component,
            command,
            description
        });
    }

    validateGit() {
        const gitPath = path.join(this.root, ".git");

        if (!fs.existsSync(gitPath)) {
            this.record("Git", "FAILED", "Git repository not found.");
            return false;
        }

        if (!this.executableExists("git")) {
            this.record("Git", "FAILED", "Git executable unavailable.");
            return false;
        }

        this.record("Git", "PASSED", "Git repository detected.");

        this.addStep(
            "Git",
            ["git", "-C", this.root, "status", "--short"],
            "Inspect repository changes."
        );

        return true;
    }

    findTerraformFiles(directory) {
        const results = [];

        function scan(current) {
            let entries;

            try {
                entries = fs.readdirSync(current, {
                    withFileTypes: true
                });
            } catch {
                return;
            }

            for (const entry of entries) {
                const fullPath = path.join(current, entry.name);

                if (entry.isDirectory()) {
                    if (
                        entry.name !== ".git" &&
                        entry.name !== ".terraform" &&
                        entry.name !== "node_modules"
                    ) {
                        scan(fullPath);
                    }
                } else if (entry.isFile() && entry.name.endsWith(".tf")) {
                    results.push(fullPath);
                }
            }
        }

        scan(directory);
        return results;
    }

    validateTerraform() {
        if (!fs.existsSync(this.terraformDir) ||
            !fs.statSync(this.terraformDir).isDirectory()) {
            this.record("Terraform", "FAILED", "Terraform directory missing.");
            return false;
        }

        const files = this.findTerraformFiles(this.terraformDir);

        if (files.length === 0) {
            this.record("Terraform", "FAILED", "No .tf files found.");
            return false;
        }

        if (!this.executableExists("terraform")) {
            this.record("Terraform", "FAILED", "Terraform executable unavailable.");
            return false;
        }

        this.record(
            "Terraform",
            "PASSED",
            `${files.length} Terraform files detected.`
        );

        const commands = [
            {
                args: ["fmt", "-check", "-recursive"],
                description: "Check Terraform formatting."
            },
            {
                args: ["init", "-backend=false", "-input=false"],
                description: "Initialize Terraform without remote backend configuration."
            },
            {
                args: ["validate"],
                description: "Validate Terraform configuration."
            },
            {
                args: ["plan", "-input=false", "-lock-timeout=30s"],
                description: "Generate infrastructure execution plan."
            }
        ];

        for (const item of commands) {
            this.addStep(
                "Terraform",
                [
                    "terraform",
                    `-chdir=${this.terraformDir}`,
                    ...item.args
                ],
                item.description
            );
        }

        return true;
    }

    validateAnsible() {
        if (!fs.existsSync(this.ansibleDir) ||
            !fs.statSync(this.ansibleDir).isDirectory()) {
            this.record("Ansible", "FAILED", "Ansible directory missing.");
            return false;
        }

        if (!fs.existsSync(this.playbook) ||
            !fs.statSync(this.playbook).isFile()) {
            this.record("Ansible", "FAILED", "Ansible playbook missing.");
            return false;
        }

        if (!fs.existsSync(this.inventory) ||
            !fs.statSync(this.inventory).isFile()) {
            this.record("Ansible", "FAILED", "Ansible inventory missing.");
            return false;
        }

        if (!this.executableExists("ansible-playbook")) {
            this.record("Ansible", "FAILED", "Ansible executable unavailable.");
            return false;
        }

        this.record("Ansible", "PASSED", "Playbook and inventory detected.");

        this.addStep(
            "Ansible",
            [
                "ansible-playbook",
                "-i", this.inventory,
                this.playbook,
                "--syntax-check"
            ],
            "Validate Ansible playbook syntax."
        );

        return true;
    }

    validate() {
        if (!fs.existsSync(this.root) ||
            !fs.statSync(this.root).isDirectory()) {
            this.record("Repository", "FAILED", "Invalid repository directory.");
            return false;
        }

        if (
            !this.safePath(this.terraformDir) ||
            !this.safePath(this.ansibleDir) ||
            !this.safePath(this.playbook) ||
            !this.safePath(this.inventory)
        ) {
            this.record("Security", "FAILED", "Path traversal detected.");
            return false;
        }

        const results = [
            this.validateGit(),
            this.validateTerraform(),
            this.validateAnsible()
        ];

        return results.every(Boolean);
    }

    report() {
        const passed = this.results.filter(
            result => result.status === "PASSED"
        ).length;

        return {
            repository: this.root,
            operating_system: os.platform(),
            overall_status:
                passed === this.results.length ? "PASSED" : "FAILED",
            summary: {
                total: this.results.length,
                passed,
                failed: this.results.length - passed
            },
            validations: this.results,
            execution_plan: this.steps
        };
    }
}

function parseArguments(args) {
    const options = {
        root: ".",
        terraformDir: "terraform",
        ansibleDir: "ansible",
        playbook: "site.yml",
        inventory: "inventory.ini",
        output: "infrastructure-report.json"
    };

    const mapping = {
        "--root": "root",
        "--terraform-dir": "terraformDir",
        "--ansible-dir": "ansibleDir",
        "--playbook": "playbook",
        "--inventory": "inventory",
        "--output": "output"
    };

    for (let i = 0; i < args.length; i++) {
        const key = mapping[args[i]];

        if (!key || !args[i + 1]) {
            throw new Error(`Invalid argument: ${args[i]}`);
        }

        options[key] = args[++i];
    }

    return options;
}

function main() {
    try {
        const options = parseArguments(process.argv.slice(2));

        for (const key of [
            "terraformDir",
            "ansibleDir",
            "playbook",
            "inventory"
        ]) {
            if (
                path.isAbsolute(options[key]) ||
                options[key].split(/[\\/]+/).includes("..")
            ) {
                throw new Error(`Unsafe path: ${options[key]}`);
            }
        }

        const validator = new InfrastructureValidator(options);

        validator.validate();

        const report = validator.report();

        console.log(JSON.stringify(report, null, 2));

        try {
            fs.writeFileSync(
                path.resolve(options.output),
                JSON.stringify(report, null, 2),
                { encoding: "utf8", flag: "w", mode: 0o600 }
            );
        } catch (error) {
            console.error("Report writing failed:", error.message);
            process.exitCode = 2;
            return;
        }

        console.log("Infrastructure report generated.");

        if (report.overall_status !== "PASSED") {
            process.exitCode = 1;
        }

    } catch (error) {
        console.error("Error:", error.message);
        process.exitCode = 2;
    }
}

main();
