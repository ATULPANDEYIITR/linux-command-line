#!/usr/bin/env python3
"""
CI/CD Fundamentals: Continuous Integration and Continuous Delivery Simulator.

Demonstrates:
- Pipeline execution
- Build automation
- Automated testing
- Artifact creation
- Deployment gates
- Failure handling
- Pipeline execution reporting

Compatible with Python 3.9+.
"""

from __future__ import annotations

import argparse
import json
import logging
import re
import sys
import uuid
from dataclasses import asdict, dataclass, field
from datetime import datetime, timezone
from enum import Enum
from typing import Optional


logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s | %(levelname)s | %(message)s",
    datefmt="%H:%M:%S",
)

logger = logging.getLogger("cicd")


class PipelineStatus(str, Enum):
    PENDING = "PENDING"
    RUNNING = "RUNNING"
    SUCCESS = "SUCCESS"
    FAILED = "FAILED"
    SKIPPED = "SKIPPED"


@dataclass
class Stage:
    name: str
    status: PipelineStatus = PipelineStatus.PENDING
    message: str = ""


@dataclass
class PipelineResult:
    pipeline_id: str
    commit: str
    branch: str
    status: PipelineStatus
    artifact: Optional[str]
    stages: list[Stage] = field(default_factory=list)
    started_at: str = ""
    completed_at: str = ""

    def to_dict(self):
        return {
            "pipeline_id": self.pipeline_id,
            "commit": self.commit,
            "branch": self.branch,
            "status": self.status.value,
            "artifact": self.artifact,
            "stages": [
                {
                    "name": stage.name,
                    "status": stage.status.value,
                    "message": stage.message,
                }
                for stage in self.stages
            ],
            "started_at": self.started_at,
            "completed_at": self.completed_at,
        }


class CICDPipeline:
    def __init__(
        self,
        commit: str,
        branch: str,
        build_success: bool = True,
        tests_success: bool = True,
        deploy_requested: bool = True,
    ):
        if not re.fullmatch(r"[a-fA-F0-9]{7,40}", commit):
            raise ValueError("Commit must be a hexadecimal identifier of 7-40 characters.")

        if not re.fullmatch(r"[a-zA-Z0-9._/-]{1,100}", branch):
            raise ValueError("Invalid branch name.")

        self.commit = commit.lower()
        self.branch = branch
        self.build_success = build_success
        self.tests_success = tests_success
        self.deploy_requested = deploy_requested

        self.result = PipelineResult(
            pipeline_id=str(uuid.uuid4()),
            commit=self.commit,
            branch=self.branch,
            status=PipelineStatus.PENDING,
            artifact=None,
        )

        self.result.stages = [
            Stage("checkout"),
            Stage("build"),
            Stage("test"),
            Stage("package"),
            Stage("deploy"),
        ]

    def execute_stage(self, stage: Stage, success: bool, message: str):
        stage.status = PipelineStatus.RUNNING
        logger.info("Executing stage: %s", stage.name)

        if success:
            stage.status = PipelineStatus.SUCCESS
            stage.message = message
            logger.info("%s completed successfully.", stage.name)
            return True

        stage.status = PipelineStatus.FAILED
        stage.message = message
        logger.error("%s failed: %s", stage.name, message)
        return False

    def skip_remaining(self, start_index: int, reason: str):
        for stage in self.result.stages[start_index:]:
            if stage.status == PipelineStatus.PENDING:
                stage.status = PipelineStatus.SKIPPED
                stage.message = reason

    def run(self) -> PipelineResult:
        self.result.status = PipelineStatus.RUNNING
        self.result.started_at = datetime.now(timezone.utc).isoformat()

        try:
            stages = self.result.stages

            if not self.execute_stage(
                stages[0], True, f"Checked out commit {self.commit}"
            ):
                self.skip_remaining(1, "Checkout failed.")
                self.result.status = PipelineStatus.FAILED
                return self.finish()

            if not self.execute_stage(
                stages[1],
                self.build_success,
                "Application build completed."
                if self.build_success else "Build command returned an error.",
            ):
                self.skip_remaining(2, "Build failure.")
                self.result.status = PipelineStatus.FAILED
                return self.finish()

            if not self.execute_stage(
                stages[2],
                self.tests_success,
                "All automated tests passed."
                if self.tests_success else "One or more automated tests failed.",
            ):
                self.skip_remaining(3, "Test failure.")
                self.result.status = PipelineStatus.FAILED
                return self.finish()

            artifact = f"application-{self.commit[:12]}.tar.gz"

            if not self.execute_stage(
                stages[3], True, f"Created artifact: {artifact}"
            ):
                self.skip_remaining(4, "Packaging failure.")
                self.result.status = PipelineStatus.FAILED
                return self.finish()

            self.result.artifact = artifact

            if not self.deploy_requested:
                stages[4].status = PipelineStatus.SKIPPED
                stages[4].message = "Deployment was not requested."
                self.result.status = PipelineStatus.SUCCESS
                return self.finish()

            if self.branch != "main":
                stages[4].status = PipelineStatus.SKIPPED
                stages[4].message = "Deployment restricted to the main branch."
                self.result.status = PipelineStatus.SUCCESS
                return self.finish()

            if not self.execute_stage(
                stages[4], True, f"Deployed {artifact} successfully."
            ):
                self.result.status = PipelineStatus.FAILED
                return self.finish()

            self.result.status = PipelineStatus.SUCCESS

        except Exception:
            logger.exception("Unexpected pipeline error.")
            self.result.status = PipelineStatus.FAILED
            for stage in self.result.stages:
                if stage.status == PipelineStatus.PENDING:
                    stage.status = PipelineStatus.SKIPPED
                    stage.message = "Pipeline terminated unexpectedly."

        return self.finish()

    def finish(self):
        self.result.completed_at = datetime.now(timezone.utc).isoformat()
        return self.result


def main():
    parser = argparse.ArgumentParser(
        description="CI/CD Pipeline Fundamentals Simulator"
    )

    parser.add_argument(
        "--commit",
        default="a1b2c3d4e5f6",
        help="Hexadecimal commit identifier.",
    )

    parser.add_argument(
        "--branch",
        default="main",
        help="Source branch.",
    )

    parser.add_argument(
        "--build-fail",
        action="store_true",
        help="Simulate a build failure.",
    )

    parser.add_argument(
        "--test-fail",
        action="store_true",
        help="Simulate automated test failure.",
    )

    parser.add_argument(
        "--no-deploy",
        action="store_true",
        help="Run CI without deployment.",
    )

    parser.add_argument(
        "--json",
        action="store_true",
        help="Print machine-readable JSON.",
    )

    args = parser.parse_args()

    try:
        pipeline = CICDPipeline(
            commit=args.commit,
            branch=args.branch,
            build_success=not args.build_fail,
            tests_success=not args.test_fail,
            deploy_requested=not args.no_deploy,
        )

        result = pipeline.run()

        if args.json:
            print(json.dumps(result.to_dict(), indent=2))
        else:
            print("\n========== CI/CD PIPELINE REPORT ==========")
            print(f"Pipeline ID : {result.pipeline_id}")
            print(f"Commit      : {result.commit}")
            print(f"Branch      : {result.branch}")
            print(f"Status      : {result.status.value}")
            print(f"Artifact    : {result.artifact or 'Not generated'}")

            print("\nStage Results:")
            for stage in result.stages:
                print(
                    f"{stage.name.upper():12} "
                    f"{stage.status.value:10} "
                    f"{stage.message}"
                )

            print(f"\nStarted     : {result.started_at}")
            print(f"Completed   : {result.completed_at}")

        sys.exit(
            0 if result.status == PipelineStatus.SUCCESS else 1
        )

    except ValueError as error:
        logger.error("Input validation error: %s", error)
        sys.exit(2)


if __name__ == "__main__":
    main()
