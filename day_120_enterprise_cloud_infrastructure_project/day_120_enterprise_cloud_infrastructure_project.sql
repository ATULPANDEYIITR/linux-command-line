/*
DAY 120: Enterprise Cloud Infrastructure Project
Design an enterprise-grade infrastructure using networking, compute, containers, Kubernetes, databases, security, Infrastructure as Code, CI/CD, monitoring, disaster recovery, high availability, and cost optimization.
PostgreSQL 14+. Sample evidence only; no live cloud control plane is accessed.
Run with: psql -v ON_ERROR_STOP=1 -d YOUR_DATABASE -f day_120_enterprise_cloud_infrastructure_project.sql
*/
BEGIN;
CREATE SCHEMA IF NOT EXISTS day_120_enterprise_cloud_infrastructure_project;

CREATE TABLE IF NOT EXISTS day_120_enterprise_cloud_infrastructure_project.observations (
    observation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    day_number INTEGER NOT NULL CHECK (day_number = 120),
    observation_name VARCHAR(120) NOT NULL UNIQUE,
    observed_value NUMERIC(18,4) NOT NULL CHECK (observed_value >= 0),
    threshold_value NUMERIC(18,4) NOT NULL CHECK (threshold_value >= 0),
    comparison_rule VARCHAR(3) NOT NULL CHECK (comparison_rule IN ('MIN','MAX')),
    unit VARCHAR(40) NOT NULL,
    weight NUMERIC(8,3) NOT NULL CHECK (weight > 0),
    rationale TEXT NOT NULL,
    measured_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
COMMENT ON TABLE day_120_enterprise_cloud_infrastructure_project.observations IS 'Day 120 Enterprise Cloud Infrastructure Project: sample operational checks and thresholds.';

INSERT INTO day_120_enterprise_cloud_infrastructure_project.observations
(day_number, observation_name, observed_value, threshold_value, comparison_rule, unit, weight, rationale)
VALUES
    (120, 'architecture_readiness_score', 92, 90, 'MIN', 'percent', 2, 'The architecture review must pass its design-readiness gate.'),
    (120, 'security_control_coverage', 100, 100, 'MIN', 'percent', 3, 'All mandatory security controls must be mapped and validated.'),
    (120, 'disaster_recovery_time', 24, 30, 'MAX', 'hours', 2, 'Recovery time must remain within the enterprise RTO.'),
    (120, 'monthly_cost_variance', 4, 5, 'MAX', 'percent', 1, 'Forecast cost variance must remain controlled.'),
    (120, 'observability_coverage', 96, 95, 'MIN', 'percent', 2, 'Critical workloads must emit usable metrics, logs and traces.'),
    (120, 'availability_design_target', 99.99, 99.95, 'MIN', 'percent', 3, 'The architecture must meet its stated availability objective.')
ON CONFLICT (observation_name) DO UPDATE SET
 observed_value=EXCLUDED.observed_value,
 threshold_value=EXCLUDED.threshold_value,
 comparison_rule=EXCLUDED.comparison_rule,
 unit=EXCLUDED.unit, weight=EXCLUDED.weight,
 rationale=EXCLUDED.rationale, measured_at=CURRENT_TIMESTAMP;

CREATE OR REPLACE VIEW day_120_enterprise_cloud_infrastructure_project.control_results AS
SELECT observation_id, day_number, observation_name, observed_value,
 threshold_value, comparison_rule, unit, weight, rationale,
 CASE WHEN comparison_rule='MIN' AND observed_value >= threshold_value THEN 'PASS'
      WHEN comparison_rule='MAX' AND observed_value <= threshold_value THEN 'PASS'
      ELSE 'FAIL' END AS result,
 ROUND(observed_value-threshold_value,4) AS variance
FROM day_120_enterprise_cloud_infrastructure_project.observations;

CREATE OR REPLACE VIEW day_120_enterprise_cloud_infrastructure_project.assessment_summary AS
SELECT day_number, COUNT(*) AS total_controls,
 COUNT(*) FILTER (WHERE result='PASS') AS passed_controls,
 COUNT(*) FILTER (WHERE result='FAIL') AS failed_controls,
 ROUND(100.0 * SUM(weight) FILTER (WHERE result='PASS') / NULLIF(SUM(weight),0),2) AS weighted_pass_percent,
 CASE WHEN COUNT(*) FILTER (WHERE result='FAIL')=0 THEN 'PASS' ELSE 'ATTENTION' END AS overall_status
FROM day_120_enterprise_cloud_infrastructure_project.control_results GROUP BY day_number;

CREATE INDEX IF NOT EXISTS idx_observations_day_rule
 ON day_120_enterprise_cloud_infrastructure_project.observations(day_number, comparison_rule);
COMMIT;

/* Analysis queries */
-- Detailed results and operational explanations:
SELECT observation_name, observed_value, comparison_rule, threshold_value, unit, result, rationale
FROM day_120_enterprise_cloud_infrastructure_project.control_results ORDER BY observation_id;

-- One-row summary:
SELECT * FROM day_120_enterprise_cloud_infrastructure_project.assessment_summary;

-- Failed controls requiring attention:
SELECT observation_name, observed_value, threshold_value, unit, rationale
FROM day_120_enterprise_cloud_infrastructure_project.control_results WHERE result='FAIL' ORDER BY weight DESC;

/* Test a failure path, then rerun this file to restore the sample value:
UPDATE day_120_enterprise_cloud_infrastructure_project.observations SET observed_value=0
WHERE observation_name='architecture_readiness_score';
*/
