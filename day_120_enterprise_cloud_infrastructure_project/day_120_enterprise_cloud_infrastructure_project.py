#!/usr/bin/env python3
"""Day 120: Enterprise Cloud Infrastructure Project. Design an enterprise-grade infrastructure using networking, compute, containers, Kubernetes, databases, security, Infrastructure as Code, CI/CD, monitoring, disaster recovery, high availability, and cost optimization.
Educational assessment using deterministic sample data; no live infrastructure is accessed.
Python 3.10+, standard library only.
"""
from __future__ import annotations
import argparse, json, math, sys
from dataclasses import asdict, dataclass

@dataclass(frozen=True)
class Observation:
    name: str
    observed: float
    threshold: float
    rule: str
    unit: str
    weight: float
    rationale: str

    def __post_init__(self):
        if not self.name.strip() or self.rule not in {"MIN", "MAX"}:
            raise ValueError("Each control needs a name and a MIN or MAX rule.")
        if any(not math.isfinite(v) for v in (self.observed, self.threshold, self.weight)):
            raise ValueError("Measurements and weights must be finite.")
        if self.observed < 0 or self.threshold < 0 or self.weight <= 0:
            raise ValueError("Measurements must be non-negative and weights positive.")

    @property
    def passed(self) -> bool:
        # MIN checks a lower bound; MAX checks an upper bound.
        return self.observed >= self.threshold if self.rule == "MIN" else self.observed <= self.threshold

OBSERVATIONS = (
    Observation("architecture_readiness_score", 92, 90, "MIN", "percent", 2, "The architecture review must pass its design-readiness gate."),
    Observation("security_control_coverage", 100, 100, "MIN", "percent", 3, "All mandatory security controls must be mapped and validated."),
    Observation("disaster_recovery_time", 24, 30, "MAX", "hours", 2, "Recovery time must remain within the enterprise RTO."),
    Observation("monthly_cost_variance", 4, 5, "MAX", "percent", 1, "Forecast cost variance must remain controlled."),
    Observation("observability_coverage", 96, 95, "MIN", "percent", 2, "Critical workloads must emit usable metrics, logs and traces."),
    Observation("availability_design_target", 99.99, 99.95, "MIN", "percent", 3, "The architecture must meet its stated availability objective."),
)

def evaluate(items=OBSERVATIONS):
    """Validate uniqueness, calculate weighted coverage and retain every failed gate."""
    if not items or len({x.name for x in items}) != len(items):
        raise ValueError("Provide controls with unique names.")
    weight_total = sum(x.weight for x in items)
    weight_passed = sum(x.weight for x in items if x.passed)
    passed = sum(x.passed for x in items)
    return {
        "day": 120, "topic": "Enterprise Cloud Infrastructure Project", "scenario": "A final architecture-readiness assessment checks whether critical enterprise controls meet their acceptance criteria.",
        "status": "PASS" if passed == len(items) else "ATTENTION",
        "passed": passed, "total": len(items),
        "weighted_pass_percent": round(100 * weight_passed / weight_total, 2),
        "controls": [{**asdict(x), "result": "PASS" if x.passed else "FAIL"} for x in items]
    }

def main():
    parser = argparse.ArgumentParser(description="Day 120 Enterprise Cloud Infrastructure Project assessment")
    parser.add_argument("--json", action="store_true", help="Emit a JSON report")
    parser.add_argument("--strict", action="store_true", help="Exit 1 if any control fails")
    args = parser.parse_args()
    try:
        report = evaluate()
        if args.json:
            print(json.dumps(report, indent=2))
        else:
            print(f"DAY 120 | Enterprise Cloud Infrastructure Project\n{scenario}\n" + "=" * 72)
            for x in report["controls"]:
                print(f'{x["result"]:4} {x["name"]:34} observed={x["observed"]:g} {x["unit"]}; {x["rule"]} threshold={x["threshold"]:g}')
                print(f'     {x["rationale"]}')
            print(f'\nOverall: {report["status"]}; weighted coverage: {report["weighted_pass_percent"]:.2f}%')
        return 1 if args.strict and report["status"] != "PASS" else 0
    except (ValueError, TypeError) as exc:
        print(f"Validation error: {exc}", file=sys.stderr)
        return 2

if __name__ == "__main__":
    raise SystemExit(main())
