/*
 * TERRAFORM STATE MANAGEMENT
 * PostgreSQL 14+
 *
 * Relational model for:
 * - Terraform workspaces and repositories
 * - Local and remote state backends
 * - State snapshots, lineage, serials and checksums
 * - State locks and collaborative operations
 * - State versions and resource instances
 * - Sensitive attributes
 * - State access auditing
 * - Lock acquisition and release
 * - Optimistic concurrency control
 *
 * The database models a state-management service.
 * It does not replace Terraform's native backend protocol.
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS terraform_governance;

SET search_path TO terraform_governance, public;

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ============================================================
-- ENUMERATIONS
-- ============================================================

CREATE TYPE backend_type AS ENUM (
    'LOCAL',
    'REMOTE'
);

CREATE TYPE workspace_status AS ENUM (
    'ACTIVE',
    'SUSPENDED',
    'ARCHIVED'
);

CREATE TYPE state_operation AS ENUM (
    'PLAN',
    'APPLY',
    'REFRESH',
    'IMPORT',
    'MIGRATION',
    'ROLLBACK'
);

CREATE TYPE lock_status AS ENUM (
    'ACTIVE',
    'RELEASED',
    'EXPIRED'
);

CREATE TYPE operation_status AS ENUM (
    'STARTED',
    'SUCCEEDED',
    'FAILED',
    'CONFLICT'
);

CREATE TYPE access_role AS ENUM (
    'ADMIN',
    'OPERATOR',
    'DEVELOPER',
    'VIEWER'
);

-- ============================================================
-- USERS AND WORKSPACES
-- ============================================================

CREATE TABLE users (
    user_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    username VARCHAR(100) NOT NULL UNIQUE,
    email VARCHAR(255) NOT NULL UNIQUE,
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE repositories (
    repository_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    repository_name VARCHAR(150) NOT NULL UNIQUE,
    description TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE workspaces (
    workspace_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    repository_id UUID NOT NULL
        REFERENCES repositories(repository_id),

    workspace_name VARCHAR(150) NOT NULL,

    environment VARCHAR(50) NOT NULL,

    status workspace_status NOT NULL DEFAULT 'ACTIVE',

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (repository_id, workspace_name),

    CHECK (workspace_name <> ''),
    CHECK (environment <> '')
);

CREATE TABLE workspace_members (
    workspace_id UUID NOT NULL
        REFERENCES workspaces(workspace_id) ON DELETE CASCADE,

    user_id UUID NOT NULL
        REFERENCES users(user_id),

    role access_role NOT NULL,

    assigned_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    PRIMARY KEY (workspace_id, user_id)
);

-- ============================================================
-- BACKEND CONFIGURATION
-- ============================================================

CREATE TABLE state_backends (
    backend_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    workspace_id UUID NOT NULL UNIQUE
        REFERENCES workspaces(workspace_id),

    backend_kind backend_type NOT NULL,

    storage_provider VARCHAR(100),

    storage_location TEXT,

    encryption_enabled BOOLEAN NOT NULL DEFAULT TRUE,

    versioning_enabled BOOLEAN NOT NULL DEFAULT TRUE,

    locking_enabled BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (
        backend_kind <> 'REMOTE'
        OR (
            storage_provider IS NOT NULL
            AND storage_location IS NOT NULL
            AND locking_enabled = TRUE
            AND encryption_enabled = TRUE
        )
    )
);

-- Credentials are deliberately not stored in this table.
-- Store authentication material in a dedicated secrets system.

-- ============================================================
-- STATE SNAPSHOTS
-- ============================================================

CREATE TABLE state_snapshots (
    state_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    workspace_id UUID NOT NULL
        REFERENCES workspaces(workspace_id),

    lineage UUID NOT NULL,

    serial BIGINT NOT NULL DEFAULT 0,

    terraform_version VARCHAR(30) NOT NULL,

    state_payload JSONB NOT NULL,

    checksum CHAR(64) NOT NULL,

    is_current BOOLEAN NOT NULL DEFAULT FALSE,

    created_by UUID REFERENCES users(user_id),

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (serial >= 0),

    CHECK (jsonb_typeof(state_payload) = 'object'),

    UNIQUE (workspace_id, lineage, serial)
);

-- A workspace can have only one current snapshot.
CREATE UNIQUE INDEX one_current_state_per_workspace
ON state_snapshots(workspace_id)
WHERE is_current = TRUE;

CREATE INDEX idx_state_workspace_history
ON state_snapshots(workspace_id, serial DESC);

CREATE INDEX idx_state_created_at
ON state_snapshots(created_at DESC);

-- ============================================================
-- RESOURCE INSTANCES
-- ============================================================

CREATE TABLE state_resources (
    resource_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    state_id UUID NOT NULL
        REFERENCES state_snapshots(state_id) ON DELETE CASCADE,

    resource_address TEXT NOT NULL,

    resource_type VARCHAR(150) NOT NULL,

    provider_source VARCHAR(255),

    resource_mode VARCHAR(30) NOT NULL DEFAULT 'managed',

    resource_attributes JSONB NOT NULL DEFAULT '{}'::jsonb,

    sensitive_attribute_names JSONB NOT NULL DEFAULT '[]'::jsonb,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (state_id, resource_address),

    CHECK (resource_address <> ''),

    CHECK (jsonb_typeof(resource_attributes) = 'object'),

    CHECK (
        jsonb_typeof(sensitive_attribute_names) = 'array'
    )
);

CREATE INDEX idx_state_resources_type
ON state_resources(resource_type);

CREATE INDEX idx_state_resources_address
ON state_resources(resource_address);

-- ============================================================
-- STATE OUTPUTS
-- ============================================================

CREATE TABLE state_outputs (
    output_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    state_id UUID NOT NULL
        REFERENCES state_snapshots(state_id) ON DELETE CASCADE,

    output_name VARCHAR(150) NOT NULL,

    output_value JSONB NOT NULL,

    sensitive BOOLEAN NOT NULL DEFAULT FALSE,

    UNIQUE (state_id, output_name)
);

-- ============================================================
-- LOCKING
-- ============================================================

CREATE TABLE state_locks (
    lock_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    workspace_id UUID NOT NULL
        REFERENCES workspaces(workspace_id),

    lock_owner UUID NOT NULL
        REFERENCES users(user_id),

    operation state_operation NOT NULL,

    lock_status lock_status NOT NULL DEFAULT 'ACTIVE',

    lock_token UUID NOT NULL UNIQUE DEFAULT gen_random_uuid(),

    lock_message TEXT,

    acquired_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    expires_at TIMESTAMPTZ,

    released_at TIMESTAMPTZ,

    CHECK (
        expires_at IS NULL OR expires_at > acquired_at
    ),

    CHECK (
        (lock_status = 'ACTIVE' AND released_at IS NULL)
        OR
        (lock_status = 'RELEASED' AND released_at IS NOT NULL)
        OR
        lock_status = 'EXPIRED'
    )
);

-- Only one active lock can exist for a workspace.
CREATE UNIQUE INDEX one_active_lock_per_workspace
ON state_locks(workspace_id)
WHERE lock_status = 'ACTIVE';

CREATE INDEX idx_locks_owner
ON state_locks(lock_owner, acquired_at DESC);

-- ============================================================
-- OPERATIONS AND AUDIT
-- ============================================================

CREATE TABLE state_operations (
    operation_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    workspace_id UUID NOT NULL
        REFERENCES workspaces(workspace_id),

    initiated_by UUID NOT NULL
        REFERENCES users(user_id),

    operation state_operation NOT NULL,

    operation_status operation_status NOT NULL DEFAULT 'STARTED',

    expected_serial BIGINT NOT NULL,

    resulting_serial BIGINT,

    lock_id UUID REFERENCES state_locks(lock_id),

    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    completed_at TIMESTAMPTZ,

    error_message TEXT,

    CHECK (expected_serial >= 0),

    CHECK (
        resulting_serial IS NULL
        OR resulting_serial >= 0
    )
);

CREATE INDEX idx_operations_workspace
ON state_operations(workspace_id, started_at DESC);

CREATE INDEX idx_operations_status
ON state_operations(operation_status);

CREATE TABLE state_access_audit (
    audit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    workspace_id UUID NOT NULL
        REFERENCES workspaces(workspace_id),

    user_id UUID REFERENCES users(user_id),

    action VARCHAR(100) NOT NULL,

    resource_address TEXT,

    occurred_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    metadata JSONB NOT NULL DEFAULT '{}'::jsonb
);

CREATE INDEX idx_audit_workspace_time
ON state_access_audit(workspace_id, occurred_at DESC);

-- ============================================================
-- STATE INTEGRITY AND TRANSITION FUNCTIONS
-- ============================================================

CREATE OR REPLACE FUNCTION validate_state_transition()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    previous_state state_snapshots%ROWTYPE;
BEGIN
    IF NEW.serial < 0 THEN
        RAISE EXCEPTION 'State serial cannot be negative';
    END IF;

    IF NEW.checksum !~ '^[0-9a-f]{64}$' THEN
        RAISE EXCEPTION 'Invalid SHA-256 checksum format';
    END IF;

    IF NEW.is_current = FALSE THEN
        RETURN NEW;
    END IF;

    SELECT *
    INTO previous_state
    FROM state_snapshots
    WHERE workspace_id = NEW.workspace_id
      AND is_current = TRUE
    FOR UPDATE;

    IF FOUND THEN

        IF previous_state.lineage <> NEW.lineage THEN
            RAISE EXCEPTION 'State lineage cannot change during update';
        END IF;

        IF NEW.serial <> previous_state.serial + 1 THEN
            RAISE EXCEPTION
                'Expected serial %, received %',
                previous_state.serial + 1,
                NEW.serial;
        END IF;

    ELSIF NEW.serial <> 0 THEN

        RAISE EXCEPTION
            'Initial state must have serial zero';

    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_state_transition
BEFORE INSERT ON state_snapshots
FOR EACH ROW
EXECUTE FUNCTION validate_state_transition();

-- ============================================================
-- STATE SNAPSHOT CREATION
-- ============================================================

CREATE OR REPLACE FUNCTION create_initial_state(
    p_workspace_id UUID,
    p_user_id UUID,
    p_terraform_version VARCHAR(30),
    p_payload JSONB,
    p_checksum CHAR(64),
    p_lineage UUID DEFAULT gen_random_uuid()
)
RETURNS UUID
LANGUAGE plpgsql
AS $$
DECLARE
    new_state_id UUID;
BEGIN
    IF jsonb_typeof(p_payload) <> 'object' THEN
        RAISE EXCEPTION 'State payload must be a JSON object';
    END IF;

    INSERT INTO state_snapshots (
        workspace_id,
        lineage,
        serial,
        terraform_version,
        state_payload,
        checksum,
        is_current,
        created_by
    )
    VALUES (
        p_workspace_id,
        p_lineage,
        0,
        p_terraform_version,
        p_payload,
        p_checksum,
        TRUE,
        p_user_id
    )
    RETURNING state_id INTO new_state_id;

    RETURN new_state_id;
END;
$$;

-- ============================================================
-- LOCK ACQUISITION
-- ============================================================

CREATE OR REPLACE FUNCTION acquire_state_lock(
    p_workspace_id UUID,
    p_user_id UUID,
    p_operation state_operation,
    p_message TEXT DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
AS $$
DECLARE
    new_lock_id UUID;
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM workspace_members
        WHERE workspace_id = p_workspace_id
          AND user_id = p_user_id
          AND role IN ('ADMIN', 'OPERATOR', 'DEVELOPER')
    ) THEN
        RAISE EXCEPTION 'User is not authorized to acquire state lock';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM workspaces
        WHERE workspace_id = p_workspace_id
          AND status = 'ACTIVE'
    ) THEN
        RAISE EXCEPTION 'Workspace is not active';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM state_backends
        WHERE workspace_id = p_workspace_id
          AND locking_enabled = TRUE
    ) THEN
        RAISE EXCEPTION 'State backend does not support locking';
    END IF;

    INSERT INTO state_locks (
        workspace_id,
        lock_owner,
        operation,
        lock_message
    )
    VALUES (
        p_workspace_id,
        p_user_id,
        p_operation,
        p_message
    )
    RETURNING lock_id INTO new_lock_id;

    INSERT INTO state_access_audit (
        workspace_id,
        user_id,
        action,
        metadata
    )
    VALUES (
        p_workspace_id,
        p_user_id,
        'LOCK_ACQUIRED',
        jsonb_build_object(
            'lock_id', new_lock_id,
            'operation', p_operation
        )
    );

    RETURN new_lock_id;

EXCEPTION
    WHEN unique_violation THEN
        RAISE EXCEPTION
            'State is already locked by another operation';
END;
$$;

-- ============================================================
-- LOCK RELEASE
-- ============================================================

CREATE OR REPLACE FUNCTION release_state_lock(
    p_lock_id UUID,
    p_user_id UUID
)
RETURNS BOOLEAN
LANGUAGE plpgsql
AS $$
DECLARE
    affected_rows INTEGER;
    target_workspace UUID;
BEGIN
    UPDATE state_locks
    SET
        lock_status = 'RELEASED',
        released_at = NOW()
    WHERE lock_id = p_lock_id
      AND lock_owner = p_user_id
      AND lock_status = 'ACTIVE'
    RETURNING workspace_id INTO target_workspace;

    GET DIAGNOSTICS affected_rows = ROW_COUNT;

    IF affected_rows = 0 THEN
        RAISE EXCEPTION
            'Lock not found, inactive, or owned by another user';
    END IF;

    INSERT INTO state_access_audit (
        workspace_id,
        user_id,
        action,
        metadata
    )
    VALUES (
        target_workspace,
        p_user_id,
        'LOCK_RELEASED',
        jsonb_build_object('lock_id', p_lock_id)
    );

    RETURN TRUE;
END;
$$;

-- ============================================================
-- EXPIRED LOCK PROCESSING
-- ============================================================

CREATE OR REPLACE FUNCTION expire_state_locks()
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    affected_rows INTEGER;
BEGIN
    UPDATE state_locks
    SET lock_status = 'EXPIRED'
    WHERE lock_status = 'ACTIVE'
      AND expires_at IS NOT NULL
      AND expires_at < NOW();

    GET DIAGNOSTICS affected_rows = ROW_COUNT;

    RETURN affected_rows;
END;
$$;

-- Expiry processing is explicit. It should be performed only
-- after validating the owning operation and recovery procedure.

-- ============================================================
-- COLLABORATIVE STATE UPDATE
-- ============================================================

CREATE OR REPLACE PROCEDURE commit_state_update(
    p_workspace_id UUID,
    p_user_id UUID,
    p_lock_id UUID,
    p_expected_serial BIGINT,
    p_new_payload JSONB,
    p_new_checksum CHAR(64)
)
LANGUAGE plpgsql
AS $$
DECLARE
    current_state state_snapshots%ROWTYPE;
    new_state_id UUID;
BEGIN
    -- Serialize updates to one workspace.
    SELECT *
    INTO current_state
    FROM state_snapshots
    WHERE workspace_id = p_workspace_id
      AND is_current = TRUE
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Current state does not exist';
    END IF;

    IF current_state.serial <> p_expected_serial THEN
        RAISE EXCEPTION
            'Stale state: expected %, actual %',
            p_expected_serial,
            current_state.serial;
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM state_locks
        WHERE lock_id = p_lock_id
          AND workspace_id = p_workspace_id
          AND lock_owner = p_user_id
          AND lock_status = 'ACTIVE'
    ) THEN
        RAISE EXCEPTION 'Valid state lock required';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM workspace_members
        WHERE workspace_id = p_workspace_id
          AND user_id = p_user_id
          AND role IN ('ADMIN', 'OPERATOR', 'DEVELOPER')
    ) THEN
        RAISE EXCEPTION 'Insufficient workspace permissions';
    END IF;

    IF jsonb_typeof(p_new_payload) <> 'object' THEN
        RAISE EXCEPTION 'Invalid state payload';
    END IF;

    IF p_new_checksum !~ '^[0-9a-f]{64}$' THEN
        RAISE EXCEPTION 'Invalid checksum format';
    END IF;

    -- Retain the previous snapshot as historical state.
    UPDATE state_snapshots
    SET is_current = FALSE
    WHERE state_id = current_state.state_id;

    INSERT INTO state_snapshots (
        workspace_id,
        lineage,
        serial,
        terraform_version,
        state_payload,
        checksum,
        is_current,
        created_by
    )
    VALUES (
        p_workspace_id,
        current_state.lineage,
        current_state.serial + 1,
        current_state.terraform_version,
        p_new_payload,
        p_new_checksum,
        TRUE,
        p_user_id
    )
    RETURNING state_id INTO new_state_id;

    UPDATE state_operations
    SET
        operation_status = 'SUCCEEDED',
        resulting_serial = current_state.serial + 1,
        completed_at = NOW()
    WHERE workspace_id = p_workspace_id
      AND initiated_by = p_user_id
      AND operation_status = 'STARTED'
      AND expected_serial = p_expected_serial;

    INSERT INTO state_access_audit (
        workspace_id,
        user_id,
        action,
        metadata
    )
    VALUES (
        p_workspace_id,
        p_user_id,
        'STATE_UPDATED',
        jsonb_build_object(
            'state_id', new_state_id,
            'previous_serial', current_state.serial,
            'new_serial', current_state.serial + 1
        )
    );

END;
$$;

-- ============================================================
-- STATE REPORTING VIEWS
-- ============================================================

CREATE OR REPLACE VIEW current_workspace_state AS
SELECT
    w.workspace_name,
    w.environment,
    r.repository_name,
    b.backend_kind,
    b.storage_provider,
    b.encryption_enabled,
    b.locking_enabled,
    s.state_id,
    s.lineage,
    s.serial,
    s.terraform_version,
    s.checksum,
    s.created_at
FROM workspaces w
JOIN repositories r
    ON r.repository_id = w.repository_id
JOIN state_backends b
    ON b.workspace_id = w.workspace_id
LEFT JOIN state_snapshots s
    ON s.workspace_id = w.workspace_id
   AND s.is_current = TRUE;

CREATE OR REPLACE VIEW workspace_lock_status AS
SELECT
    w.workspace_name,
    l.lock_id,
    u.username AS lock_owner,
    l.operation,
    l.lock_status,
    l.acquired_at,
    l.expires_at
FROM workspaces w
LEFT JOIN state_locks l
    ON l.workspace_id = w.workspace_id
   AND l.lock_status = 'ACTIVE'
LEFT JOIN users u
    ON u.user_id = l.lock_owner;

CREATE OR REPLACE VIEW workspace_resource_summary AS
SELECT
    w.workspace_name,
    s.serial,
    COUNT(r.resource_id) AS resource_count
FROM workspaces w
LEFT JOIN state_snapshots s
    ON s.workspace_id = w.workspace_id
   AND s.is_current = TRUE
LEFT JOIN state_resources r
    ON r.state_id = s.state_id
GROUP BY w.workspace_name, s.serial;

-- ============================================================
-- SAMPLE DATA
-- ============================================================

INSERT INTO users (user_id, username, email)
VALUES
(
    '10000000-0000-0000-0000-000000000001',
    'atul_admin',
    'atul@example.com'
),
(
    '10000000-0000-0000-0000-000000000002',
    'dev_operator',
    'operator@example.com'
),
(
    '10000000-0000-0000-0000-000000000003',
    'auditor',
    'auditor@example.com'
);

INSERT INTO repositories (
    repository_id,
    repository_name,
    description
)
VALUES
(
    '20000000-0000-0000-0000-000000000001',
    'cloud-infrastructure',
    'Infrastructure as code repository'
);

INSERT INTO workspaces (
    workspace_id,
    repository_id,
    workspace_name,
    environment
)
VALUES
(
    '30000000-0000-0000-0000-000000000001',
    '20000000-0000-0000-0000-000000000001',
    'development',
    'development'
),
(
    '30000000-0000-0000-0000-000000000002',
    '20000000-0000-0000-0000-000000000001',
    'production',
    'production'
);

INSERT INTO workspace_members (
    workspace_id,
    user_id,
    role
)
VALUES
(
    '30000000-0000-0000-0000-000000000001',
    '10000000-0000-0000-0000-000000000001',
    'ADMIN'
),
(
    '30000000-0000-0000-0000-000000000001',
    '10000000-0000-0000-0000-000000000002',
    'DEVELOPER'
),
(
    '30000000-0000-0000-0000-000000000001',
    '10000000-0000-0000-0000-000000000003',
    'VIEWER'
),
(
    '30000000-0000-0000-0000-000000000002',
    '10000000-0000-0000-0000-000000000001',
    'ADMIN'
),
(
    '30000000-0000-0000-0000-000000000002',
    '10000000-0000-0000-0000-000000000002',
    'OPERATOR'
);

INSERT INTO state_backends (
    workspace_id,
    backend_kind,
    storage_provider,
    storage_location,
    encryption_enabled,
    versioning_enabled,
    locking_enabled
)
VALUES
(
    '30000000-0000-0000-0000-000000000001',
    'LOCAL',
    NULL,
    './terraform.tfstate',
    TRUE,
    FALSE,
    FALSE
),
(
    '30000000-0000-0000-0000-000000000002',
    'REMOTE',
    'AWS S3',
    's3://example-terraform-state/production.tfstate',
    TRUE,
    TRUE,
    TRUE
);

-- Initial snapshots have serial zero.
INSERT INTO state_snapshots (
    state_id,
    workspace_id,
    lineage,
    serial,
    terraform_version,
    state_payload,
    checksum,
    is_current,
    created_by
)
VALUES
(
    '40000000-0000-0000-0000-000000000001',
    '30000000-0000-0000-0000-000000000001',
    '50000000-0000-0000-0000-000000000001',
    0,
    '1.9.0',
    '{"version": 4, "resources": []}',
    repeat('a', 64),
    TRUE,
    '10000000-0000-0000-0000-000000000001'
),
(
    '40000000-0000-0000-0000-000000000002',
    '30000000-0000-0000-0000-000000000002',
    '50000000-0000-0000-0000-000000000002',
    0,
    '1.9.0',
    '{"version": 4, "resources": []}',
    repeat('b', 64),
    TRUE,
    '10000000-0000-0000-0000-000000000001'
);

INSERT INTO state_resources (
    state_id,
    resource_address,
    resource_type,
    provider_source,
    resource_attributes,
    sensitive_attribute_names
)
VALUES
(
    '40000000-0000-0000-0000-000000000001',
    'aws_vpc.development',
    'aws_vpc',
    'hashicorp/aws',
    '{"cidr_block": "10.0.0.0/16"}',
    '[]'
),
(
    '40000000-0000-0000-0000-000000000002',
    'aws_db_instance.production',
    'aws_db_instance',
    'hashicorp/aws',
    '{"engine": "postgres", "password": "example-secret"}',
    '["password"]'
);

INSERT INTO state_outputs (
    state_id,
    output_name,
    output_value,
    sensitive
)
VALUES
(
    '40000000-0000-0000-0000-000000000001',
    'vpc_id',
    '"vpc-development-001"',
    FALSE
),
(
    '40000000-0000-0000-0000-000000000002',
    'database_password',
    '"example-secret"',
    TRUE
);

-- ============================================================
-- TRANSACTION DEMONSTRATION
-- ============================================================

-- Successful lock acquisition and release.
BEGIN;

DO $$
DECLARE
    acquired_lock UUID;
BEGIN
    acquired_lock := acquire_state_lock(
        '30000000-0000-0000-0000-000000000002',
        '10000000-0000-0000-0000-000000000002',
        'PLAN',
        'Production infrastructure plan'
    );

    PERFORM release_state_lock(
        acquired_lock,
        '10000000-0000-0000-0000-000000000002'
    );
END;
$$;

COMMIT;

-- ============================================================
-- RETRIEVAL QUERIES
-- ============================================================

SELECT *
FROM current_workspace_state
ORDER BY workspace_name;

SELECT *
FROM workspace_lock_status
ORDER BY workspace_name;

SELECT *
FROM workspace_resource_summary
ORDER BY workspace_name;

-- ============================================================
-- RESOURCE AGGREGATION
-- ============================================================

SELECT
    resource_type,
    COUNT(*) AS resource_count
FROM state_resources
GROUP BY resource_type
ORDER BY resource_count DESC;

-- ============================================================
-- SENSITIVE ATTRIBUTE INVENTORY
-- ============================================================

SELECT
    resource_address,
    resource_type,
    jsonb_array_elements_text(
        sensitive_attribute_names
    ) AS sensitive_attribute
FROM state_resources
WHERE jsonb_array_length(sensitive_attribute_names) > 0;

-- ============================================================
-- STATE HISTORY AND SERIAL VALIDATION
-- ============================================================

SELECT
    workspace_id,
    lineage,
    serial,
    created_at,
    is_current
FROM state_snapshots
ORDER BY workspace_id, serial DESC;

SELECT
    workspace_id,
    MAX(serial) AS latest_serial,
    COUNT(*) AS retained_versions,
    COUNT(DISTINCT lineage) AS lineage_count
FROM state_snapshots
GROUP BY workspace_id;

-- ============================================================
-- LOCK CONFLICT VALIDATION
-- ============================================================

SELECT
    workspace_id,
    COUNT(*) AS active_lock_count
FROM state_locks
WHERE lock_status = 'ACTIVE'
GROUP BY workspace_id
HAVING COUNT(*) > 1;

-- The unique partial index prevents this result from appearing.

-- ============================================================
-- OPERATIONAL REPORTING
-- ============================================================

SELECT
    operation,
    operation_status,
    COUNT(*) AS total_operations
FROM state_operations
GROUP BY operation, operation_status
ORDER BY operation, operation_status;

SELECT
    u.username,
    a.action,
    COUNT(*) AS activity_count
FROM state_access_audit a
LEFT JOIN users u
    ON u.user_id = a.user_id
GROUP BY u.username, a.action
ORDER BY activity_count DESC;

-- ============================================================
-- CTE: WORKSPACE READINESS
-- ============================================================

WITH workspace_readiness AS (
    SELECT
        w.workspace_id,
        w.workspace_name,
        w.status,
        b.backend_kind,
        b.encryption_enabled,
        b.locking_enabled,
        s.serial,
        s.lineage
    FROM workspaces w
    JOIN state_backends b
        ON b.workspace_id = w.workspace_id
    LEFT JOIN state_snapshots s
        ON s.workspace_id = w.workspace_id
       AND s.is_current = TRUE
)
SELECT
    workspace_name,
    backend_kind,
    serial,
    CASE
        WHEN status <> 'ACTIVE'
            THEN 'NOT_READY'
        WHEN serial IS NULL
            THEN 'MISSING_STATE'
        WHEN backend_kind = 'REMOTE'
             AND encryption_enabled
             AND locking_enabled
            THEN 'READY'
        WHEN backend_kind = 'LOCAL'
            THEN 'LOCAL_DEVELOPMENT'
        ELSE 'REVIEW_REQUIRED'
    END AS readiness_status
FROM workspace_readiness
ORDER BY workspace_name;

COMMIT;
