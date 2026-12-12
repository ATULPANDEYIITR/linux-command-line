#!/usr/bin/env python3
"""
Infrastructure Testing and Security Policy Scanner

Validates infrastructure resource configurations against security,
compliance, and operational policies.

Input format:
resource_id|resource_type|public|encrypted|logging|version_pinned|backup|environment

Run:
python infrastructure_testing.py
python infrastructure_testing.py infrastructure.txt
"""

from __future__ import annotations

import argparse
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import List, Set


VALID_TYPES = {"storage", "database", "compute", "container", "network"}
VALID_ENVIRONMENTS = {"dev", "test", "staging", "prod"}
VALID_BOOLEAN_VALUES = {"true", "false"}

MAX_FILE_SIZE = 5 * 1024 * 1024
MAX_LINE_LENGTH = 4096
MAX_RESOURCES = 10000


@dataclass(frozen=True)
class Resource:
    resource_id: str
    resource_type: str
    public: bool
    encrypted: bool
    logging: bool
    version_pinned: bool
    backup: bool
    environment: str


@dataclass
class ScanResult:
    resource_id: str
    violations: List[str]


class InfrastructureScanner:
    def __init__(self) -> None:
        self.resources: List[Resource] = []
        self.violations: List[ScanResult] = []
        self.errors: List[str] = []

    @staticmethod
    def parse_boolean(value: str, field: str) -> bool:
        normalized = value.strip().lower()

        if normalized not in VALID_BOOLEAN_VALUES:
            raise ValueError(f"Invalid boolean value for {field}")

        return normalized == "true"

    @staticmethod
    def validate_identifier(value: str) -> str:
        value = value.strip()

        if not value or len(value) > 100:
            raise ValueError("Resource ID must contain 1-100 characters")

        if not all(c.isalnum() or c in "-_." for c in value):
            raise ValueError("Resource ID contains invalid characters")

        return value

    def parse_resource(self, line: str, line_number: int) -> Resource:
        fields = line.split("|")

        if len(fields) != 8:
            raise ValueError(
                f"Line {line_number}: Expected exactly 8 pipe-separated fields"
            )

        resource_id = self.validate_identifier(fields[0])

        resource_type = fields[1].strip().lower()

        if resource_type not in VALID_TYPES:
            raise ValueError(
                f"Line {line_number}: Unsupported resource type"
            )

        environment = fields[7].strip().lower()

        if environment not in VALID_ENVIRONMENTS:
            raise ValueError(
                f"Line {line_number}: Invalid environment"
            )

        return Resource(
            resource_id=resource_id,
            resource_type=resource_type,
            public=self.parse_boolean(fields[2], "public"),
            encrypted=self.parse_boolean(fields[3], "encrypted"),
            logging=self.parse_boolean(fields[4], "logging"),
            version_pinned=self.parse_boolean(fields[5], "version_pinned"),
            backup=self.parse_boolean(fields[6], "backup"),
            environment=environment,
        )

    @staticmethod
    def check_policies(resource: Resource) -> List[str]:
        violations = []

        if resource.public:
            violations.append(
                "SEC001: Public internet exposure is prohibited"
            )

        if resource.resource_type in {"storage", "database"}:
            if not resource.encrypted:
                violations.append(
                    "SEC002: Encryption at rest is required"
                )

            if not resource.backup:
                violations.append(
                    "OPS001: Backup configuration is required"
                )

        if not resource.logging:
            violations.append(
                "SEC003: Audit logging must be enabled"
            )

        if resource.resource_type in {"compute", "container"}:
            if not resource.version_pinned:
                violations.append(
                    "SEC004: Infrastructure versions must be pinned"
                )

        return violations

    def scan(self, lines: List[str]) -> None:
        seen_ids: Set[str] = set()

        for line_number, original_line in enumerate(lines, start=1):
            line = original_line.strip()

            if not line or line.startswith("#"):
                continue

            if len(line) > MAX_LINE_LENGTH:
                self.errors.append(
                    f"Line {line_number}: Maximum line length exceeded"
                )
                continue

            if len(self.resources) >= MAX_RESOURCES:
                self.errors.append("Maximum resource limit exceeded")
                break

            try:
                resource = self.parse_resource(line, line_number)

                if resource.resource_id in seen_ids:
                    raise ValueError("Duplicate resource ID")

                seen_ids.add(resource.resource_id)
                self.resources.append(resource)

                violations = self.check_policies(resource)

                if violations:
                    self.violations.append(
                        ScanResult(resource.resource_id, violations)
                    )

            except ValueError as exc:
                self.errors.append(str(exc))

    def report(self) -> int:
        print("\n========== INFRASTRUCTURE SECURITY SCAN ==========")

        print(f"Resources scanned : {len(self.resources)}")
        print(f"Policy violations : {sum(len(x.violations) for x in self.violations)}")
        print(f"Input errors      : {len(self.errors)}")

        if self.violations:
            print("\nPOLICY VIOLATIONS")

            for result in self.violations:
                print(f"\nResource: {result.resource_id}")

                for violation in result.violations:
                    print(f"  [FAIL] {violation}")

        if self.errors:
            print("\nINPUT VALIDATION ERRORS")

            for error in self.errors:
                print(f"  [ERROR] {error}")

        failed = bool(self.violations or self.errors)

        print("\nFINAL STATUS:", "FAILED" if failed else "PASSED")

        return 1 if failed else 0


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Infrastructure security and policy testing"
    )

    parser.add_argument(
        "file",
        nargs="?",
        help="Infrastructure configuration file"
    )

    args = parser.parse_args()

    try:
        if args.file:
            path = Path(args.file)

            if not path.is_file():
                print("Error: Input file does not exist", file=sys.stderr)
                return 2

            if path.stat().st_size > MAX_FILE_SIZE:
                print("Error: Input file exceeds 5 MB", file=sys.stderr)
                return 2

            content = path.read_text(encoding="utf-8")
            lines = content.splitlines()

        else:
            lines = sys.stdin.read(MAX_FILE_SIZE + 1).splitlines()

            if sum(len(line) + 1 for line in lines) > MAX_FILE_SIZE:
                print("Error: Input exceeds 5 MB", file=sys.stderr)
                return 2

        scanner = InfrastructureScanner()
        scanner.scan(lines)

        if not scanner.resources and not scanner.errors:
            print("Error: No infrastructure resources supplied")
            return 2

        return scanner.report()

    except (OSError, UnicodeError) as exc:
        print(f"File processing error: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
