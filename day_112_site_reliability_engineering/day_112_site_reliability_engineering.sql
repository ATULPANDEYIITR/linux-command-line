/*
DAY 112: Site Reliability Engineering
Learn SLIs, SLOs, SLAs, error budgets, incident response, and reliability engineering.
PostgreSQL 14+. Sample evidence only; no live cloud control plane is accessed.
Run with: psql -v ON_ERROR_STOP=1 -d YOUR_DATABASE -f day_112_site_reliability_engineering.sql
*/
BEGIN;
CREATE SCHEMA IF NOT EXISTS day_112_site_reliability_engineering;

CREATE TABLE IF NOT EXISTS day_112_site_reliability_engineering.observations (
    observation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    day_number INTEGER NOT NULL CHECK (day_number = 112),
    observation_name VARCHAR(120) NOT NULL UNIQUE,
    observed_value NUMERIC(18,4) NOT NULL CHECK (observed_value >= 0),
    threshold_value NUMERIC(18,4) NOT NULL CHECK (threshold_value >= 0),
    comparison_rule VARCHAR(3) NOT NULL CHECK (comparison_rule IN ('MIN','MAX')),
    unit VARCHAR(40) NOT NULL,
    weight NUMERIC(8,3) NOT NULL CHECK (weight > 0),
    rationale TEXT NOT NULL,
    measured_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
COMMENT ON TABLE day_112_site_reliability_engineering.observations IS 'Day 112 Site Reliability Engineering: sample operational checks and thresholds.';

INSERT INTO day_112_site_reliability_engineering.observations
(day_number, observation_name, observed_value, threshold_value, comparison_rule, unit, weight, rationale)
VALUES
    (112, 'successful_request_ratio', 99.94, 99.9, 'MIN', 'percent', 3, 'The request success SLI must meet the availability SLO.'),
    (112, 'measurement_window', 30, 30, 'MIN', 'days', 1, 'The evaluation window must match the published SLO window.'),
    (112, 'error_budget_burn_rate', 0.7, 1, 'MAX', 'ratio', 3, 'A burn rate above one consumes budget faster than planned.'),
    (112, 'major_incidents', 2, 3, 'MAX', 'incidents', 2, 'Incident volume is reviewed against the operational tolerance.')
ON CONFLICT (observation_name) DO UPDATE SET
 observed_value=EXCLUDED.observed_value,
 threshold_value=EXCLUDED.threshold_value,
 comparison_rule=EXCLUDED.comparison_rule,
 unit=EXCLUDED.unit, weight=EXCLUDED.weight,
 rationale=EXCLUDED.rationale, measured_at=CURRENT_TIMESTAMP;

CREATE OR REPLACE VIEW day_112_site_reliability_engineering.control_results AS
SELECT observation_id, day_number, observation_name, observed_value,
 threshold_value, comparison_rule, unit, weight, rationale,
 CASE WHEN comparison_rule='MIN' AND observed_value >= threshold_value THEN 'PASS'
      WHEN comparison_rule='MAX' AND observed_value <= threshold_value THEN 'PASS'
      ELSE 'FAIL' END AS result,
 ROUND(observed_value-threshold_value,4) AS variance
FROM day_112_site_reliability_engineering.observations;

CREATE OR REPLACE VIEW day_112_site_reliability_engineering.assessment_summary AS
SELECT day_number, COUNT(*) AS total_controls,
 COUNT(*) FILTER (WHERE result='PASS') AS passed_controls,
 COUNT(*) FILTER (WHERE result='FAIL') AS failed_controls,
 ROUND(100.0 * SUM(weight) FILTER (WHERE result='PASS') / NULLIF(SUM(weight),0),2) AS weighted_pass_percent,
 CASE WHEN COUNT(*) FILTER (WHERE result='FAIL')=0 THEN 'PASS' ELSE 'ATTENTION' END AS overall_status
FROM day_112_site_reliability_engineering.control_results GROUP BY day_number;

CREATE INDEX IF NOT EXISTS idx_observations_day_rule
 ON day_112_site_reliability_engineering.observations(day_number, comparison_rule);
COMMIT;

/* Analysis queries */
-- Detailed results and operational explanations:
SELECT observation_name, observed_value, comparison_rule, threshold_value, unit, result, rationale
FROM day_112_site_reliability_engineering.control_results ORDER BY observation_id;

-- One-row summary:
SELECT * FROM day_112_site_reliability_engineering.assessment_summary;

-- Failed controls requiring attention:
SELECT observation_name, observed_value, threshold_value, unit, rationale
FROM day_112_site_reliability_engineering.control_results WHERE result='FAIL' ORDER BY weight DESC;

/* Test a failure path, then rerun this file to restore the sample value:
UPDATE day_112_site_reliability_engineering.observations SET observed_value=0
WHERE observation_name='successful_request_ratio';
*/
