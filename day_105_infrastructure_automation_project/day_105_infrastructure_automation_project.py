#!/usr/bin/env python3
"""
Infrastructure Automation Preflight Validator
Terraform + Ansible + Git

Python 3 implementation.
Validates infrastructure repository structure and generates
a safe, ordered automation execution plan.
"""

from __future__ import annotations

import argparse
import json
import logging
import re
import shutil
import sys
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import List


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s"
)

LOGGER = logging.getLogger("infrastructure-automation")


@dataclass
class ValidationResult:
    component: str
    status: str
    message: str


@dataclass
class PipelineStep:
    number: int
    component: str
    command: List[str]
    description: str


class InfrastructureValidator:

    def __init__(
        self,
        root: Path,
        terraform_dir: str,
        ansible_dir: str,
        playbook: str,
        inventory: str
    ):
        self.root = root.resolve()
        self.terraform_dir = self.root / terraform_dir
        self.ansible_dir = self.root / ansible_dir
        self.playbook = self.ansible_dir / playbook
        self.inventory = self.ansible_dir / inventory
        self.results: List[ValidationResult] = []
        self.steps: List[PipelineStep] = []

    def record(self, component: str, status: str, message: str):
        self.results.append(
            ValidationResult(component, status, message)
        )

    def validate_git(self):
        git_path = self.root / ".git"

        if not git_path.exists():
            self.record("Git", "FAILED", "Git repository not found.")
            return False

        executable = shutil.which("git")

        if not executable:
            self.record("Git", "FAILED", "Git executable not found.")
            return False

        self.record("Git", "PASSED", "Git repository detected.")

        self.steps.append(
            PipelineStep(
                1,
                "Git",
                ["git", "-C", str(self.root), "status", "--short"],
                "Inspect repository changes."
            )
        )

        return True

    def validate_terraform(self):
        if not self.terraform_dir.is_dir():
            self.record(
                "Terraform", "FAILED",
                "Terraform directory does not exist."
            )
            return False

        files = list(self.terraform_dir.rglob("*.tf"))

        if not files:
            self.record(
                "Terraform", "FAILED",
                "No Terraform configuration files found."
            )
            return False

        if not shutil.which("terraform"):
            self.record(
                "Terraform", "FAILED",
                "Terraform executable not found."
            )
            return False

        self.record(
            "Terraform", "PASSED",
            f"Found {len(files)} Terraform configuration files."
        )

        commands = [
            (
                ["terraform", "-chdir=" + str(self.terraform_dir),
                 "fmt", "-check", "-recursive"],
                "Check Terraform formatting."
            ),
            (
                ["terraform", "-chdir=" + str(self.terraform_dir),
                 "init", "-backend=false", "-input=false"],
                "Initialize Terraform without configuring a remote backend."
            ),
            (
                ["terraform", "-chdir=" + str(self.terraform_dir),
                 "validate"],
                "Validate Terraform configuration."
            ),
            (
                ["terraform", "-chdir=" + str(self.terraform_dir),
                 "plan", "-input=false", "-lock-timeout=30s"],
                "Generate infrastructure execution plan."
            )
        ]

        for command, description in commands:
            self.steps.append(
                PipelineStep(
                    len(self.steps) + 1,
                    "Terraform",
                    command,
                    description
                )
            )

        return True

    def validate_ansible(self):
        if not self.ansible_dir.is_dir():
            self.record(
                "Ansible", "FAILED",
                "Ansible directory does not exist."
            )
            return False

        if not self.playbook.is_file():
            self.record(
                "Ansible", "FAILED",
                "Ansible playbook not found."
            )
            return False

        if not self.inventory.is_file():
            self.record(
                "Ansible", "FAILED",
                "Ansible inventory not found."
            )
            return False

        if not shutil.which("ansible-playbook"):
            self.record(
                "Ansible", "FAILED",
                "Ansible executable not found."
            )
            return False

        self.record(
            "Ansible", "PASSED",
            "Playbook and inventory detected."
        )

        self.steps.append(
            PipelineStep(
                len(self.steps) + 1,
                "Ansible",
                [
                    "ansible-playbook",
                    "-i", str(self.inventory),
                    str(self.playbook),
                    "--syntax-check"
                ],
                "Validate Ansible playbook syntax."
            )
        )

        return True

    def validate(self):
        if not self.root.is_dir():
            self.record("Repository", "FAILED", "Invalid repository path.")
            return False

        git_ok = self.validate_git()
        terraform_ok = self.validate_terraform()
        ansible_ok = self.validate_ansible()

        return git_ok and terraform_ok and ansible_ok

    def generate_plan(self):
        return [asdict(step) for step in self.steps]

    def generate_report(self):
        passed = sum(
            result.status == "PASSED"
            for result in self.results
        )

        failed = len(self.results) - passed

        return {
            "repository": str(self.root),
            "overall_status": "PASSED" if failed == 0 else "FAILED",
            "summary": {
                "total": len(self.results),
                "passed": passed,
                "failed": failed
            },
            "validations": [
                asdict(result) for result in self.results
            ],
            "execution_plan": self.generate_plan()
        }


def main():
    parser = argparse.ArgumentParser(
        description="Terraform, Ansible and Git infrastructure validator."
    )

    parser.add_argument(
        "--root",
        default=".",
        help="Infrastructure repository root."
    )

    parser.add_argument(
        "--terraform-dir",
        default="terraform"
    )

    parser.add_argument(
        "--ansible-dir",
        default="ansible"
    )

    parser.add_argument(
        "--playbook",
        default="site.yml"
    )

    parser.add_argument(
        "--inventory",
        default="inventory.ini"
    )

    parser.add_argument(
        "--output",
        default="infrastructure-report.json"
    )

    args = parser.parse_args()

    # Prevent path traversal outside the repository.
    for value in (
        args.terraform_dir,
        args.ansible_dir,
        args.playbook,
        args.inventory
    ):
        if Path(value).is_absolute() or ".." in Path(value).parts:
            parser.error("Absolute paths and parent-directory traversal are forbidden.")

    validator = InfrastructureValidator(
        Path(args.root),
        args.terraform_dir,
        args.ansible_dir,
        args.playbook,
        args.inventory
    )

    validator.validate()
    report = validator.generate_report()

    print(json.dumps(report, indent=4))

    try:
        output = Path(args.output).resolve()
        output.write_text(
            json.dumps(report, indent=4),
            encoding="utf-8"
        )
        LOGGER.info("Report saved to %s", output)
    except OSError as exc:
        LOGGER.error("Could not save report: %s", exc)
        sys.exit(2)

    sys.exit(0 if report["overall_status"] == "PASSED" else 1)


if __name__ == "__main__":
    main()
