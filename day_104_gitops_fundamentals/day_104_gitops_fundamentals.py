#!/usr/bin/env python3
"""
GitOps Fundamentals: Deployment Gate and Reconciliation Simulator.

Evaluates whether a declarative infrastructure change can be deployed
through a secure GitOps workflow.

Usage:
python gitops.py true true true true true 2 2 false
"""

import argparse
import json
import sys
from typing import Any


def parse_boolean(value: str) -> bool:
    """Parse a strict boolean value."""
    normalized = value.strip().lower()

    if normalized not in {"true", "false"}:
        raise argparse.ArgumentTypeError(
            f"Invalid boolean: {value}. Use true or false."
        )

    return normalized == "true"


def evaluate_gitops(
    manifest_valid: bool,
    tests_passed: bool,
    image_pinned: bool,
    protected_branch: bool,
    pr_merged: bool,
    approvals: int,
    required_approvals: int,
    drift_detected: bool,
) -> dict[str, Any]:
    """Evaluate GitOps deployment eligibility."""

    if approvals < 0 or required_approvals < 0:
        raise ValueError("Approval counts cannot be negative.")

    blockers = []

    checks = [
        (manifest_valid, "Infrastructure manifest validation failed."),
        (tests_passed, "Automated CI tests failed."),
        (image_pinned, "Container image must use an immutable version or digest."),
        (protected_branch, "Target branch must have branch protection enabled."),
        (pr_merged, "Pull request must be merged before deployment."),
        (
            approvals >= required_approvals,
            "Required pull request approvals have not been obtained.",
        ),
    ]

    for passed, message in checks:
        if not passed:
            blockers.append(message)

    if blockers:
        status = "BLOCKED"
        action = "NONE"
    elif drift_detected:
        status = "DRIFT_RECONCILIATION"
        action = "RECONCILE_DESIRED_STATE"
    else:
        status = "APPROVED_TO_DEPLOY"
        action = "SYNC_DESIRED_STATE"

    return {
        "workflow": "GitOps",
        "status": status,
        "action": action,
        "deployment_allowed": not blockers,
        "approvals": {
            "received": approvals,
            "required": required_approvals,
        },
        "drift_detected": drift_detected,
        "blockers": blockers,
    }


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Evaluate a GitOps deployment workflow."
    )

    parser.add_argument("manifest_valid", type=parse_boolean)
    parser.add_argument("tests_passed", type=parse_boolean)
    parser.add_argument("image_pinned", type=parse_boolean)
    parser.add_argument("protected_branch", type=parse_boolean)
    parser.add_argument("pr_merged", type=parse_boolean)
    parser.add_argument("approvals", type=int)
    parser.add_argument("required_approvals", type=int)
    parser.add_argument("drift_detected", type=parse_boolean)

    try:
        args = parser.parse_args()

        result = evaluate_gitops(
            args.manifest_valid,
            args.tests_passed,
            args.image_pinned,
            args.protected_branch,
            args.pr_merged,
            args.approvals,
            args.required_approvals,
            args.drift_detected,
        )

        print(json.dumps(result, indent=4))
        return 0

    except ValueError as exc:
        print(json.dumps({"error": str(exc)}), file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
