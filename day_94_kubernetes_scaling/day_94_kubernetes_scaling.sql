/*
 * KUBERNETES SCALING AND RESOURCE GOVERNANCE
 *
 * PostgreSQL 14+
 *
 * Models:
 * - Kubernetes clusters
 * - Worker nodes
 * - Namespaces
 * - Deployments
 * - Pods
 * - Resource requests and limits
 * - HPA policies and decisions
 * - VPA recommendations
 * - Cluster scaling events
 * - Metrics collection
 * - Scheduling outcomes
 * - Resource governance
 *
 * The schema models control-plane decisions.
 * It is not a replacement for Kubernetes controllers.
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS k8s_governance;

SET search_path TO k8s_governance, public;

-- ============================================================
-- ENUMERATED DOMAIN STATES
-- ============================================================

CREATE TYPE node_status AS ENUM (
    'ready',
    'not_ready',
    'cordoned',
    'draining',
    'terminated'
);

CREATE TYPE pod_status AS ENUM (
    'pending',
    'running',
    'succeeded',
    'failed',
    'terminated'
);

CREATE TYPE scaling_type AS ENUM (
    'horizontal',
    'vertical',
    'cluster'
);

CREATE TYPE scaling_action AS ENUM (
    'scale_up',
    'scale_down',
    'stable',
    'blocked',
    'recommendation'
);

CREATE TYPE metric_status AS ENUM (
    'available',
    'missing',
    'invalid',
    'stale'
);

CREATE TYPE scheduling_status AS ENUM (
    'scheduled',
    'unscheduled',
    'evicted'
);

-- ============================================================
-- CLUSTER AND NODE MANAGEMENT
-- ============================================================

CREATE TABLE clusters (
    cluster_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_name VARCHAR(100) NOT NULL UNIQUE,
    region VARCHAR(100) NOT NULL,
    environment VARCHAR(30) NOT NULL,
    max_nodes INTEGER NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (max_nodes >= 1),
    CHECK (environment IN ('development', 'staging', 'production'))
);

CREATE TABLE namespaces (
    namespace_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_id BIGINT NOT NULL
        REFERENCES clusters(cluster_id),
    namespace_name VARCHAR(63) NOT NULL,
    environment VARCHAR(30) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (cluster_id, namespace_name)
);

CREATE TABLE nodes (
    node_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_id BIGINT NOT NULL
        REFERENCES clusters(cluster_id),
    node_name VARCHAR(100) NOT NULL,
    cpu_capacity NUMERIC(12,3) NOT NULL,
    memory_capacity_mib NUMERIC(14,2) NOT NULL,
    status node_status NOT NULL DEFAULT 'ready',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (cluster_id, node_name),

    CHECK (cpu_capacity > 0),
    CHECK (memory_capacity_mib > 0)
);

CREATE INDEX idx_nodes_cluster_status
ON nodes(cluster_id, status);

-- ============================================================
-- DEPLOYMENTS AND RESOURCE CONFIGURATION
-- ============================================================

CREATE TABLE deployments (
    deployment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id),
    deployment_name VARCHAR(100) NOT NULL,
    desired_replicas INTEGER NOT NULL DEFAULT 1,
    cpu_request NUMERIC(12,3) NOT NULL,
    memory_request_mib NUMERIC(14,2) NOT NULL,
    cpu_limit NUMERIC(12,3) NOT NULL,
    memory_limit_mib NUMERIC(14,2) NOT NULL,
    generation BIGINT NOT NULL DEFAULT 1,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(namespace_id, deployment_name),

    CHECK (desired_replicas >= 0),
    CHECK (cpu_request > 0),
    CHECK (memory_request_mib > 0),
    CHECK (cpu_limit >= cpu_request),
    CHECK (memory_limit_mib >= memory_request_mib),
    CHECK (generation >= 1)
);

CREATE INDEX idx_deployments_namespace
ON deployments(namespace_id);

-- ============================================================
-- POD LIFECYCLE AND SCHEDULING
-- ============================================================

CREATE TABLE pods (
    pod_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id),
    node_id BIGINT
        REFERENCES nodes(node_id),
    pod_name VARCHAR(120) NOT NULL UNIQUE,
    status pod_status NOT NULL DEFAULT 'pending',
    scheduling_status scheduling_status
        NOT NULL DEFAULT 'unscheduled',
    restart_count INTEGER NOT NULL DEFAULT 0,
    ready BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    terminated_at TIMESTAMPTZ,

    CHECK (restart_count >= 0),

    CHECK (
        (scheduling_status = 'scheduled' AND node_id IS NOT NULL)
        OR
        (scheduling_status <> 'scheduled')
    ),

    CHECK (
        status <> 'running' OR node_id IS NOT NULL
    ),

    CHECK (
        status = 'running' OR ready = FALSE
    )
);

CREATE INDEX idx_pods_deployment_status
ON pods(deployment_id, status);

CREATE INDEX idx_pods_node_status
ON pods(node_id, status);

CREATE INDEX idx_pods_pending
ON pods(created_at)
WHERE scheduling_status = 'unscheduled'
AND status = 'pending';

-- ============================================================
-- RESOURCE METRICS
-- ============================================================

CREATE TABLE pod_metrics (
    metric_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pod_id BIGINT NOT NULL
        REFERENCES pods(pod_id),
    cpu_usage NUMERIC(12,3) NOT NULL,
    memory_usage_mib NUMERIC(14,2) NOT NULL,
    cpu_utilization_pct NUMERIC(8,2),
    memory_utilization_pct NUMERIC(8,2),
    collection_status metric_status NOT NULL DEFAULT 'available',
    collected_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (cpu_usage >= 0),
    CHECK (memory_usage_mib >= 0),
    CHECK (
        cpu_utilization_pct IS NULL
        OR cpu_utilization_pct >= 0
    ),
    CHECK (
        memory_utilization_pct IS NULL
        OR memory_utilization_pct >= 0
    )
);

CREATE INDEX idx_metrics_pod_time
ON pod_metrics(pod_id, collected_at DESC);

CREATE INDEX idx_metrics_time
ON pod_metrics(collected_at DESC);

-- ============================================================
-- HORIZONTAL POD AUTOSCALING
-- ============================================================

CREATE TABLE hpa_policies (
    hpa_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    deployment_id BIGINT NOT NULL UNIQUE
        REFERENCES deployments(deployment_id),
    min_replicas INTEGER NOT NULL,
    max_replicas INTEGER NOT NULL,
    target_cpu_pct NUMERIC(6,2) NOT NULL,
    target_memory_pct NUMERIC(6,2),
    tolerance_pct NUMERIC(6,2) NOT NULL DEFAULT 10,
    max_scale_up INTEGER NOT NULL DEFAULT 4,
    max_scale_down INTEGER NOT NULL DEFAULT 2,
    enabled BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (min_replicas >= 1),
    CHECK (max_replicas >= min_replicas),
    CHECK (target_cpu_pct > 0 AND target_cpu_pct <= 100),
    CHECK (
        target_memory_pct IS NULL
        OR target_memory_pct BETWEEN 1 AND 100
    ),
    CHECK (tolerance_pct >= 0 AND tolerance_pct < 100),
    CHECK (max_scale_up >= 1),
    CHECK (max_scale_down >= 1)
);

CREATE TABLE hpa_decisions (
    decision_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    hpa_id BIGINT NOT NULL
        REFERENCES hpa_policies(hpa_id),
    current_replicas INTEGER NOT NULL,
    desired_replicas INTEGER NOT NULL,
    observed_cpu_pct NUMERIC(8,2),
    observed_memory_pct NUMERIC(8,2),
    action scaling_action NOT NULL,
    reason TEXT NOT NULL,
    evaluated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (current_replicas >= 0),
    CHECK (desired_replicas >= 0)
);

CREATE INDEX idx_hpa_decisions_history
ON hpa_decisions(hpa_id, evaluated_at DESC);

-- ============================================================
-- VERTICAL POD AUTOSCALING
-- ============================================================

CREATE TABLE vpa_policies (
    vpa_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    deployment_id BIGINT NOT NULL UNIQUE
        REFERENCES deployments(deployment_id),
    update_mode VARCHAR(30) NOT NULL DEFAULT 'Off',
    percentile NUMERIC(5,2) NOT NULL DEFAULT 90,
    safety_margin NUMERIC(5,2) NOT NULL DEFAULT 20,
    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    CHECK (update_mode IN ('Off', 'Initial', 'Recreate', 'Auto')),
    CHECK (percentile > 0 AND percentile <= 100),
    CHECK (safety_margin >= 0 AND safety_margin <= 100)
);

CREATE TABLE vpa_recommendations (
    recommendation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    vpa_id BIGINT NOT NULL
        REFERENCES vpa_policies(vpa_id),
    recommended_cpu NUMERIC(12,3) NOT NULL,
    recommended_memory_mib NUMERIC(14,2) NOT NULL,
    reason TEXT NOT NULL,
    generated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (recommended_cpu > 0),
    CHECK (recommended_memory_mib > 0)
);

-- ============================================================
-- CLUSTER AUTOSCALING
-- ============================================================

CREATE TABLE cluster_scaling_events (
    event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_id BIGINT NOT NULL
        REFERENCES clusters(cluster_id),
    action scaling_action NOT NULL,
    previous_node_count INTEGER NOT NULL,
    desired_node_count INTEGER NOT NULL,
    reason TEXT NOT NULL,
    occurred_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (previous_node_count >= 0),
    CHECK (desired_node_count >= 0)
);

-- ============================================================
-- RESOURCE VALIDATION TRIGGER
-- ============================================================

CREATE OR REPLACE FUNCTION validate_deployment_resource_change()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.cpu_request > NEW.cpu_limit THEN
        RAISE EXCEPTION
            'CPU request (%) exceeds CPU limit (%)',
            NEW.cpu_request,
            NEW.cpu_limit;
    END IF;

    IF NEW.memory_request_mib > NEW.memory_limit_mib THEN
        RAISE EXCEPTION
            'Memory request exceeds memory limit';
    END IF;

    NEW.updated_at := NOW();

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_deployment_resources
BEFORE INSERT OR UPDATE ON deployments
FOR EACH ROW
EXECUTE FUNCTION validate_deployment_resource_change();

-- ============================================================
-- HPA RECONCILIATION FUNCTION
-- ============================================================

CREATE OR REPLACE FUNCTION evaluate_hpa(
    p_hpa_id BIGINT
)
RETURNS TABLE (
    current_count INTEGER,
    recommended_count INTEGER,
    selected_action scaling_action,
    explanation TEXT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_policy hpa_policies%ROWTYPE;
    v_deployment deployments%ROWTYPE;

    v_cpu NUMERIC;
    v_memory NUMERIC;
    v_ratio NUMERIC;
    v_desired INTEGER;
    v_current INTEGER;
BEGIN
    SELECT *
    INTO v_policy
    FROM hpa_policies
    WHERE hpa_id = p_hpa_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'HPA policy % does not exist', p_hpa_id;
    END IF;

    IF NOT v_policy.enabled THEN
        RAISE EXCEPTION 'HPA policy is disabled';
    END IF;

    SELECT *
    INTO v_deployment
    FROM deployments
    WHERE deployment_id = v_policy.deployment_id
    FOR UPDATE;

    SELECT
        AVG(pm.cpu_utilization_pct),
        AVG(pm.memory_utilization_pct)
    INTO v_cpu, v_memory
    FROM pods p
    JOIN pod_metrics pm ON pm.pod_id = p.pod_id
    WHERE p.deployment_id = v_policy.deployment_id
      AND p.status = 'running'
      AND p.ready = TRUE
      AND pm.collection_status = 'available'
      AND pm.collected_at >= NOW() - INTERVAL '5 minutes';

    IF v_cpu IS NULL THEN
        RAISE EXCEPTION
            'No recent valid CPU metrics available';
    END IF;

    IF v_policy.target_memory_pct IS NOT NULL
       AND v_memory IS NULL THEN
        RAISE EXCEPTION
            'Memory metrics required by policy are unavailable';
    END IF;

    v_current := v_deployment.desired_replicas;

    v_ratio := v_cpu / v_policy.target_cpu_pct;

    IF v_policy.target_memory_pct IS NOT NULL THEN
        v_ratio := GREATEST(
            v_ratio,
            v_memory / v_policy.target_memory_pct
        );
    END IF;

    IF ABS(v_ratio - 1) * 100 <= v_policy.tolerance_pct THEN
        v_desired := v_current;
    ELSE
        v_desired := CEIL(v_current * v_ratio)::INTEGER;
    END IF;

    IF v_desired > v_current THEN
        v_desired := LEAST(
            v_desired,
            v_current + v_policy.max_scale_up
        );
    ELSIF v_desired < v_current THEN
        v_desired := GREATEST(
            v_desired,
            v_current - v_policy.max_scale_down
        );
    END IF;

    v_desired := GREATEST(
        v_policy.min_replicas,
        LEAST(v_desired, v_policy.max_replicas)
    );

    current_count := v_current;
    recommended_count := v_desired;

    IF v_desired > v_current THEN
        selected_action := 'scale_up';
        explanation := 'Resource utilization exceeds target';
    ELSIF v_desired < v_current THEN
        selected_action := 'scale_down';
        explanation := 'Resource utilization is below target';
    ELSE
        selected_action := 'stable';
        explanation := 'Replica count remains within policy';
    END IF;

    INSERT INTO hpa_decisions (
        hpa_id,
        current_replicas,
        desired_replicas,
        observed_cpu_pct,
        observed_memory_pct,
        action,
        reason
    )
    VALUES (
        p_hpa_id,
        v_current,
        v_desired,
        v_cpu,
        v_memory,
        selected_action,
        explanation
    );

    RETURN NEXT;
END;
$$;

-- ============================================================
-- VPA RECOMMENDATION FUNCTION
-- ============================================================

CREATE OR REPLACE FUNCTION generate_vpa_recommendation(
    p_vpa_id BIGINT
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_policy vpa_policies%ROWTYPE;
    v_deployment deployments%ROWTYPE;

    v_cpu NUMERIC;
    v_memory NUMERIC;

    v_cpu_limit NUMERIC;
    v_memory_limit NUMERIC;

    v_recommendation_id BIGINT;
BEGIN
    SELECT *
    INTO v_policy
    FROM vpa_policies
    WHERE vpa_id = p_vpa_id
      AND enabled = TRUE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Enabled VPA policy not found';
    END IF;

    SELECT *
    INTO v_deployment
    FROM deployments
    WHERE deployment_id = v_policy.deployment_id;

    SELECT
        PERCENTILE_CONT(v_policy.percentile / 100.0)
            WITHIN GROUP (ORDER BY pm.cpu_usage),
        PERCENTILE_CONT(v_policy.percentile / 100.0)
            WITHIN GROUP (ORDER BY pm.memory_usage_mib)
    INTO v_cpu, v_memory
    FROM pods p
    JOIN pod_metrics pm ON pm.pod_id = p.pod_id
    WHERE p.deployment_id = v_policy.deployment_id
      AND p.status = 'running'
      AND pm.collection_status = 'available'
      AND pm.collected_at >= NOW() - INTERVAL '24 hours';

    IF v_cpu IS NULL OR v_memory IS NULL THEN
        RAISE EXCEPTION 'Insufficient VPA metric history';
    END IF;

    v_cpu_limit := v_deployment.cpu_limit;
    v_memory_limit := v_deployment.memory_limit_mib;

    v_cpu := LEAST(
        v_cpu_limit,
        GREATEST(
            0.05,
            v_cpu * (1 + v_policy.safety_margin / 100)
        )
    );

    v_memory := LEAST(
        v_memory_limit,
        GREATEST(
            32,
            v_memory * (1 + v_policy.safety_margin / 100)
        )
    );

    INSERT INTO vpa_recommendations (
        vpa_id,
        recommended_cpu,
        recommended_memory_mib,
        reason
    )
    VALUES (
        p_vpa_id,
        v_cpu,
        v_memory,
        'Historical percentile with configured safety margin'
    )
    RETURNING recommendation_id
    INTO v_recommendation_id;

    RETURN v_recommendation_id;
END;
$$;

-- ============================================================
-- NODE CAPACITY REPORT
-- ============================================================

CREATE OR REPLACE VIEW node_resource_utilization AS
SELECT
    n.node_id,
    n.node_name,
    n.status,
    n.cpu_capacity,
    COALESCE(
        SUM(d.cpu_request)
        FILTER (WHERE p.status = 'running'),
        0
    ) AS allocated_cpu,
    n.memory_capacity_mib,
    COALESCE(
        SUM(d.memory_request_mib)
        FILTER (WHERE p.status = 'running'),
        0
    ) AS allocated_memory_mib,
    COUNT(p.pod_id)
        FILTER (WHERE p.status = 'running') AS running_pods
FROM nodes n
LEFT JOIN pods p ON p.node_id = n.node_id
LEFT JOIN deployments d ON d.deployment_id = p.deployment_id
GROUP BY
    n.node_id,
    n.node_name,
    n.status,
    n.cpu_capacity,
    n.memory_capacity_mib;

-- ============================================================
-- DEPLOYMENT RESOURCE REPORT
-- ============================================================

CREATE OR REPLACE VIEW deployment_scaling_report AS
SELECT
    d.deployment_id,
    d.deployment_name,
    ns.namespace_name,
    d.desired_replicas,
    COUNT(p.pod_id)
        FILTER (WHERE p.status = 'running') AS running_replicas,
    COUNT(p.pod_id)
        FILTER (WHERE p.ready = TRUE) AS ready_replicas,
    COUNT(p.pod_id)
        FILTER (WHERE p.status = 'pending') AS pending_replicas,
    d.cpu_request,
    d.memory_request_mib,
    d.cpu_limit,
    d.memory_limit_mib
FROM deployments d
JOIN namespaces ns ON ns.namespace_id = d.namespace_id
LEFT JOIN pods p ON p.deployment_id = d.deployment_id
GROUP BY
    d.deployment_id,
    d.deployment_name,
    ns.namespace_name;

-- ============================================================
-- SAMPLE DATA
-- ============================================================

INSERT INTO clusters (
    cluster_name,
    region,
    environment,
    max_nodes
)
VALUES
    ('production-cluster', 'ap-south-1', 'production', 5),
    ('staging-cluster', 'ap-south-1', 'staging', 3);

INSERT INTO namespaces (
    cluster_id,
    namespace_name,
    environment
)
VALUES
    (1, 'payments', 'production'),
    (1, 'inventory', 'production'),
    (2, 'testing', 'staging');

INSERT INTO nodes (
    cluster_id,
    node_name,
    cpu_capacity,
    memory_capacity_mib
)
VALUES
    (1, 'prod-node-1', 4, 8192),
    (1, 'prod-node-2', 4, 8192),
    (2, 'staging-node-1', 4, 4096);

INSERT INTO deployments (
    namespace_id,
    deployment_name,
    desired_replicas,
    cpu_request,
    memory_request_mib,
    cpu_limit,
    memory_limit_mib
)
VALUES
    (1, 'payment-api', 2, 0.5, 256, 1.0, 512),
    (2, 'inventory-api', 2, 0.5, 512, 1.0, 1024),
    (3, 'test-api', 1, 0.25, 256, 0.5, 512);

INSERT INTO hpa_policies (
    deployment_id,
    min_replicas,
    max_replicas,
    target_cpu_pct,
    target_memory_pct,
    tolerance_pct,
    max_scale_up,
    max_scale_down
)
VALUES
    (1, 2, 10, 70, 80, 10, 4, 2),
    (2, 2, 8, 65, 75, 10, 3, 2),
    (3, 1, 5, 70, NULL, 10, 2, 1);

INSERT INTO vpa_policies (
    deployment_id,
    update_mode,
    percentile,
    safety_margin
)
VALUES
    (1, 'Off', 90, 20),
    (2, 'Recreate', 90, 20),
    (3, 'Initial', 95, 15);

INSERT INTO pods (
    deployment_id,
    node_id,
    pod_name,
    status,
    scheduling_status,
    ready
)
VALUES
    (1, 1, 'payment-api-1', 'running', 'scheduled', TRUE),
    (1, 1, 'payment-api-2', 'running', 'scheduled', TRUE),
    (2, 2, 'inventory-api-1', 'running', 'scheduled', TRUE),
    (2, 2, 'inventory-api-2', 'running', 'scheduled', TRUE),
    (3, 3, 'test-api-1', 'running', 'scheduled', TRUE),
    (1, NULL, 'payment-api-pending', 'pending', 'unscheduled', FALSE);

INSERT INTO pod_metrics (
    pod_id,
    cpu_usage,
    memory_usage_mib,
    cpu_utilization_pct,
    memory_utilization_pct,
    collection_status,
    collected_at
)
VALUES
    (1, 0.80, 300, 160, 117.19, 'available', NOW()),
    (2, 0.75, 280, 150, 109.38, 'available', NOW()),
    (3, 0.35, 250, 70, 48.83, 'available', NOW()),
    (4, 0.40, 270, 80, 52.73, 'available', NOW()),
    (5, 0.15, 150, 60, 58.59, 'available', NOW());

INSERT INTO cluster_scaling_events (
    cluster_id,
    action,
    previous_node_count,
    desired_node_count,
    reason
)
VALUES
    (1, 'scale_up', 1, 2, 'Unschedulable workloads'),
    (1, 'stable', 2, 2, 'Capacity sufficient');

-- ============================================================
-- RETRIEVAL QUERIES
-- ============================================================

-- Deployment and replica health.
SELECT *
FROM deployment_scaling_report
ORDER BY deployment_name;

-- Current node allocation.
SELECT *
FROM node_resource_utilization
ORDER BY node_name;

-- Recent metrics.
SELECT
    p.pod_name,
    pm.cpu_usage,
    pm.memory_usage_mib,
    pm.cpu_utilization_pct,
    pm.memory_utilization_pct,
    pm.collected_at
FROM pod_metrics pm
JOIN pods p ON p.pod_id = pm.pod_id
ORDER BY pm.collected_at DESC;

-- ============================================================
-- VALIDATION QUERIES
-- ============================================================

-- Find deployments with desired and ready replica mismatches.
SELECT
    deployment_name,
    desired_replicas,
    ready_replicas,
    pending_replicas
FROM deployment_scaling_report
WHERE ready_replicas < desired_replicas;

-- Identify nodes with CPU allocation exceeding capacity.
SELECT *
FROM node_resource_utilization
WHERE allocated_cpu > cpu_capacity;

-- Identify nodes with memory allocation exceeding capacity.
SELECT *
FROM node_resource_utilization
WHERE allocated_memory_mib > memory_capacity_mib;

-- Detect pods with missing node assignments.
SELECT pod_name, status
FROM pods
WHERE status = 'running'
AND node_id IS NULL;

-- ============================================================
-- AGGREGATION AND ANALYTICS
-- ============================================================

-- Namespace-level resource allocation.
SELECT
    ns.namespace_name,
    SUM(d.cpu_request * d.desired_replicas)
        AS requested_cpu,
    SUM(d.memory_request_mib * d.desired_replicas)
        AS requested_memory_mib
FROM namespaces ns
JOIN deployments d ON d.namespace_id = ns.namespace_id
GROUP BY ns.namespace_name;

-- Deployment CPU and memory consumption.
SELECT
    d.deployment_name,
    ROUND(AVG(pm.cpu_usage), 3) AS average_cpu_usage,
    ROUND(AVG(pm.memory_usage_mib), 2) AS average_memory_mib,
    MAX(pm.cpu_usage) AS peak_cpu_usage,
    MAX(pm.memory_usage_mib) AS peak_memory_mib
FROM deployments d
JOIN pods p ON p.deployment_id = d.deployment_id
JOIN pod_metrics pm ON pm.pod_id = p.pod_id
WHERE pm.collection_status = 'available'
GROUP BY d.deployment_name;

-- ============================================================
-- CTE: CLUSTER RESOURCE CAPACITY
-- ============================================================

WITH node_totals AS (
    SELECT
        cluster_id,
        SUM(cpu_capacity) AS total_cpu,
        SUM(memory_capacity_mib) AS total_memory
    FROM nodes
    WHERE status = 'ready'
    GROUP BY cluster_id
),
allocations AS (
    SELECT
        n.cluster_id,
        SUM(d.cpu_request) AS allocated_cpu,
        SUM(d.memory_request_mib) AS allocated_memory
    FROM nodes n
    JOIN pods p ON p.node_id = n.node_id
    JOIN deployments d ON d.deployment_id = p.deployment_id
    WHERE p.status = 'running'
    GROUP BY n.cluster_id
)
SELECT
    c.cluster_name,
    nt.total_cpu,
    COALESCE(a.allocated_cpu, 0) AS allocated_cpu,
    nt.total_memory,
    COALESCE(a.allocated_memory, 0) AS allocated_memory,
    nt.total_cpu - COALESCE(a.allocated_cpu, 0)
        AS available_cpu,
    nt.total_memory - COALESCE(a.allocated_memory, 0)
        AS available_memory
FROM clusters c
JOIN node_totals nt ON nt.cluster_id = c.cluster_id
LEFT JOIN allocations a ON a.cluster_id = c.cluster_id;

-- ============================================================
-- HPA EVALUATION
-- ============================================================

-- Each call records an auditable scaling decision.
SELECT *
FROM evaluate_hpa(1);

SELECT *
FROM evaluate_hpa(2);

-- ============================================================
-- VPA RECOMMENDATION
-- ============================================================

SELECT generate_vpa_recommendation(1);

-- ============================================================
-- HPA DECISION HISTORY
-- ============================================================

SELECT
    d.deployment_name,
    hd.current_replicas,
    hd.desired_replicas,
    hd.observed_cpu_pct,
    hd.observed_memory_pct,
    hd.action,
    hd.reason,
    hd.evaluated_at
FROM hpa_decisions hd
JOIN hpa_policies hp ON hp.hpa_id = hd.hpa_id
JOIN deployments d ON d.deployment_id = hp.deployment_id
ORDER BY hd.evaluated_at DESC;

-- ============================================================
-- RESOURCE GOVERNANCE ELIGIBILITY
-- ============================================================

WITH workload_capacity AS (
    SELECT
        d.deployment_id,
        d.deployment_name,
        d.desired_replicas,
        d.cpu_request,
        d.memory_request_mib,
        c.max_nodes,
        COUNT(n.node_id) AS current_nodes
    FROM deployments d
    JOIN namespaces ns ON ns.namespace_id = d.namespace_id
    JOIN clusters c ON c.cluster_id = ns.cluster_id
    LEFT JOIN nodes n
        ON n.cluster_id = c.cluster_id
       AND n.status = 'ready'
    GROUP BY
        d.deployment_id,
        d.deployment_name,
        d.desired_replicas,
        d.cpu_request,
        d.memory_request_mib,
        c.max_nodes
)
SELECT
    *,
    CASE
        WHEN current_nodes >= max_nodes
        THEN 'NODE_LIMIT_REACHED'
        ELSE 'NODE_EXPANSION_POSSIBLE'
    END AS capacity_status
FROM workload_capacity;

-- ============================================================
-- WORKFLOW PROCESSING: SCALE DEPLOYMENT
-- ============================================================

CREATE OR REPLACE PROCEDURE apply_replica_count(
    p_deployment_id BIGINT,
    p_desired_replicas INTEGER
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_min INTEGER;
    v_max INTEGER;
BEGIN
    SELECT min_replicas, max_replicas
    INTO v_min, v_max
    FROM hpa_policies
    WHERE deployment_id = p_deployment_id
      AND enabled = TRUE
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No active HPA policy for deployment';
    END IF;

    IF p_desired_replicas < v_min
       OR p_desired_replicas > v_max THEN
        RAISE EXCEPTION
            'Requested replica count violates HPA policy';
    END IF;

    UPDATE deployments
    SET desired_replicas = p_desired_replicas,
        generation = generation + 1,
        updated_at = NOW()
    WHERE deployment_id = p_deployment_id;
END;
$$;

-- ============================================================
-- TRANSACTIONAL SCALING EXAMPLE
-- ============================================================

BEGIN;

CALL apply_replica_count(1, 4);

INSERT INTO cluster_scaling_events (
    cluster_id,
    action,
    previous_node_count,
    desired_node_count,
    reason
)
VALUES (
    1,
    'scale_up',
    2,
    3,
    'Deployment capacity expansion'
);

COMMIT;

-- ============================================================
-- FAILURE HANDLING EXAMPLE
-- ============================================================

-- A deliberately invalid configuration is tested in an
-- exception-handling block. The surrounding transaction survives.
DO $$
BEGIN
    BEGIN
        INSERT INTO deployments (
            namespace_id,
            deployment_name,
            desired_replicas,
            cpu_request,
            memory_request_mib,
            cpu_limit,
            memory_limit_mib
        )
        VALUES (
            1,
            'invalid-resource-api',
            2,
            2.0,
            256,
            1.0,
            512
        );

    EXCEPTION
        WHEN check_violation OR raise_exception THEN
            RAISE NOTICE
                'Invalid deployment rejected: %',
                SQLERRM;
    END;
END;
$$;

-- ============================================================
-- PERFORMANCE REPORTING
-- ============================================================

-- Recent CPU utilization by deployment.
SELECT
    d.deployment_name,
    ROUND(AVG(pm.cpu_utilization_pct), 2)
        AS average_cpu_utilization,
    ROUND(MAX(pm.cpu_utilization_pct), 2)
        AS peak_cpu_utilization
FROM deployments d
JOIN pods p ON p.deployment_id = d.deployment_id
JOIN pod_metrics pm ON pm.pod_id = p.pod_id
WHERE pm.collected_at >= NOW() - INTERVAL '1 hour'
AND pm.collection_status = 'available'
GROUP BY d.deployment_name;

-- VPA recommendation history.
SELECT
    d.deployment_name,
    vr.recommended_cpu,
    vr.recommended_memory_mib,
    vr.reason,
    vr.generated_at
FROM vpa_recommendations vr
JOIN vpa_policies vp ON vp.vpa_id = vr.vpa_id
JOIN deployments d ON d.deployment_id = vp.deployment_id
ORDER BY vr.generated_at DESC;

-- ============================================================
-- OPERATIONAL INTEGRITY CHECKS
-- ============================================================

-- Check whether pod counts match declared desired replicas.
SELECT
    d.deployment_name,
    d.desired_replicas,
    COUNT(p.pod_id) AS recorded_pods
FROM deployments d
LEFT JOIN pods p ON p.deployment_id = d.deployment_id
AND p.status NOT IN ('terminated', 'failed')
GROUP BY d.deployment_id, d.deployment_name
HAVING COUNT(p.pod_id) <> d.desired_replicas;

-- Check for resource metrics exceeding configured limits.
SELECT
    p.pod_name,
    pm.cpu_usage,
    d.cpu_limit,
    pm.memory_usage_mib,
    d.memory_limit_mib
FROM pod_metrics pm
JOIN pods p ON p.pod_id = pm.pod_id
JOIN deployments d ON d.deployment_id = p.deployment_id
WHERE pm.cpu_usage > d.cpu_limit
   OR pm.memory_usage_mib > d.memory_limit_mib;

-- ============================================================
-- END OF DATABASE WORKFLOW
-- ============================================================

COMMIT;
