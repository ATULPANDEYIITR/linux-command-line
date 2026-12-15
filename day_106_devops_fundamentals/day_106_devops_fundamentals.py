#!/usr/bin/env python3
"""
DevOps Fundamentals: Collaboration and Automation Assessment

Evaluates development and operations collaboration using:
- Deployment frequency
- Lead time for changes
- Change failure rate
- Mean time to recovery (MTTR)
- Pipeline automation
- Shared DevOps practices
"""

import math
import sys


def validate_number(value, field):
    try:
        number = float(value)
    except (ValueError, TypeError):
        raise ValueError(f"{field} must be a valid number.")

    if not math.isfinite(number) or number < 0:
        raise ValueError(f"{field} must be finite and non-negative.")

    return number


def assess_devops(
    deployments_per_week,
    lead_time_hours,
    change_failure_rate,
    mttr_hours,
    automated_stages,
    total_stages,
    shared_practices
):
    deployments = validate_number(
        deployments_per_week, "Deployment frequency"
    )
    lead_time = validate_number(lead_time_hours, "Lead time")
    failure_rate = validate_number(
        change_failure_rate, "Change failure rate"
    )
    mttr = validate_number(mttr_hours, "MTTR")
    automated = validate_number(automated_stages, "Automated stages")
    total = validate_number(total_stages, "Total stages")
    practices = validate_number(shared_practices, "Shared practices")

    if failure_rate > 100:
        raise ValueError("Change failure rate cannot exceed 100%.")

    if automated > total:
        raise ValueError("Automated stages cannot exceed total stages.")

    if total == 0:
        if automated != 0:
            raise ValueError("Automated stages must be zero when total stages are zero.")
        automation_score = 0.0
    else:
        automation_score = automated / total * 100

    if practices > 5:
        raise ValueError("Shared practices must be between 0 and 5.")

    # Normalize all metrics to a 0-100 scale.
    scores = {
        "Deployment frequency": min(deployments / 20 * 100, 100),
        "Lead time": max(0, 100 * (1 - min(lead_time / 168, 1))),
        "Change failure rate": max(
            0, 100 * (1 - min(failure_rate / 30, 1))
        ),
        "Recovery time": max(0, 100 * (1 - min(mttr / 72, 1))),
        "Pipeline automation": automation_score,
        "Development-operations collaboration": practices / 5 * 100
    }

    overall_score = sum(scores.values()) / len(scores)

    if overall_score >= 85:
        maturity = "Advanced"
    elif overall_score >= 70:
        maturity = "Established"
    elif overall_score >= 50:
        maturity = "Developing"
    else:
        maturity = "Initial"

    recommendations = []

    if deployments < 5:
        recommendations.append(
            "Increase deployment frequency through smaller releases."
        )

    if lead_time > 24:
        recommendations.append(
            "Reduce change lead time through continuous integration."
        )

    if failure_rate > 15:
        recommendations.append(
            "Improve automated testing and deployment validation."
        )

    if mttr > 24:
        recommendations.append(
            "Introduce monitoring, alerting, and incident runbooks."
        )

    if automation_score < 80:
        recommendations.append(
            "Automate more build, test, deployment, and verification stages."
        )

    if practices < 4:
        recommendations.append(
            "Strengthen shared ownership, feedback, and cross-team collaboration."
        )

    if not recommendations:
        recommendations.append(
            "Maintain current practices and continuously improve."
        )

    return {
        "scores": scores,
        "overall_score": overall_score,
        "maturity": maturity,
        "recommendations": recommendations
    }


def main():
    print("=" * 60)
    print("DEVOPS FUNDAMENTALS ASSESSMENT")
    print("=" * 60)

    fields = [
        ("Deployments per week", "deployments"),
        ("Average lead time (hours)", "lead_time"),
        ("Change failure rate (%)", "failure_rate"),
        ("Mean time to recovery (hours)", "mttr"),
        ("Automated pipeline stages", "automated"),
        ("Total pipeline stages", "total"),
        ("Shared DevOps practices (0-5)", "practices")
    ]

    try:
        values = {}

        for prompt, key in fields:
            values[key] = input(f"{prompt}: ").strip()

        result = assess_devops(
            values["deployments"],
            values["lead_time"],
            values["failure_rate"],
            values["mttr"],
            values["automated"],
            values["total"],
            values["practices"]
        )

        print("\n" + "=" * 60)
        print("DEVOPS ASSESSMENT RESULTS")
        print("=" * 60)

        for name, score in result["scores"].items():
            print(f"{name:<40} {score:6.2f}/100")

        print("-" * 60)
        print(f"Overall score: {result['overall_score']:.2f}/100")
        print(f"Maturity level: {result['maturity']}")

        print("\nRECOMMENDATIONS")

        for index, recommendation in enumerate(
            result["recommendations"], 1
        ):
            print(f"{index}. {recommendation}")

    except (ValueError, EOFError) as error:
        print(f"Input error: {error}", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
