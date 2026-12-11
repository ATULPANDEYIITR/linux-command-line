#!/usr/bin/env python3
"""
Ansible Automation Learning Lab
Demonstrates inventories, groups, variables, playbooks, roles, templates,
handlers, task execution, idempotency, check mode, tags, and execution reports.

Runtime: Python 3.10+
Dependencies: Python standard library only.
"""

from __future__ import annotations

import argparse
import json
import logging
import re
import sys
from dataclasses import dataclass, field
from enum import Enum
from pathlib import Path
from typing import Any, Callable


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s"
)
logger = logging.getLogger("ansible-lab")


class AutomationError(Exception):
    """Base exception for automation failures."""


class ValidationError(AutomationError):
    """Invalid inventory, variable, or task definition."""


class ExecutionError(AutomationError):
    """Task execution failure."""


class TaskStatus(str, Enum):
    OK = "ok"
    CHANGED = "changed"
    FAILED = "failed"
    SKIPPED = "skipped"


@dataclass
class Host:
    name: str
    address: str
    groups: set[str] = field(default_factory=set)
    variables: dict[str, Any] = field(default_factory=dict)
    state: dict[str, Any] = field(default_factory=dict)
    reachable: bool = True

    def __post_init__(self):
        if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9._-]{0,252}", self.name):
            raise ValidationError(f"Invalid hostname: {self.name}")
        if not self.address.strip():
            raise ValidationError("Host address cannot be empty")


@dataclass
class TaskResult:
    host: str
    task: str
    status: TaskStatus
    message: str


@dataclass
class Task:
    name: str
    action: str
    parameters: dict[str, Any] = field(default_factory=dict)
    tags: set[str] = field(default_factory=set)
    notify: list[str] = field(default_factory=list)
    when: Callable[[Host], bool] | None = None
    failed_when: Callable[[Host], bool] | None = None


@dataclass
class Play:
    name: str
    hosts: list[str]
    tasks: list[Task]
    variables: dict[str, Any] = field(default_factory=dict)
    handlers: dict[str, Task] = field(default_factory=dict)
    serial: int = 0


class Inventory:
    """Manages hosts, groups, and host/group variables."""

    def __init__(self):
        self.hosts: dict[str, Host] = {}
        self.group_variables: dict[str, dict[str, Any]] = {}

    def add_host(self, host: Host):
        if host.name in self.hosts:
            raise ValidationError(f"Duplicate host: {host.name}")
        self.hosts[host.name] = host

    def set_group_variables(self, group: str, variables: dict[str, Any]):
        if not group:
            raise ValidationError("Group name cannot be empty")
        self.group_variables[group] = dict(variables)

    def select(self, pattern: str) -> list[Host]:
        if pattern == "all":
            return list(self.hosts.values())

        selected = [
            host for host in self.hosts.values()
            if pattern in host.groups or host.name == pattern
        ]

        if not selected:
            raise ValidationError(f"Inventory pattern matched no hosts: {pattern}")

        return selected

    def effective_variables(
        self,
        host: Host,
        play_variables: dict[str, Any]
    ) -> dict[str, Any]:
        result = {}

        for group in sorted(host.groups):
            result.update(self.group_variables.get(group, {}))

        result.update(host.variables)
        result.update(play_variables)
        return result


class TemplateRenderer:
    """Small, restricted variable substitution engine."""

    VARIABLE_PATTERN = re.compile(r"{{\s*([a-zA-Z_][a-zA-Z0-9_]*)\s*}}")

    @classmethod
    def render(cls, template: str, variables: dict[str, Any]) -> str:
        def replace(match):
            key = match.group(1)
            if key not in variables:
                raise ValidationError(f"Undefined template variable: {key}")
            value = variables[key]
            if isinstance(value, (dict, list)):
                raise ValidationError(f"Unsupported template value: {key}")
            return str(value)

        return cls.VARIABLE_PATTERN.sub(replace, template)


class AutomationEngine:
    """
    Simulates a subset of Ansible task behavior.

    State changes are applied only when necessary.
    Check mode calculates intended changes without modifying host state.
    """

    def __init__(
        self,
        inventory: Inventory,
        check_mode: bool = False,
        selected_tags: set[str] | None = None,
    ):
        self.inventory = inventory
        self.check_mode = check_mode
        self.selected_tags = selected_tags or set()
        self.results: list[TaskResult] = []
        self.pending_handlers: dict[str, dict[str, Task]] = {}

    def record(self, host, task, status, message):
        self.results.append(
            TaskResult(host.name, task.name, status, message)
        )

    def run_task(
        self,
        host: Host,
        task: Task,
        variables: dict[str, Any]
    ) -> TaskResult:
        if self.selected_tags and not (
            task.tags & self.selected_tags or "always" in task.tags
        ):
            result = TaskResult(
                host.name, task.name, TaskStatus.SKIPPED, "Tag not selected"
            )
            self.results.append(result)
            return result

        if task.when and not task.when(host):
            result = TaskResult(
                host.name, task.name, TaskStatus.SKIPPED, "Condition not met"
            )
            self.results.append(result)
            return result

        if not host.reachable:
            result = TaskResult(
                host.name, task.name, TaskStatus.FAILED, "Host unreachable"
            )
            self.results.append(result)
            return result

        try:
            status, message = self.execute_action(
                host, task, variables
            )

            if task.failed_when and task.failed_when(host):
                status = TaskStatus.FAILED
                message = "Custom failure condition matched"

            result = TaskResult(
                host.name, task.name, status, message
            )
            self.results.append(result)

            if status == TaskStatus.CHANGED:
                self.pending_handlers.setdefault(host.name, {})
                for handler_name in task.notify:
                    self.pending_handlers[host.name][handler_name] = task

            return result

        except (ValidationError, ExecutionError, ValueError, TypeError) as exc:
            result = TaskResult(
                host.name, task.name, TaskStatus.FAILED, str(exc)
            )
            self.results.append(result)
            return result

    def execute_action(
        self,
        host: Host,
        task: Task,
        variables: dict[str, Any]
    ) -> tuple[TaskStatus, str]:
        action = task.action
        params = task.parameters

        if action == "package":
            name = params.get("name")
            state = params.get("state", "present")

            if not isinstance(name, str) or not name:
                raise ValidationError("Package name is required")

            if state not in {"present", "absent"}:
                raise ValidationError("Invalid package state")

            packages = host.state.setdefault("packages", set())
            exists = name in packages
            should_exist = state == "present"

            if exists == should_exist:
                return TaskStatus.OK, f"Package {name} already correct"

            if not self.check_mode:
                if should_exist:
                    packages.add(name)
                else:
                    packages.discard(name)

            return TaskStatus.CHANGED, f"Package {name}: {state}"

        if action == "service":
            name = params.get("name")
            service_state = params.get("state", "started")
            enabled = params.get("enabled", True)

            if not isinstance(name, str) or not name:
                raise ValidationError("Service name is required")

            if service_state not in {"started", "stopped", "restarted"}:
                raise ValidationError("Unsupported service state")

            services = host.state.setdefault("services", {})
            current = services.get(
                name, {"state": "stopped", "enabled": False}
            )

            desired_state = (
                "started" if service_state == "restarted" else service_state
            )

            changed = (
                current["state"] != desired_state
                or current["enabled"] != enabled
                or service_state == "restarted"
            )

            if changed and not self.check_mode:
                services[name] = {
                    "state": desired_state,
                    "enabled": enabled
                }

            return (
                (TaskStatus.CHANGED, f"Service {name} configured")
                if changed else
                (TaskStatus.OK, f"Service {name} already correct")
            )

        if action == "template":
            destination = params.get("destination")
            content = params.get("content")

            if not isinstance(destination, str) or not destination.startswith("/"):
                raise ValidationError("Template destination must be absolute")

            if not isinstance(content, str):
                raise ValidationError("Template content must be a string")

            rendered = TemplateRenderer.render(content, variables)
            files = host.state.setdefault("files", {})
            previous = files.get(destination)

            if previous == rendered:
                return TaskStatus.OK, f"Template unchanged: {destination}"

            if not self.check_mode:
                files[destination] = rendered

            return TaskStatus.CHANGED, f"Template updated: {destination}"

        if action == "command":
            command = params.get("command")

            if not isinstance(command, str) or not command.strip():
                raise ValidationError("Command cannot be empty")

            if not params.get("creates") and not params.get("removes"):
                raise ValidationError(
                    "Command requires creates/removes guard in this simulator"
                )

            guard = params.get("creates")
            if guard and guard in host.state.get("files", {}):
                return TaskStatus.OK, "Command skipped: creates condition met"

            # Arbitrary shell execution is deliberately not performed.
            if not self.check_mode:
                host.state.setdefault("command_log", []).append(command)

            return TaskStatus.CHANGED, f"Command recorded: {command}"

        raise ValidationError(f"Unsupported action: {action}")

    def run_handlers(self, host: Host, play: Play):
        pending = self.pending_handlers.pop(host.name, {})

        for handler_name in pending:
            if handler_name not in play.handlers:
                self.record(
                    host,
                    Task(handler_name, "handler"),
                    TaskStatus.FAILED,
                    "Handler definition not found"
                )
                continue

            handler = play.handlers[handler_name]
            self.run_task(
                host,
                handler,
                self.inventory.effective_variables(host, play.variables)
            )

    def run_play(self, play: Play):
        if play.serial < 0:
            raise ValidationError("Serial cannot be negative")

        selected = []

        for pattern in play.hosts:
            selected.extend(self.inventory.select(pattern))

        # Preserve order while removing duplicate hosts.
        selected = list({host.name: host for host in selected}.values())

        batch_size = play.serial or len(selected) or 1

        for offset in range(0, len(selected), batch_size):
            batch = selected[offset:offset + batch_size]

            for host in batch:
                variables = self.inventory.effective_variables(
                    host, play.variables
                )

                logger.info("Executing play '%s' on %s", play.name, host.name)

                failed = False

                for task in play.tasks:
                    result = self.run_task(host, task, variables)

                    if result.status == TaskStatus.FAILED:
                        failed = True
                        break

                if not failed:
                    self.run_handlers(host, play)

    def report(self) -> dict[str, Any]:
        summary = {}

        for result in self.results:
            summary.setdefault(
                result.host,
                {status.value: 0 for status in TaskStatus}
            )
            summary[result.host][result.status.value] += 1

        return {
            "check_mode": self.check_mode,
            "summary": summary,
            "results": [
                {
                    "host": r.host,
                    "task": r.task,
                    "status": r.status.value,
                    "message": r.message
                }
                for r in self.results
            ]
        }


def build_demo() -> tuple[Inventory, Play]:
    inventory = Inventory()

    inventory.set_group_variables(
        "webservers",
        {
            "http_port": 8080,
            "environment": "production"
        }
    )

    inventory.set_group_variables(
        "databases",
        {
            "database_port": 5432,
            "environment": "production"
        }
    )

    inventory.add_host(
        Host(
            "web01",
            "192.0.2.10",
            {"webservers"},
            {"server_name": "web01.example.internal"}
        )
    )

    inventory.add_host(
        Host(
            "web02",
            "192.0.2.11",
            {"webservers"},
            {"server_name": "web02.example.internal"}
        )
    )

    inventory.add_host(
        Host(
            "db01",
            "192.0.2.20",
            {"databases"},
            {"server_name": "db01.example.internal"}
        )
    )

    inventory.add_host(
        Host(
            "web03",
            "192.0.2.12",
            {"webservers"},
            {"server_name": "web03.example.internal"},
            reachable=False
        )
    )

    play = Play(
        name="Configure production web servers",
        hosts=["webservers"],
        variables={
            "application_name": "inventory-api",
            "http_port": 8080
        },
        tasks=[
            Task(
                "Install Nginx",
                "package",
                {"name": "nginx", "state": "present"},
                {"packages"}
            ),
            Task(
                "Configure virtual host",
                "template",
                {
                    "destination": "/etc/nginx/conf.d/application.conf",
                    "content": (
                        "server_name {{ server_name }};\n"
                        "listen {{ http_port }};\n"
                        "application {{ application_name }};\n"
                    )
                },
                {"configuration"},
                ["Restart Nginx"]
            ),
            Task(
                "Start Nginx",
                "service",
                {
                    "name": "nginx",
                    "state": "started",
                    "enabled": True
                },
                {"services"}
            )
        ],
        handlers={
            "Restart Nginx": Task(
                "Restart Nginx",
                "service",
                {
                    "name": "nginx",
                    "state": "restarted",
                    "enabled": True
                }
            )
        },
        serial=2
    )

    return inventory, play


def write_report(report: dict[str, Any], path: Path):
    path = path.resolve()

    if path.exists() and path.is_dir():
        raise ValidationError("Report destination is a directory")

    path.parent.mkdir(parents=True, exist_ok=True)

    # Avoid exposing secrets: the report contains task results, not variables.
    path.write_text(
        json.dumps(report, indent=2),
        encoding="utf-8"
    )


def main():
    parser = argparse.ArgumentParser(
        description="Ansible automation workflow simulator"
    )

    parser.add_argument(
        "--check",
        action="store_true",
        help="Calculate changes without modifying host state"
    )

    parser.add_argument(
        "--tag",
        action="append",
        default=[],
        help="Execute tasks carrying this tag; repeatable"
    )

    parser.add_argument(
        "--report",
        type=Path,
        default=Path("ansible-lab-report.json")
    )

    args = parser.parse_args()

    try:
        inventory, play = build_demo()

        engine = AutomationEngine(
            inventory,
            check_mode=args.check,
            selected_tags=set(args.tag)
        )

        engine.run_play(play)
        report = engine.report()

        write_report(report, args.report)

        print(json.dumps(report, indent=2))

        failed = any(
            result["status"] == "failed"
            for result in report["results"]
        )

        if failed:
            sys.exit(1)

    except (AutomationError, OSError) as exc:
        logger.error("Automation failed: %s", exc)
        sys.exit(2)


if __name__ == "__main__":
    main()
