/*
DAY 116: Microservices Infrastructure
Learn service discovery, API gateways, communication patterns, and infrastructure for microservices.
PostgreSQL 14+. Sample evidence only; no live cloud control plane is accessed.
Run with: psql -v ON_ERROR_STOP=1 -d YOUR_DATABASE -f day_116_microservices_infrastructure.sql
*/
BEGIN;
CREATE SCHEMA IF NOT EXISTS day_116_microservices_infrastructure;

CREATE TABLE IF NOT EXISTS day_116_microservices_infrastructure.observations (
    observation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    day_number INTEGER NOT NULL CHECK (day_number = 116),
    observation_name VARCHAR(120) NOT NULL UNIQUE,
    observed_value NUMERIC(18,4) NOT NULL CHECK (observed_value >= 0),
    threshold_value NUMERIC(18,4) NOT NULL CHECK (threshold_value >= 0),
    comparison_rule VARCHAR(3) NOT NULL CHECK (comparison_rule IN ('MIN','MAX')),
    unit VARCHAR(40) NOT NULL,
    weight NUMERIC(8,3) NOT NULL CHECK (weight > 0),
    rationale TEXT NOT NULL,
    measured_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
COMMENT ON TABLE day_116_microservices_infrastructure.observations IS 'Day 116 Microservices Infrastructure: sample operational checks and thresholds.';

INSERT INTO day_116_microservices_infrastructure.observations
(day_number, observation_name, observed_value, threshold_value, comparison_rule, unit, weight, rationale)
VALUES
    (116, 'healthy_service_instances', 4, 3, 'MIN', 'instances', 3, 'Routing requires a minimum healthy backend pool.'),
    (116, 'gateway_p95_latency', 85, 150, 'MAX', 'milliseconds', 2, 'Gateway overhead must remain within the latency budget.'),
    (116, 'service_discovery_coverage', 100, 99, 'MIN', 'percent', 2, 'All critical services must be discoverable.'),
    (116, 'authentication_failure_rate', 0.1, 1, 'MAX', 'percent', 3, 'Service identity and authorization failures must remain low.')
ON CONFLICT (observation_name) DO UPDATE SET
 observed_value=EXCLUDED.observed_value,
 threshold_value=EXCLUDED.threshold_value,
 comparison_rule=EXCLUDED.comparison_rule,
 unit=EXCLUDED.unit, weight=EXCLUDED.weight,
 rationale=EXCLUDED.rationale, measured_at=CURRENT_TIMESTAMP;

CREATE OR REPLACE VIEW day_116_microservices_infrastructure.control_results AS
SELECT observation_id, day_number, observation_name, observed_value,
 threshold_value, comparison_rule, unit, weight, rationale,
 CASE WHEN comparison_rule='MIN' AND observed_value >= threshold_value THEN 'PASS'
      WHEN comparison_rule='MAX' AND observed_value <= threshold_value THEN 'PASS'
      ELSE 'FAIL' END AS result,
 ROUND(observed_value-threshold_value,4) AS variance
FROM day_116_microservices_infrastructure.observations;

CREATE OR REPLACE VIEW day_116_microservices_infrastructure.assessment_summary AS
SELECT day_number, COUNT(*) AS total_controls,
 COUNT(*) FILTER (WHERE result='PASS') AS passed_controls,
 COUNT(*) FILTER (WHERE result='FAIL') AS failed_controls,
 ROUND(100.0 * SUM(weight) FILTER (WHERE result='PASS') / NULLIF(SUM(weight),0),2) AS weighted_pass_percent,
 CASE WHEN COUNT(*) FILTER (WHERE result='FAIL')=0 THEN 'PASS' ELSE 'ATTENTION' END AS overall_status
FROM day_116_microservices_infrastructure.control_results GROUP BY day_number;

CREATE INDEX IF NOT EXISTS idx_observations_day_rule
 ON day_116_microservices_infrastructure.observations(day_number, comparison_rule);
COMMIT;

/* Analysis queries */
-- Detailed results and operational explanations:
SELECT observation_name, observed_value, comparison_rule, threshold_value, unit, result, rationale
FROM day_116_microservices_infrastructure.control_results ORDER BY observation_id;

-- One-row summary:
SELECT * FROM day_116_microservices_infrastructure.assessment_summary;

-- Failed controls requiring attention:
SELECT observation_name, observed_value, threshold_value, unit, rationale
FROM day_116_microservices_infrastructure.control_results WHERE result='FAIL' ORDER BY weight DESC;

/* Test a failure path, then rerun this file to restore the sample value:
UPDATE day_116_microservices_infrastructure.observations SET observed_value=0
WHERE observation_name='healthy_service_instances';
*/
