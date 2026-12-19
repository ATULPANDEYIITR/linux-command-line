/*
DAY 109: Monitoring Fundamentals
Understand metrics, monitoring systems, alerts, dashboards, and infrastructure health.
PostgreSQL 14+. Sample evidence only; no live cloud control plane is accessed.
Run with: psql -v ON_ERROR_STOP=1 -d YOUR_DATABASE -f day_109_monitoring_fundamentals.sql
*/
BEGIN;
CREATE SCHEMA IF NOT EXISTS day_109_monitoring_fundamentals;

CREATE TABLE IF NOT EXISTS day_109_monitoring_fundamentals.observations (
    observation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    day_number INTEGER NOT NULL CHECK (day_number = 109),
    observation_name VARCHAR(120) NOT NULL UNIQUE,
    observed_value NUMERIC(18,4) NOT NULL CHECK (observed_value >= 0),
    threshold_value NUMERIC(18,4) NOT NULL CHECK (threshold_value >= 0),
    comparison_rule VARCHAR(3) NOT NULL CHECK (comparison_rule IN ('MIN','MAX')),
    unit VARCHAR(40) NOT NULL,
    weight NUMERIC(8,3) NOT NULL CHECK (weight > 0),
    rationale TEXT NOT NULL,
    measured_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
COMMENT ON TABLE day_109_monitoring_fundamentals.observations IS 'Day 109 Monitoring Fundamentals: sample operational checks and thresholds.';

INSERT INTO day_109_monitoring_fundamentals.observations
(day_number, observation_name, observed_value, threshold_value, comparison_rule, unit, weight, rationale)
VALUES
    (109, 'cpu_utilization', 68, 80, 'MAX', 'percent', 2, 'Sustained CPU use should remain below its warning threshold.'),
    (109, 'memory_utilization', 72, 85, 'MAX', 'percent', 2, 'Memory headroom reduces out-of-memory risk.'),
    (109, 'application_error_rate', 0.4, 1, 'MAX', 'percent', 3, 'Application errors must remain within the service limit.'),
    (109, 'service_availability', 99.95, 99.9, 'MIN', 'percent', 3, 'Availability must meet the defined minimum objective.')
ON CONFLICT (observation_name) DO UPDATE SET
 observed_value=EXCLUDED.observed_value,
 threshold_value=EXCLUDED.threshold_value,
 comparison_rule=EXCLUDED.comparison_rule,
 unit=EXCLUDED.unit, weight=EXCLUDED.weight,
 rationale=EXCLUDED.rationale, measured_at=CURRENT_TIMESTAMP;

CREATE OR REPLACE VIEW day_109_monitoring_fundamentals.control_results AS
SELECT observation_id, day_number, observation_name, observed_value,
 threshold_value, comparison_rule, unit, weight, rationale,
 CASE WHEN comparison_rule='MIN' AND observed_value >= threshold_value THEN 'PASS'
      WHEN comparison_rule='MAX' AND observed_value <= threshold_value THEN 'PASS'
      ELSE 'FAIL' END AS result,
 ROUND(observed_value-threshold_value,4) AS variance
FROM day_109_monitoring_fundamentals.observations;

CREATE OR REPLACE VIEW day_109_monitoring_fundamentals.assessment_summary AS
SELECT day_number, COUNT(*) AS total_controls,
 COUNT(*) FILTER (WHERE result='PASS') AS passed_controls,
 COUNT(*) FILTER (WHERE result='FAIL') AS failed_controls,
 ROUND(100.0 * SUM(weight) FILTER (WHERE result='PASS') / NULLIF(SUM(weight),0),2) AS weighted_pass_percent,
 CASE WHEN COUNT(*) FILTER (WHERE result='FAIL')=0 THEN 'PASS' ELSE 'ATTENTION' END AS overall_status
FROM day_109_monitoring_fundamentals.control_results GROUP BY day_number;

CREATE INDEX IF NOT EXISTS idx_observations_day_rule
 ON day_109_monitoring_fundamentals.observations(day_number, comparison_rule);
COMMIT;

/* Analysis queries */
-- Detailed results and operational explanations:
SELECT observation_name, observed_value, comparison_rule, threshold_value, unit, result, rationale
FROM day_109_monitoring_fundamentals.control_results ORDER BY observation_id;

-- One-row summary:
SELECT * FROM day_109_monitoring_fundamentals.assessment_summary;

-- Failed controls requiring attention:
SELECT observation_name, observed_value, threshold_value, unit, rationale
FROM day_109_monitoring_fundamentals.control_results WHERE result='FAIL' ORDER BY weight DESC;

/* Test a failure path, then rerun this file to restore the sample value:
UPDATE day_109_monitoring_fundamentals.observations SET observed_value=0
WHERE observation_name='cpu_utilization';
*/
