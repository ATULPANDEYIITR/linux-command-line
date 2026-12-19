/*
DAY 117: Event-Driven Architecture
Study message queues, event streams, asynchronous communication, and event processing infrastructure.
PostgreSQL 14+. Sample evidence only; no live cloud control plane is accessed.
Run with: psql -v ON_ERROR_STOP=1 -d YOUR_DATABASE -f day_117_event_driven_architecture.sql
*/
BEGIN;
CREATE SCHEMA IF NOT EXISTS day_117_event_driven_architecture;

CREATE TABLE IF NOT EXISTS day_117_event_driven_architecture.observations (
    observation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    day_number INTEGER NOT NULL CHECK (day_number = 117),
    observation_name VARCHAR(120) NOT NULL UNIQUE,
    observed_value NUMERIC(18,4) NOT NULL CHECK (observed_value >= 0),
    threshold_value NUMERIC(18,4) NOT NULL CHECK (threshold_value >= 0),
    comparison_rule VARCHAR(3) NOT NULL CHECK (comparison_rule IN ('MIN','MAX')),
    unit VARCHAR(40) NOT NULL,
    weight NUMERIC(8,3) NOT NULL CHECK (weight > 0),
    rationale TEXT NOT NULL,
    measured_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
COMMENT ON TABLE day_117_event_driven_architecture.observations IS 'Day 117 Event-Driven Architecture: sample operational checks and thresholds.';

INSERT INTO day_117_event_driven_architecture.observations
(day_number, observation_name, observed_value, threshold_value, comparison_rule, unit, weight, rationale)
VALUES
    (117, 'event_delivery_success', 99.8, 99, 'MIN', 'percent', 3, 'The broker-to-consumer delivery rate must meet the target.'),
    (117, 'duplicate_handling_success', 100, 100, 'MIN', 'percent', 3, 'Consumers must process repeated deliveries idempotently.'),
    (117, 'dead_letter_backlog', 0, 0, 'MAX', 'events', 2, 'Unprocessable events must be bounded and investigated.'),
    (117, 'retry_recovery_success', 97, 95, 'MIN', 'percent', 2, 'Transient processing errors should recover under bounded retries.')
ON CONFLICT (observation_name) DO UPDATE SET
 observed_value=EXCLUDED.observed_value,
 threshold_value=EXCLUDED.threshold_value,
 comparison_rule=EXCLUDED.comparison_rule,
 unit=EXCLUDED.unit, weight=EXCLUDED.weight,
 rationale=EXCLUDED.rationale, measured_at=CURRENT_TIMESTAMP;

CREATE OR REPLACE VIEW day_117_event_driven_architecture.control_results AS
SELECT observation_id, day_number, observation_name, observed_value,
 threshold_value, comparison_rule, unit, weight, rationale,
 CASE WHEN comparison_rule='MIN' AND observed_value >= threshold_value THEN 'PASS'
      WHEN comparison_rule='MAX' AND observed_value <= threshold_value THEN 'PASS'
      ELSE 'FAIL' END AS result,
 ROUND(observed_value-threshold_value,4) AS variance
FROM day_117_event_driven_architecture.observations;

CREATE OR REPLACE VIEW day_117_event_driven_architecture.assessment_summary AS
SELECT day_number, COUNT(*) AS total_controls,
 COUNT(*) FILTER (WHERE result='PASS') AS passed_controls,
 COUNT(*) FILTER (WHERE result='FAIL') AS failed_controls,
 ROUND(100.0 * SUM(weight) FILTER (WHERE result='PASS') / NULLIF(SUM(weight),0),2) AS weighted_pass_percent,
 CASE WHEN COUNT(*) FILTER (WHERE result='FAIL')=0 THEN 'PASS' ELSE 'ATTENTION' END AS overall_status
FROM day_117_event_driven_architecture.control_results GROUP BY day_number;

CREATE INDEX IF NOT EXISTS idx_observations_day_rule
 ON day_117_event_driven_architecture.observations(day_number, comparison_rule);
COMMIT;

/* Analysis queries */
-- Detailed results and operational explanations:
SELECT observation_name, observed_value, comparison_rule, threshold_value, unit, result, rationale
FROM day_117_event_driven_architecture.control_results ORDER BY observation_id;

-- One-row summary:
SELECT * FROM day_117_event_driven_architecture.assessment_summary;

-- Failed controls requiring attention:
SELECT observation_name, observed_value, threshold_value, unit, rationale
FROM day_117_event_driven_architecture.control_results WHERE result='FAIL' ORDER BY weight DESC;

/* Test a failure path, then rerun this file to restore the sample value:
UPDATE day_117_event_driven_architecture.observations SET observed_value=0
WHERE observation_name='event_delivery_success';
*/
