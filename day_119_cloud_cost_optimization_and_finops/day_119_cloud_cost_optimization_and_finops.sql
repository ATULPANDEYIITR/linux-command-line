/*
DAY 119: Cloud Cost Optimization and FinOps
Learn cloud billing models, resource optimization, tagging, rightsizing, reserved capacity, and cost governance.
PostgreSQL 14+. Sample evidence only; no live cloud control plane is accessed.
Run with: psql -v ON_ERROR_STOP=1 -d YOUR_DATABASE -f day_119_cloud_cost_optimization_and_finops.sql
*/
BEGIN;
CREATE SCHEMA IF NOT EXISTS day_119_cloud_cost_optimization_and_finops;

CREATE TABLE IF NOT EXISTS day_119_cloud_cost_optimization_and_finops.observations (
    observation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    day_number INTEGER NOT NULL CHECK (day_number = 119),
    observation_name VARCHAR(120) NOT NULL UNIQUE,
    observed_value NUMERIC(18,4) NOT NULL CHECK (observed_value >= 0),
    threshold_value NUMERIC(18,4) NOT NULL CHECK (threshold_value >= 0),
    comparison_rule VARCHAR(3) NOT NULL CHECK (comparison_rule IN ('MIN','MAX')),
    unit VARCHAR(40) NOT NULL,
    weight NUMERIC(8,3) NOT NULL CHECK (weight > 0),
    rationale TEXT NOT NULL,
    measured_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
COMMENT ON TABLE day_119_cloud_cost_optimization_and_finops.observations IS 'Day 119 Cloud Cost Optimization and FinOps: sample operational checks and thresholds.';

INSERT INTO day_119_cloud_cost_optimization_and_finops.observations
(day_number, observation_name, observed_value, threshold_value, comparison_rule, unit, weight, rationale)
VALUES
    (119, 'monthly_cloud_spend', 8200, 9000, 'MAX', 'currency_units', 3, 'Forecast monthly spend must remain within the approved budget.'),
    (119, 'idle_resource_cost', 350, 500, 'MAX', 'currency_units', 2, 'Idle capacity should be identified and reduced.'),
    (119, 'estimated_rightsizing_savings', 12, 10, 'MIN', 'percent', 2, 'The optimization backlog should contain meaningful savings opportunities.'),
    (119, 'untagged_spend_ratio', 1.5, 2, 'MAX', 'percent', 3, 'Unallocated spend must remain below the governance threshold.')
ON CONFLICT (observation_name) DO UPDATE SET
 observed_value=EXCLUDED.observed_value,
 threshold_value=EXCLUDED.threshold_value,
 comparison_rule=EXCLUDED.comparison_rule,
 unit=EXCLUDED.unit, weight=EXCLUDED.weight,
 rationale=EXCLUDED.rationale, measured_at=CURRENT_TIMESTAMP;

CREATE OR REPLACE VIEW day_119_cloud_cost_optimization_and_finops.control_results AS
SELECT observation_id, day_number, observation_name, observed_value,
 threshold_value, comparison_rule, unit, weight, rationale,
 CASE WHEN comparison_rule='MIN' AND observed_value >= threshold_value THEN 'PASS'
      WHEN comparison_rule='MAX' AND observed_value <= threshold_value THEN 'PASS'
      ELSE 'FAIL' END AS result,
 ROUND(observed_value-threshold_value,4) AS variance
FROM day_119_cloud_cost_optimization_and_finops.observations;

CREATE OR REPLACE VIEW day_119_cloud_cost_optimization_and_finops.assessment_summary AS
SELECT day_number, COUNT(*) AS total_controls,
 COUNT(*) FILTER (WHERE result='PASS') AS passed_controls,
 COUNT(*) FILTER (WHERE result='FAIL') AS failed_controls,
 ROUND(100.0 * SUM(weight) FILTER (WHERE result='PASS') / NULLIF(SUM(weight),0),2) AS weighted_pass_percent,
 CASE WHEN COUNT(*) FILTER (WHERE result='FAIL')=0 THEN 'PASS' ELSE 'ATTENTION' END AS overall_status
FROM day_119_cloud_cost_optimization_and_finops.control_results GROUP BY day_number;

CREATE INDEX IF NOT EXISTS idx_observations_day_rule
 ON day_119_cloud_cost_optimization_and_finops.observations(day_number, comparison_rule);
COMMIT;

/* Analysis queries */
-- Detailed results and operational explanations:
SELECT observation_name, observed_value, comparison_rule, threshold_value, unit, result, rationale
FROM day_119_cloud_cost_optimization_and_finops.control_results ORDER BY observation_id;

-- One-row summary:
SELECT * FROM day_119_cloud_cost_optimization_and_finops.assessment_summary;

-- Failed controls requiring attention:
SELECT observation_name, observed_value, threshold_value, unit, rationale
FROM day_119_cloud_cost_optimization_and_finops.control_results WHERE result='FAIL' ORDER BY weight DESC;

/* Test a failure path, then rerun this file to restore the sample value:
UPDATE day_119_cloud_cost_optimization_and_finops.observations SET observed_value=0
WHERE observation_name='monthly_cloud_spend';
*/
