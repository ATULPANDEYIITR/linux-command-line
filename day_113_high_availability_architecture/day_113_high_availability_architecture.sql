/*
DAY 113: High Availability Architecture
Design systems that tolerate failures through redundancy, replication, and automated recovery.
PostgreSQL 14+. Sample evidence only; no live cloud control plane is accessed.
Run with: psql -v ON_ERROR_STOP=1 -d YOUR_DATABASE -f day_113_high_availability_architecture.sql
*/
BEGIN;
CREATE SCHEMA IF NOT EXISTS day_113_high_availability_architecture;

CREATE TABLE IF NOT EXISTS day_113_high_availability_architecture.observations (
    observation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    day_number INTEGER NOT NULL CHECK (day_number = 113),
    observation_name VARCHAR(120) NOT NULL UNIQUE,
    observed_value NUMERIC(18,4) NOT NULL CHECK (observed_value >= 0),
    threshold_value NUMERIC(18,4) NOT NULL CHECK (threshold_value >= 0),
    comparison_rule VARCHAR(3) NOT NULL CHECK (comparison_rule IN ('MIN','MAX')),
    unit VARCHAR(40) NOT NULL,
    weight NUMERIC(8,3) NOT NULL CHECK (weight > 0),
    rationale TEXT NOT NULL,
    measured_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
COMMENT ON TABLE day_113_high_availability_architecture.observations IS 'Day 113 High Availability Architecture: sample operational checks and thresholds.';

INSERT INTO day_113_high_availability_architecture.observations
(day_number, observation_name, observed_value, threshold_value, comparison_rule, unit, weight, rationale)
VALUES
    (113, 'healthy_availability_zones', 2, 2, 'MIN', 'zones', 3, 'At least two independent zones must remain healthy.'),
    (113, 'replicas_per_zone', 3, 2, 'MIN', 'replicas', 2, 'Each active zone must have sufficient replica capacity.'),
    (113, 'automated_failover_time', 18, 30, 'MAX', 'seconds', 3, 'Failover must complete within the recovery target.'),
    (113, 'durability_target', 99.999, 99.99, 'MIN', 'percent', 2, 'The data durability design must meet the stated target.')
ON CONFLICT (observation_name) DO UPDATE SET
 observed_value=EXCLUDED.observed_value,
 threshold_value=EXCLUDED.threshold_value,
 comparison_rule=EXCLUDED.comparison_rule,
 unit=EXCLUDED.unit, weight=EXCLUDED.weight,
 rationale=EXCLUDED.rationale, measured_at=CURRENT_TIMESTAMP;

CREATE OR REPLACE VIEW day_113_high_availability_architecture.control_results AS
SELECT observation_id, day_number, observation_name, observed_value,
 threshold_value, comparison_rule, unit, weight, rationale,
 CASE WHEN comparison_rule='MIN' AND observed_value >= threshold_value THEN 'PASS'
      WHEN comparison_rule='MAX' AND observed_value <= threshold_value THEN 'PASS'
      ELSE 'FAIL' END AS result,
 ROUND(observed_value-threshold_value,4) AS variance
FROM day_113_high_availability_architecture.observations;

CREATE OR REPLACE VIEW day_113_high_availability_architecture.assessment_summary AS
SELECT day_number, COUNT(*) AS total_controls,
 COUNT(*) FILTER (WHERE result='PASS') AS passed_controls,
 COUNT(*) FILTER (WHERE result='FAIL') AS failed_controls,
 ROUND(100.0 * SUM(weight) FILTER (WHERE result='PASS') / NULLIF(SUM(weight),0),2) AS weighted_pass_percent,
 CASE WHEN COUNT(*) FILTER (WHERE result='FAIL')=0 THEN 'PASS' ELSE 'ATTENTION' END AS overall_status
FROM day_113_high_availability_architecture.control_results GROUP BY day_number;

CREATE INDEX IF NOT EXISTS idx_observations_day_rule
 ON day_113_high_availability_architecture.observations(day_number, comparison_rule);
COMMIT;

/* Analysis queries */
-- Detailed results and operational explanations:
SELECT observation_name, observed_value, comparison_rule, threshold_value, unit, result, rationale
FROM day_113_high_availability_architecture.control_results ORDER BY observation_id;

-- One-row summary:
SELECT * FROM day_113_high_availability_architecture.assessment_summary;

-- Failed controls requiring attention:
SELECT observation_name, observed_value, threshold_value, unit, rationale
FROM day_113_high_availability_architecture.control_results WHERE result='FAIL' ORDER BY weight DESC;

/* Test a failure path, then rerun this file to restore the sample value:
UPDATE day_113_high_availability_architecture.observations SET observed_value=0
WHERE observation_name='healthy_availability_zones';
*/
