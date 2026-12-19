# Day 113: High Availability Architecture

## Learning objective

Design systems that tolerate failures through redundancy, replication, and automated recovery.

## Scenario

A multi-zone service is assessed for redundancy, replica capacity and failover readiness.

This folder contains five independent implementations of a deterministic control assessment. Each observation is compared with an explicit threshold. The examples are intended to make the topic measurable and testable, not to simulate every feature of a commercial cloud product.

## Concepts covered

- **availability zones**: understand its role in this topic and how an operations team can verify it.
- **redundancy**: understand its role in this topic and how an operations team can verify it.
- **health checks**: understand its role in this topic and how an operations team can verify it.
- **load distribution**: understand its role in this topic and how an operations team can verify it.
- **replication**: understand its role in this topic and how an operations team can verify it.
- **failover**: understand its role in this topic and how an operations team can verify it.
- **failure domains and recovery objectives**: understand its role in this topic and how an operations team can verify it.

## Sample control set

| Control | Observed value | Acceptance rule | Weight | Why it matters |
|---|---:|---:|---:|---|
| `healthy_availability_zones` | 2 zones | MIN 2 zones | 3 | At least two independent zones must remain healthy. |
| `replicas_per_zone` | 3 replicas | MIN 2 replicas | 2 | Each active zone must have sufficient replica capacity. |
| `automated_failover_time` | 18 seconds | MAX 30 seconds | 3 | Failover must complete within the recovery target. |
| `durability_target` | 99.999 percent | MIN 99.99 percent | 2 | The data durability design must meet the stated target. |

**MIN** means the observation must be at least the threshold. **MAX** means the observation must not exceed the threshold. Weights show relative importance in this exercise. A weighted score does not override a failed mandatory control: the overall status is PASS only when all controls pass.

## Files

| File | Description |
|---|---|
| `day_113_high_availability_architecture.py` | Python 3 implementation with an immutable data model, input checks, weighted evaluation and JSON output. |
| `day_113_high_availability_architecture.js` | Independent Node.js implementation using a validated class and JSON serialization. |
| `day_113_high_availability_architecture.cpp` | C++17 implementation using typed structures, standard containers and exception-based validation. |
| `day_113_high_availability_architecture.java` | Java 17 implementation with an immutable observation model and strict validation. |
| `day_113_high_availability_architecture.sql` | PostgreSQL schema, repeatable sample rows, results view, summary view, index and analysis queries. |
| `README.md` | Concepts, sample values, execution commands, testing ideas and production cautions. |

## Run locally

Python:
```bash
python day_113_high_availability_architecture.py
python day_113_high_availability_architecture.py --json
python day_113_high_availability_architecture.py --strict
```

JavaScript:
```bash
node day_113_high_availability_architecture.js
node day_113_high_availability_architecture.js --json
```

C++17:
```bash
g++ -std=c++17 -O2 -Wall -Wextra -pedantic day_113_high_availability_architecture.cpp -o assessment
./assessment
```

Java 17:
```bash
javac day_113_high_availability_architecture.java
java Day113HighAvailabilityArchitecture
```

PostgreSQL:
```bash
psql -v ON_ERROR_STOP=1 -d YOUR_DATABASE -f day_113_high_availability_architecture.sql
```
Replace `YOUR_DATABASE` with a development database you control. The SQL creates only the dedicated schema `day_113_high_availability_architecture` and does not drop existing objects.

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

After completing Day 113, you should be able to explain the main high availability architecture concepts, identify measurable acceptance criteria, implement a basic assessment in Python, JavaScript, C++17, Java 17 and PostgreSQL, interpret failed controls and describe how the simulation could be extended into a production-grade workflow.
