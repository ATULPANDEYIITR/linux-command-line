# Day 120: Enterprise Cloud Infrastructure Project

## Learning objective

Design an enterprise-grade infrastructure using networking, compute, containers, Kubernetes, databases, security, Infrastructure as Code, CI/CD, monitoring, disaster recovery, high availability, and cost optimization.

## Scenario

A final architecture-readiness assessment checks whether critical enterprise controls meet their acceptance criteria.

This folder contains five independent implementations of a deterministic control assessment. Each observation is compared with an explicit threshold. The examples are intended to make the topic measurable and testable, not to simulate every feature of a commercial cloud product.

## Concepts covered

- **enterprise landing zones**: understand its role in this topic and how an operations team can verify it.
- **identity**: understand its role in this topic and how an operations team can verify it.
- **network segmentation**: understand its role in this topic and how an operations team can verify it.
- **resilient compute**: understand its role in this topic and how an operations team can verify it.
- **managed data services**: understand its role in this topic and how an operations team can verify it.
- **Kubernetes**: understand its role in this topic and how an operations team can verify it.
- **CI/CD**: understand its role in this topic and how an operations team can verify it.
- **Infrastructure as Code**: understand its role in this topic and how an operations team can verify it.
- **observability**: understand its role in this topic and how an operations team can verify it.
- **disaster recovery**: understand its role in this topic and how an operations team can verify it.
- **governance and FinOps**: understand its role in this topic and how an operations team can verify it.

## Sample control set

| Control | Observed value | Acceptance rule | Weight | Why it matters |
|---|---:|---:|---:|---|
| `architecture_readiness_score` | 92 percent | MIN 90 percent | 2 | The architecture review must pass its design-readiness gate. |
| `security_control_coverage` | 100 percent | MIN 100 percent | 3 | All mandatory security controls must be mapped and validated. |
| `disaster_recovery_time` | 24 hours | MAX 30 hours | 2 | Recovery time must remain within the enterprise RTO. |
| `monthly_cost_variance` | 4 percent | MAX 5 percent | 1 | Forecast cost variance must remain controlled. |
| `observability_coverage` | 96 percent | MIN 95 percent | 2 | Critical workloads must emit usable metrics, logs and traces. |
| `availability_design_target` | 99.99 percent | MIN 99.95 percent | 3 | The architecture must meet its stated availability objective. |

**MIN** means the observation must be at least the threshold. **MAX** means the observation must not exceed the threshold. Weights show relative importance in this exercise. A weighted score does not override a failed mandatory control: the overall status is PASS only when all controls pass.

## Files

| File | Description |
|---|---|
| `day_120_enterprise_cloud_infrastructure_project.py` | Python 3 implementation with an immutable data model, input checks, weighted evaluation and JSON output. |
| `day_120_enterprise_cloud_infrastructure_project.js` | Independent Node.js implementation using a validated class and JSON serialization. |
| `day_120_enterprise_cloud_infrastructure_project.cpp` | C++17 implementation using typed structures, standard containers and exception-based validation. |
| `day_120_enterprise_cloud_infrastructure_project.java` | Java 17 implementation with an immutable observation model and strict validation. |
| `day_120_enterprise_cloud_infrastructure_project.sql` | PostgreSQL schema, repeatable sample rows, results view, summary view, index and analysis queries. |
| `README.md` | Concepts, sample values, execution commands, testing ideas and production cautions. |

## Run locally

Python:
```bash
python day_120_enterprise_cloud_infrastructure_project.py
python day_120_enterprise_cloud_infrastructure_project.py --json
python day_120_enterprise_cloud_infrastructure_project.py --strict
```

JavaScript:
```bash
node day_120_enterprise_cloud_infrastructure_project.js
node day_120_enterprise_cloud_infrastructure_project.js --json
```

C++17:
```bash
g++ -std=c++17 -O2 -Wall -Wextra -pedantic day_120_enterprise_cloud_infrastructure_project.cpp -o assessment
./assessment
```

Java 17:
```bash
javac day_120_enterprise_cloud_infrastructure_project.java
java Day120EnterpriseCloudInfrastructureProject
```

PostgreSQL:
```bash
psql -v ON_ERROR_STOP=1 -d YOUR_DATABASE -f day_120_enterprise_cloud_infrastructure_project.sql
```
Replace `YOUR_DATABASE` with a development database you control. The SQL creates only the dedicated schema `day_120_enterprise_cloud_infrastructure_project` and does not drop existing objects.

## How the program evaluates controls

1. Each record contains a name, observed value, threshold, rule, unit, weight and explanation.
2. Validation rejects empty or duplicate names, unsupported rules, non-finite values, negative measurements and non-positive weights.
3. Each observation is evaluated independently with the MIN or MAX comparison.
4. The program counts passed controls and calculates weighted pass coverage.
5. A failed control produces an overall ATTENTION state, even if other high-weight checks pass.
6. Python and JavaScript can emit JSON for downstream analysis. Strict mode returns a non-zero exit code when a gate fails.

## Practical exercises

- Change one measurement so that it violates its threshold. Confirm that the control changes to FAIL.
- Change a passing measurement without crossing its threshold. Confirm that it remains PASS.
- Add a duplicate control name or invalid rule in a local copy. Confirm that validation rejects it.
- Try a negative measurement, an infinite value or a zero weight. Confirm that the report is not produced.
- Compare the decision in the language reports with the PostgreSQL `control_results` view.
- Execute the SQL file more than once. The upsert refreshes existing sample rows rather than duplicating them.

## Production considerations

The examples use fixed sample data. A production implementation would source observations from trusted telemetry, deployment events, cloud APIs or audited control evidence. Thresholds must be reviewed against service criticality, measured baselines, contractual obligations and business impact.

A real implementation also needs authentication, least-privilege permissions, secret handling, audit logs, retention rules, data-quality checks, change control, alert ownership and tested incident or rollback procedures. A successful sample assessment is not proof that a live system is healthy.

## Expected learning outcome

After completing Day 120, you should be able to explain the main enterprise cloud infrastructure project concepts, identify measurable acceptance criteria, implement a basic assessment in Python, JavaScript, C++17, Java 17 and PostgreSQL, interpret failed controls and describe how the simulation could be extended into a production-grade workflow.
