/*
DAY 114: Fault-Tolerant Systems
Learn failure domains, graceful degradation, retries, circuit breakers, and resilience patterns.
PostgreSQL 14+. Sample evidence only; no live cloud control plane is accessed.
Run with: psql -v ON_ERROR_STOP=1 -d YOUR_DATABASE -f day_114_fault_tolerant_systems.sql
*/
BEGIN;
CREATE SCHEMA IF NOT EXISTS day_114_fault_tolerant_systems;

CREATE TABLE IF NOT EXISTS day_114_fault_tolerant_systems.observations (
    observation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    day_number INTEGER NOT NULL CHECK (day_number = 114),
    observation_name VARCHAR(120) NOT NULL UNIQUE,
    observed_value NUMERIC(18,4) NOT NULL CHECK (observed_value >= 0),
    threshold_value NUMERIC(18,4) NOT NULL CHECK (threshold_value >= 0),
    comparison_rule VARCHAR(3) NOT NULL CHECK (comparison_rule IN ('MIN','MAX')),
    unit VARCHAR(40) NOT NULL,
    weight NUMERIC(8,3) NOT NULL CHECK (weight > 0),
    rationale TEXT NOT NULL,
    measured_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
COMMENT ON TABLE day_114_fault_tolerant_systems.observations IS 'Day 114 Fault-Tolerant Systems: sample operational checks and thresholds.';

INSERT INTO day_114_fault_tolerant_systems.observations
(day_number, observation_name, observed_value, threshold_value, comparison_rule, unit, weight, rationale)
VALUES
    (114, 'transient_failure_recovery', 98, 95, 'MIN', 'percent', 3, 'Transient failures should recover within the retry policy.'),
    (114, 'maximum_retry_attempts', 3, 3, 'MAX', 'attempts', 2, 'Retries must be bounded to avoid retry storms.'),
    (114, 'circuit_recovery_time', 15, 30, 'MAX', 'seconds', 2, 'The circuit should re-evaluate dependencies within the recovery window.'),
    (114, 'cascading_failure_count', 0, 0, 'MAX', 'failures', 3, 'A local fault must not spread across unrelated components.')
ON CONFLICT (observation_name) DO UPDATE SET
 observed_value=EXCLUDED.observed_value,
 threshold_value=EXCLUDED.threshold_value,
 comparison_rule=EXCLUDED.comparison_rule,
 unit=EXCLUDED.unit, weight=EXCLUDED.weight,
 rationale=EXCLUDED.rationale, measured_at=CURRENT_TIMESTAMP;

CREATE OR REPLACE VIEW day_114_fault_tolerant_systems.control_results AS
SELECT observation_id, day_number, observation_name, observed_value,
 threshold_value, comparison_rule, unit, weight, rationale,
 CASE WHEN comparison_rule='MIN' AND observed_value >= threshold_value THEN 'PASS'
      WHEN comparison_rule='MAX' AND observed_value <= threshold_value THEN 'PASS'
      ELSE 'FAIL' END AS result,
 ROUND(observed_value-threshold_value,4) AS variance
FROM day_114_fault_tolerant_systems.observations;

CREATE OR REPLACE VIEW day_114_fault_tolerant_systems.assessment_summary AS
SELECT day_number, COUNT(*) AS total_controls,
 COUNT(*) FILTER (WHERE result='PASS') AS passed_controls,
 COUNT(*) FILTER (WHERE result='FAIL') AS failed_controls,
 ROUND(100.0 * SUM(weight) FILTER (WHERE result='PASS') / NULLIF(SUM(weight),0),2) AS weighted_pass_percent,
 CASE WHEN COUNT(*) FILTER (WHERE result='FAIL')=0 THEN 'PASS' ELSE 'ATTENTION' END AS overall_status
FROM day_114_fault_tolerant_systems.control_results GROUP BY day_number;

CREATE INDEX IF NOT EXISTS idx_observations_day_rule
 ON day_114_fault_tolerant_systems.observations(day_number, comparison_rule);
COMMIT;

/* Analysis queries */
-- Detailed results and operational explanations:
SELECT observation_name, observed_value, comparison_rule, threshold_value, unit, result, rationale
FROM day_114_fault_tolerant_systems.control_results ORDER BY observation_id;

-- One-row summary:
SELECT * FROM day_114_fault_tolerant_systems.assessment_summary;

-- Failed controls requiring attention:
SELECT observation_name, observed_value, threshold_value, unit, rationale
FROM day_114_fault_tolerant_systems.control_results WHERE result='FAIL' ORDER BY weight DESC;

/* Test a failure path, then rerun this file to restore the sample value:
UPDATE day_114_fault_tolerant_systems.observations SET observed_value=0
WHERE observation_name='transient_failure_recovery';
*/
