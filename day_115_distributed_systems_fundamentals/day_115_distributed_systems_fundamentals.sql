/*
DAY 115: Distributed Systems Fundamentals
Understand distributed computing, consensus, consistency, replication, and network failures.
PostgreSQL 14+. Sample evidence only; no live cloud control plane is accessed.
Run with: psql -v ON_ERROR_STOP=1 -d YOUR_DATABASE -f day_115_distributed_systems_fundamentals.sql
*/
BEGIN;
CREATE SCHEMA IF NOT EXISTS day_115_distributed_systems_fundamentals;

CREATE TABLE IF NOT EXISTS day_115_distributed_systems_fundamentals.observations (
    observation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    day_number INTEGER NOT NULL CHECK (day_number = 115),
    observation_name VARCHAR(120) NOT NULL UNIQUE,
    observed_value NUMERIC(18,4) NOT NULL CHECK (observed_value >= 0),
    threshold_value NUMERIC(18,4) NOT NULL CHECK (threshold_value >= 0),
    comparison_rule VARCHAR(3) NOT NULL CHECK (comparison_rule IN ('MIN','MAX')),
    unit VARCHAR(40) NOT NULL,
    weight NUMERIC(8,3) NOT NULL CHECK (weight > 0),
    rationale TEXT NOT NULL,
    measured_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
COMMENT ON TABLE day_115_distributed_systems_fundamentals.observations IS 'Day 115 Distributed Systems Fundamentals: sample operational checks and thresholds.';

INSERT INTO day_115_distributed_systems_fundamentals.observations
(day_number, observation_name, observed_value, threshold_value, comparison_rule, unit, weight, rationale)
VALUES
    (115, 'write_acknowledgements', 3, 2, 'MIN', 'replicas', 3, 'A write is accepted only after the configured quorum responds.'),
    (115, 'replication_lag', 120, 250, 'MAX', 'milliseconds', 2, 'Replica lag must remain within freshness and recovery policy.'),
    (115, 'consistency_violations', 0, 0, 'MAX', 'events', 3, 'The workload must not observe prohibited stale or conflicting writes.'),
    (115, 'available_quorum_members', 3, 2, 'MIN', 'replicas', 2, 'Enough members must be reachable to make safe progress.')
ON CONFLICT (observation_name) DO UPDATE SET
 observed_value=EXCLUDED.observed_value,
 threshold_value=EXCLUDED.threshold_value,
 comparison_rule=EXCLUDED.comparison_rule,
 unit=EXCLUDED.unit, weight=EXCLUDED.weight,
 rationale=EXCLUDED.rationale, measured_at=CURRENT_TIMESTAMP;

CREATE OR REPLACE VIEW day_115_distributed_systems_fundamentals.control_results AS
SELECT observation_id, day_number, observation_name, observed_value,
 threshold_value, comparison_rule, unit, weight, rationale,
 CASE WHEN comparison_rule='MIN' AND observed_value >= threshold_value THEN 'PASS'
      WHEN comparison_rule='MAX' AND observed_value <= threshold_value THEN 'PASS'
      ELSE 'FAIL' END AS result,
 ROUND(observed_value-threshold_value,4) AS variance
FROM day_115_distributed_systems_fundamentals.observations;

CREATE OR REPLACE VIEW day_115_distributed_systems_fundamentals.assessment_summary AS
SELECT day_number, COUNT(*) AS total_controls,
 COUNT(*) FILTER (WHERE result='PASS') AS passed_controls,
 COUNT(*) FILTER (WHERE result='FAIL') AS failed_controls,
 ROUND(100.0 * SUM(weight) FILTER (WHERE result='PASS') / NULLIF(SUM(weight),0),2) AS weighted_pass_percent,
 CASE WHEN COUNT(*) FILTER (WHERE result='FAIL')=0 THEN 'PASS' ELSE 'ATTENTION' END AS overall_status
FROM day_115_distributed_systems_fundamentals.control_results GROUP BY day_number;

CREATE INDEX IF NOT EXISTS idx_observations_day_rule
 ON day_115_distributed_systems_fundamentals.observations(day_number, comparison_rule);
COMMIT;

/* Analysis queries */
-- Detailed results and operational explanations:
SELECT observation_name, observed_value, comparison_rule, threshold_value, unit, result, rationale
FROM day_115_distributed_systems_fundamentals.control_results ORDER BY observation_id;

-- One-row summary:
SELECT * FROM day_115_distributed_systems_fundamentals.assessment_summary;

-- Failed controls requiring attention:
SELECT observation_name, observed_value, threshold_value, unit, rationale
FROM day_115_distributed_systems_fundamentals.control_results WHERE result='FAIL' ORDER BY weight DESC;

/* Test a failure path, then rerun this file to restore the sample value:
UPDATE day_115_distributed_systems_fundamentals.observations SET observed_value=0
WHERE observation_name='write_acknowledgements';
*/
