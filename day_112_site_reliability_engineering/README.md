# Day 112: Site Reliability Engineering

## Learning objective

Learn SLIs, SLOs, SLAs, error budgets, incident response, and reliability engineering.

## Scenario

An SRE review compares observed service performance with a monthly objective and burn-rate policy.

This folder contains five independent implementations of a deterministic control assessment. Each observation is compared with an explicit threshold. The examples are intended to make the topic measurable and testable, not to simulate every feature of a commercial cloud product.

## Concepts covered

- **service level indicators**: understand its role in this topic and how an operations team can verify it.
- **objectives**: understand its role in this topic and how an operations team can verify it.
- **agreements**: understand its role in this topic and how an operations team can verify it.
- **rolling windows**: understand its role in this topic and how an operations team can verify it.
- **good events**: understand its role in this topic and how an operations team can verify it.
- **error budgets**: understand its role in this topic and how an operations team can verify it.
- **burn rates and incident response**: understand its role in this topic and how an operations team can verify it.

## Sample control set

| Control | Observed value | Acceptance rule | Weight | Why it matters |
|---|---:|---:|---:|---|
| `successful_request_ratio` | 99.94 percent | MIN 99.9 percent | 3 | The request success SLI must meet the availability SLO. |
| `measurement_window` | 30 days | MIN 30 days | 1 | The evaluation window must match the published SLO window. |
| `error_budget_burn_rate` | 0.7 ratio | MAX 1 ratio | 3 | A burn rate above one consumes budget faster than planned. |
| `major_incidents` | 2 incidents | MAX 3 incidents | 2 | Incident volume is reviewed against the operational tolerance. |

**MIN** means the observation must be at least the threshold. **MAX** means the observation must not exceed the threshold. Weights show relative importance in this exercise. A weighted score does not override a failed mandatory control: the overall status is PASS only when all controls pass.

## Files

| File | Description |
|---|---|
| `day_112_site_reliability_engineering.py` | Python 3 implementation with an immutable data model, input checks, weighted evaluation and JSON output. |
| `day_112_site_reliability_engineering.js` | Independent Node.js implementation using a validated class and JSON serialization. |
| `day_112_site_reliability_engineering.cpp` | C++17 implementation using typed structures, standard containers and exception-based validation. |
| `day_112_site_reliability_engineering.java` | Java 17 implementation with an immutable observation model and strict validation. |
| `day_112_site_reliability_engineering.sql` | PostgreSQL schema, repeatable sample rows, results view, summary view, index and analysis queries. |
| `README.md` | Concepts, sample values, execution commands, testing ideas and production cautions. |

## Run locally

Python:
```bash
python day_112_site_reliability_engineering.py
python day_112_site_reliability_engineering.py --json
python day_112_site_reliability_engineering.py --strict
```

JavaScript:
```bash
node day_112_site_reliability_engineering.js
node day_112_site_reliability_engineering.js --json
```

C++17:
```bash
g++ -std=c++17 -O2 -Wall -Wextra -pedantic day_112_site_reliability_engineering.cpp -o assessment
./assessment
```

Java 17:
```bash
javac day_112_site_reliability_engineering.java
java Day112SiteReliabilityEngineering
```

PostgreSQL:
```bash
psql -v ON_ERROR_STOP=1 -d YOUR_DATABASE -f day_112_site_reliability_engineering.sql
```
Replace `YOUR_DATABASE` with a development database you control. The SQL creates only the dedicated schema `day_112_site_reliability_engineering` and does not drop existing objects.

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

After completing Day 112, you should be able to explain the main site reliability engineering concepts, identify measurable acceptance criteria, implement a basic assessment in Python, JavaScript, C++17, Java 17 and PostgreSQL, interpret failed controls and describe how the simulation could be extended into a production-grade workflow.
