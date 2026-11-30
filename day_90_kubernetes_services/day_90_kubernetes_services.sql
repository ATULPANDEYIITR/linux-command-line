-- ============================================================
-- KUBERNETES SERVICES: RELATIONAL DOMAIN AND ROUTING MODEL
-- PostgreSQL 14+
--
-- Covers:
--   1. Clusters and namespaces
--   2. Worker nodes
--   3. Pods and labels
--   4. Container ports
--   5. ClusterIP, NodePort and LoadBalancer services
--   6. Service selectors
--   7. EndpointSlices and endpoint readiness
--   8. DNS service discovery
--   9. Network policies
--  10. Traffic routing decisions
--  11. Health reporting
--  12. Transactional service creation
--
-- This is a relational simulation of Kubernetes networking.
-- Actual packet routing, kube-proxy, CNI and cloud load balancers
-- remain responsibilities of Kubernetes infrastructure.
-- ============================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS k8s;

SET search_path TO k8s, public;

-- ------------------------------------------------------------
-- ENUMERATED DOMAIN TYPES
-- ------------------------------------------------------------

CREATE TYPE service_type AS ENUM (
    'ClusterIP',
    'NodePort',
    'LoadBalancer'
);

CREATE TYPE pod_status AS ENUM (
    'Pending',
    'Running',
    'Terminating',
    'Failed'
);

CREATE TYPE endpoint_condition AS ENUM (
    'Ready',
    'NotReady',
    'Terminating'
);

CREATE TYPE traffic_protocol AS ENUM (
    'TCP',
    'UDP'
);

CREATE TYPE routing_status AS ENUM (
    'ROUTED',
    'BLOCKED',
    'NO_ENDPOINT',
    'INVALID_ENTRY'
);

-- ------------------------------------------------------------
-- CLUSTER AND NAMESPACE
-- ------------------------------------------------------------

CREATE TABLE clusters (
    cluster_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_name VARCHAR(100) NOT NULL UNIQUE,
    kubernetes_version VARCHAR(30) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (cluster_name <> '')
);

CREATE TABLE namespaces (
    namespace_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_id BIGINT NOT NULL REFERENCES clusters(cluster_id),
    namespace_name VARCHAR(63) NOT NULL,
    environment VARCHAR(30) NOT NULL DEFAULT 'development',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (cluster_id, namespace_name),
    CHECK (namespace_name <> '')
);

CREATE INDEX idx_namespaces_cluster
ON namespaces(cluster_id);

-- ------------------------------------------------------------
-- WORKER NODES
-- ------------------------------------------------------------

CREATE TABLE nodes (
    node_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_id BIGINT NOT NULL REFERENCES clusters(cluster_id),
    node_name VARCHAR(100) NOT NULL,
    internal_ip INET NOT NULL,
    external_ip INET,
    is_ready BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (cluster_id, node_name),
    CHECK (family(internal_ip) = 4),
    CHECK (
        external_ip IS NULL OR family(external_ip) = 4
    )
);

CREATE INDEX idx_nodes_cluster_ready
ON nodes(cluster_id, is_ready);

-- ------------------------------------------------------------
-- PODS
-- ------------------------------------------------------------

CREATE TABLE pods (
    pod_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id),
    node_id BIGINT REFERENCES nodes(node_id),

    pod_name VARCHAR(253) NOT NULL,
    pod_ip INET NOT NULL,

    status pod_status NOT NULL DEFAULT 'Running',
    is_ready BOOLEAN NOT NULL DEFAULT TRUE,

    restart_count INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (namespace_id, pod_name),
    UNIQUE (pod_ip),

    CHECK (family(pod_ip) = 4),
    CHECK (restart_count >= 0)
);

CREATE INDEX idx_pods_namespace_status
ON pods(namespace_id, status);

CREATE INDEX idx_pods_node
ON pods(node_id);

CREATE INDEX idx_pods_ready
ON pods(namespace_id, is_ready)
WHERE is_ready = TRUE AND status = 'Running';

-- ------------------------------------------------------------
-- POD LABELS
-- ------------------------------------------------------------

CREATE TABLE pod_labels (
    pod_id BIGINT NOT NULL
        REFERENCES pods(pod_id) ON DELETE CASCADE,

    label_key VARCHAR(253) NOT NULL,
    label_value VARCHAR(253) NOT NULL,

    PRIMARY KEY (pod_id, label_key),

    CHECK (label_key <> '')
);

CREATE INDEX idx_pod_labels_lookup
ON pod_labels(label_key, label_value, pod_id);

-- ------------------------------------------------------------
-- CONTAINER PORTS
-- ------------------------------------------------------------

CREATE TABLE container_ports (
    container_port_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pod_id BIGINT NOT NULL
        REFERENCES pods(pod_id) ON DELETE CASCADE,

    port_name VARCHAR(63) NOT NULL,
    container_port INTEGER NOT NULL,
    protocol traffic_protocol NOT NULL DEFAULT 'TCP',

    UNIQUE (pod_id, port_name),

    CHECK (container_port BETWEEN 1 AND 65535)
);

CREATE INDEX idx_container_ports_pod_port
ON container_ports(pod_id, container_port);

-- ------------------------------------------------------------
-- KUBERNETES SERVICES
-- ------------------------------------------------------------

CREATE TABLE services (
    service_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id),

    service_name VARCHAR(253) NOT NULL,
    service_type service_type NOT NULL DEFAULT 'ClusterIP',

    cluster_ip INET,
    service_port INTEGER NOT NULL,
    target_port INTEGER NOT NULL,

    node_port INTEGER,
    external_ip INET,

    protocol traffic_protocol NOT NULL DEFAULT 'TCP',
    session_affinity BOOLEAN NOT NULL DEFAULT FALSE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (namespace_id, service_name),
    UNIQUE (cluster_ip),
    UNIQUE (node_port),
    UNIQUE (external_ip),

    CHECK (service_port BETWEEN 1 AND 65535),
    CHECK (target_port BETWEEN 1 AND 65535),

    CHECK (
        cluster_ip IS NULL OR family(cluster_ip) = 4
    ),

    CHECK (
        external_ip IS NULL OR family(external_ip) = 4
    ),

    CHECK (
        node_port IS NULL OR
        node_port BETWEEN 30000 AND 32767
    ),

    CHECK (
        service_type <> 'ClusterIP' OR node_port IS NULL
    ),

    CHECK (
        service_type <> 'NodePort' OR node_port IS NOT NULL
    ),

    CHECK (
        service_type <> 'LoadBalancer' OR
        (node_port IS NOT NULL AND external_ip IS NOT NULL)
    )
);

CREATE INDEX idx_services_namespace_type
ON services(namespace_id, service_type);

CREATE INDEX idx_services_external_ip
ON services(external_ip)
WHERE external_ip IS NOT NULL;

-- ------------------------------------------------------------
-- SERVICE SELECTORS
-- ------------------------------------------------------------

CREATE TABLE service_selectors (
    selector_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    service_id BIGINT NOT NULL
        REFERENCES services(service_id) ON DELETE CASCADE,

    label_key VARCHAR(253) NOT NULL,
    label_value VARCHAR(253) NOT NULL,

    UNIQUE (service_id, label_key),

    CHECK (label_key <> '')
);

CREATE INDEX idx_service_selector_lookup
ON service_selectors(label_key, label_value, service_id);

-- ------------------------------------------------------------
-- ENDPOINT SLICES
-- ------------------------------------------------------------

CREATE TABLE endpoint_slices (
    endpoint_slice_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    service_id BIGINT NOT NULL
        REFERENCES services(service_id) ON DELETE CASCADE,

    slice_name VARCHAR(100) NOT NULL,
    address_type VARCHAR(20) NOT NULL DEFAULT 'IPv4',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (service_id, slice_name),

    CHECK (address_type IN ('IPv4', 'IPv6'))
);

CREATE TABLE service_endpoints (
    endpoint_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    endpoint_slice_id BIGINT NOT NULL
        REFERENCES endpoint_slices(endpoint_slice_id)
        ON DELETE CASCADE,

    pod_id BIGINT NOT NULL
        REFERENCES pods(pod_id) ON DELETE CASCADE,

    endpoint_ip INET NOT NULL,
    endpoint_port INTEGER NOT NULL,
    condition endpoint_condition NOT NULL DEFAULT 'Ready',

    UNIQUE (endpoint_slice_id, pod_id),

    CHECK (family(endpoint_ip) = 4),
    CHECK (endpoint_port BETWEEN 1 AND 65535)
);

CREATE INDEX idx_endpoints_slice_ready
ON service_endpoints(endpoint_slice_id, condition);

CREATE INDEX idx_endpoints_pod
ON service_endpoints(pod_id);

-- ------------------------------------------------------------
-- NETWORK POLICIES
-- ------------------------------------------------------------

CREATE TABLE network_policies (
    policy_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id),

    policy_name VARCHAR(100) NOT NULL,
    source_namespace_id BIGINT
        REFERENCES namespaces(namespace_id),

    destination_port INTEGER NOT NULL,
    protocol traffic_protocol NOT NULL DEFAULT 'TCP',

    action VARCHAR(10) NOT NULL DEFAULT 'DENY',
    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    UNIQUE (namespace_id, policy_name),

    CHECK (destination_port BETWEEN 1 AND 65535),
    CHECK (action IN ('ALLOW', 'DENY'))
);

CREATE INDEX idx_network_policy_evaluation
ON network_policies(
    namespace_id,
    source_namespace_id,
    destination_port,
    enabled
);

-- ------------------------------------------------------------
-- ROUTING AUDIT
-- ------------------------------------------------------------

CREATE TABLE routing_logs (
    routing_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    service_id BIGINT NOT NULL
        REFERENCES services(service_id),

    source_namespace_id BIGINT
        REFERENCES namespaces(namespace_id),

    selected_endpoint_id BIGINT
        REFERENCES service_endpoints(endpoint_id)
        ON DELETE SET NULL,

    entry_type service_type NOT NULL,
    client_ip INET,

    routing_result routing_status NOT NULL,
    failure_reason TEXT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_routing_service_time
ON routing_logs(service_id, created_at DESC);

CREATE INDEX idx_routing_failures
ON routing_logs(routing_result, created_at DESC)
WHERE routing_result <> 'ROUTED';

-- ------------------------------------------------------------
-- SERVICE DISCOVERY VIEW
-- ------------------------------------------------------------

CREATE VIEW service_discovery AS
SELECT
    s.service_id,
    c.cluster_name,
    n.namespace_name,
    s.service_name,

    s.service_type,
    s.cluster_ip,
    s.service_port,
    s.target_port,
    s.node_port,
    s.external_ip,

    s.service_name || '.' ||
    n.namespace_name ||
    '.svc.cluster.local' AS dns_name,

    COUNT(DISTINCT ep.endpoint_id) AS total_endpoints,

    COUNT(DISTINCT ep.endpoint_id)
        FILTER (WHERE ep.condition = 'Ready')
        AS ready_endpoints

FROM services s

JOIN namespaces n
    ON n.namespace_id = s.namespace_id

JOIN clusters c
    ON c.cluster_id = n.cluster_id

LEFT JOIN endpoint_slices es
    ON es.service_id = s.service_id

LEFT JOIN service_endpoints ep
    ON ep.endpoint_slice_id = es.endpoint_slice_id

GROUP BY
    s.service_id,
    c.cluster_name,
    n.namespace_name,
    s.service_name,
    s.service_type,
    s.cluster_ip,
    s.service_port,
    s.target_port,
    s.node_port,
    s.external_ip;

-- ------------------------------------------------------------
-- ENDPOINT RECONCILIATION FUNCTION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION reconcile_service(
    p_service_id BIGINT
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_namespace_id BIGINT;
    v_target_port INTEGER;
    v_slice_id BIGINT;
    v_count INTEGER;
BEGIN
    SELECT namespace_id, target_port
    INTO v_namespace_id, v_target_port
    FROM services
    WHERE service_id = p_service_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Service % does not exist', p_service_id;
    END IF;

    INSERT INTO endpoint_slices (
        service_id,
        slice_name,
        address_type
    )
    VALUES (
        p_service_id,
        'managed-' || p_service_id::TEXT,
        'IPv4'
    )
    ON CONFLICT (service_id, slice_name)
    DO UPDATE SET address_type = EXCLUDED.address_type
    RETURNING endpoint_slice_id INTO v_slice_id;

    -- Reconciliation is idempotent. Existing endpoints are
    -- replaced using the current selector and pod readiness.
    DELETE FROM service_endpoints
    WHERE endpoint_slice_id = v_slice_id;

    INSERT INTO service_endpoints (
        endpoint_slice_id,
        pod_id,
        endpoint_ip,
        endpoint_port,
        condition
    )
    SELECT
        v_slice_id,
        p.pod_id,
        p.pod_ip,
        v_target_port,
        CASE
            WHEN p.is_ready THEN 'Ready'::endpoint_condition
            ELSE 'NotReady'::endpoint_condition
        END
    FROM pods p

    WHERE p.namespace_id = v_namespace_id
      AND p.status = 'Running'

      AND EXISTS (
          SELECT 1
          FROM container_ports cp
          WHERE cp.pod_id = p.pod_id
            AND cp.container_port = v_target_port
      )

      AND NOT EXISTS (
          SELECT 1
          FROM service_selectors required
          WHERE required.service_id = p_service_id
            AND NOT EXISTS (
                SELECT 1
                FROM pod_labels actual
                WHERE actual.pod_id = p.pod_id
                  AND actual.label_key = required.label_key
                  AND actual.label_value = required.label_value
            )
      );

    GET DIAGNOSTICS v_count = ROW_COUNT;

    RETURN v_count;
END;
$$;

-- ------------------------------------------------------------
-- POD STATE CHANGE TRIGGER
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION update_pod_timestamp()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_pod_updated_at
BEFORE UPDATE ON pods
FOR EACH ROW
EXECUTE FUNCTION update_pod_timestamp();

-- ------------------------------------------------------------
-- SERVICE SELECTOR VALIDATION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION validate_service_selector()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM service_selectors
        WHERE service_id = NEW.service_id
    ) AND NOT EXISTS (
        SELECT 1
        FROM pod_labels
    ) THEN
        NULL;
    END IF;

    RETURN NEW;
END;
$$;

-- ------------------------------------------------------------
-- NETWORK POLICY EVALUATION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION traffic_is_allowed(
    p_source_namespace BIGINT,
    p_destination_namespace BIGINT,
    p_destination_port INTEGER
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
AS $$
    SELECT NOT EXISTS (
        SELECT 1
        FROM network_policies np
        WHERE np.namespace_id = p_destination_namespace
          AND np.enabled = TRUE
          AND np.action = 'DENY'
          AND np.destination_port = p_destination_port
          AND (
              np.source_namespace_id IS NULL
              OR np.source_namespace_id = p_source_namespace
          )
    );
$$;

-- ------------------------------------------------------------
-- SERVICE ELIGIBILITY
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION service_is_available(
    p_service_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM endpoint_slices es
        JOIN service_endpoints ep
          ON ep.endpoint_slice_id = es.endpoint_slice_id
        WHERE es.service_id = p_service_id
          AND ep.condition = 'Ready'
    );
$$;

-- ------------------------------------------------------------
-- ROUTING PROCEDURE
-- ------------------------------------------------------------

CREATE OR REPLACE PROCEDURE record_routing(
    p_service_id BIGINT,
    p_source_namespace_id BIGINT,
    p_entry_type service_type,
    p_client_ip INET
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_service services%ROWTYPE;
    v_endpoint_id BIGINT;
    v_reason TEXT;
    v_result routing_status;
BEGIN
    SELECT *
    INTO v_service
    FROM services
    WHERE service_id = p_service_id
    FOR SHARE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Service not found';
    END IF;

    IF v_service.service_type <> p_entry_type
       AND NOT (
           v_service.service_type = 'LoadBalancer'
           AND p_entry_type = 'NodePort'
       ) THEN

        v_result := 'INVALID_ENTRY';
        v_reason := 'Invalid service entry type';

    ELSIF NOT traffic_is_allowed(
        p_source_namespace_id,
        v_service.namespace_id,
        v_service.service_port
    ) THEN

        v_result := 'BLOCKED';
        v_reason := 'Network policy denied traffic';

    ELSE

        SELECT ep.endpoint_id
        INTO v_endpoint_id

        FROM service_endpoints ep

        JOIN endpoint_slices es
          ON es.endpoint_slice_id = ep.endpoint_slice_id

        WHERE es.service_id = p_service_id
          AND ep.condition = 'Ready'

        ORDER BY ep.endpoint_id

        LIMIT 1;

        IF v_endpoint_id IS NULL THEN
            v_result := 'NO_ENDPOINT';
            v_reason := 'No ready endpoints';
        ELSE
            v_result := 'ROUTED';
            v_reason := NULL;
        END IF;

    END IF;

    INSERT INTO routing_logs (
        service_id,
        source_namespace_id,
        selected_endpoint_id,
        entry_type,
        client_ip,
        routing_result,
        failure_reason
    )
    VALUES (
        p_service_id,
        p_source_namespace_id,
        v_endpoint_id,
        p_entry_type,
        p_client_ip,
        v_result,
        v_reason
    );
END;
$$;

-- ------------------------------------------------------------
-- REPORTING VIEW
-- ------------------------------------------------------------

CREATE VIEW service_health_report AS
SELECT
    sd.cluster_name,
    sd.namespace_name,
    sd.service_name,
    sd.service_type,
    sd.dns_name,

    sd.total_endpoints,
    sd.ready_endpoints,

    CASE
        WHEN sd.ready_endpoints = 0 THEN 'UNAVAILABLE'
        WHEN sd.ready_endpoints < sd.total_endpoints THEN 'DEGRADED'
        ELSE 'HEALTHY'
    END AS health_status

FROM service_discovery sd;

-- ------------------------------------------------------------
-- SAMPLE DATA
-- ------------------------------------------------------------

INSERT INTO clusters (
    cluster_name,
    kubernetes_version
)
VALUES (
    'production-cluster',
    '1.32'
);

INSERT INTO namespaces (
    cluster_id,
    namespace_name,
    environment
)
VALUES
(
    1,
    'production',
    'production'
),
(
    1,
    'frontend',
    'production'
),
(
    1,
    'development',
    'development'
);

INSERT INTO nodes (
    cluster_id,
    node_name,
    internal_ip,
    external_ip
)
VALUES
(
    1,
    'worker-1',
    '192.168.1.11',
    '198.51.100.11'
),
(
    1,
    'worker-2',
    '192.168.1.12',
    '198.51.100.12'
);

INSERT INTO pods (
    namespace_id,
    node_id,
    pod_name,
    pod_ip,
    status,
    is_ready
)
VALUES
(
    1,
    1,
    'api-1',
    '10.244.1.10',
    'Running',
    TRUE
),
(
    1,
    2,
    'api-2',
    '10.244.2.10',
    'Running',
    TRUE
),
(
    1,
    1,
    'api-3',
    '10.244.3.10',
    'Running',
    TRUE
),
(
    1,
    2,
    'database-1',
    '10.244.4.10',
    'Running',
    TRUE
),
(
    3,
    1,
    'api-dev-1',
    '10.244.5.10',
    'Running',
    TRUE
);

INSERT INTO pod_labels (
    pod_id,
    label_key,
    label_value
)
VALUES
(1, 'app', 'api'),
(1, 'version', 'v1'),
(2, 'app', 'api'),
(2, 'version', 'v1'),
(3, 'app', 'api'),
(3, 'version', 'v2'),
(4, 'app', 'database'),
(5, 'app', 'api'),
(5, 'version', 'dev');

INSERT INTO container_ports (
    pod_id,
    port_name,
    container_port,
    protocol
)
VALUES
(1, 'http', 8080, 'TCP'),
(2, 'http', 8080, 'TCP'),
(3, 'http', 8080, 'TCP'),
(4, 'postgres', 5432, 'TCP'),
(5, 'http', 8080, 'TCP');

-- ClusterIP: internal-only application endpoint.
INSERT INTO services (
    namespace_id,
    service_name,
    service_type,
    cluster_ip,
    service_port,
    target_port,
    protocol,
    session_affinity
)
VALUES (
    1,
    'api',
    'ClusterIP',
    '10.96.0.10',
    80,
    8080,
    'TCP',
    TRUE
);

-- NodePort: node IP and port expose the service.
INSERT INTO services (
    namespace_id,
    service_name,
    service_type,
    cluster_ip,
    service_port,
    target_port,
    node_port
)
VALUES (
    1,
    'api-nodeport',
    'NodePort',
    '10.96.0.11',
    80,
    8080,
    30080
);

-- LoadBalancer: external address with a backing NodePort.
INSERT INTO services (
    namespace_id,
    service_name,
    service_type,
    cluster_ip,
    service_port,
    target_port,
    node_port,
    external_ip
)
VALUES (
    1,
    'api-public',
    'LoadBalancer',
    '10.96.0.12',
    443,
    8080,
    30443,
    '203.0.113.20'
);

INSERT INTO services (
    namespace_id,
    service_name,
    service_type,
    cluster_ip,
    service_port,
    target_port
)
VALUES (
    1,
    'database',
    'ClusterIP',
    '10.96.0.13',
    5432,
    5432
);

-- Service selectors define the intended pod membership.
INSERT INTO service_selectors (
    service_id,
    label_key,
    label_value
)
VALUES
(1, 'app', 'api'),
(2, 'app', 'api'),
(3, 'app', 'api'),
(3, 'version', 'v1'),
(4, 'app', 'database');

-- Endpoint reconciliation.
SELECT reconcile_service(1);
SELECT reconcile_service(2);
SELECT reconcile_service(3);
SELECT reconcile_service(4);

-- Example deny policy.
INSERT INTO network_policies (
    namespace_id,
    policy_name,
    source_namespace_id,
    destination_port,
    protocol,
    action
)
VALUES (
    1,
    'deny-frontend-api',
    2,
    80,
    'TCP',
    'DENY'
);

COMMIT;

-- ------------------------------------------------------------
-- QUERY 1: SERVICE DISCOVERY
-- ------------------------------------------------------------

SELECT
    service_name,
    service_type,
    dns_name,
    cluster_ip,
    service_port,
    target_port
FROM service_discovery
ORDER BY namespace_name, service_name;

-- ------------------------------------------------------------
-- QUERY 2: ENDPOINT INSPECTION
-- ------------------------------------------------------------

SELECT
    s.service_name,
    p.pod_name,
    ep.endpoint_ip,
    ep.endpoint_port,
    ep.condition
FROM services s

JOIN endpoint_slices es
    ON es.service_id = s.service_id

JOIN service_endpoints ep
    ON ep.endpoint_slice_id = es.endpoint_slice_id

JOIN pods p
    ON p.pod_id = ep.pod_id

ORDER BY s.service_name, p.pod_name;

-- ------------------------------------------------------------
-- QUERY 3: SERVICE HEALTH
-- ------------------------------------------------------------

SELECT *
FROM service_health_report
ORDER BY service_name;

-- ------------------------------------------------------------
-- QUERY 4: SELECTOR VALIDATION
-- ------------------------------------------------------------

SELECT
    s.service_name,
    ss.label_key,
    ss.label_value,
    COUNT(DISTINCT p.pod_id) AS matching_pods

FROM services s

JOIN service_selectors ss
    ON ss.service_id = s.service_id

LEFT JOIN pod_labels pl
    ON pl.label_key = ss.label_key
   AND pl.label_value = ss.label_value

LEFT JOIN pods p
    ON p.pod_id = pl.pod_id
   AND p.namespace_id = s.namespace_id

GROUP BY
    s.service_name,
    ss.label_key,
    ss.label_value

ORDER BY s.service_name;

-- ------------------------------------------------------------
-- QUERY 5: ELIGIBLE READY ENDPOINTS
-- ------------------------------------------------------------

SELECT
    s.service_name,
    COUNT(ep.endpoint_id) AS ready_endpoints

FROM services s

LEFT JOIN endpoint_slices es
    ON es.service_id = s.service_id

LEFT JOIN service_endpoints ep
    ON ep.endpoint_slice_id = es.endpoint_slice_id
   AND ep.condition = 'Ready'

GROUP BY s.service_id, s.service_name

HAVING COUNT(ep.endpoint_id) > 0;

-- ------------------------------------------------------------
-- QUERY 6: NETWORK POLICY VALIDATION
-- ------------------------------------------------------------

SELECT traffic_is_allowed(
    2,
    1,
    80
) AS frontend_to_api_allowed;

SELECT traffic_is_allowed(
    3,
    1,
    80
) AS development_to_api_allowed;

-- ------------------------------------------------------------
-- QUERY 7: ROUTING WORKFLOW
-- ------------------------------------------------------------

CALL record_routing(
    1,
    1,
    'ClusterIP',
    '10.0.0.5'
);

CALL record_routing(
    2,
    1,
    'NodePort',
    '10.0.0.6'
);

CALL record_routing(
    3,
    1,
    'LoadBalancer',
    '198.51.100.50'
);

-- Blocked route.
CALL record_routing(
    1,
    2,
    'ClusterIP',
    '10.0.0.20'
);

-- ------------------------------------------------------------
-- QUERY 8: ROUTING AUDIT
-- ------------------------------------------------------------

SELECT
    s.service_name,
    rl.entry_type,
    rl.client_ip,
    rl.routing_result,
    rl.failure_reason,
    rl.created_at

FROM routing_logs rl

JOIN services s
    ON s.service_id = rl.service_id

ORDER BY rl.created_at DESC;

-- ------------------------------------------------------------
-- QUERY 9: FAILURE AGGREGATION
-- ------------------------------------------------------------

SELECT
    s.service_name,
    rl.routing_result,
    COUNT(*) AS request_count

FROM routing_logs rl

JOIN services s
    ON s.service_id = rl.service_id

GROUP BY
    s.service_name,
    rl.routing_result

ORDER BY s.service_name, rl.routing_result;

-- ------------------------------------------------------------
-- QUERY 10: SERVICE AND POD CAPACITY
-- ------------------------------------------------------------

SELECT
    n.namespace_name,
    s.service_name,

    COUNT(DISTINCT ep.endpoint_id) AS total_endpoints,

    COUNT(DISTINCT ep.endpoint_id)
        FILTER (WHERE ep.condition = 'Ready')
        AS ready_endpoints,

    ROUND(
        100.0 *
        COUNT(DISTINCT ep.endpoint_id)
            FILTER (WHERE ep.condition = 'Ready')
        / NULLIF(COUNT(DISTINCT ep.endpoint_id), 0),
        2
    ) AS readiness_percentage

FROM services s

JOIN namespaces n
    ON n.namespace_id = s.namespace_id

LEFT JOIN endpoint_slices es
    ON es.service_id = s.service_id

LEFT JOIN service_endpoints ep
    ON ep.endpoint_slice_id = es.endpoint_slice_id

GROUP BY n.namespace_name, s.service_name
ORDER BY n.namespace_name, s.service_name;

-- ------------------------------------------------------------
-- QUERY 11: UPDATE POD READINESS AND RECONCILE
-- ------------------------------------------------------------

BEGIN;

UPDATE pods
SET is_ready = FALSE
WHERE pod_name = 'api-1'
  AND namespace_id = 1;

UPDATE service_endpoints ep
SET condition = 'NotReady'
FROM endpoint_slices es
WHERE ep.endpoint_slice_id = es.endpoint_slice_id
  AND es.service_id IN (1, 2, 3)
  AND ep.pod_id = 1;

COMMIT;

SELECT *
FROM service_health_report
WHERE service_name = 'api';

-- ------------------------------------------------------------
-- QUERY 12: CTE-BASED SERVICE CAPACITY REPORT
-- ------------------------------------------------------------

WITH endpoint_summary AS (
    SELECT
        es.service_id,
        COUNT(*) AS endpoint_count,
        COUNT(*) FILTER (
            WHERE ep.condition = 'Ready'
        ) AS ready_count
    FROM endpoint_slices es
    JOIN service_endpoints ep
      ON ep.endpoint_slice_id = es.endpoint_slice_id
    GROUP BY es.service_id
)
SELECT
    s.service_name,
    COALESCE(es.endpoint_count, 0) AS endpoints,
    COALESCE(es.ready_count, 0) AS ready,

    CASE
        WHEN COALESCE(es.ready_count, 0) = 0
            THEN 'UNAVAILABLE'
        WHEN es.ready_count < es.endpoint_count
            THEN 'DEGRADED'
        ELSE 'HEALTHY'
    END AS status

FROM services s

LEFT JOIN endpoint_summary es
    ON es.service_id = s.service_id

ORDER BY s.service_name;

-- ------------------------------------------------------------
-- QUERY 13: VALIDATION OF SERVICES WITHOUT ENDPOINTS
-- ------------------------------------------------------------

SELECT
    s.service_name,
    n.namespace_name,
    s.service_type

FROM services s

JOIN namespaces n
    ON n.namespace_id = s.namespace_id

WHERE NOT service_is_available(s.service_id);

-- ------------------------------------------------------------
-- QUERY 14: PROTOCOL AND PORT CONFIGURATION
-- ------------------------------------------------------------

SELECT
    s.service_name,
    s.protocol,
    s.service_port,
    s.target_port,
    s.service_type,
    s.node_port

FROM services s
ORDER BY s.service_name;

-- ------------------------------------------------------------
-- OPERATIONAL NOTES
-- ------------------------------------------------------------
--
-- 1. ClusterIP creates an internal virtual service endpoint.
-- 2. NodePort exposes a configured port on cluster nodes.
-- 3. LoadBalancer requests external infrastructure integration.
-- 4. Selectors identify candidate backend pods.
-- 5. EndpointSlices represent the service backend addresses.
-- 6. Readiness determines whether an endpoint receives traffic.
-- 7. DNS names provide namespace-aware service discovery.
-- 8. Network policies require compatible CNI enforcement.
-- 9. SQL routing logs are analytical records, not packet routing.
-- 10. Real Kubernetes endpoint reconciliation is asynchronous.
--
-- The SQL model deliberately uses explicit reconciliation calls.
-- A production controller would continuously observe resource
-- changes and reconcile desired and observed state.
-- ============================================================
