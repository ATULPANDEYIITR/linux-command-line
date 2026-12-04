/*
 * Kubernetes Multi-Service Application Management Database
 *
 * PostgreSQL 15+
 *
 * Models:
 * - Clusters and nodes
 * - Namespaces
 * - Container workloads
 * - Deployments
 * - Pods
 * - Services
 * - Service dependencies
 * - Container images
 * - Resource allocation
 * - Health checks
 * - Deployment revisions
 * - Rollout history
 * - Kubernetes events
 * - Deployment eligibility
 * - Operational reporting
 *
 * Execute as a database role permitted to create schemas.
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS k8s_project;

SET search_path TO k8s_project, public;

-- =========================================================
-- 1. ENUMERATED DOMAIN TYPES
-- =========================================================

CREATE TYPE node_status AS ENUM (
    'READY',
    'NOT_READY',
    'CORDONED',
    'UNAVAILABLE'
);

CREATE TYPE workload_status AS ENUM (
    'CREATED',
    'PROGRESSING',
    'AVAILABLE',
    'DEGRADED',
    'FAILED'
);

CREATE TYPE pod_status AS ENUM (
    'PENDING',
    'RUNNING',
    'READY',
    'FAILED',
    'TERMINATING'
);

CREATE TYPE service_type AS ENUM (
    'CLUSTER_IP',
    'NODE_PORT',
    'LOAD_BALANCER'
);

CREATE TYPE check_status AS ENUM (
    'PENDING',
    'PASS',
    'FAIL'
);

CREATE TYPE event_severity AS ENUM (
    'INFO',
    'WARNING',
    'ERROR'
);

-- =========================================================
-- 2. CLUSTER AND NAMESPACE MANAGEMENT
-- =========================================================

CREATE TABLE clusters (
    cluster_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_name VARCHAR(100) NOT NULL UNIQUE,

    environment VARCHAR(30) NOT NULL
        CHECK (
            environment IN (
                'development',
                'testing',
                'staging',
                'production'
            )
        ),

    region VARCHAR(100) NOT NULL,

    kubernetes_version VARCHAR(30) NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE namespaces (
    namespace_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_id BIGINT NOT NULL
        REFERENCES clusters(cluster_id),

    namespace_name VARCHAR(63) NOT NULL,

    purpose TEXT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (cluster_id, namespace_name)
);

-- =========================================================
-- 3. CLUSTER NODES
-- =========================================================

CREATE TABLE nodes (
    node_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_id BIGINT NOT NULL
        REFERENCES clusters(cluster_id),

    node_name VARCHAR(100) NOT NULL,

    status node_status NOT NULL DEFAULT 'READY',

    cpu_capacity_millicores INTEGER NOT NULL
        CHECK (cpu_capacity_millicores > 0),

    memory_capacity_mib INTEGER NOT NULL
        CHECK (memory_capacity_mib > 0),

    cpu_allocated_millicores INTEGER NOT NULL DEFAULT 0,

    memory_allocated_mib INTEGER NOT NULL DEFAULT 0,

    zone VARCHAR(100),

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (cluster_id, node_name),

    CHECK (
        cpu_allocated_millicores >= 0
        AND cpu_allocated_millicores <= cpu_capacity_millicores
    ),

    CHECK (
        memory_allocated_mib >= 0
        AND memory_allocated_mib <= memory_capacity_mib
    )
);

CREATE INDEX idx_nodes_cluster_status
ON nodes(cluster_id, status);

-- =========================================================
-- 4. APPLICATION DEFINITIONS
-- =========================================================

CREATE TABLE applications (
    application_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id),

    application_name VARCHAR(63) NOT NULL,

    description TEXT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE(namespace_id, application_name)
);

CREATE TABLE container_images (
    image_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    repository VARCHAR(255) NOT NULL,

    image_tag VARCHAR(128) NOT NULL,

    digest VARCHAR(255),

    verified BOOLEAN NOT NULL DEFAULT FALSE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE(repository, image_tag),

    CHECK (
        repository <> ''
        AND image_tag <> ''
    )
);

-- =========================================================
-- 5. DEPLOYMENTS
-- =========================================================

CREATE TABLE deployments (
    deployment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    application_id BIGINT NOT NULL
        REFERENCES applications(application_id),

    deployment_name VARCHAR(63) NOT NULL,

    image_id BIGINT NOT NULL
        REFERENCES container_images(image_id),

    container_port INTEGER NOT NULL
        CHECK (container_port BETWEEN 1 AND 65535),

    desired_replicas INTEGER NOT NULL DEFAULT 1
        CHECK (desired_replicas BETWEEN 1 AND 100),

    available_replicas INTEGER NOT NULL DEFAULT 0
        CHECK (
            available_replicas >= 0
            AND available_replicas <= desired_replicas
        ),

    cpu_request_millicores INTEGER NOT NULL DEFAULT 100
        CHECK (cpu_request_millicores > 0),

    cpu_limit_millicores INTEGER NOT NULL DEFAULT 500,

    memory_request_mib INTEGER NOT NULL DEFAULT 128
        CHECK (memory_request_mib > 0),

    memory_limit_mib INTEGER NOT NULL DEFAULT 512,

    max_surge INTEGER NOT NULL DEFAULT 1
        CHECK (max_surge >= 0),

    max_unavailable INTEGER NOT NULL DEFAULT 0
        CHECK (max_unavailable >= 0),

    revision INTEGER NOT NULL DEFAULT 1
        CHECK (revision > 0),

    status workload_status NOT NULL DEFAULT 'CREATED',

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE(application_id, deployment_name),

    CHECK (cpu_limit_millicores >= cpu_request_millicores),

    CHECK (memory_limit_mib >= memory_request_mib),

    CHECK (
        max_unavailable < desired_replicas
        OR desired_replicas = 1
    )
);

CREATE INDEX idx_deployments_application
ON deployments(application_id);

CREATE INDEX idx_deployments_status
ON deployments(status);

-- =========================================================
-- 6. SERVICE DEFINITIONS
-- =========================================================

CREATE TABLE services (
    service_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    application_id BIGINT NOT NULL
        REFERENCES applications(application_id),

    service_name VARCHAR(63) NOT NULL,

    service_kind service_type NOT NULL DEFAULT 'CLUSTER_IP',

    port INTEGER NOT NULL
        CHECK (port BETWEEN 1 AND 65535),

    target_port INTEGER NOT NULL
        CHECK (target_port BETWEEN 1 AND 65535),

    selector_labels JSONB NOT NULL DEFAULT '{}'::JSONB,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE(application_id, service_name),

    CHECK (jsonb_typeof(selector_labels) = 'object')
);

CREATE INDEX idx_services_labels
ON services USING GIN(selector_labels);

CREATE TABLE service_dependencies (
    service_id BIGINT NOT NULL
        REFERENCES services(service_id) ON DELETE CASCADE,

    depends_on_service_id BIGINT NOT NULL
        REFERENCES services(service_id) ON DELETE CASCADE,

    PRIMARY KEY(service_id, depends_on_service_id),

    CHECK (service_id <> depends_on_service_id)
);

-- =========================================================
-- 7. POD INVENTORY
-- =========================================================

CREATE TABLE pods (
    pod_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id),

    node_id BIGINT
        REFERENCES nodes(node_id),

    pod_name VARCHAR(100) NOT NULL UNIQUE,

    status pod_status NOT NULL DEFAULT 'PENDING',

    ready BOOLEAN NOT NULL DEFAULT FALSE,

    restart_count INTEGER NOT NULL DEFAULT 0
        CHECK (restart_count >= 0),

    cpu_allocated_millicores INTEGER NOT NULL DEFAULT 0,

    memory_allocated_mib INTEGER NOT NULL DEFAULT 0,

    started_at TIMESTAMPTZ,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CHECK (
        cpu_allocated_millicores >= 0
        AND memory_allocated_mib >= 0
    ),

    CHECK (
        (ready = TRUE AND status = 'READY')
        OR
        (ready = FALSE AND status <> 'READY')
    ),

    CHECK (
        status = 'PENDING'
        OR node_id IS NOT NULL
        OR status IN ('FAILED', 'TERMINATING')
    )
);

CREATE INDEX idx_pods_deployment_status
ON pods(deployment_id, status);

CREATE INDEX idx_pods_node
ON pods(node_id);

CREATE INDEX idx_pods_ready
ON pods(deployment_id)
WHERE ready = TRUE;

-- =========================================================
-- 8. HEALTH AND READINESS CHECKS
-- =========================================================

CREATE TABLE health_checks (
    health_check_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    pod_id BIGINT NOT NULL
        REFERENCES pods(pod_id) ON DELETE CASCADE,

    check_type VARCHAR(20) NOT NULL
        CHECK (
            check_type IN (
                'LIVENESS',
                'READINESS',
                'STARTUP'
            )
        ),

    endpoint VARCHAR(255),

    status check_status NOT NULL DEFAULT 'PENDING',

    response_time_ms INTEGER
        CHECK (
            response_time_ms IS NULL
            OR response_time_ms >= 0
        ),

    checked_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    details TEXT
);

CREATE INDEX idx_health_checks_pod
ON health_checks(pod_id, checked_at DESC);

-- =========================================================
-- 9. DEPLOYMENT REVISION HISTORY
-- =========================================================

CREATE TABLE deployment_revisions (
    revision_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id),

    revision_number INTEGER NOT NULL
        CHECK (revision_number > 0),

    image_id BIGINT NOT NULL
        REFERENCES container_images(image_id),

    desired_replicas INTEGER NOT NULL
        CHECK (desired_replicas BETWEEN 1 AND 100),

    revision_status VARCHAR(20) NOT NULL
        CHECK (
            revision_status IN (
                'ACTIVE',
                'SUPERSEDED',
                'FAILED',
                'ROLLED_BACK'
            )
        ),

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE(deployment_id, revision_number)
);

CREATE INDEX idx_revisions_deployment
ON deployment_revisions(deployment_id, revision_number DESC);

-- =========================================================
-- 10. CLUSTER EVENTS AND AUDIT RECORDS
-- =========================================================

CREATE TABLE cluster_events (
    event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_id BIGINT NOT NULL
        REFERENCES clusters(cluster_id),

    deployment_id BIGINT
        REFERENCES deployments(deployment_id),

    pod_id BIGINT
        REFERENCES pods(pod_id),

    severity event_severity NOT NULL DEFAULT 'INFO',

    event_type VARCHAR(100) NOT NULL,

    message TEXT NOT NULL,

    event_time TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX idx_events_cluster_time
ON cluster_events(cluster_id, event_time DESC);

CREATE INDEX idx_events_errors
ON cluster_events(event_time DESC)
WHERE severity = 'ERROR';

-- =========================================================
-- 11. DEPLOYMENT INTEGRITY TRIGGER
-- =========================================================

CREATE OR REPLACE FUNCTION validate_deployment_configuration()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.available_replicas > NEW.desired_replicas THEN
        RAISE EXCEPTION
            'Available replicas cannot exceed desired replicas';
    END IF;

    IF NEW.cpu_limit_millicores < NEW.cpu_request_millicores THEN
        RAISE EXCEPTION
            'CPU limit cannot be lower than CPU request';
    END IF;

    IF NEW.memory_limit_mib < NEW.memory_request_mib THEN
        RAISE EXCEPTION
            'Memory limit cannot be lower than memory request';
    END IF;

    NEW.updated_at := CURRENT_TIMESTAMP;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_deployment
BEFORE INSERT OR UPDATE ON deployments
FOR EACH ROW
EXECUTE FUNCTION validate_deployment_configuration();

-- =========================================================
-- 12. POD READINESS INTEGRITY
-- =========================================================

CREATE OR REPLACE FUNCTION validate_pod_readiness()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.ready AND NEW.status <> 'READY' THEN
        RAISE EXCEPTION
            'A ready pod must have READY status';
    END IF;

    IF NEW.status = 'READY' AND NOT NEW.ready THEN
        RAISE EXCEPTION
            'READY status requires ready=true';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_pod_readiness
BEFORE INSERT OR UPDATE ON pods
FOR EACH ROW
EXECUTE FUNCTION validate_pod_readiness();

-- =========================================================
-- 13. RESOURCE ALLOCATION FUNCTION
-- =========================================================

CREATE OR REPLACE FUNCTION allocate_pod_resources(
    p_pod_id BIGINT,
    p_node_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
AS $$
DECLARE
    v_cpu INTEGER;
    v_memory INTEGER;
    v_node_cpu INTEGER;
    v_node_memory INTEGER;
BEGIN
    SELECT
        d.cpu_request_millicores,
        d.memory_request_mib
    INTO
        v_cpu,
        v_memory
    FROM pods p
    JOIN deployments d
        ON d.deployment_id = p.deployment_id
    WHERE p.pod_id = p_pod_id
    FOR UPDATE OF p;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Pod % does not exist', p_pod_id;
    END IF;

    SELECT
        cpu_capacity_millicores,
        memory_capacity_mib
    INTO
        v_node_cpu,
        v_node_memory
    FROM nodes
    WHERE node_id = p_node_id
      AND status = 'READY'
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Node does not exist or is not ready';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM pods
        WHERE pod_id = p_pod_id
          AND node_id IS NOT NULL
    ) THEN
        RAISE EXCEPTION
            'Pod already has a node allocation';
    END IF;

    IF (
        SELECT COALESCE(SUM(cpu_allocated_millicores), 0)
        FROM pods
        WHERE node_id = p_node_id
          AND status IN ('RUNNING', 'READY', 'PENDING')
    ) + v_cpu > v_node_cpu THEN
        RETURN FALSE;
    END IF;

    IF (
        SELECT COALESCE(SUM(memory_allocated_mib), 0)
        FROM pods
        WHERE node_id = p_node_id
          AND status IN ('RUNNING', 'READY', 'PENDING')
    ) + v_memory > v_node_memory THEN
        RETURN FALSE;
    END IF;

    UPDATE pods
    SET
        node_id = p_node_id,
        cpu_allocated_millicores = v_cpu,
        memory_allocated_mib = v_memory,
        status = 'RUNNING',
        started_at = CURRENT_TIMESTAMP
    WHERE pod_id = p_pod_id;

    RETURN TRUE;
END;
$$;

-- =========================================================
-- 14. DEPLOYMENT ELIGIBILITY FUNCTION
-- =========================================================

CREATE OR REPLACE FUNCTION deployment_is_eligible(
    p_deployment_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_desired INTEGER;
    v_available INTEGER;
    v_status workload_status;
BEGIN
    SELECT
        desired_replicas,
        available_replicas,
        status
    INTO
        v_desired,
        v_available,
        v_status
    FROM deployments
    WHERE deployment_id = p_deployment_id;

    IF NOT FOUND THEN
        RETURN FALSE;
    END IF;

    RETURN
        v_available = v_desired
        AND v_desired > 0
        AND v_status = 'AVAILABLE';
END;
$$;

-- =========================================================
-- 15. DEPLOYMENT STATUS REFRESH PROCEDURE
-- =========================================================

CREATE OR REPLACE PROCEDURE refresh_deployment_status(
    p_deployment_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_ready INTEGER;
    v_desired INTEGER;
    v_new_status workload_status;
BEGIN
    SELECT
        d.desired_replicas,
        COUNT(p.pod_id) FILTER (
            WHERE p.ready = TRUE
              AND p.status = 'READY'
        )
    INTO
        v_desired,
        v_ready
    FROM deployments d
    LEFT JOIN pods p
        ON p.deployment_id = d.deployment_id
    WHERE d.deployment_id = p_deployment_id
    GROUP BY d.deployment_id, d.desired_replicas;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Deployment % does not exist',
            p_deployment_id;
    END IF;

    IF v_ready = v_desired THEN
        v_new_status := 'AVAILABLE';
    ELSIF v_ready > 0 THEN
        v_new_status := 'DEGRADED';
    ELSE
        v_new_status := 'FAILED';
    END IF;

    UPDATE deployments
    SET
        available_replicas = v_ready,
        status = v_new_status
    WHERE deployment_id = p_deployment_id;
END;
$$;

-- =========================================================
-- 16. OPERATIONAL VIEWS
-- =========================================================

CREATE VIEW deployment_overview AS
SELECT
    c.cluster_name,
    ns.namespace_name,
    a.application_name,
    d.deployment_name,
    ci.repository || ':' || ci.image_tag AS image,
    d.desired_replicas,
    d.available_replicas,
    d.status,
    d.revision,
    deployment_is_eligible(d.deployment_id) AS eligible_for_traffic,
    d.updated_at
FROM deployments d
JOIN applications a
    ON a.application_id = d.application_id
JOIN namespaces ns
    ON ns.namespace_id = a.namespace_id
JOIN clusters c
    ON c.cluster_id = ns.cluster_id
JOIN container_images ci
    ON ci.image_id = d.image_id;

CREATE VIEW node_resource_report AS
SELECT
    n.node_name,
    n.status,
    n.cpu_capacity_millicores,
    n.cpu_allocated_millicores,
    n.memory_capacity_mib,
    n.memory_allocated_mib,
    ROUND(
        100.0 * n.cpu_allocated_millicores
        / n.cpu_capacity_millicores,
        2
    ) AS cpu_utilization_percent,
    ROUND(
        100.0 * n.memory_allocated_mib
        / n.memory_capacity_mib,
        2
    ) AS memory_utilization_percent
FROM nodes n;

CREATE VIEW pod_health_report AS
SELECT
    p.pod_name,
    p.status,
    p.ready,
    p.restart_count,
    d.deployment_name,
    n.node_name,
    COUNT(h.health_check_id) FILTER (
        WHERE h.status = 'FAIL'
    ) AS failed_health_checks
FROM pods p
JOIN deployments d
    ON d.deployment_id = p.deployment_id
LEFT JOIN nodes n
    ON n.node_id = p.node_id
LEFT JOIN health_checks h
    ON h.pod_id = p.pod_id
GROUP BY
    p.pod_id,
    p.pod_name,
    p.status,
    p.ready,
    p.restart_count,
    d.deployment_name,
    n.node_name;

-- =========================================================
-- 17. SAMPLE CLUSTER DATA
-- =========================================================

INSERT INTO clusters (
    cluster_name,
    environment,
    region,
    kubernetes_version
)
VALUES (
    'production-cluster',
    'production',
    'ap-south-1',
    '1.32'
);

INSERT INTO namespaces (
    cluster_id,
    namespace_name,
    purpose
)
SELECT
    cluster_id,
    'application',
    'Multi-service application namespace'
FROM clusters
WHERE cluster_name = 'production-cluster';

INSERT INTO nodes (
    cluster_id,
    node_name,
    status,
    cpu_capacity_millicores,
    memory_capacity_mib,
    zone
)
SELECT
    cluster_id,
    'worker-1',
    'READY',
    4000,
    8192,
    'zone-a'
FROM clusters
WHERE cluster_name = 'production-cluster';

INSERT INTO nodes (
    cluster_id,
    node_name,
    status,
    cpu_capacity_millicores,
    memory_capacity_mib,
    zone
)
SELECT
    cluster_id,
    'worker-2',
    'READY',
    4000,
    8192,
    'zone-b'
FROM clusters
WHERE cluster_name = 'production-cluster';

INSERT INTO nodes (
    cluster_id,
    node_name,
    status,
    cpu_capacity_millicores,
    memory_capacity_mib,
    zone
)
SELECT
    cluster_id,
    'worker-3',
    'READY',
    4000,
    8192,
    'zone-c'
FROM clusters
WHERE cluster_name = 'production-cluster';

INSERT INTO applications (
    namespace_id,
    application_name,
    description
)
SELECT
    namespace_id,
    'commerce-platform',
    'Scalable multi-service commerce application'
FROM namespaces
WHERE namespace_name = 'application';

-- =========================================================
-- 18. CONTAINER IMAGES
-- =========================================================

INSERT INTO container_images (
    repository,
    image_tag,
    verified
)
VALUES
    ('postgres', '17', TRUE),
    ('redis', '7.4', TRUE),
    ('nginx', '1.27', TRUE),
    ('nginx', '1.28', TRUE);

-- =========================================================
-- 19. DEPLOYMENT RECORDS
-- =========================================================

INSERT INTO deployments (
    application_id,
    deployment_name,
    image_id,
    container_port,
    desired_replicas,
    available_replicas,
    cpu_request_millicores,
    cpu_limit_millicores,
    memory_request_mib,
    memory_limit_mib,
    status
)
SELECT
    a.application_id,
    definitions.name,
    i.image_id,
    definitions.port,
    definitions.replicas,
    definitions.available,
    definitions.cpu,
    definitions.cpu_limit,
    definitions.memory,
    definitions.memory_limit,
    definitions.status::workload_status
FROM applications a
CROSS JOIN (
    VALUES
        ('postgres', 'postgres', '17', 5432, 1, 1, 1000, 2000, 1024, 2048, 'AVAILABLE'),
        ('redis', 'redis', '7.4', 6379, 1, 1, 250, 500, 256, 512, 'AVAILABLE'),
        ('user-service', 'nginx', '1.27', 8001, 2, 2, 500, 1000, 512, 1024, 'AVAILABLE'),
        ('product-service', 'nginx', '1.27', 8002, 2, 2, 500, 1000, 512, 1024, 'AVAILABLE'),
        ('order-service', 'nginx', '1.27', 8003, 2, 1, 500, 1000, 512, 1024, 'DEGRADED'),
        ('api-gateway', 'nginx', '1.27', 8080, 3, 3, 500, 1000, 512, 1024, 'AVAILABLE')
) AS definitions(
    name,
    repository,
    tag,
    port,
    replicas,
    available,
    cpu,
    cpu_limit,
    memory,
    memory_limit,
    status
)
JOIN container_images i
    ON i.repository = definitions.repository
   AND i.image_tag = definitions.tag
WHERE a.application_name = 'commerce-platform';

-- =========================================================
-- 20. POD INVENTORY AND NODE ALLOCATION
-- =========================================================

WITH numbered_pods AS (
    SELECT
        d.deployment_id,
        d.deployment_name,
        d.cpu_request_millicores,
        d.memory_request_mib,
        d.desired_replicas,
        d.available_replicas,
        ROW_NUMBER() OVER (
            PARTITION BY d.deployment_id
            ORDER BY d.deployment_name, n.number
        ) AS replica_number
    FROM deployments d
    CROSS JOIN generate_series(1, 3) AS n(number)
)
INSERT INTO pods (
    deployment_id,
    node_id,
    pod_name,
    status,
    ready,
    restart_count,
    cpu_allocated_millicores,
    memory_allocated_mib,
    started_at
)
SELECT
    p.deployment_id,
    node.node_id,
    p.deployment_name || '-' || (p.replica_number - 1),
    CASE
        WHEN p.replica_number <= p.available_replicas
            THEN 'READY'::pod_status
        ELSE 'FAILED'::pod_status
    END,
    p.replica_number <= p.available_replicas,
    0,
    CASE
        WHEN p.replica_number <= p.available_replicas
            THEN p.cpu_request_millicores
        ELSE 0
    END,
    CASE
        WHEN p.replica_number <= p.available_replicas
            THEN p.memory_request_mib
        ELSE 0
    END,
    CASE
        WHEN p.replica_number <= p.available_replicas
            THEN CURRENT_TIMESTAMP
        ELSE NULL
    END
FROM numbered_pods p
JOIN nodes node
    ON node.node_name =
        CASE
            WHEN p.replica_number % 3 = 1 THEN 'worker-1'
            WHEN p.replica_number % 3 = 2 THEN 'worker-2'
            ELSE 'worker-3'
        END
WHERE p.replica_number <= p.desired_replicas;

-- =========================================================
-- 21. SERVICES
-- =========================================================

INSERT INTO services (
    application_id,
    service_name,
    service_kind,
    port,
    target_port,
    selector_labels
)
SELECT
    application_id,
    definition.name,
    definition.kind::service_type,
    definition.port,
    definition.target_port,
    jsonb_build_object('app', definition.name)
FROM applications
CROSS JOIN (
    VALUES
        ('api-gateway', 'LOAD_BALANCER', 80, 8080),
        ('user-service', 'CLUSTER_IP', 8001, 8001),
        ('product-service', 'CLUSTER_IP', 8002, 8002),
        ('order-service', 'CLUSTER_IP', 8003, 8003),
        ('postgres', 'CLUSTER_IP', 5432, 5432),
        ('redis', 'CLUSTER_IP', 6379, 6379)
) AS definition(name, kind, port, target_port)
WHERE application_name = 'commerce-platform';

-- =========================================================
-- 22. SERVICE DEPENDENCIES
-- =========================================================

INSERT INTO service_dependencies (
    service_id,
    depends_on_service_id
)
SELECT
    source.service_id,
    target.service_id
FROM services source
JOIN services target
    ON target.application_id = source.application_id
JOIN (
    VALUES
        ('user-service', 'postgres'),
        ('product-service', 'postgres'),
        ('product-service', 'redis'),
        ('order-service', 'postgres'),
        ('order-service', 'redis'),
        ('api-gateway', 'user-service'),
        ('api-gateway', 'product-service'),
        ('api-gateway', 'order-service')
) AS relationships(source_name, target_name)
    ON source.service_name = relationships.source_name
   AND target.service_name = relationships.target_name;

-- =========================================================
-- 23. REVISION HISTORY
-- =========================================================

INSERT INTO deployment_revisions (
    deployment_id,
    revision_number,
    image_id,
    desired_replicas,
    revision_status
)
SELECT
    d.deployment_id,
    1,
    d.image_id,
    d.desired_replicas,
    'ACTIVE'
FROM deployments d;

-- =========================================================
-- 24. SAMPLE HEALTH CHECKS
-- =========================================================

INSERT INTO health_checks (
    pod_id,
    check_type,
    endpoint,
    status,
    response_time_ms,
    details
)
SELECT
    p.pod_id,
    'READINESS',
    '/ready',
    CASE
        WHEN p.ready THEN 'PASS'::check_status
        ELSE 'FAIL'::check_status
    END,
    CASE
        WHEN p.ready THEN 15
        ELSE NULL
    END,
    CASE
        WHEN p.ready THEN 'Pod readiness verified'
        ELSE 'Pod is not ready'
    END
FROM pods p;

-- =========================================================
-- 25. CLUSTER EVENTS
-- =========================================================

INSERT INTO cluster_events (
    cluster_id,
    deployment_id,
    severity,
    event_type,
    message
)
SELECT
    c.cluster_id,
    d.deployment_id,
    CASE
        WHEN d.status = 'DEGRADED'
            THEN 'WARNING'::event_severity
        ELSE 'INFO'::event_severity
    END,
    'DEPLOYMENT_INITIALIZED',
    'Deployment initialized: ' || d.deployment_name
FROM clusters c
CROSS JOIN deployments d
WHERE c.cluster_name = 'production-cluster';

-- =========================================================
-- 26. RESOURCE CAPACITY REPORT
-- =========================================================

SELECT *
FROM node_resource_report
ORDER BY node_name;

-- =========================================================
-- 27. DEPLOYMENT STATUS REPORT
-- =========================================================

SELECT *
FROM deployment_overview
ORDER BY application_name, deployment_name;

-- =========================================================
-- 28. POD HEALTH REPORT
-- =========================================================

SELECT *
FROM pod_health_report
ORDER BY deployment_name, pod_name;

-- =========================================================
-- 29. AGGREGATION: APPLICATION AVAILABILITY
-- =========================================================

SELECT
    application_name,
    COUNT(*) AS total_deployments,
    SUM(desired_replicas) AS desired_replicas,
    SUM(available_replicas) AS available_replicas,
    ROUND(
        100.0 * SUM(available_replicas)
        / NULLIF(SUM(desired_replicas), 0),
        2
    ) AS availability_percent
FROM deployment_overview
GROUP BY application_name;

-- =========================================================
-- 30. CTE: IDENTIFY DEGRADED DEPLOYMENTS
-- =========================================================

WITH deployment_metrics AS (
    SELECT
        d.deployment_id,
        d.deployment_name,
        d.desired_replicas,
        COUNT(p.pod_id) FILTER (
            WHERE p.ready = TRUE
        ) AS actual_ready_replicas
    FROM deployments d
    LEFT JOIN pods p
        ON p.deployment_id = d.deployment_id
    GROUP BY
        d.deployment_id,
        d.deployment_name,
        d.desired_replicas
)
SELECT
    deployment_name,
    desired_replicas,
    actual_ready_replicas,
    desired_replicas - actual_ready_replicas
        AS unavailable_replicas
FROM deployment_metrics
WHERE actual_ready_replicas < desired_replicas;

-- =========================================================
-- 31. VALIDATE SERVICE DEPENDENCIES
-- =========================================================

SELECT
    source.service_name AS service,
    target.service_name AS dependency
FROM service_dependencies sd
JOIN services source
    ON source.service_id = sd.service_id
JOIN services target
    ON target.service_id = sd.depends_on_service_id
ORDER BY source.service_name, target.service_name;

-- =========================================================
-- 32. EVALUATE DEPLOYMENT ELIGIBILITY
-- =========================================================

SELECT
    deployment_name,
    status,
    desired_replicas,
    available_replicas,
    deployment_is_eligible(deployment_id) AS eligible
FROM deployments
ORDER BY deployment_name;

-- =========================================================
-- 33. TRANSACTIONAL SCALING EXAMPLE
-- =========================================================

DO $$
DECLARE
    v_deployment_id BIGINT;
BEGIN
    SELECT deployment_id
    INTO v_deployment_id
    FROM deployments
    WHERE deployment_name = 'user-service';

    IF NOT FOUND THEN
        RAISE EXCEPTION 'user-service deployment missing';
    END IF;

    UPDATE deployments
    SET
        desired_replicas = 4,
        max_surge = 1,
        max_unavailable = 0,
        revision = revision + 1,
        status = 'PROGRESSING'
    WHERE deployment_id = v_deployment_id;

    INSERT INTO cluster_events (
        cluster_id,
        deployment_id,
        severity,
        event_type,
        message
    )
    SELECT
        c.cluster_id,
        v_deployment_id,
        'INFO',
        'SCALING_REQUESTED',
        'Desired replicas changed to four'
    FROM clusters c
    WHERE c.cluster_name = 'production-cluster';

    RAISE NOTICE
        'Scaling request recorded for deployment %',
        v_deployment_id;
END;
$$;

-- =========================================================
-- 34. VALIDATION: INVALID CONFIGURATION
-- =========================================================

DO $$
BEGIN
    BEGIN
        INSERT INTO deployments (
            application_id,
            deployment_name,
            image_id,
            container_port,
            desired_replicas,
            cpu_request_millicores,
            cpu_limit_millicores,
            memory_request_mib,
            memory_limit_mib
        )
        SELECT
            a.application_id,
            'invalid-service',
            i.image_id,
            8080,
            1,
            1000,
            500,
            512,
            1024
        FROM applications a
        CROSS JOIN container_images i
        WHERE a.application_name = 'commerce-platform'
          AND i.repository = 'nginx'
          AND i.image_tag = '1.27';

        RAISE EXCEPTION
            'Invalid configuration was unexpectedly accepted';

    EXCEPTION
        WHEN check_violation THEN
            RAISE NOTICE
                'Expected validation failure: invalid resource limits';
    END;
END;
$$;

-- =========================================================
-- 35. PERFORMANCE AND RESOURCE REPORTING
-- =========================================================

SELECT
    n.node_name,
    COUNT(p.pod_id) AS scheduled_pods,
    COALESCE(SUM(p.cpu_allocated_millicores), 0)
        AS allocated_cpu,
    COALESCE(SUM(p.memory_allocated_mib), 0)
        AS allocated_memory
FROM nodes n
LEFT JOIN pods p
    ON p.node_id = n.node_id
GROUP BY
    n.node_id,
    n.node_name
ORDER BY n.node_name;

-- Commit sample data and schema changes.
COMMIT;

-- =========================================================
-- 36. POST-TRANSACTION OPERATIONAL QUERIES
-- =========================================================

SELECT *
FROM deployment_overview;

SELECT *
FROM cluster_events
ORDER BY event_time DESC;

SELECT
    deployment_name,
    deployment_is_eligible(deployment_id) AS eligible
FROM deployments;
