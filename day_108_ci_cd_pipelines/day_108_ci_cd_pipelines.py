#!/usr/bin/env python3
"""Day 108: CI/CD Pipelines. Build automated pipelines for testing, building containers, and deploying applications.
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
    Observation("lint_defects", 0, 0, "MAX", "defects", 2, "Blocking static-analysis defects must be eliminated before packaging."),
    Observation("automated_test_pass_rate", 100, 100, "MIN", "percent", 3, "The required automated test suite must pass."),
    Observation("artifact_reproducibility", 1, 1, "MIN", "boolean", 2, "The same source revision should produce a traceable artifact."),
    Observation("deployment_approval", 1, 1, "MIN", "boolean", 3, "Production deployment requires an explicit approval gate."),
)

def evaluate(items=OBSERVATIONS):
    """Validate uniqueness, calculate weighted coverage and retain every failed gate."""
    if not items or len({x.name for x in items}) != len(items):
        raise ValueError("Provide controls with unique names.")
    weight_total = sum(x.weight for x in items)
    weight_passed = sum(x.weight for x in items if x.passed)
    passed = sum(x.passed for x in items)
    return {
        "day": 108, "topic": "CI/CD Pipelines", "scenario": "A release pipeline evaluates quality and release gates before an artifact can reach production.",
        "status": "PASS" if passed == len(items) else "ATTENTION",
        "passed": passed, "total": len(items),
        "weighted_pass_percent": round(100 * weight_passed / weight_total, 2),
        "controls": [{**asdict(x), "result": "PASS" if x.passed else "FAIL"} for x in items]
    }

def main():
    parser = argparse.ArgumentParser(description="Day 108 CI/CD Pipelines assessment")
    parser.add_argument("--json", action="store_true", help="Emit a JSON report")
    parser.add_argument("--strict", action="store_true", help="Exit 1 if any control fails")
    args = parser.parse_args()
    try:
        report = evaluate()
        if args.json:
            print(json.dumps(report, indent=2))
        else:
            print(f"DAY 108 | CI/CD Pipelines\n{scenario}\n" + "=" * 72)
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
