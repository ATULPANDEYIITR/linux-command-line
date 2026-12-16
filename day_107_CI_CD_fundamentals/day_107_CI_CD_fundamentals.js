"use strict";

/**
 * CI/CD Fundamentals: Pipeline Simulator
 *
 * Demonstrates continuous integration, automated builds,
 * testing, artifact packaging, deployment gates and reporting.
 *
 * Compatible with Node.js 18+.
 */

const crypto = require("node:crypto");

const Status = Object.freeze({
    PENDING: "PENDING",
    RUNNING: "RUNNING",
    SUCCESS: "SUCCESS",
    FAILED: "FAILED",
    SKIPPED: "SKIPPED"
});

class PipelineError extends Error {
    constructor(message) {
        super(message);
        this.name = "PipelineError";
    }
}

class CICDPipeline {
    constructor({
        commit = "a1b2c3d4e5f6",
        branch = "main",
        buildSuccess = true,
        testsSuccess = true,
        deployRequested = true
    } = {}) {
        if (
            typeof commit !== "string" ||
            !/^[a-fA-F0-9]{7,40}$/.test(commit)
        ) {
            throw new PipelineError(
                "Commit must contain 7-40 hexadecimal characters."
            );
        }

        if (
            typeof branch !== "string" ||
            !/^[a-zA-Z0-9._/-]{1,100}$/.test(branch)
        ) {
            throw new PipelineError("Invalid branch name.");
        }

        for (const [name, value] of Object.entries({
            buildSuccess,
            testsSuccess,
            deployRequested
        })) {
            if (typeof value !== "boolean") {
                throw new PipelineError(`${name} must be boolean.`);
            }
        }

        this.commit = commit.toLowerCase();
        this.branch = branch;
        this.buildSuccess = buildSuccess;
        this.testsSuccess = testsSuccess;
        this.deployRequested = deployRequested;

        this.result = {
            pipelineId: crypto.randomUUID(),
            commit: this.commit,
            branch: this.branch,
            status: Status.PENDING,
            artifact: null,
            stages: [
                "checkout",
                "build",
                "test",
                "package",
                "deploy"
            ].map(name => ({
                name,
                status: Status.PENDING,
                message: ""
            })),
            startedAt: null,
            completedAt: null
        };
    }

    executeStage(stage, success, message) {
        stage.status = Status.RUNNING;

        console.log(`[INFO] Running stage: ${stage.name}`);

        if (!success) {
            stage.status = Status.FAILED;
            stage.message = message;
            console.error(`[ERROR] ${message}`);
            return false;
        }

        stage.status = Status.SUCCESS;
        stage.message = message;

        console.log(`[SUCCESS] ${stage.name}`);
        return true;
    }

    skipRemaining(index, reason) {
        for (const stage of this.result.stages.slice(index)) {
            if (stage.status === Status.PENDING) {
                stage.status = Status.SKIPPED;
                stage.message = reason;
            }
        }
    }

    finish(status) {
        this.result.status = status;
        this.result.completedAt = new Date().toISOString();
        return this.result;
    }

    run() {
        this.result.status = Status.RUNNING;
        this.result.startedAt = new Date().toISOString();

        const stages = this.result.stages;

        try {
            if (!this.executeStage(
                stages[0],
                true,
                `Checked out ${this.commit}`
            )) {
                this.skipRemaining(1, "Checkout failure.");
                return this.finish(Status.FAILED);
            }

            if (!this.executeStage(
                stages[1],
                this.buildSuccess,
                this.buildSuccess
                    ? "Application compiled successfully."
                    : "Build command failed."
            )) {
                this.skipRemaining(2, "Build failure.");
                return this.finish(Status.FAILED);
            }

            if (!this.executeStage(
                stages[2],
                this.testsSuccess,
                this.testsSuccess
                    ? "All automated tests passed."
                    : "Automated tests failed."
            )) {
                this.skipRemaining(3, "Test failure.");
                return this.finish(Status.FAILED);
            }

            const artifact =
                `application-${this.commit.slice(0, 12)}.tar.gz`;

            if (!this.executeStage(
                stages[3],
                true,
                `Created artifact ${artifact}`
            )) {
                this.skipRemaining(4, "Packaging failure.");
                return this.finish(Status.FAILED);
            }

            this.result.artifact = artifact;

            if (!this.deployRequested) {
                stages[4].status = Status.SKIPPED;
                stages[4].message = "Deployment not requested.";
                return this.finish(Status.SUCCESS);
            }

            if (this.branch !== "main") {
                stages[4].status = Status.SKIPPED;
                stages[4].message =
                    "Deployment restricted to the main branch.";
                return this.finish(Status.SUCCESS);
            }

            if (!this.executeStage(
                stages[4],
                true,
                `Successfully deployed ${artifact}`
            )) {
                return this.finish(Status.FAILED);
            }

            return this.finish(Status.SUCCESS);

        } catch (error) {
            console.error("[ERROR] Unexpected pipeline failure:", error);

            this.skipRemaining(
                0,
                "Pipeline terminated unexpectedly."
            );

            return this.finish(Status.FAILED);
        }
    }
}

function parseArguments(args) {
    const options = {
        commit: "a1b2c3d4e5f6",
        branch: "main",
        buildSuccess: true,
        testsSuccess: true,
        deployRequested: true,
        json: false
    };

    for (let i = 0; i < args.length; i++) {
        const argument = args[i];

        switch (argument) {
            case "--commit":
                options.commit = args[++i];
                if (!options.commit) {
                    throw new PipelineError("Missing commit value.");
                }
                break;

            case "--branch":
                options.branch = args[++i];
                if (!options.branch) {
                    throw new PipelineError("Missing branch value.");
                }
                break;

            case "--build-fail":
                options.buildSuccess = false;
                break;

            case "--test-fail":
                options.testsSuccess = false;
                break;

            case "--no-deploy":
                options.deployRequested = false;
                break;

            case "--json":
                options.json = true;
                break;

            case "--help":
                console.log(
                    "Usage: node cicd.js [--commit HASH] " +
                    "[--branch NAME] [--build-fail] " +
                    "[--test-fail] [--no-deploy] [--json]"
                );
                process.exit(0);
                break;

            default:
                throw new PipelineError(`Unknown argument: ${argument}`);
        }
    }

    return options;
}

function main() {
    try {
        const options = parseArguments(process.argv.slice(2));

        const pipeline = new CICDPipeline(options);
        const result = pipeline.run();

        if (options.json) {
            console.log(JSON.stringify(result, null, 2));
        } else {
            console.log("\n========== CI/CD PIPELINE REPORT ==========");
            console.log(`Pipeline ID: ${result.pipelineId}`);
            console.log(`Commit:      ${result.commit}`);
            console.log(`Branch:      ${result.branch}`);
            console.log(`Status:      ${result.status}`);
            console.log(`Artifact:    ${result.artifact || "Not generated"}`);

            console.log("\nStage Results:");

            for (const stage of result.stages) {
                console.log(
                    `${stage.name.padEnd(12)} ` +
                    `${stage.status.padEnd(10)} ${stage.message}`
                );
            }

            console.log(`\nStarted:   ${result.startedAt}`);
            console.log(`Completed: ${result.completedAt}`);
        }

        process.exitCode =
            result.status === Status.SUCCESS ? 0 : 1;

    } catch (error) {
        console.error(`[ERROR] ${error.message}`);
        process.exitCode = 2;
    }
}

if (require.main === module) {
    main();
}

module.exports = {
    CICDPipeline,
    PipelineError,
    Status
};
