#!/usr/bin/env node
"use strict";

/*
 * GitOps Fundamentals: Deployment Gate and Reconciliation Simulator.
 *
 * Usage:
 * node gitops.js true true true true true 2 2 false
 */

function parseBoolean(value, fieldName) {
    const normalized = value.toLowerCase();

    if (normalized !== "true" && normalized !== "false") {
        throw new Error(
            `${fieldName} must be either true or false.`
        );
    }

    return normalized === "true";
}

function parseNonNegativeInteger(value, fieldName) {
    if (!/^\d+$/.test(value)) {
        throw new Error(
            `${fieldName} must be a non-negative integer.`
        );
    }

    const parsed = Number(value);

    if (!Number.isSafeInteger(parsed)) {
        throw new Error(
            `${fieldName} exceeds the supported integer range.`
        );
    }

    return parsed;
}

function evaluateGitOps(input) {
    const {
        manifestValid,
        testsPassed,
        imagePinned,
        protectedBranch,
        prMerged,
        approvals,
        requiredApprovals,
        driftDetected
    } = input;

    if (approvals < 0 || requiredApprovals < 0) {
        throw new Error("Approval counts cannot be negative.");
    }

    const checks = [
        [
            manifestValid,
            "Infrastructure manifest validation failed."
        ],
        [
            testsPassed,
            "Automated CI tests failed."
        ],
        [
            imagePinned,
            "Container image must use an immutable version or digest."
        ],
        [
            protectedBranch,
            "Target branch must have branch protection enabled."
        ],
        [
            prMerged,
            "Pull request must be merged before deployment."
        ],
        [
            approvals >= requiredApprovals,
            "Required pull request approvals have not been obtained."
        ]
    ];

    const blockers = checks
        .filter(([passed]) => !passed)
        .map(([, message]) => message);

    let status;
    let action;

    if (blockers.length > 0) {
        status = "BLOCKED";
        action = "NONE";
    } else if (driftDetected) {
        status = "DRIFT_RECONCILIATION";
        action = "RECONCILE_DESIRED_STATE";
    } else {
        status = "APPROVED_TO_DEPLOY";
        action = "SYNC_DESIRED_STATE";
    }

    return {
        workflow: "GitOps",
        status,
        action,
        deployment_allowed: blockers.length === 0,
        approvals: {
            received: approvals,
            required: requiredApprovals
        },
        drift_detected: driftDetected,
        blockers
    };
}

function main() {
    try {
        const args = process.argv.slice(2);

        if (args.length !== 8) {
            throw new Error(
                "Expected 8 arguments: " +
                "manifest_valid tests_passed image_pinned " +
                "protected_branch pr_merged approvals " +
                "required_approvals drift_detected"
            );
        }

        const input = {
            manifestValid: parseBoolean(args[0], "manifest_valid"),
            testsPassed: parseBoolean(args[1], "tests_passed"),
            imagePinned: parseBoolean(args[2], "image_pinned"),
            protectedBranch: parseBoolean(args[3], "protected_branch"),
            prMerged: parseBoolean(args[4], "pr_merged"),
            approvals: parseNonNegativeInteger(args[5], "approvals"),
            requiredApprovals: parseNonNegativeInteger(
                args[6],
                "required_approvals"
            ),
            driftDetected: parseBoolean(args[7], "drift_detected")
        };

        const result = evaluateGitOps(input);

        process.stdout.write(
            JSON.stringify(result, null, 4) + "\n"
        );

    } catch (error) {
        process.stderr.write(
            JSON.stringify({ error: error.message }) + "\n"
        );
        process.exitCode = 2;
    }
}

if (require.main === module) {
    main();
}

module.exports = { evaluateGitOps };
