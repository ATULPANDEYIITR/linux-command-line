# Day 118: Multi-Cloud and Hybrid Cloud

## Learning objective

Understand cross-cloud infrastructure, portability, interoperability, and hybrid architectures.

## Scenario

A portability assessment evaluates workload coverage and provider-specific dependencies.

This folder contains five independent implementations of a deterministic control assessment. Each observation is compared with an explicit threshold. The examples are intended to make the topic measurable and testable, not to simulate every feature of a commercial cloud product.

## Concepts covered

- **provider abstraction**: understand its role in this topic and how an operations team can verify it.
- **workload portability**: understand its role in this topic and how an operations team can verify it.
- **identity federation**: understand its role in this topic and how an operations team can verify it.
- **network connectivity**: understand its role in this topic and how an operations team can verify it.
- **data gravity**: understand its role in this topic and how an operations team can verify it.
- **egress costs**: understand its role in this topic and how an operations team can verify it.
- **common tooling and interoperability**: understand its role in this topic and how an operations team can verify it.

## Sample control set

| Control | Observed value | Acceptance rule | Weight | Why it matters |
|---|---:|---:|---:|---|
| `portable_workload_count` | 8 workloads | MIN 8 workloads | 3 | The agreed workload set must run on the target platform abstraction. |
| `provider_coverage` | 3 providers | MIN 2 providers | 2 | The design must support more than one deployment environment. |
| `provider_specific_data_transfer` | 15 percent | MAX 25 percent | 2 | Provider-specific transfer dependence must remain controlled. |
| `configuration_parity` | 95 percent | MIN 90 percent | 3 | Environment configuration must remain consistent across targets. |

**MIN** means the observation must be at least the threshold. **MAX** means the observation must not exceed the threshold. Weights show relative importance in this exercise. A weighted score does not override a failed mandatory control: the overall status is PASS only when all controls pass.

## Files

| File | Description |
|---|---|
| `day_118_multi_cloud_and_hybrid_cloud.py` | Python 3 implementation with an immutable data model, input checks, weighted evaluation and JSON output. |
| `day_118_multi_cloud_and_hybrid_cloud.js` | Independent Node.js implementation using a validated class and JSON serialization. |
| `day_118_multi_cloud_and_hybrid_cloud.cpp` | C++17 implementation using typed structures, standard containers and exception-based validation. |
| `day_118_multi_cloud_and_hybrid_cloud.java` | Java 17 implementation with an immutable observation model and strict validation. |
| `day_118_multi_cloud_and_hybrid_cloud.sql` | PostgreSQL schema, repeatable sample rows, results view, summary view, index and analysis queries. |
| `README.md` | Concepts, sample values, execution commands, testing ideas and production cautions. |

## Run locally

Python:
```bash
python day_118_multi_cloud_and_hybrid_cloud.py
python day_118_multi_cloud_and_hybrid_cloud.py --json
python day_118_multi_cloud_and_hybrid_cloud.py --strict
```

JavaScript:
```bash
node day_118_multi_cloud_and_hybrid_cloud.js
node day_118_multi_cloud_and_hybrid_cloud.js --json
```

C++17:
```bash
g++ -std=c++17 -O2 -Wall -Wextra -pedantic day_118_multi_cloud_and_hybrid_cloud.cpp -o assessment
./assessment
```

Java 17:
```bash
javac day_118_multi_cloud_and_hybrid_cloud.java
java Day118MultiCloudAndHybridCloud
```

PostgreSQL:
```bash
psql -v ON_ERROR_STOP=1 -d YOUR_DATABASE -f day_118_multi_cloud_and_hybrid_cloud.sql
```
Replace `YOUR_DATABASE` with a development database you control. The SQL creates only the dedicated schema `day_118_multi_cloud_and_hybrid_cloud` and does not drop existing objects.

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

After completing Day 118, you should be able to explain the main multi-cloud and hybrid cloud concepts, identify measurable acceptance criteria, implement a basic assessment in Python, JavaScript, C++17, Java 17 and PostgreSQL, interpret failed controls and describe how the simulation could be extended into a production-grade workflow.
