-- ============================================================
-- CONFIGURATION MANAGEMENT AND SERVER AUTOMATION
-- PostgreSQL 15+
--
-- Models:
--   Infrastructure inventory
--   Server environments
--   Configuration resources
--   Desired and actual states
--   Configuration dependencies
--   Configuration plans
--   Configuration execution
--   Drift detection
--   Configuration versioning
--   Change auditing
--   Rollback snapshots
--   Access control
-- ============================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS config_mgmt;

SET search_path TO config_mgmt, public;

-- ------------------------------------------------------------
-- ENUMERATIONS
-- ------------------------------------------------------------

CREATE TYPE resource_type AS ENUM (
    'package',
    'service',
    'file',
    'firewall',
    'user',
    'system'
);

CREATE TYPE configuration_status AS ENUM (
    'draft',
    'approved',
    'applied',
    'failed',
    'rolled_back'
);

CREATE TYPE change_operation AS ENUM (
    'create',
    'update',
    'delete',
    'no_change'
);

CREATE TYPE environment_type AS ENUM (
    'development',
    'testing',
    'staging',
    'production'
);

-- ------------------------------------------------------------
-- SERVER INVENTORY
-- ------------------------------------------------------------

CREATE TABLE servers (
    server_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    hostname VARCHAR(255) NOT NULL UNIQUE,
    ip_address INET NOT NULL UNIQUE,
    operating_system VARCHAR(100) NOT NULL,
    operating_system_version VARCHAR(50) NOT NULL,
    environment environment_type NOT NULL,
    location VARCHAR(150),
    maintenance_mode BOOLEAN NOT NULL DEFAULT FALSE,
    active BOOLEAN NOT NULL DEFAULT TRUE,
    configuration_version BIGINT NOT NULL DEFAULT 0,
    last_configuration_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_configuration_version
        CHECK (configuration_version >= 0)
);

CREATE INDEX idx_servers_environment
    ON servers(environment, active);

CREATE INDEX idx_servers_maintenance
    ON servers(maintenance_mode)
    WHERE maintenance_mode = TRUE;

-- ------------------------------------------------------------
-- CONFIGURATION RESOURCE DEFINITIONS
-- ------------------------------------------------------------

CREATE TABLE configuration_resources (
    resource_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    resource_name VARCHAR(100) NOT NULL UNIQUE,
    resource_type resource_type NOT NULL,
    description TEXT,
    desired_state JSONB NOT NULL,
    enabled BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT desired_state_object
        CHECK (jsonb_typeof(desired_state) = 'object')
);

CREATE INDEX idx_resources_type
    ON configuration_resources(resource_type);

CREATE INDEX idx_resources_enabled
    ON configuration_resources(enabled)
    WHERE enabled = TRUE;

CREATE INDEX idx_resources_desired_state
    ON configuration_resources USING GIN(desired_state);

-- ------------------------------------------------------------
-- RESOURCE DEPENDENCIES
-- ------------------------------------------------------------

CREATE TABLE resource_dependencies (
    resource_id BIGINT NOT NULL
        REFERENCES configuration_resources(resource_id)
        ON DELETE CASCADE,

    depends_on_resource_id BIGINT NOT NULL
        REFERENCES configuration_resources(resource_id)
        ON DELETE RESTRICT,

    PRIMARY KEY(resource_id, depends_on_resource_id),

    CONSTRAINT no_self_dependency
        CHECK(resource_id <> depends_on_resource_id)
);

CREATE INDEX idx_dependencies_parent
    ON resource_dependencies(depends_on_resource_id);

-- ------------------------------------------------------------
-- SERVER CONFIGURATION ASSIGNMENTS
-- ------------------------------------------------------------

CREATE TABLE server_configurations (
    assignment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    server_id BIGINT NOT NULL
        REFERENCES servers(server_id) ON DELETE CASCADE,

    resource_id BIGINT NOT NULL
        REFERENCES configuration_resources(resource_id)
        ON DELETE RESTRICT,

    desired_state JSONB NOT NULL,
    actual_state JSONB,
    status configuration_status NOT NULL DEFAULT 'draft',

    assigned_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    last_applied_at TIMESTAMPTZ,

    UNIQUE(server_id, resource_id),

    CONSTRAINT assigned_state_object
        CHECK(jsonb_typeof(desired_state) = 'object'),

    CONSTRAINT actual_state_object
        CHECK(
            actual_state IS NULL OR
            jsonb_typeof(actual_state) = 'object'
        )
);

CREATE INDEX idx_server_configurations_server
    ON server_configurations(server_id);

CREATE INDEX idx_server_configurations_status
    ON server_configurations(status);

CREATE INDEX idx_server_configurations_resource
    ON server_configurations(resource_id);

-- ------------------------------------------------------------
-- CONFIGURATION CHANGE HISTORY
-- ------------------------------------------------------------

CREATE TABLE configuration_history (
    history_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    assignment_id BIGINT NOT NULL
        REFERENCES server_configurations(assignment_id)
        ON DELETE CASCADE,

    configuration_version BIGINT NOT NULL,
    previous_state JSONB,
    new_state JSONB NOT NULL,
    operation change_operation NOT NULL,
    actor VARCHAR(100) NOT NULL,
    changed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_history_version
        CHECK(configuration_version > 0)
);

CREATE INDEX idx_configuration_history_assignment
    ON configuration_history(assignment_id, changed_at DESC);

CREATE INDEX idx_configuration_history_actor
    ON configuration_history(actor, changed_at DESC);

-- ------------------------------------------------------------
-- AUTOMATED EXECUTION RECORDS
-- ------------------------------------------------------------

CREATE TABLE configuration_runs (
    run_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    server_id BIGINT NOT NULL
        REFERENCES servers(server_id),

    execution_actor VARCHAR(100) NOT NULL,
    status configuration_status NOT NULL DEFAULT 'draft',

    dry_run BOOLEAN NOT NULL DEFAULT FALSE,
    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    completed_at TIMESTAMPTZ,

    total_resources INTEGER NOT NULL DEFAULT 0,
    successful_resources INTEGER NOT NULL DEFAULT 0,
    failed_resources INTEGER NOT NULL DEFAULT 0,

    error_message TEXT,

    CONSTRAINT valid_resource_counts CHECK (
        total_resources >= 0 AND
        successful_resources >= 0 AND
        failed_resources >= 0 AND
        successful_resources + failed_resources <= total_resources
    )
);

CREATE INDEX idx_runs_server_time
    ON configuration_runs(server_id, started_at DESC);

CREATE INDEX idx_runs_status
    ON configuration_runs(status);

-- ------------------------------------------------------------
-- EXECUTION DETAILS
-- ------------------------------------------------------------

CREATE TABLE configuration_run_items (
    run_item_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    run_id BIGINT NOT NULL
        REFERENCES configuration_runs(run_id) ON DELETE CASCADE,

    assignment_id BIGINT NOT NULL
        REFERENCES server_configurations(assignment_id),

    operation change_operation NOT NULL,
    previous_state JSONB,
    desired_state JSONB NOT NULL,

    status configuration_status NOT NULL DEFAULT 'draft',
    error_message TEXT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(run_id, assignment_id)
);

CREATE INDEX idx_run_items_run
    ON configuration_run_items(run_id, status);

-- ------------------------------------------------------------
-- AUDIT EVENTS
-- ------------------------------------------------------------

CREATE TABLE configuration_audit (
    audit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    server_id BIGINT REFERENCES servers(server_id),
    run_id BIGINT REFERENCES configuration_runs(run_id),

    actor VARCHAR(100) NOT NULL,
    action VARCHAR(100) NOT NULL,
    details JSONB NOT NULL DEFAULT '{}'::JSONB,

    event_time TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT audit_details_object
        CHECK(jsonb_typeof(details) = 'object')
);

CREATE INDEX idx_audit_server_time
    ON configuration_audit(server_id, event_time DESC);

CREATE INDEX idx_audit_actor_time
    ON configuration_audit(actor, event_time DESC);

CREATE INDEX idx_audit_details
    ON configuration_audit USING GIN(details);

-- ------------------------------------------------------------
-- IMMUTABLE AUDIT RECORD PROTECTION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION prevent_audit_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION
        'Audit records cannot be updated or deleted';
END;
$$;

CREATE TRIGGER audit_immutable
BEFORE UPDATE OR DELETE ON configuration_audit
FOR EACH ROW
EXECUTE FUNCTION prevent_audit_mutation();

-- ------------------------------------------------------------
-- AUTOMATIC RESOURCE VALIDATION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION validate_resource_state()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    state JSONB;
BEGIN
    state := NEW.desired_state;

    IF jsonb_typeof(state) <> 'object' THEN
        RAISE EXCEPTION 'Desired state must be a JSON object';
    END IF;

    CASE NEW.resource_type

        WHEN 'package' THEN
            IF NOT state ? 'name'
               OR NOT state ? 'installed' THEN
                RAISE EXCEPTION 'Package requires name and installed';
            END IF;

            IF jsonb_typeof(state->'installed') <> 'boolean' THEN
                RAISE EXCEPTION 'Package installed must be boolean';
            END IF;

        WHEN 'service' THEN
            IF state->>'name' NOT IN (
                'nginx', 'postgresql', 'ssh', 'docker', 'redis'
            ) THEN
                RAISE EXCEPTION 'Service is not allowlisted';
            END IF;

            IF jsonb_typeof(state->'enabled') <> 'boolean'
               OR jsonb_typeof(state->'running') <> 'boolean' THEN
                RAISE EXCEPTION 'Invalid service state';
            END IF;

        WHEN 'file' THEN
            IF state->>'path' IS NULL
               OR state->>'path' NOT LIKE '/etc/%'
               OR state->>'path' LIKE '%..%'
               OR NOT state ? 'content' THEN
                RAISE EXCEPTION 'Invalid configuration file';
            END IF;

            IF state ? 'mode' AND (
                state->>'mode' !~ '^0[0-7]{3}$'
                OR state->>'mode' IN ('0777', '0666')
            ) THEN
                RAISE EXCEPTION 'Insecure file permissions';
            END IF;

        WHEN 'firewall' THEN
            IF NOT state ? 'port'
               OR NOT state ? 'protocol'
               OR NOT state ? 'allowed' THEN
                RAISE EXCEPTION 'Incomplete firewall rule';
            END IF;

            IF (state->>'port') !~ '^[0-9]+$'
               OR (state->>'port')::INTEGER NOT BETWEEN 1 AND 65535
               OR state->>'protocol' NOT IN ('tcp', 'udp')
               OR jsonb_typeof(state->'allowed') <> 'boolean' THEN
                RAISE EXCEPTION 'Invalid firewall configuration';
            END IF;

        WHEN 'user' THEN
            IF state->>'username' !~ '^[a-z_][a-z0-9_-]{0,31}$' THEN
                RAISE EXCEPTION 'Invalid username';
            END IF;

            IF state->>'sudo' = 'true'
               AND state->>'approved' IS DISTINCT FROM 'true' THEN
                RAISE EXCEPTION 'Privileged user requires approval';
            END IF;

        WHEN 'system' THEN
            IF jsonb_typeof(state) <> 'object' THEN
                RAISE EXCEPTION 'Invalid system configuration';
            END IF;

    END CASE;

    RETURN NEW;
END;
$$;

CREATE TRIGGER resource_state_validation
BEFORE INSERT OR UPDATE OF desired_state, resource_type
ON configuration_resources
FOR EACH ROW
EXECUTE FUNCTION validate_resource_state();

-- ------------------------------------------------------------
-- AUTOMATIC UPDATE TIMESTAMP
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION update_resource_timestamp()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at := NOW();
    RETURN NEW;
END;
$$;

CREATE TRIGGER resource_timestamp
BEFORE UPDATE ON configuration_resources
FOR EACH ROW
EXECUTE FUNCTION update_resource_timestamp();

-- ------------------------------------------------------------
-- CONFIGURATION ASSIGNMENT FUNCTION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION assign_configuration(
    p_server_id BIGINT,
    p_resource_id BIGINT,
    p_actor VARCHAR
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_assignment_id BIGINT;
    v_desired JSONB;
BEGIN
    IF p_actor IS NULL OR LENGTH(TRIM(p_actor)) = 0 THEN
        RAISE EXCEPTION 'Actor identity required';
    END IF;

    SELECT desired_state
    INTO v_desired
    FROM configuration_resources
    WHERE resource_id = p_resource_id
      AND enabled = TRUE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Resource unavailable';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM servers
        WHERE server_id = p_server_id
          AND active = TRUE
    ) THEN
        RAISE EXCEPTION 'Active server not found';
    END IF;

    INSERT INTO server_configurations (
        server_id,
        resource_id,
        desired_state
    )
    VALUES (
        p_server_id,
        p_resource_id,
        v_desired
    )
    ON CONFLICT(server_id, resource_id)
    DO UPDATE SET
        desired_state = EXCLUDED.desired_state,
        status = 'draft'
    RETURNING assignment_id INTO v_assignment_id;

    INSERT INTO configuration_audit (
        server_id,
        actor,
        action,
        details
    )
    VALUES (
        p_server_id,
        p_actor,
        'RESOURCE_ASSIGNED',
        jsonb_build_object(
            'resource_id', p_resource_id,
            'assignment_id', v_assignment_id
        )
    );

    RETURN v_assignment_id;
END;
$$;

-- ------------------------------------------------------------
-- DRIFT DETECTION VIEW
-- ------------------------------------------------------------

CREATE OR REPLACE VIEW configuration_drift AS
SELECT
    sc.assignment_id,
    s.server_id,
    s.hostname,
    s.environment,
    cr.resource_name,
    cr.resource_type,
    sc.desired_state,
    sc.actual_state,

    CASE
        WHEN sc.actual_state IS NULL THEN 'missing'
        WHEN sc.actual_state <> sc.desired_state THEN 'modified'
        ELSE 'compliant'
    END AS drift_status

FROM server_configurations sc

JOIN servers s
    ON s.server_id = sc.server_id

JOIN configuration_resources cr
    ON cr.resource_id = sc.resource_id;

-- ------------------------------------------------------------
-- CONFIGURATION COMPLIANCE REPORT
-- ------------------------------------------------------------

CREATE OR REPLACE VIEW server_compliance_report AS
SELECT
    s.server_id,
    s.hostname,
    s.environment,
    s.configuration_version,

    COUNT(cd.assignment_id) AS total_resources,

    COUNT(*) FILTER (
        WHERE cd.drift_status = 'compliant'
    ) AS compliant_resources,

    COUNT(*) FILTER (
        WHERE cd.drift_status = 'missing'
    ) AS missing_resources,

    COUNT(*) FILTER (
        WHERE cd.drift_status = 'modified'
    ) AS modified_resources,

    CASE
        WHEN COUNT(cd.assignment_id) = 0 THEN 100.00
        ELSE ROUND(
            100.0 * COUNT(*) FILTER (
                WHERE cd.drift_status = 'compliant'
            ) / COUNT(cd.assignment_id),
            2
        )
    END AS compliance_percentage

FROM servers s

LEFT JOIN configuration_drift cd
    ON cd.server_id = s.server_id

GROUP BY
    s.server_id,
    s.hostname,
    s.environment,
    s.configuration_version;

-- ------------------------------------------------------------
-- CONFIGURATION EXECUTION PROCEDURE
-- ------------------------------------------------------------

CREATE OR REPLACE PROCEDURE execute_configuration(
    p_server_id BIGINT,
    p_actor VARCHAR,
    p_dry_run BOOLEAN DEFAULT FALSE
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_run_id BIGINT;
    v_item RECORD;
    v_operation change_operation;
    v_success INTEGER := 0;
    v_total INTEGER := 0;
BEGIN
    IF p_actor IS NULL OR LENGTH(TRIM(p_actor)) = 0 THEN
        RAISE EXCEPTION 'Actor identity required';
    END IF;

    -- Serialize configuration executions for a server.
    PERFORM 1
    FROM servers
    WHERE server_id = p_server_id
      AND active = TRUE
      AND maintenance_mode = FALSE
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Server unavailable or under maintenance';
    END IF;

    INSERT INTO configuration_runs (
        server_id,
        execution_actor,
        dry_run,
        status
    )
    VALUES (
        p_server_id,
        p_actor,
        p_dry_run,
        'draft'
    )
    RETURNING run_id INTO v_run_id;

    FOR v_item IN
        SELECT
            sc.assignment_id,
            sc.desired_state,
            sc.actual_state,
            cr.resource_name
        FROM server_configurations sc
        JOIN configuration_resources cr
            ON cr.resource_id = sc.resource_id
        WHERE sc.server_id = p_server_id
          AND cr.enabled = TRUE
        ORDER BY cr.resource_name
        FOR UPDATE OF sc
    LOOP
        v_total := v_total + 1;

        IF v_item.actual_state IS NULL THEN
            v_operation := 'create';

        ELSIF v_item.actual_state <> v_item.desired_state THEN
            v_operation := 'update';

        ELSE
            v_operation := 'no_change';
        END IF;

        INSERT INTO configuration_run_items (
            run_id,
            assignment_id,
            operation,
            previous_state,
            desired_state,
            status
        )
        VALUES (
            v_run_id,
            v_item.assignment_id,
            v_operation,
            v_item.actual_state,
            v_item.desired_state,
            CASE
                WHEN p_dry_run THEN 'draft'
                ELSE 'applied'
            END
        );

        IF NOT p_dry_run THEN
            IF v_operation <> 'no_change' THEN

                UPDATE server_configurations
                SET
                    actual_state = desired_state,
                    status = 'applied',
                    last_applied_at = NOW()
                WHERE assignment_id = v_item.assignment_id;

                v_success := v_success + 1;

                INSERT INTO configuration_history (
                    assignment_id,
                    configuration_version,
                    previous_state,
                    new_state,
                    operation,
                    actor
                )
                VALUES (
                    v_item.assignment_id,
                    (
                        SELECT configuration_version + 1
                        FROM servers
                        WHERE server_id = p_server_id
                    ),
                    v_item.actual_state,
                    v_item.desired_state,
                    v_operation,
                    p_actor
                );

            ELSE
                v_success := v_success + 1;
            END IF;
        END IF;

    END LOOP;

    IF NOT p_dry_run AND v_success > 0 THEN
        UPDATE servers
        SET
            configuration_version = configuration_version + 1,
            last_configuration_at = NOW()
        WHERE server_id = p_server_id;
    END IF;

    UPDATE configuration_runs
    SET
        status = CASE
            WHEN p_dry_run THEN 'draft'
            ELSE 'applied'
        END,
        completed_at = NOW(),
        total_resources = v_total,
        successful_resources = CASE
            WHEN p_dry_run THEN 0
            ELSE v_success
        END
    WHERE run_id = v_run_id;

    INSERT INTO configuration_audit (
        server_id,
        run_id,
        actor,
        action,
        details
    )
    VALUES (
        p_server_id,
        v_run_id,
        p_actor,
        CASE
            WHEN p_dry_run THEN 'CONFIGURATION_DRY_RUN'
            ELSE 'CONFIGURATION_APPLIED'
        END,
        jsonb_build_object(
            'total_resources', v_total,
            'successful_resources', v_success
        )
    );

    RAISE NOTICE
        'Run %, resources %, successful %, dry_run %',
        v_run_id,
        v_total,
        v_success,
        p_dry_run;

END;
$$;

-- ------------------------------------------------------------
-- SAMPLE INFRASTRUCTURE
-- ------------------------------------------------------------

INSERT INTO servers (
    hostname,
    ip_address,
    operating_system,
    operating_system_version,
    environment,
    location
)
VALUES
(
    'web-01.internal',
    '10.10.1.10',
    'Ubuntu',
    '24.04',
    'production',
    'Lucknow'
),
(
    'web-02.internal',
    '10.10.1.11',
    'Ubuntu',
    '24.04',
    'staging',
    'Lucknow'
),
(
    'db-01.internal',
    '10.10.2.10',
    'Ubuntu',
    '24.04',
    'production',
    'Mumbai'
);

-- ------------------------------------------------------------
-- SAMPLE DESIRED CONFIGURATIONS
-- ------------------------------------------------------------

INSERT INTO configuration_resources (
    resource_name,
    resource_type,
    description,
    desired_state
)
VALUES
(
    'nginx-package',
    'package',
    'Install Nginx web server',
    '{
        "name": "nginx",
        "version": "1.24",
        "installed": true
    }'::JSONB
),
(
    'nginx-service',
    'service',
    'Enable and run Nginx',
    '{
        "name": "nginx",
        "enabled": true,
        "running": true
    }'::JSONB
),
(
    'nginx-config',
    'file',
    'Manage Nginx configuration',
    '{
        "path": "/etc/nginx/nginx.conf",
        "content": "worker_processes auto;",
        "mode": "0644"
    }'::JSONB
),
(
    'ssh-firewall',
    'firewall',
    'Allow administrative SSH access',
    '{
        "port": 22,
        "protocol": "tcp",
        "allowed": true
    }'::JSONB
),
(
    'postgresql-package',
    'package',
    'Install PostgreSQL',
    '{
        "name": "postgresql",
        "version": "16",
        "installed": true
    }'::JSONB
);

-- ------------------------------------------------------------
-- DEPENDENCY RELATIONSHIPS
-- ------------------------------------------------------------

INSERT INTO resource_dependencies (
    resource_id,
    depends_on_resource_id
)
SELECT
    child.resource_id,
    parent.resource_id
FROM (
    VALUES
        ('nginx-service', 'nginx-package'),
        ('nginx-config', 'nginx-package')
) AS dependencies(child_name, parent_name)

JOIN configuration_resources child
    ON child.resource_name = dependencies.child_name

JOIN configuration_resources parent
    ON parent.resource_name = dependencies.parent_name;

-- ------------------------------------------------------------
-- ASSIGN CONFIGURATIONS TO SERVERS
-- ------------------------------------------------------------

SELECT assign_configuration(
    s.server_id,
    r.resource_id,
    'configuration-admin'
)
FROM servers s
CROSS JOIN configuration_resources r
WHERE s.hostname = 'web-01.internal'
AND r.resource_name IN (
    'nginx-package',
    'nginx-service',
    'nginx-config',
    'ssh-firewall'
);

SELECT assign_configuration(
    s.server_id,
    r.resource_id,
    'configuration-admin'
)
FROM servers s
CROSS JOIN configuration_resources r
WHERE s.hostname = 'web-02.internal'
AND r.resource_name IN (
    'nginx-package',
    'nginx-service',
    'nginx-config',
    'ssh-firewall'
);

SELECT assign_configuration(
    s.server_id,
    r.resource_id,
    'configuration-admin'
)
FROM servers s
CROSS JOIN configuration_resources r
WHERE s.hostname = 'db-01.internal'
AND r.resource_name IN (
    'postgresql-package',
    'ssh-firewall'
);

COMMIT;

-- ------------------------------------------------------------
-- QUERY 1: SERVER INVENTORY
-- ------------------------------------------------------------

SELECT
    server_id,
    hostname,
    ip_address,
    operating_system,
    environment,
    active,
    maintenance_mode
FROM config_mgmt.servers
ORDER BY environment, hostname;

-- ------------------------------------------------------------
-- QUERY 2: CONFIGURATION RETRIEVAL
-- ------------------------------------------------------------

SELECT
    s.hostname,
    cr.resource_name,
    cr.resource_type,
    sc.desired_state,
    sc.actual_state,
    sc.status
FROM config_mgmt.server_configurations sc
JOIN config_mgmt.servers s
    ON s.server_id = sc.server_id
JOIN config_mgmt.configuration_resources cr
    ON cr.resource_id = sc.resource_id
ORDER BY s.hostname, cr.resource_name;

-- ------------------------------------------------------------
-- QUERY 3: CONFIGURATION DEPENDENCIES
-- ------------------------------------------------------------

SELECT
    child.resource_name AS resource,
    parent.resource_name AS dependency
FROM config_mgmt.resource_dependencies d
JOIN config_mgmt.configuration_resources child
    ON child.resource_id = d.resource_id
JOIN config_mgmt.configuration_resources parent
    ON parent.resource_id = d.depends_on_resource_id
ORDER BY child.resource_name;

-- ------------------------------------------------------------
-- QUERY 4: DRIFT DETECTION
-- ------------------------------------------------------------

SELECT
    hostname,
    resource_name,
    drift_status,
    desired_state,
    actual_state
FROM config_mgmt.configuration_drift
WHERE drift_status <> 'compliant'
ORDER BY hostname, resource_name;

-- ------------------------------------------------------------
-- QUERY 5: COMPLIANCE AGGREGATION
-- ------------------------------------------------------------

SELECT
    hostname,
    environment,
    total_resources,
    compliant_resources,
    missing_resources,
    modified_resources,
    compliance_percentage
FROM config_mgmt.server_compliance_report
ORDER BY compliance_percentage, hostname;

-- ------------------------------------------------------------
-- QUERY 6: DRY-RUN EXECUTION
-- ------------------------------------------------------------

CALL config_mgmt.execute_configuration(
    (
        SELECT server_id
        FROM config_mgmt.servers
        WHERE hostname = 'web-01.internal'
    ),
    'configuration-admin',
    TRUE
);

-- ------------------------------------------------------------
-- QUERY 7: ACTUAL CONFIGURATION EXECUTION
-- ------------------------------------------------------------

CALL config_mgmt.execute_configuration(
    (
        SELECT server_id
        FROM config_mgmt.servers
        WHERE hostname = 'web-01.internal'
    ),
    'configuration-admin',
    FALSE
);

-- ------------------------------------------------------------
-- QUERY 8: EXECUTION HISTORY
-- ------------------------------------------------------------

SELECT
    run_id,
    server_id,
    execution_actor,
    status,
    dry_run,
    total_resources,
    successful_resources,
    failed_resources,
    started_at,
    completed_at
FROM config_mgmt.configuration_runs
ORDER BY started_at DESC;

-- ------------------------------------------------------------
-- QUERY 9: RESOURCE CHANGE HISTORY
-- ------------------------------------------------------------

SELECT
    s.hostname,
    cr.resource_name,
    h.configuration_version,
    h.operation,
    h.previous_state,
    h.new_state,
    h.actor,
    h.changed_at
FROM config_mgmt.configuration_history h
JOIN config_mgmt.server_configurations sc
    ON sc.assignment_id = h.assignment_id
JOIN config_mgmt.servers s
    ON s.server_id = sc.server_id
JOIN config_mgmt.configuration_resources cr
    ON cr.resource_id = sc.resource_id
ORDER BY h.changed_at DESC;

-- ------------------------------------------------------------
-- QUERY 10: AUDIT REPORT
-- ------------------------------------------------------------

SELECT
    audit_id,
    server_id,
    run_id,
    actor,
    action,
    details,
    event_time
FROM config_mgmt.configuration_audit
ORDER BY event_time DESC;

-- ------------------------------------------------------------
-- QUERY 11: ENVIRONMENT COMPLIANCE
-- ------------------------------------------------------------

SELECT
    environment,
    COUNT(*) AS server_count,
    ROUND(AVG(compliance_percentage), 2) AS average_compliance
FROM config_mgmt.server_compliance_report
GROUP BY environment
ORDER BY environment;

-- ------------------------------------------------------------
-- QUERY 12: CONFIGURATION ELIGIBILITY
-- Identify active servers that can receive configuration.
-- ------------------------------------------------------------

SELECT
    server_id,
    hostname,
    environment,
    CASE
        WHEN NOT active THEN 'INACTIVE'
        WHEN maintenance_mode THEN 'MAINTENANCE'
        ELSE 'ELIGIBLE'
    END AS configuration_eligibility
FROM config_mgmt.servers
ORDER BY hostname;

-- ------------------------------------------------------------
-- QUERY 13: CONFIGURATION RESOURCE COUNTS
-- ------------------------------------------------------------

SELECT
    resource_type,
    COUNT(*) AS resource_count,
    COUNT(*) FILTER (
        WHERE enabled
    ) AS enabled_count
FROM config_mgmt.configuration_resources
GROUP BY resource_type
ORDER BY resource_type;

-- ------------------------------------------------------------
-- QUERY 14: FAILED EXECUTION REPORT
-- ------------------------------------------------------------

SELECT
    run_id,
    server_id,
    execution_actor,
    error_message,
    started_at
FROM config_mgmt.configuration_runs
WHERE status = 'failed'
ORDER BY started_at DESC;

-- ------------------------------------------------------------
-- QUERY 15: VERSION TRACKING
-- ------------------------------------------------------------

SELECT
    hostname,
    configuration_version,
    last_configuration_at
FROM config_mgmt.servers
ORDER BY configuration_version DESC, hostname;
