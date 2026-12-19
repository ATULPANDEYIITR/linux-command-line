# Day 119: Cloud Cost Optimization and FinOps

## Learning objective

Learn cloud billing models, resource optimization, tagging, rightsizing, reserved capacity, and cost governance.

## Scenario

A monthly FinOps review compares spend and waste indicators against budget and governance thresholds.

This folder contains five independent implementations of a deterministic control assessment. Each observation is compared with an explicit threshold. The examples are intended to make the topic measurable and testable, not to simulate every feature of a commercial cloud product.

## Concepts covered

- **shared cost ownership**: understand its role in this topic and how an operations team can verify it.
- **cost allocation**: understand its role in this topic and how an operations team can verify it.
- **tagging**: understand its role in this topic and how an operations team can verify it.
- **budgets**: understand its role in this topic and how an operations team can verify it.
- **utilization**: understand its role in this topic and how an operations team can verify it.
- **rightsizing**: understand its role in this topic and how an operations team can verify it.
- **commitment discounts**: understand its role in this topic and how an operations team can verify it.
- **unit economics and anomaly detection**: understand its role in this topic and how an operations team can verify it.

## Sample control set

| Control | Observed value | Acceptance rule | Weight | Why it matters |
|---|---:|---:|---:|---|
| `monthly_cloud_spend` | 8200 currency_units | MAX 9000 currency_units | 3 | Forecast monthly spend must remain within the approved budget. |
| `idle_resource_cost` | 350 currency_units | MAX 500 currency_units | 2 | Idle capacity should be identified and reduced. |
| `estimated_rightsizing_savings` | 12 percent | MIN 10 percent | 2 | The optimization backlog should contain meaningful savings opportunities. |
| `untagged_spend_ratio` | 1.5 percent | MAX 2 percent | 3 | Unallocated spend must remain below the governance threshold. |

**MIN** means the observation must be at least the threshold. **MAX** means the observation must not exceed the threshold. Weights show relative importance in this exercise. A weighted score does not override a failed mandatory control: the overall status is PASS only when all controls pass.

## Files

| File | Description |
|---|---|
| `day_119_cloud_cost_optimization_and_finops.py` | Python 3 implementation with an immutable data model, input checks, weighted evaluation and JSON output. |
| `day_119_cloud_cost_optimization_and_finops.js` | Independent Node.js implementation using a validated class and JSON serialization. |
| `day_119_cloud_cost_optimization_and_finops.cpp` | C++17 implementation using typed structures, standard containers and exception-based validation. |
| `day_119_cloud_cost_optimization_and_finops.java` | Java 17 implementation with an immutable observation model and strict validation. |
| `day_119_cloud_cost_optimization_and_finops.sql` | PostgreSQL schema, repeatable sample rows, results view, summary view, index and analysis queries. |
| `README.md` | Concepts, sample values, execution commands, testing ideas and production cautions. |

## Run locally

Python:
```bash
python day_119_cloud_cost_optimization_and_finops.py
python day_119_cloud_cost_optimization_and_finops.py --json
python day_119_cloud_cost_optimization_and_finops.py --strict
```

JavaScript:
```bash
node day_119_cloud_cost_optimization_and_finops.js
node day_119_cloud_cost_optimization_and_finops.js --json
```

C++17:
```bash
g++ -std=c++17 -O2 -Wall -Wextra -pedantic day_119_cloud_cost_optimization_and_finops.cpp -o assessment
./assessment
```

Java 17:
```bash
javac day_119_cloud_cost_optimization_and_finops.java
java Day119CloudCostOptimizationAndFinOps
```

PostgreSQL:
```bash
psql -v ON_ERROR_STOP=1 -d YOUR_DATABASE -f day_119_cloud_cost_optimization_and_finops.sql
```
Replace `YOUR_DATABASE` with a development database you control. The SQL creates only the dedicated schema `day_119_cloud_cost_optimization_and_finops` and does not drop existing objects.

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

After completing Day 119, you should be able to explain the main cloud cost optimization and finops concepts, identify measurable acceptance criteria, implement a basic assessment in Python, JavaScript, C++17, Java 17 and PostgreSQL, interpret failed controls and describe how the simulation could be extended into a production-grade workflow.
