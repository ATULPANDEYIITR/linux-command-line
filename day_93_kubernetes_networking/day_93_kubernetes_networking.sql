-- ============================================================
-- KUBERNETES NETWORKING
--
-- PostgreSQL 14+
--
-- Relational model for:
-- CNI, Nodes, Pod Networking, Services, Endpoints,
-- Network Policies, Ingress, Connectivity Evaluation,
-- Network Events and Diagnostics.
--
-- This database models networking control-plane state.
-- It does not implement packet forwarding or replace a
-- Kubernetes API server, CNI dataplane, kube-proxy or
-- Ingress controller.
-- ============================================================

BEGIN;

-- ============================================================
-- 1. SCHEMA
-- ============================================================

CREATE SCHEMA IF NOT EXISTS k8s_networking;

SET search_path TO k8s_networking, public;

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ============================================================
-- 2. ENUM TYPES
-- ============================================================

CREATE TYPE node_status AS ENUM (
    'Ready',
    'NotReady',
    'SchedulingDisabled'
);

CREATE TYPE pod_status AS ENUM (
    'Pending',
    'Running',
    'Failed',
    'Succeeded',
    'Terminating'
);

CREATE TYPE service_type AS ENUM (
    'ClusterIP',
    'NodePort',
    'LoadBalancer'
);

CREATE TYPE network_protocol AS ENUM (
    'TCP',
    'UDP',
    'SCTP'
);

CREATE TYPE policy_direction AS ENUM (
    'Ingress',
    'Egress'
);

CREATE TYPE ingress_path_type AS ENUM (
    'Exact',
    'Prefix'
);

CREATE TYPE connection_status AS ENUM (
    'Allowed',
    'Denied',
    'Pending',
    'Error'
);

CREATE TYPE network_event_type AS ENUM (
    'PodCreated',
    'PodDeleted',
    'IPAllocated',
    'IPReleased',
    'ServiceCreated',
    'EndpointUpdated',
    'PolicyCreated',
    'IngressCreated',
    'ConnectionAllowed',
    'ConnectionDenied'
);

-- ============================================================
-- 3. NAMESPACES
-- ============================================================

CREATE TABLE namespaces (
    namespace_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    name VARCHAR(63) NOT NULL UNIQUE,

    labels JSONB NOT NULL DEFAULT '{}'::jsonb,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_namespace_name CHECK (
        name ~ '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$'
    ),

    CONSTRAINT namespace_labels_object CHECK (
        jsonb_typeof(labels) = 'object'
    )
);

-- ============================================================
-- 4. CNI PLUGINS
-- ============================================================

CREATE TABLE cni_plugins (
    cni_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    plugin_name VARCHAR(100) NOT NULL UNIQUE,

    plugin_version VARCHAR(50) NOT NULL,

    plugin_type VARCHAR(50) NOT NULL,

    supports_network_policy BOOLEAN NOT NULL DEFAULT FALSE,

    supports_ipv4 BOOLEAN NOT NULL DEFAULT TRUE,

    supports_ipv6 BOOLEAN NOT NULL DEFAULT FALSE,

    operational BOOLEAN NOT NULL DEFAULT TRUE,

    configuration JSONB NOT NULL DEFAULT '{}'::jsonb,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT cni_configuration_object CHECK (
        jsonb_typeof(configuration) = 'object'
    )
);

-- ============================================================
-- 5. CLUSTER NODES
-- ============================================================

CREATE TABLE cluster_nodes (
    node_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    node_name VARCHAR(253) NOT NULL UNIQUE,

    internal_ip INET NOT NULL,

    pod_cidr CIDR NOT NULL,

    cni_id UUID NOT NULL REFERENCES cni_plugins(cni_id),

    status node_status NOT NULL DEFAULT 'Ready',

    capacity_cpu NUMERIC(10,2) NOT NULL,

    capacity_memory_mb BIGINT NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_cpu_capacity CHECK (capacity_cpu > 0),

    CONSTRAINT valid_memory_capacity CHECK (capacity_memory_mb > 0),

    CONSTRAINT ipv4_node_address CHECK (
        family(internal_ip) = 4
    ),

    CONSTRAINT ipv4_pod_network CHECK (
        family(pod_cidr) = 4
    )
);

CREATE INDEX idx_nodes_status
ON cluster_nodes(status);

-- ============================================================
-- 6. PODS
-- ============================================================

CREATE TABLE pods (
    pod_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    pod_name VARCHAR(253) NOT NULL,

    namespace_id UUID NOT NULL
        REFERENCES namespaces(namespace_id),

    node_id UUID REFERENCES cluster_nodes(node_id),

    pod_ip INET UNIQUE,

    labels JSONB NOT NULL DEFAULT '{}'::jsonb,

    status pod_status NOT NULL DEFAULT 'Pending',

    restart_count INTEGER NOT NULL DEFAULT 0,

    readiness BOOLEAN NOT NULL DEFAULT FALSE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    deleted_at TIMESTAMPTZ,

    CONSTRAINT unique_pod_namespace_name
        UNIQUE(namespace_id, pod_name),

    CONSTRAINT valid_pod_name CHECK (
        pod_name ~ '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$'
    ),

    CONSTRAINT pod_labels_object CHECK (
        jsonb_typeof(labels) = 'object'
    ),

    CONSTRAINT valid_restart_count CHECK (
        restart_count >= 0
    ),

    CONSTRAINT pod_ip_family CHECK (
        pod_ip IS NULL OR family(pod_ip) = 4
    ),

    CONSTRAINT pod_running_has_ip CHECK (
        status <> 'Running' OR pod_ip IS NOT NULL
    )
);

CREATE INDEX idx_pods_namespace_status
ON pods(namespace_id, status);

CREATE INDEX idx_pods_node
ON pods(node_id);

CREATE INDEX idx_pods_labels
ON pods USING GIN(labels);

CREATE INDEX idx_pods_running
ON pods(namespace_id, pod_name)
WHERE status = 'Running' AND readiness = TRUE;

-- ============================================================
-- 7. POD CONTAINER PORTS
-- ============================================================

CREATE TABLE pod_ports (
    pod_port_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    pod_id UUID NOT NULL REFERENCES pods(pod_id)
        ON DELETE CASCADE,

    port_name VARCHAR(63) NOT NULL,

    container_port INTEGER NOT NULL,

    protocol network_protocol NOT NULL DEFAULT 'TCP',

    UNIQUE(pod_id, port_name),

    CONSTRAINT valid_container_port CHECK (
        container_port BETWEEN 1 AND 65535
    )
);

CREATE INDEX idx_pod_ports_pod_port
ON pod_ports(pod_id, container_port, protocol);

-- ============================================================
-- 8. SERVICES
-- ============================================================

CREATE TABLE services (
    service_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    service_name VARCHAR(253) NOT NULL,

    namespace_id UUID NOT NULL
        REFERENCES namespaces(namespace_id),

    service_type service_type NOT NULL DEFAULT 'ClusterIP',

    cluster_ip INET UNIQUE,

    external_ip INET,

    selector JSONB NOT NULL DEFAULT '{}'::jsonb,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE(namespace_id, service_name),

    CONSTRAINT valid_service_name CHECK (
        service_name ~ '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$'
    ),

    CONSTRAINT selector_is_object CHECK (
        jsonb_typeof(selector) = 'object'
    ),

    CONSTRAINT cluster_ip_family CHECK (
        cluster_ip IS NULL OR family(cluster_ip) = 4
    ),

    CONSTRAINT external_ip_family CHECK (
        external_ip IS NULL OR family(external_ip) = 4
    ),

    CONSTRAINT clusterip_requirement CHECK (
        service_type <> 'ClusterIP' OR cluster_ip IS NOT NULL
    ),

    CONSTRAINT loadbalancer_external_ip CHECK (
        service_type <> 'LoadBalancer' OR external_ip IS NOT NULL
    )
);

CREATE INDEX idx_services_namespace
ON services(namespace_id);

-- ============================================================
-- 9. SERVICE PORTS
-- ============================================================

CREATE TABLE service_ports (
    service_port_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    service_id UUID NOT NULL REFERENCES services(service_id)
        ON DELETE CASCADE,

    port_name VARCHAR(63) NOT NULL,

    service_port INTEGER NOT NULL,

    target_port INTEGER NOT NULL,

    protocol network_protocol NOT NULL DEFAULT 'TCP',

    node_port INTEGER,

    UNIQUE(service_id, port_name),

    CONSTRAINT valid_service_port CHECK (
        service_port BETWEEN 1 AND 65535
    ),

    CONSTRAINT valid_target_port CHECK (
        target_port BETWEEN 1 AND 65535
    ),

    CONSTRAINT valid_node_port CHECK (
        node_port IS NULL OR node_port BETWEEN 30000 AND 32767
    ),

    CONSTRAINT unique_node_port UNIQUE(node_port)
);

-- ============================================================
-- 10. SERVICE ENDPOINTS
-- ============================================================

CREATE TABLE service_endpoints (
    endpoint_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    service_id UUID NOT NULL REFERENCES services(service_id)
        ON DELETE CASCADE,

    pod_id UUID NOT NULL REFERENCES pods(pod_id)
        ON DELETE CASCADE,

    endpoint_ip INET NOT NULL,

    ready BOOLEAN NOT NULL DEFAULT TRUE,

    serving BOOLEAN NOT NULL DEFAULT TRUE,

    terminating BOOLEAN NOT NULL DEFAULT FALSE,

    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE(service_id, pod_id),

    CONSTRAINT valid_endpoint_ip CHECK (
        family(endpoint_ip) = 4
    )
);

CREATE INDEX idx_endpoints_service_ready
ON service_endpoints(service_id, ready)
WHERE ready = TRUE AND terminating = FALSE;

-- ============================================================
-- 11. NETWORK POLICIES
-- ============================================================

CREATE TABLE network_policies (
    policy_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    policy_name VARCHAR(253) NOT NULL,

    namespace_id UUID NOT NULL
        REFERENCES namespaces(namespace_id),

    pod_selector JSONB NOT NULL DEFAULT '{}'::jsonb,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE(namespace_id, policy_name),

    CONSTRAINT valid_policy_name CHECK (
        policy_name ~ '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$'
    ),

    CONSTRAINT policy_selector_object CHECK (
        jsonb_typeof(pod_selector) = 'object'
    )
);

CREATE INDEX idx_network_policies_namespace
ON network_policies(namespace_id);

CREATE INDEX idx_network_policies_selector
ON network_policies USING GIN(pod_selector);

-- ============================================================
-- 12. POLICY TYPES
-- ============================================================

CREATE TABLE network_policy_types (
    policy_id UUID NOT NULL
        REFERENCES network_policies(policy_id)
        ON DELETE CASCADE,

    direction policy_direction NOT NULL,

    PRIMARY KEY(policy_id, direction)
);

-- ============================================================
-- 13. NETWORK POLICY RULES
-- ============================================================

CREATE TABLE network_policy_rules (
    rule_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    policy_id UUID NOT NULL
        REFERENCES network_policies(policy_id)
        ON DELETE CASCADE,

    direction policy_direction NOT NULL,

    protocol network_protocol NOT NULL DEFAULT 'TCP',

    port INTEGER,

    peer_namespace_id UUID REFERENCES namespaces(namespace_id),

    peer_pod_selector JSONB NOT NULL DEFAULT '{}'::jsonb,

    cidr_block CIDR,

    rule_description TEXT,

    CONSTRAINT valid_policy_port CHECK (
        port IS NULL OR port BETWEEN 1 AND 65535
    ),

    CONSTRAINT peer_selector_object CHECK (
        jsonb_typeof(peer_pod_selector) = 'object'
    ),

    CONSTRAINT valid_rule_peer CHECK (
        peer_namespace_id IS NOT NULL
        OR cidr_block IS NOT NULL
        OR peer_pod_selector = '{}'::jsonb
    )
);

CREATE INDEX idx_policy_rules_policy_direction
ON network_policy_rules(policy_id, direction);

-- ============================================================
-- 14. INGRESS CONTROLLERS
-- ============================================================

CREATE TABLE ingress_controllers (
    controller_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    controller_name VARCHAR(100) NOT NULL UNIQUE,

    implementation VARCHAR(100) NOT NULL,

    namespace_id UUID REFERENCES namespaces(namespace_id),

    operational BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- ============================================================
-- 15. INGRESS RESOURCES
-- ============================================================

CREATE TABLE ingress_resources (
    ingress_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    ingress_name VARCHAR(253) NOT NULL,

    namespace_id UUID NOT NULL
        REFERENCES namespaces(namespace_id),

    controller_id UUID NOT NULL
        REFERENCES ingress_controllers(controller_id),

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE(namespace_id, ingress_name),

    CONSTRAINT valid_ingress_name CHECK (
        ingress_name ~ '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$'
    )
);

-- ============================================================
-- 16. INGRESS ROUTES
-- ============================================================

CREATE TABLE ingress_routes (
    route_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    ingress_id UUID NOT NULL
        REFERENCES ingress_resources(ingress_id)
        ON DELETE CASCADE,

    hostname VARCHAR(253) NOT NULL,

    path VARCHAR(2048) NOT NULL,

    path_type ingress_path_type NOT NULL DEFAULT 'Prefix',

    service_id UUID NOT NULL REFERENCES services(service_id),

    service_port_id UUID NOT NULL
        REFERENCES service_ports(service_port_id),

    tls_enabled BOOLEAN NOT NULL DEFAULT FALSE,

    UNIQUE(ingress_id, hostname, path),

    CONSTRAINT valid_ingress_path CHECK (
        left(path, 1) = '/'
    ),

    CONSTRAINT valid_hostname CHECK (
        hostname ~ '^[a-z0-9.-]+$'
    )
);

CREATE INDEX idx_ingress_host
ON ingress_routes(hostname);

-- ============================================================
-- 17. NETWORK CONNECTION AUDIT
-- ============================================================

CREATE TABLE connection_audits (
    connection_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    source_pod_id UUID REFERENCES pods(pod_id)
        ON DELETE SET NULL,

    destination_pod_id UUID REFERENCES pods(pod_id)
        ON DELETE SET NULL,

    protocol network_protocol NOT NULL,

    destination_port INTEGER NOT NULL,

    status connection_status NOT NULL,

    reason TEXT NOT NULL,

    evaluated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_destination_port CHECK (
        destination_port BETWEEN 1 AND 65535
    )
);

CREATE INDEX idx_connection_audits_status_time
ON connection_audits(status, evaluated_at DESC);

CREATE INDEX idx_connection_audits_source
ON connection_audits(source_pod_id, evaluated_at DESC);

-- ============================================================
-- 18. NETWORK EVENT AUDIT
-- ============================================================

CREATE TABLE network_events (
    event_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    event_type network_event_type NOT NULL,

    resource_kind VARCHAR(50) NOT NULL,

    resource_id UUID,

    details JSONB NOT NULL DEFAULT '{}'::jsonb,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_event_details CHECK (
        jsonb_typeof(details) = 'object'
    )
);

CREATE INDEX idx_network_events_created
ON network_events(created_at DESC);

CREATE INDEX idx_network_events_type
ON network_events(event_type, created_at DESC);

-- ============================================================
-- 19. NETWORK EVENT TRIGGER
-- ============================================================

CREATE OR REPLACE FUNCTION record_pod_network_event()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO network_events(
            event_type,
            resource_kind,
            resource_id,
            details
        )
        VALUES (
            'PodCreated',
            'Pod',
            NEW.pod_id,
            jsonb_build_object(
                'pod_name', NEW.pod_name,
                'status', NEW.status,
                'pod_ip', NEW.pod_ip
            )
        );

        RETURN NEW;

    ELSIF TG_OP = 'UPDATE' THEN
        IF NEW.pod_ip IS DISTINCT FROM OLD.pod_ip THEN
            INSERT INTO network_events(
                event_type,
                resource_kind,
                resource_id,
                details
            )
            VALUES (
                CASE
                    WHEN NEW.pod_ip IS NULL THEN 'IPReleased'
                    ELSE 'IPAllocated'
                END,
                'Pod',
                NEW.pod_id,
                jsonb_build_object(
                    'previous_ip', OLD.pod_ip,
                    'current_ip', NEW.pod_ip
                )
            );
        END IF;

        IF NEW.status = 'Running' AND OLD.status <> 'Running' THEN
            INSERT INTO network_events(
                event_type,
                resource_kind,
                resource_id,
                details
            )
            VALUES (
                'PodCreated',
                'Pod',
                NEW.pod_id,
                jsonb_build_object('status', NEW.status)
            );
        END IF;

        RETURN NEW;

    ELSIF TG_OP = 'DELETE' THEN
        INSERT INTO network_events(
            event_type,
            resource_kind,
            resource_id,
            details
        )
        VALUES (
            'PodDeleted',
            'Pod',
            OLD.pod_id,
            jsonb_build_object(
                'pod_name', OLD.pod_name,
                'previous_ip', OLD.pod_ip
            )
        );

        RETURN OLD;
    END IF;

    RETURN NULL;
END;
$$;

CREATE TRIGGER trg_pod_network_events
AFTER INSERT OR UPDATE OR DELETE
ON pods
FOR EACH ROW
EXECUTE FUNCTION record_pod_network_event();

-- ============================================================
-- 20. POD NETWORK VALIDATION TRIGGER
-- ============================================================

CREATE OR REPLACE FUNCTION validate_pod_network_assignment()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    assigned_cidr CIDR;
BEGIN
    IF NEW.pod_ip IS NOT NULL THEN
        IF NEW.node_id IS NULL THEN
            RAISE EXCEPTION
                'A pod with an IP address requires an assigned node.';
        END IF;

        SELECT pod_cidr
        INTO assigned_cidr
        FROM cluster_nodes
        WHERE node_id = NEW.node_id;

        IF assigned_cidr IS NULL THEN
            RAISE EXCEPTION 'Assigned node does not exist.';
        END IF;

        IF NOT (NEW.pod_ip <<= assigned_cidr) THEN
            RAISE EXCEPTION
                'Pod IP % is outside node CIDR %',
                NEW.pod_ip,
                assigned_cidr;
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_pod_network
BEFORE INSERT OR UPDATE OF pod_ip, node_id
ON pods
FOR EACH ROW
EXECUTE FUNCTION validate_pod_network_assignment();

-- ============================================================
-- 21. SERVICE ENDPOINT SYNCHRONIZATION
-- ============================================================

CREATE OR REPLACE FUNCTION synchronize_service_endpoints()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    current_service RECORD;
BEGIN
    FOR current_service IN
        SELECT service_id, selector, namespace_id
        FROM services
    LOOP
        IF (
            current_service.namespace_id = NEW.namespace_id
            AND NEW.status = 'Running'
            AND NEW.readiness = TRUE
            AND NEW.pod_ip IS NOT NULL
            AND NEW.labels @> current_service.selector
        ) THEN
            INSERT INTO service_endpoints(
                service_id,
                pod_id,
                endpoint_ip,
                ready,
                serving
            )
            VALUES (
                current_service.service_id,
                NEW.pod_id,
                NEW.pod_ip,
                TRUE,
                TRUE
            )
            ON CONFLICT(service_id, pod_id)
            DO UPDATE SET
                endpoint_ip = EXCLUDED.endpoint_ip,
                ready = TRUE,
                serving = TRUE,
                terminating = FALSE,
                updated_at = CURRENT_TIMESTAMP;
        ELSE
            DELETE FROM service_endpoints
            WHERE service_id = current_service.service_id
              AND pod_id = NEW.pod_id;
        END IF;
    END LOOP;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_sync_service_endpoints
AFTER INSERT OR UPDATE OF
    labels,
    namespace_id,
    pod_ip,
    status,
    readiness
ON pods
FOR EACH ROW
EXECUTE FUNCTION synchronize_service_endpoints();

-- ============================================================
-- 22. SERVICE CREATION ENDPOINT INITIALIZATION
-- ============================================================

CREATE OR REPLACE FUNCTION initialize_service_endpoints()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    INSERT INTO service_endpoints(
        service_id,
        pod_id,
        endpoint_ip,
        ready,
        serving
    )
    SELECT
        NEW.service_id,
        p.pod_id,
        p.pod_ip,
        TRUE,
        TRUE
    FROM pods p
    WHERE p.namespace_id = NEW.namespace_id
      AND p.status = 'Running'
      AND p.readiness = TRUE
      AND p.pod_ip IS NOT NULL
      AND p.labels @> NEW.selector
    ON CONFLICT(service_id, pod_id)
    DO UPDATE SET
        endpoint_ip = EXCLUDED.endpoint_ip,
        ready = TRUE,
        serving = TRUE,
        updated_at = CURRENT_TIMESTAMP;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_initialize_service_endpoints
AFTER INSERT
ON services
FOR EACH ROW
EXECUTE FUNCTION initialize_service_endpoints();

-- ============================================================
-- 23. POLICY ISOLATION DETERMINATION
-- ============================================================

CREATE OR REPLACE FUNCTION is_pod_isolated(
    p_pod_id UUID,
    p_direction policy_direction
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM pods p
        JOIN network_policies np
          ON np.namespace_id = p.namespace_id
         AND p.labels @> np.pod_selector
        JOIN network_policy_types npt
          ON npt.policy_id = np.policy_id
        WHERE p.pod_id = p_pod_id
          AND npt.direction = p_direction
    );
$$;

-- ============================================================
-- 24. NETWORK POLICY RULE EVALUATION
-- ============================================================

CREATE OR REPLACE FUNCTION policy_rule_matches(
    p_policy_id UUID,
    p_direction policy_direction,
    p_peer_pod_id UUID,
    p_protocol network_protocol,
    p_port INTEGER
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM network_policy_rules r
        JOIN pods peer
          ON peer.pod_id = p_peer_pod_id
        WHERE r.policy_id = p_policy_id
          AND r.direction = p_direction
          AND r.protocol = p_protocol
          AND (r.port IS NULL OR r.port = p_port)
          AND (
              r.peer_namespace_id IS NULL
              OR r.peer_namespace_id = peer.namespace_id
          )
          AND (
              r.peer_pod_selector = '{}'::jsonb
              OR peer.labels @> r.peer_pod_selector
          )
          AND (
              r.cidr_block IS NULL
              OR peer.pod_ip <<= r.cidr_block
          )
    );
$$;

-- ============================================================
-- 25. COMPLETE CONNECTIVITY EVALUATION
-- ============================================================

CREATE OR REPLACE FUNCTION evaluate_connectivity(
    p_source_pod UUID,
    p_destination_pod UUID,
    p_protocol network_protocol,
    p_port INTEGER
)
RETURNS TABLE (
    allowed BOOLEAN,
    reason TEXT
)
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    source_record RECORD;
    destination_record RECORD;

    ingress_isolated BOOLEAN;
    egress_isolated BOOLEAN;

    ingress_allowed BOOLEAN;
    egress_allowed BOOLEAN;
BEGIN
    IF p_port NOT BETWEEN 1 AND 65535 THEN
        RAISE EXCEPTION 'Invalid destination port.';
    END IF;

    SELECT *
    INTO source_record
    FROM pods
    WHERE pod_id = p_source_pod;

    SELECT *
    INTO destination_record
    FROM pods
    WHERE pod_id = p_destination_pod;

    IF source_record.pod_id IS NULL
       OR destination_record.pod_id IS NULL THEN

        RETURN QUERY
        SELECT FALSE, 'Source or destination pod does not exist.';

        RETURN;
    END IF;

    IF source_record.status <> 'Running'
       OR destination_record.status <> 'Running' THEN

        RETURN QUERY
        SELECT FALSE, 'Source or destination pod is not running.';

        RETURN;
    END IF;

    SELECT is_pod_isolated(
        p_destination_pod,
        'Ingress'
    )
    INTO ingress_isolated;

    SELECT is_pod_isolated(
        p_source_pod,
        'Egress'
    )
    INTO egress_isolated;

    -- Unisolated directions permit traffic.
    ingress_allowed := NOT ingress_isolated;
    egress_allowed := NOT egress_isolated;

    -- Any matching allow rule in any applicable policy is sufficient.
    IF ingress_isolated THEN
        SELECT EXISTS (
            SELECT 1
            FROM network_policies np
            JOIN network_policy_types npt
              ON npt.policy_id = np.policy_id
            WHERE np.namespace_id = destination_record.namespace_id
              AND destination_record.labels @> np.pod_selector
              AND npt.direction = 'Ingress'
              AND policy_rule_matches(
                  np.policy_id,
                  'Ingress',
                  p_source_pod,
                  p_protocol,
                  p_port
              )
        )
        INTO ingress_allowed;
    END IF;

    IF egress_isolated THEN
        SELECT EXISTS (
            SELECT 1
            FROM network_policies np
            JOIN network_policy_types npt
              ON npt.policy_id = np.policy_id
            WHERE np.namespace_id = source_record.namespace_id
              AND source_record.labels @> np.pod_selector
              AND npt.direction = 'Egress'
              AND policy_rule_matches(
                  np.policy_id,
                  'Egress',
                  p_destination_pod,
                  p_protocol,
                  p_port
              )
        )
        INTO egress_allowed;
    END IF;

    RETURN QUERY
    SELECT
        ingress_allowed AND egress_allowed,
        CASE
            WHEN ingress_allowed AND egress_allowed
                THEN 'Ingress and egress checks passed.'
            WHEN NOT ingress_allowed
                THEN 'Destination ingress policy denied traffic.'
            ELSE 'Source egress policy denied traffic.'
        END;
END;
$$;

-- ============================================================
-- 26. CONNECTION AUDIT PROCEDURE
-- ============================================================

CREATE OR REPLACE PROCEDURE audit_connection(
    p_source_pod UUID,
    p_destination_pod UUID,
    p_protocol network_protocol,
    p_port INTEGER
)
LANGUAGE plpgsql
AS $$
DECLARE
    decision BOOLEAN;
    explanation TEXT;
BEGIN
    SELECT allowed, reason
    INTO decision, explanation
    FROM evaluate_connectivity(
        p_source_pod,
        p_destination_pod,
        p_protocol,
        p_port
    );

    INSERT INTO connection_audits(
        source_pod_id,
        destination_pod_id,
        protocol,
        destination_port,
        status,
        reason
    )
    VALUES (
        p_source_pod,
        p_destination_pod,
        p_protocol,
        p_port,
        CASE WHEN decision THEN 'Allowed' ELSE 'Denied' END,
        explanation
    );

    INSERT INTO network_events(
        event_type,
        resource_kind,
        resource_id,
        details
    )
    VALUES (
        CASE
            WHEN decision THEN 'ConnectionAllowed'
            ELSE 'ConnectionDenied'
        END,
        'Connection',
        NULL,
        jsonb_build_object(
            'source_pod_id', p_source_pod,
            'destination_pod_id', p_destination_pod,
            'protocol', p_protocol,
            'port', p_port,
            'reason', explanation
        )
    );
END;
$$;

-- ============================================================
-- 27. SERVICE DISCOVERY VIEW
-- ============================================================

CREATE OR REPLACE VIEW service_discovery AS
SELECT
    s.service_id,
    ns.name AS namespace,
    s.service_name,
    s.service_type,
    s.cluster_ip,
    sp.service_port,
    sp.target_port,
    sp.protocol,
    COUNT(se.endpoint_id) FILTER (
        WHERE se.ready = TRUE
          AND se.terminating = FALSE
    ) AS ready_endpoint_count
FROM services s
JOIN namespaces ns
  ON ns.namespace_id = s.namespace_id
JOIN service_ports sp
  ON sp.service_id = s.service_id
LEFT JOIN service_endpoints se
  ON se.service_id = s.service_id
GROUP BY
    s.service_id,
    ns.name,
    s.service_name,
    s.service_type,
    s.cluster_ip,
    sp.service_port,
    sp.target_port,
    sp.protocol;

-- ============================================================
-- 28. NETWORK POLICY REPORTING VIEW
-- ============================================================

CREATE OR REPLACE VIEW network_policy_report AS
SELECT
    np.policy_id,
    ns.name AS namespace,
    np.policy_name,
    np.pod_selector,
    COALESCE(
        jsonb_agg(
            DISTINCT npt.direction
        ) FILTER (
            WHERE npt.direction IS NOT NULL
        ),
        '[]'::jsonb
    ) AS isolated_directions,
    COUNT(DISTINCT r.rule_id) AS rule_count
FROM network_policies np
JOIN namespaces ns
  ON ns.namespace_id = np.namespace_id
LEFT JOIN network_policy_types npt
  ON npt.policy_id = np.policy_id
LEFT JOIN network_policy_rules r
  ON r.policy_id = np.policy_id
GROUP BY
    np.policy_id,
    ns.name,
    np.policy_name,
    np.pod_selector;

-- ============================================================
-- 29. CONNECTIVITY SUMMARY VIEW
-- ============================================================

CREATE OR REPLACE VIEW connectivity_summary AS
SELECT
    status,
    protocol,
    destination_port,
    COUNT(*) AS connection_count,
    MAX(evaluated_at) AS last_evaluated
FROM connection_audits
GROUP BY
    status,
    protocol,
    destination_port;

-- ============================================================
-- 30. SAMPLE CLUSTER CONFIGURATION
-- ============================================================

INSERT INTO namespaces(name, labels)
VALUES
(
    'production',
    '{"environment":"production"}'::jsonb
),
(
    'monitoring',
    '{"environment":"operations"}'::jsonb
);

INSERT INTO cni_plugins(
    plugin_name,
    plugin_version,
    plugin_type,
    supports_network_policy,
    supports_ipv4,
    supports_ipv6,
    configuration
)
VALUES
(
    'example-cni',
    '1.0.0',
    'bridge',
    TRUE,
    TRUE,
    FALSE,
    '{"routing":"cluster","ipam":"host-local"}'::jsonb
);

INSERT INTO cluster_nodes(
    node_name,
    internal_ip,
    pod_cidr,
    cni_id,
    status,
    capacity_cpu,
    capacity_memory_mb
)
SELECT
    'worker-1',
    '192.168.1.10',
    '10.244.1.0/24',
    cni_id,
    'Ready',
    8,
    16384
FROM cni_plugins
WHERE plugin_name = 'example-cni';

INSERT INTO cluster_nodes(
    node_name,
    internal_ip,
    pod_cidr,
    cni_id,
    status,
    capacity_cpu,
    capacity_memory_mb
)
SELECT
    'worker-2',
    '192.168.1.11',
    '10.244.2.0/24',
    cni_id,
    'Ready',
    8,
    16384
FROM cni_plugins
WHERE plugin_name = 'example-cni';

-- ============================================================
-- 31. SAMPLE POD DEPLOYMENTS
-- ============================================================

INSERT INTO pods(
    pod_name,
    namespace_id,
    node_id,
    pod_ip,
    labels,
    status,
    readiness
)
SELECT
    'frontend',
    ns.namespace_id,
    n.node_id,
    '10.244.1.10',
    '{"app":"frontend","tier":"web"}'::jsonb,
    'Running',
    TRUE
FROM namespaces ns
CROSS JOIN cluster_nodes n
WHERE ns.name = 'production'
  AND n.node_name = 'worker-1';

INSERT INTO pods(
    pod_name,
    namespace_id,
    node_id,
    pod_ip,
    labels,
    status,
    readiness
)
SELECT
    'backend',
    ns.namespace_id,
    n.node_id,
    '10.244.2.10',
    '{"app":"backend","tier":"application"}'::jsonb,
    'Running',
    TRUE
FROM namespaces ns
CROSS JOIN cluster_nodes n
WHERE ns.name = 'production'
  AND n.node_name = 'worker-2';

INSERT INTO pods(
    pod_name,
    namespace_id,
    node_id,
    pod_ip,
    labels,
    status,
    readiness
)
SELECT
    'database',
    ns.namespace_id,
    n.node_id,
    '10.244.2.20',
    '{"app":"database","tier":"data"}'::jsonb,
    'Running',
    TRUE
FROM namespaces ns
CROSS JOIN cluster_nodes n
WHERE ns.name = 'production'
  AND n.node_name = 'worker-2';

INSERT INTO pods(
    pod_name,
    namespace_id,
    node_id,
    labels,
    status,
    readiness
)
SELECT
    'pending-worker',
    ns.namespace_id,
    NULL,
    '{"app":"batch"}'::jsonb,
    'Pending',
    FALSE
FROM namespaces ns
WHERE ns.name = 'production';

-- ============================================================
-- 32. SAMPLE CONTAINER PORTS
-- ============================================================

INSERT INTO pod_ports(
    pod_id,
    port_name,
    container_port,
    protocol
)
SELECT
    pod_id,
    'http',
    8080,
    'TCP'
FROM pods
WHERE pod_name IN ('frontend', 'backend');

INSERT INTO pod_ports(
    pod_id,
    port_name,
    container_port,
    protocol
)
SELECT
    pod_id,
    'postgres',
    5432,
    'TCP'
FROM pods
WHERE pod_name = 'database';

-- ============================================================
-- 33. SAMPLE SERVICES
-- ============================================================

INSERT INTO services(
    service_name,
    namespace_id,
    service_type,
    cluster_ip,
    selector
)
SELECT
    'backend',
    namespace_id,
    'ClusterIP',
    '10.96.0.10',
    '{"app":"backend"}'::jsonb
FROM namespaces
WHERE name = 'production';

INSERT INTO services(
    service_name,
    namespace_id,
    service_type,
    cluster_ip,
    selector
)
SELECT
    'database',
    namespace_id,
    'ClusterIP',
    '10.96.0.20',
    '{"app":"database"}'::jsonb
FROM namespaces
WHERE name = 'production';

INSERT INTO service_ports(
    service_id,
    port_name,
    service_port,
    target_port,
    protocol
)
SELECT
    service_id,
    'http',
    80,
    8080,
    'TCP'
FROM services
WHERE service_name = 'backend';

INSERT INTO service_ports(
    service_id,
    port_name,
    service_port,
    target_port,
    protocol
)
SELECT
    service_id,
    'postgres',
    5432,
    5432,
    'TCP'
FROM services
WHERE service_name = 'database';

-- ============================================================
-- 34. SAMPLE NETWORK POLICY
-- ============================================================

INSERT INTO network_policies(
    policy_name,
    namespace_id,
    pod_selector
)
SELECT
    'database-ingress',
    namespace_id,
    '{"app":"database"}'::jsonb
FROM namespaces
WHERE name = 'production';

INSERT INTO network_policy_types(
    policy_id,
    direction
)
SELECT
    policy_id,
    'Ingress'
FROM network_policies
WHERE policy_name = 'database-ingress';

-- Only backend pods in production may access database TCP/5432.
INSERT INTO network_policy_rules(
    policy_id,
    direction,
    protocol,
    port,
    peer_namespace_id,
    peer_pod_selector
)
SELECT
    np.policy_id,
    'Ingress',
    'TCP',
    5432,
    ns.namespace_id,
    '{"app":"backend"}'::jsonb
FROM network_policies np
JOIN namespaces ns
  ON ns.name = 'production'
WHERE np.policy_name = 'database-ingress';

-- ============================================================
-- 35. SAMPLE INGRESS CONTROLLER AND ROUTES
-- ============================================================

INSERT INTO ingress_controllers(
    controller_name,
    implementation,
    namespace_id,
    operational
)
SELECT
    'edge-controller',
    'nginx-compatible',
    namespace_id,
    TRUE
FROM namespaces
WHERE name = 'production';

INSERT INTO ingress_resources(
    ingress_name,
    namespace_id,
    controller_id
)
SELECT
    'application-ingress',
    ns.namespace_id,
    ic.controller_id
FROM namespaces ns
CROSS JOIN ingress_controllers ic
WHERE ns.name = 'production'
  AND ic.controller_name = 'edge-controller';

INSERT INTO ingress_routes(
    ingress_id,
    hostname,
    path,
    path_type,
    service_id,
    service_port_id,
    tls_enabled
)
SELECT
    ir.ingress_id,
    'api.example.internal',
    '/api',
    'Prefix',
    s.service_id,
    sp.service_port_id,
    TRUE
FROM ingress_resources ir
JOIN services s
  ON s.service_name = 'backend'
JOIN namespaces ns
  ON ns.namespace_id = s.namespace_id
JOIN service_ports sp
  ON sp.service_id = s.service_id
WHERE ir.ingress_name = 'application-ingress'
  AND ns.name = 'production'
  AND sp.service_port = 80;

-- ============================================================
-- 36. CONNECTIVITY AUDIT EXECUTION
-- ============================================================

-- Backend -> Database: permitted.
CALL audit_connection(
    (SELECT pod_id FROM pods WHERE pod_name = 'backend'),
    (SELECT pod_id FROM pods WHERE pod_name = 'database'),
    'TCP',
    5432
);

-- Frontend -> Database: denied.
CALL audit_connection(
    (SELECT pod_id FROM pods WHERE pod_name = 'frontend'),
    (SELECT pod_id FROM pods WHERE pod_name = 'database'),
    'TCP',
    5432
);

-- Frontend -> Backend: no applicable ingress isolation.
CALL audit_connection(
    (SELECT pod_id FROM pods WHERE pod_name = 'frontend'),
    (SELECT pod_id FROM pods WHERE pod_name = 'backend'),
    'TCP',
    8080
);

-- ============================================================
-- 37. RETRIEVAL QUERIES
-- ============================================================

-- Pod placement and addresses.
SELECT
    p.pod_name,
    ns.name AS namespace,
    n.node_name,
    p.pod_ip,
    p.status,
    p.readiness
FROM pods p
JOIN namespaces ns
  ON ns.namespace_id = p.namespace_id
LEFT JOIN cluster_nodes n
  ON n.node_id = p.node_id
ORDER BY ns.name, p.pod_name;

-- Service DNS and endpoints.
SELECT
    sd.*,
    s.service_name || '.' ||
    sd.namespace || '.svc.cluster.local' AS service_dns
FROM service_discovery sd
JOIN services s
  ON s.service_id = sd.service_id;

-- ============================================================
-- 38. CTE: POD ADDRESS ALLOCATION VALIDATION
-- ============================================================

WITH allocation_check AS (
    SELECT
        p.pod_name,
        p.pod_ip,
        n.pod_cidr,
        p.status,
        CASE
            WHEN p.pod_ip IS NULL THEN 'NO_IP'
            WHEN p.pod_ip <<= n.pod_cidr THEN 'VALID'
            ELSE 'OUTSIDE_NODE_CIDR'
        END AS allocation_result
    FROM pods p
    LEFT JOIN cluster_nodes n
      ON n.node_id = p.node_id
)
SELECT *
FROM allocation_check
ORDER BY pod_name;

-- ============================================================
-- 39. POLICY REPORT
-- ============================================================

SELECT *
FROM network_policy_report
ORDER BY namespace, policy_name;

-- ============================================================
-- 40. SERVICE ENDPOINT REPORT
-- ============================================================

SELECT
    s.service_name,
    ns.name AS namespace,
    p.pod_name,
    se.endpoint_ip,
    se.ready,
    se.serving,
    se.terminating
FROM service_endpoints se
JOIN services s
  ON s.service_id = se.service_id
JOIN namespaces ns
  ON ns.namespace_id = s.namespace_id
JOIN pods p
  ON p.pod_id = se.pod_id
ORDER BY s.service_name, p.pod_name;

-- ============================================================
-- 41. NETWORK POLICY ELIGIBILITY EVALUATION
-- ============================================================

SELECT
    source.pod_name AS source_pod,
    destination.pod_name AS destination_pod,
    evaluation.allowed,
    evaluation.reason
FROM pods source
CROSS JOIN pods destination
CROSS JOIN LATERAL evaluate_connectivity(
    source.pod_id,
    destination.pod_id,
    'TCP',
    5432
) AS evaluation
WHERE source.pod_name IN ('frontend', 'backend')
  AND destination.pod_name = 'database';

-- ============================================================
-- 42. CONNECTION AGGREGATION
-- ============================================================

SELECT
    status,
    protocol,
    destination_port,
    COUNT(*) AS total_connections,
    ROUND(
        100.0 * COUNT(*) /
        NULLIF(SUM(COUNT(*)) OVER (), 0),
        2
    ) AS percentage
FROM connection_audits
GROUP BY
    status,
    protocol,
    destination_port
ORDER BY total_connections DESC;

-- ============================================================
-- 43. INGRESS CONFIGURATION VALIDATION
-- ============================================================

SELECT
    ir.ingress_name,
    route.hostname,
    route.path,
    route.path_type,
    s.service_name,
    sp.service_port,
    sp.target_port,
    route.tls_enabled,
    ic.operational AS controller_operational
FROM ingress_routes route
JOIN ingress_resources ir
  ON ir.ingress_id = route.ingress_id
JOIN services s
  ON s.service_id = route.service_id
JOIN service_ports sp
  ON sp.service_port_id = route.service_port_id
JOIN ingress_controllers ic
  ON ic.controller_id = ir.controller_id
ORDER BY route.hostname, route.path;

-- ============================================================
-- 44. NETWORK EVENT REPORT
-- ============================================================

SELECT
    event_type,
    resource_kind,
    details,
    created_at
FROM network_events
ORDER BY created_at DESC;

-- ============================================================
-- 45. FAILED CONNECTION INVESTIGATION
-- ============================================================

SELECT
    ca.connection_id,
    source.pod_name AS source,
    destination.pod_name AS destination,
    ca.protocol,
    ca.destination_port,
    ca.reason,
    ca.evaluated_at
FROM connection_audits ca
LEFT JOIN pods source
  ON source.pod_id = ca.source_pod_id
LEFT JOIN pods destination
  ON destination.pod_id = ca.destination_pod_id
WHERE ca.status IN ('Denied', 'Error')
ORDER BY ca.evaluated_at DESC;

-- ============================================================
-- 46. PERFORMANCE AND CAPACITY REPORT
-- ============================================================

SELECT
    n.node_name,
    n.status,
    COUNT(p.pod_id) FILTER (
        WHERE p.status = 'Running'
    ) AS running_pods,
    COUNT(p.pod_id) FILTER (
        WHERE p.pod_ip IS NOT NULL
    ) AS allocated_pod_ips,
    n.capacity_cpu,
    n.capacity_memory_mb
FROM cluster_nodes n
LEFT JOIN pods p
  ON p.node_id = n.node_id
GROUP BY
    n.node_id,
    n.node_name,
    n.status,
    n.capacity_cpu,
    n.capacity_memory_mb
ORDER BY n.node_name;

-- ============================================================
-- 47. TRANSACTIONAL SERVICE ENDPOINT MAINTENANCE
-- ============================================================

-- Demonstrates atomic removal of an endpoint from service
-- discovery without deleting the underlying pod.

SAVEPOINT endpoint_maintenance;

UPDATE service_endpoints
SET
    ready = FALSE,
    serving = FALSE,
    terminating = TRUE,
    updated_at = CURRENT_TIMESTAMP
WHERE pod_id = (
    SELECT pod_id
    FROM pods
    WHERE pod_name = 'backend'
);

-- Verify the endpoint is no longer eligible for routing.
SELECT
    s.service_name,
    COUNT(*) FILTER (
        WHERE se.ready AND NOT se.terminating
    ) AS available_endpoints
FROM services s
LEFT JOIN service_endpoints se
  ON se.service_id = s.service_id
WHERE s.service_name = 'backend'
GROUP BY s.service_name;

-- Restore the demonstration endpoint state.
ROLLBACK TO SAVEPOINT endpoint_maintenance;

RELEASE SAVEPOINT endpoint_maintenance;

-- ============================================================
-- 48. GOVERNANCE VALIDATION
-- ============================================================

-- Services without ready endpoints.
SELECT
    s.service_name,
    ns.name AS namespace
FROM services s
JOIN namespaces ns
  ON ns.namespace_id = s.namespace_id
WHERE NOT EXISTS (
    SELECT 1
    FROM service_endpoints se
    WHERE se.service_id = s.service_id
      AND se.ready = TRUE
      AND se.terminating = FALSE
);

-- Policies with no rules.
SELECT
    np.policy_name,
    ns.name AS namespace
FROM network_policies np
JOIN namespaces ns
  ON ns.namespace_id = np.namespace_id
LEFT JOIN network_policy_rules r
  ON r.policy_id = np.policy_id
GROUP BY np.policy_id, np.policy_name, ns.name
HAVING COUNT(r.rule_id) = 0;

-- Ingress routes referencing non-operational controllers.
SELECT
    ir.ingress_name,
    ic.controller_name
FROM ingress_resources ir
JOIN ingress_controllers ic
  ON ic.controller_id = ir.controller_id
WHERE ic.operational = FALSE;

-- ============================================================
-- 49. PRODUCTION IMPLEMENTATION CONSIDERATIONS
-- ============================================================

-- The relational model intentionally separates:
-- 1. Desired policy state.
-- 2. Pod and service state.
-- 3. Endpoint readiness.
-- 4. Connection evaluation.
-- 5. Historical audit events.
--
-- Native Kubernetes NetworkPolicy supports additive allow rules.
-- Explicit deny-priority behavior is not represented here.
--
-- CNI address allocation in production requires concurrency-safe
-- IPAM, distributed ownership and crash recovery.
--
-- Endpoint synchronization in a production control plane should
-- use reconciliation, resource versions and idempotent updates.
--
-- Database access should use role-based permissions, restricted
-- schemas and parameterized queries.

COMMIT;
