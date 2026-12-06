/*
 * Terraform Fundamentals
 * PostgreSQL infrastructure execution and state model.
 *
 * PostgreSQL 14+
 *
 * Includes:
 * - Provider registry
 * - Projects and variables
 * - Resource specifications
 * - Resource dependencies
 * - Execution runs
 * - Infrastructure plans
 * - Managed resource state
 * - Outputs
 * - Drift records
 * - State locking
 * - Lifecycle transitions
 * - Functions, procedures, triggers and views
 *
 * The database represents a Terraform workflow management system.
 * It does not replace Terraform's native state implementation.
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS terraform_lab;

SET search_path TO terraform_lab, public;

-- Clean installation for repeatable demonstrations.
DROP VIEW IF EXISTS v_run_summary CASCADE;
DROP VIEW IF EXISTS v_resource_state CASCADE;
DROP VIEW IF EXISTS v_merge_eligibility CASCADE;

DROP TABLE IF EXISTS drift_events CASCADE;
DROP TABLE IF EXISTS infrastructure_outputs CASCADE;
DROP TABLE IF EXISTS resource_state CASCADE;
DROP TABLE IF EXISTS plan_changes CASCADE;
DROP TABLE IF EXISTS execution_runs CASCADE;
DROP TABLE IF EXISTS resource_dependencies CASCADE;
DROP TABLE IF EXISTS resource_definitions CASCADE;
DROP TABLE IF EXISTS project_variables CASCADE;
DROP TABLE IF EXISTS providers CASCADE;
DROP TABLE IF EXISTS projects CASCADE;

DROP FUNCTION IF EXISTS validate_run_transition() CASCADE;
DROP FUNCTION IF EXISTS validate_resource_dependency() CASCADE;
DROP FUNCTION IF EXISTS prevent_resource_state_deletion() CASCADE;
DROP FUNCTION IF EXISTS calculate_resource_count(BIGINT) CASCADE;
DROP FUNCTION IF EXISTS generate_execution_plan(BIGINT) CASCADE;
DROP FUNCTION IF EXISTS record_resource_change(BIGINT, TEXT, TEXT, JSONB) CASCADE;
DROP PROCEDURE IF EXISTS apply_execution_run(BIGINT) CASCADE;
DROP PROCEDURE IF EXISTS destroy_project_resources(BIGINT) CASCADE;

CREATE TABLE providers (
    provider_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    provider_name VARCHAR(100) NOT NULL UNIQUE,
    provider_version VARCHAR(40) NOT NULL,
    description TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT provider_name_not_empty
        CHECK (length(trim(provider_name)) > 0),

    CONSTRAINT provider_version_not_empty
        CHECK (length(trim(provider_version)) > 0)
);

CREATE TABLE projects (
    project_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_name VARCHAR(150) NOT NULL UNIQUE,
    provider_id BIGINT NOT NULL REFERENCES providers(provider_id),
    region VARCHAR(100) NOT NULL,
    environment VARCHAR(30) NOT NULL,
    project_status VARCHAR(20) NOT NULL DEFAULT 'active',
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_environment
        CHECK (environment IN (
            'development',
            'staging',
            'production'
        )),

    CONSTRAINT valid_project_status
        CHECK (project_status IN (
            'active',
            'destroying',
            'destroyed',
            'failed'
        ))
);

CREATE TABLE project_variables (
    variable_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_id BIGINT NOT NULL
        REFERENCES projects(project_id) ON DELETE CASCADE,

    variable_name VARCHAR(100) NOT NULL,
    variable_type VARCHAR(20) NOT NULL,
    variable_value JSONB NOT NULL,
    description TEXT,
    sensitive BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE(project_id, variable_name),

    CONSTRAINT valid_variable_type
        CHECK (variable_type IN (
            'string',
            'number',
            'boolean',
            'list',
            'map'
        ))
);

CREATE TABLE resource_definitions (
    resource_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_id BIGINT NOT NULL
        REFERENCES projects(project_id) ON DELETE CASCADE,

    resource_type VARCHAR(120) NOT NULL,
    resource_name VARCHAR(120) NOT NULL,
    attributes JSONB NOT NULL DEFAULT '{}'::jsonb,
    prevent_destroy BOOLEAN NOT NULL DEFAULT FALSE,
    desired_status VARCHAR(20) NOT NULL DEFAULT 'present',
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE(project_id, resource_type, resource_name),

    CONSTRAINT valid_desired_status
        CHECK (desired_status IN ('present', 'absent')),

    CONSTRAINT valid_resource_attributes
        CHECK (jsonb_typeof(attributes) = 'object')
);

CREATE TABLE resource_dependencies (
    resource_id BIGINT NOT NULL
        REFERENCES resource_definitions(resource_id)
        ON DELETE CASCADE,

    depends_on_resource_id BIGINT NOT NULL
        REFERENCES resource_definitions(resource_id)
        ON DELETE CASCADE,

    PRIMARY KEY(resource_id, depends_on_resource_id),

    CONSTRAINT no_self_dependency
        CHECK (resource_id <> depends_on_resource_id)
);

CREATE TABLE execution_runs (
    run_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_id BIGINT NOT NULL
        REFERENCES projects(project_id) ON DELETE CASCADE,

    run_number INTEGER NOT NULL,
    operation VARCHAR(20) NOT NULL,
    run_status VARCHAR(20) NOT NULL DEFAULT 'initialized',
    started_by VARCHAR(120) NOT NULL,
    started_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    completed_at TIMESTAMPTZ,
    error_message TEXT,

    UNIQUE(project_id, run_number),

    CONSTRAINT valid_operation
        CHECK (operation IN ('plan', 'apply', 'destroy', 'refresh')),

    CONSTRAINT valid_run_status
        CHECK (run_status IN (
            'initialized',
            'planned',
            'applying',
            'applied',
            'failed',
            'destroyed'
        ))
);

CREATE TABLE plan_changes (
    change_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    run_id BIGINT NOT NULL
        REFERENCES execution_runs(run_id) ON DELETE CASCADE,

    resource_id BIGINT NOT NULL
        REFERENCES resource_definitions(resource_id),

    action VARCHAR(20) NOT NULL,
    before_attributes JSONB,
    after_attributes JSONB,
    applied BOOLEAN NOT NULL DEFAULT FALSE,

    UNIQUE(run_id, resource_id),

    CONSTRAINT valid_plan_action
        CHECK (action IN (
            'create',
            'update',
            'delete',
            'no_change'
        ))
);

CREATE TABLE resource_state (
    resource_id BIGINT PRIMARY KEY
        REFERENCES resource_definitions(resource_id),

    actual_attributes JSONB NOT NULL,
    state_status VARCHAR(20) NOT NULL DEFAULT 'managed',
    last_run_id BIGINT REFERENCES execution_runs(run_id),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_state_status
        CHECK (state_status IN (
            'managed',
            'drifted',
            'missing',
            'destroyed'
        )),

    CONSTRAINT valid_actual_attributes
        CHECK (jsonb_typeof(actual_attributes) = 'object')
);

CREATE TABLE infrastructure_outputs (
    output_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_id BIGINT NOT NULL
        REFERENCES projects(project_id) ON DELETE CASCADE,

    output_name VARCHAR(120) NOT NULL,
    output_value JSONB NOT NULL,
    sensitive BOOLEAN NOT NULL DEFAULT FALSE,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE(project_id, output_name)
);

CREATE TABLE drift_events (
    drift_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    resource_id BIGINT NOT NULL
        REFERENCES resource_definitions(resource_id),

    recorded_attributes JSONB NOT NULL,
    observed_attributes JSONB,
    drift_type VARCHAR(30) NOT NULL,
    detected_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    resolved_at TIMESTAMPTZ,

    CONSTRAINT valid_drift_type
        CHECK (drift_type IN (
            'attribute_change',
            'resource_missing',
            'unexpected_resource'
        ))
);

-- Indexes for project execution and state retrieval.
CREATE INDEX idx_resources_project
    ON resource_definitions(project_id);

CREATE INDEX idx_runs_project_date
    ON execution_runs(project_id, started_at DESC);

CREATE INDEX idx_runs_status
    ON execution_runs(run_status);

CREATE INDEX idx_plan_changes_run
    ON plan_changes(run_id, action);

CREATE INDEX idx_drift_resource_date
    ON drift_events(resource_id, detected_at DESC);

CREATE INDEX idx_resource_attributes
    ON resource_definitions USING GIN(attributes);

CREATE INDEX idx_state_attributes
    ON resource_state USING GIN(actual_attributes);

-- Validate execution lifecycle transitions.
CREATE OR REPLACE FUNCTION validate_run_transition()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'UPDATE' THEN

        IF OLD.run_status IN ('applied', 'destroyed', 'failed')
           AND NEW.run_status <> OLD.run_status THEN
            RAISE EXCEPTION
                'Terminal execution state cannot be changed';
        END IF;

        IF OLD.run_status = 'initialized'
           AND NEW.run_status NOT IN ('planned', 'failed') THEN
            RAISE EXCEPTION
                'Invalid transition from initialized';
        END IF;

        IF OLD.run_status = 'planned'
           AND NEW.run_status NOT IN ('applying', 'failed') THEN
            RAISE EXCEPTION
                'Invalid transition from planned';
        END IF;

        IF OLD.run_status = 'applying'
           AND NEW.run_status NOT IN ('applied', 'failed', 'destroyed') THEN
            RAISE EXCEPTION
                'Invalid transition from applying';
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_run_transition
BEFORE UPDATE ON execution_runs
FOR EACH ROW
EXECUTE FUNCTION validate_run_transition();

-- Prevent dependencies between resources in different projects.
CREATE OR REPLACE FUNCTION validate_resource_dependency()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    source_project BIGINT;
    target_project BIGINT;
BEGIN
    SELECT project_id
    INTO source_project
    FROM resource_definitions
    WHERE resource_id = NEW.resource_id;

    SELECT project_id
    INTO target_project
    FROM resource_definitions
    WHERE resource_id = NEW.depends_on_resource_id;

    IF source_project IS NULL OR target_project IS NULL THEN
        RAISE EXCEPTION 'Dependency references an unknown resource';
    END IF;

    IF source_project <> target_project THEN
        RAISE EXCEPTION
            'Cross-project resource dependencies are not permitted';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_resource_dependency
BEFORE INSERT OR UPDATE ON resource_dependencies
FOR EACH ROW
EXECUTE FUNCTION validate_resource_dependency();

-- Prevent deletion of state records outside controlled lifecycle
-- processing. Database administrators can still manage the schema.
CREATE OR REPLACE FUNCTION prevent_resource_state_deletion()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.state_status <> 'destroyed' THEN
        RAISE EXCEPTION
            'Resource state cannot be deleted before destruction';
    END IF;

    RETURN OLD;
END;
$$;

CREATE TRIGGER trg_protect_state
BEFORE DELETE ON resource_state
FOR EACH ROW
EXECUTE FUNCTION prevent_resource_state_deletion();

-- Resource count for a project.
CREATE OR REPLACE FUNCTION calculate_resource_count(
    p_project_id BIGINT
)
RETURNS BIGINT
LANGUAGE sql
STABLE
AS $$
    SELECT COUNT(*)
    FROM resource_definitions
    WHERE project_id = p_project_id;
$$;

-- Generate a plan by comparing desired configuration with state.
CREATE OR REPLACE FUNCTION generate_execution_plan(
    p_run_id BIGINT
)
RETURNS TABLE (
    resource_address TEXT,
    planned_action TEXT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_project_id BIGINT;
    v_run_status TEXT;
BEGIN
    SELECT project_id, run_status
    INTO v_project_id, v_run_status
    FROM execution_runs
    WHERE run_id = p_run_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Execution run not found: %', p_run_id;
    END IF;

    IF v_run_status <> 'initialized' THEN
        RAISE EXCEPTION
            'Plan generation requires initialized run status';
    END IF;

    INSERT INTO plan_changes (
        run_id,
        resource_id,
        action,
        before_attributes,
        after_attributes
    )
    SELECT
        p_run_id,
        r.resource_id,
        CASE
            WHEN r.desired_status = 'absent'
                 AND s.resource_id IS NOT NULL
                THEN 'delete'
            WHEN r.desired_status = 'absent'
                 AND s.resource_id IS NULL
                THEN 'no_change'
            WHEN s.resource_id IS NULL
                THEN 'create'
            WHEN s.actual_attributes IS DISTINCT FROM r.attributes
                THEN 'update'
            ELSE 'no_change'
        END,
        s.actual_attributes,
        CASE
            WHEN r.desired_status = 'absent' THEN NULL
            ELSE r.attributes
        END
    FROM resource_definitions r
    LEFT JOIN resource_state s
        ON s.resource_id = r.resource_id
    WHERE r.project_id = v_project_id;

    UPDATE execution_runs
    SET run_status = 'planned'
    WHERE run_id = p_run_id;

    RETURN QUERY
    SELECT
        r.resource_type || '.' || r.resource_name,
        p.action
    FROM plan_changes p
    JOIN resource_definitions r
        ON r.resource_id = p.resource_id
    WHERE p.run_id = p_run_id
    ORDER BY p.change_id;
END;
$$;

-- Record one managed resource operation.
CREATE OR REPLACE FUNCTION record_resource_change(
    p_run_id BIGINT,
    p_resource_address TEXT,
    p_action TEXT,
    p_attributes JSONB
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_resource_id BIGINT;
    v_run_status TEXT;
    v_prevent_destroy BOOLEAN;
BEGIN
    SELECT run_status
    INTO v_run_status
    FROM execution_runs
    WHERE run_id = p_run_id
    FOR UPDATE;

    IF v_run_status <> 'applying' THEN
        RAISE EXCEPTION
            'Resource operations require applying status';
    END IF;

    SELECT
        r.resource_id,
        r.prevent_destroy
    INTO
        v_resource_id,
        v_prevent_destroy
    FROM resource_definitions r
    WHERE r.resource_type || '.' || r.resource_name =
        p_resource_address
    AND r.project_id = (
        SELECT project_id
        FROM execution_runs
        WHERE run_id = p_run_id
    );

    IF v_resource_id IS NULL THEN
        RAISE EXCEPTION
            'Unknown resource address: %',
            p_resource_address;
    END IF;

    IF p_action NOT IN ('create', 'update', 'delete', 'no_change') THEN
        RAISE EXCEPTION 'Unsupported action: %', p_action;
    END IF;

    IF p_action = 'delete' AND v_prevent_destroy THEN
        RAISE EXCEPTION
            'Deletion prevented by resource policy: %',
            p_resource_address;
    END IF;

    IF p_action IN ('create', 'update') THEN
        IF p_attributes IS NULL
           OR jsonb_typeof(p_attributes) <> 'object' THEN
            RAISE EXCEPTION
                'Resource attributes must be a JSON object';
        END IF;

        INSERT INTO resource_state (
            resource_id,
            actual_attributes,
            state_status,
            last_run_id
        )
        VALUES (
            v_resource_id,
            p_attributes,
            'managed',
            p_run_id
        )
        ON CONFLICT (resource_id)
        DO UPDATE SET
            actual_attributes = EXCLUDED.actual_attributes,
            state_status = 'managed',
            last_run_id = EXCLUDED.last_run_id,
            updated_at = CURRENT_TIMESTAMP;

    ELSIF p_action = 'delete' THEN
        UPDATE resource_state
        SET
            state_status = 'destroyed',
            last_run_id = p_run_id,
            updated_at = CURRENT_TIMESTAMP
        WHERE resource_id = v_resource_id;
    END IF;

    UPDATE plan_changes
    SET applied = TRUE
    WHERE run_id = p_run_id
      AND resource_id = v_resource_id;
END;
$$;

-- Apply an execution run using one database transaction.
CREATE OR REPLACE PROCEDURE apply_execution_run(
    p_run_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_run execution_runs%ROWTYPE;
    v_change RECORD;
    v_address TEXT;
BEGIN
    SELECT *
    INTO v_run
    FROM execution_runs
    WHERE run_id = p_run_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Execution run does not exist';
    END IF;

    IF v_run.run_status <> 'planned' THEN
        RAISE EXCEPTION 'Execution run must be planned';
    END IF;

    UPDATE execution_runs
    SET run_status = 'applying'
    WHERE run_id = p_run_id;

    FOR v_change IN
        SELECT
            pc.*,
            r.resource_type,
            r.resource_name
        FROM plan_changes pc
        JOIN resource_definitions r
            ON r.resource_id = pc.resource_id
        WHERE pc.run_id = p_run_id
          AND pc.action <> 'no_change'
        ORDER BY pc.change_id
    LOOP
        v_address :=
            v_change.resource_type || '.' ||
            v_change.resource_name;

        PERFORM record_resource_change(
            p_run_id,
            v_address,
            v_change.action,
            v_change.after_attributes
        );
    END LOOP;

    UPDATE execution_runs
    SET
        run_status = 'applied',
        completed_at = CURRENT_TIMESTAMP
    WHERE run_id = p_run_id;
END;
$$;

-- Destroy a project's managed resources.
CREATE OR REPLACE PROCEDURE destroy_project_resources(
    p_project_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_resource RECORD;
    v_run_id BIGINT;
    v_run_number INTEGER;
BEGIN
    IF EXISTS (
        SELECT 1
        FROM resource_definitions r
        JOIN resource_state s
            ON s.resource_id = r.resource_id
        WHERE r.project_id = p_project_id
          AND r.prevent_destroy = TRUE
          AND s.state_status <> 'destroyed'
    ) THEN
        RAISE EXCEPTION
            'Project contains resources protected from destruction';
    END IF;

    SELECT COALESCE(MAX(run_number), 0) + 1
    INTO v_run_number
    FROM execution_runs
    WHERE project_id = p_project_id;

    INSERT INTO execution_runs (
        project_id,
        run_number,
        operation,
        run_status,
        started_by
    )
    VALUES (
        p_project_id,
        v_run_number,
        'destroy',
        'initialized',
        'terraform-operator'
    )
    RETURNING run_id INTO v_run_id;

    UPDATE execution_runs
    SET run_status = 'planned'
    WHERE run_id = v_run_id;

    UPDATE execution_runs
    SET run_status = 'applying'
    WHERE run_id = v_run_id;

    -- Reverse resource ID order is used for this demonstration.
    -- A production dependency-aware destroy must use reverse
    -- topological ordering.
    FOR v_resource IN
        SELECT
            r.resource_id,
            r.resource_type,
            r.resource_name
        FROM resource_definitions r
        JOIN resource_state s
            ON s.resource_id = r.resource_id
        WHERE r.project_id = p_project_id
          AND s.state_status <> 'destroyed'
        ORDER BY r.resource_id DESC
    LOOP
        UPDATE resource_state
        SET
            state_status = 'destroyed',
            last_run_id = v_run_id,
            updated_at = CURRENT_TIMESTAMP
        WHERE resource_id = v_resource.resource_id;
    END LOOP;

    UPDATE execution_runs
    SET
        run_status = 'destroyed',
        completed_at = CURRENT_TIMESTAMP
    WHERE run_id = v_run_id;

    UPDATE projects
    SET project_status = 'destroyed'
    WHERE project_id = p_project_id;
END;
$$;

-- Resource state report.
CREATE VIEW v_resource_state AS
SELECT
    p.project_name,
    r.resource_type,
    r.resource_name,
    r.desired_status,
    COALESCE(s.state_status, 'not_created') AS state_status,
    r.attributes AS desired_attributes,
    s.actual_attributes,
    s.updated_at
FROM resource_definitions r
JOIN projects p
    ON p.project_id = r.project_id
LEFT JOIN resource_state s
    ON s.resource_id = r.resource_id;

-- Execution reporting.
CREATE VIEW v_run_summary AS
SELECT
    p.project_name,
    e.run_id,
    e.run_number,
    e.operation,
    e.run_status,
    e.started_by,
    e.started_at,
    e.completed_at,
    COUNT(pc.change_id) AS total_changes,
    COUNT(*) FILTER (
        WHERE pc.action = 'create'
    ) AS create_count,
    COUNT(*) FILTER (
        WHERE pc.action = 'update'
    ) AS update_count,
    COUNT(*) FILTER (
        WHERE pc.action = 'delete'
    ) AS delete_count
FROM execution_runs e
JOIN projects p
    ON p.project_id = e.project_id
LEFT JOIN plan_changes pc
    ON pc.run_id = e.run_id
GROUP BY
    p.project_name,
    e.run_id,
    e.run_number,
    e.operation,
    e.run_status,
    e.started_by,
    e.started_at,
    e.completed_at;

COMMIT;

-- ============================================================
-- SAMPLE DATA
-- ============================================================

BEGIN;

SET search_path TO terraform_lab, public;

INSERT INTO providers (
    provider_name,
    provider_version,
    description
)
VALUES
(
    'aws',
    '5.80.0',
    'Amazon Web Services provider'
),
(
    'azurerm',
    '4.14.0',
    'Microsoft Azure Resource Manager provider'
);

INSERT INTO projects (
    project_name,
    provider_id,
    region,
    environment
)
SELECT
    'web-platform-development',
    provider_id,
    'ap-south-1',
    'development'
FROM providers
WHERE provider_name = 'aws';

INSERT INTO projects (
    project_name,
    provider_id,
    region,
    environment
)
SELECT
    'analytics-staging',
    provider_id,
    'centralindia',
    'staging'
FROM providers
WHERE provider_name = 'azurerm';

INSERT INTO project_variables (
    project_id,
    variable_name,
    variable_type,
    variable_value,
    description
)
SELECT
    project_id,
    'environment',
    'string',
    '"development"'::jsonb,
    'Deployment environment'
FROM projects
WHERE project_name = 'web-platform-development';

INSERT INTO project_variables (
    project_id,
    variable_name,
    variable_type,
    variable_value,
    description
)
SELECT
    project_id,
    'instance_type',
    'string',
    '"t3.micro"'::jsonb,
    'Compute instance type'
FROM projects
WHERE project_name = 'web-platform-development';

INSERT INTO project_variables (
    project_id,
    variable_name,
    variable_type,
    variable_value,
    description
)
SELECT
    project_id,
    'instance_count',
    'number',
    '2'::jsonb,
    'Number of compute instances'
FROM projects
WHERE project_name = 'web-platform-development';

INSERT INTO resource_definitions (
    project_id,
    resource_type,
    resource_name,
    attributes
)
SELECT
    project_id,
    'aws_vpc',
    'main',
    '{
        "name": "development-vpc",
        "cidr_block": "10.0.0.0/16"
    }'::jsonb
FROM projects
WHERE project_name = 'web-platform-development';

INSERT INTO resource_definitions (
    project_id,
    resource_type,
    resource_name,
    attributes
)
SELECT
    project_id,
    'aws_subnet',
    'public',
    '{
        "name": "public-subnet",
        "cidr_block": "10.0.1.0/24"
    }'::jsonb
FROM projects
WHERE project_name = 'web-platform-development';

INSERT INTO resource_definitions (
    project_id,
    resource_type,
    resource_name,
    attributes
)
SELECT
    project_id,
    'aws_instance',
    'web',
    '{
        "instance_type": "t3.micro",
        "instance_count": 2,
        "public_ip": "203.0.113.50"
    }'::jsonb
FROM projects
WHERE project_name = 'web-platform-development';

-- Demonstrate resource dependencies.
INSERT INTO resource_dependencies (
    resource_id,
    depends_on_resource_id
)
SELECT
    child.resource_id,
    parent.resource_id
FROM resource_definitions child
JOIN resource_definitions parent
    ON parent.project_id = child.project_id
WHERE child.project_id = (
    SELECT project_id
    FROM projects
    WHERE project_name = 'web-platform-development'
)
AND (
    (
        child.resource_type = 'aws_subnet'
        AND parent.resource_type = 'aws_vpc'
    )
    OR
    (
        child.resource_type = 'aws_instance'
        AND parent.resource_type = 'aws_subnet'
    )
);

-- A protected example resource.
INSERT INTO resource_definitions (
    project_id,
    resource_type,
    resource_name,
    attributes,
    prevent_destroy
)
SELECT
    project_id,
    'aws_s3_bucket',
    'audit',
    '{
        "bucket": "development-audit-storage",
        "versioning": true
    }'::jsonb,
    TRUE
FROM projects
WHERE project_name = 'web-platform-development';

INSERT INTO execution_runs (
    project_id,
    run_number,
    operation,
    started_by
)
SELECT
    project_id,
    1,
    'apply',
    'infrastructure-engineer'
FROM projects
WHERE project_name = 'web-platform-development';

COMMIT;

-- ============================================================
-- EXECUTION WORKFLOW
-- ============================================================

-- 1. Retrieve provider and project configuration.
SELECT
    p.project_name,
    pr.provider_name,
    pr.provider_version,
    p.region,
    p.environment
FROM projects p
JOIN providers pr
    ON pr.provider_id = p.provider_id;

-- 2. Retrieve configured variables.
SELECT
    p.project_name,
    v.variable_name,
    v.variable_type,
    v.variable_value,
    v.sensitive
FROM project_variables v
JOIN projects p
    ON p.project_id = v.project_id
ORDER BY v.variable_name;

-- 3. Inspect resource definitions.
SELECT
    project_id,
    resource_type,
    resource_name,
    attributes,
    prevent_destroy
FROM resource_definitions
ORDER BY resource_id;

-- 4. Inspect dependency relationships.
SELECT
    child.resource_type || '.' || child.resource_name
        AS resource_address,
    parent.resource_type || '.' || parent.resource_name
        AS dependency_address
FROM resource_dependencies d
JOIN resource_definitions child
    ON child.resource_id = d.resource_id
JOIN resource_definitions parent
    ON parent.resource_id = d.depends_on_resource_id;

-- 5. Generate an infrastructure plan.
SELECT *
FROM generate_execution_plan(
    (
        SELECT run_id
        FROM execution_runs
        WHERE project_id = (
            SELECT project_id
            FROM projects
            WHERE project_name = 'web-platform-development'
        )
        AND run_number = 1
    )
);

-- 6. Inspect proposed changes before execution.
SELECT
    pc.change_id,
    r.resource_type,
    r.resource_name,
    pc.action,
    pc.before_attributes,
    pc.after_attributes
FROM plan_changes pc
JOIN resource_definitions r
    ON r.resource_id = pc.resource_id
ORDER BY pc.change_id;

-- 7. Apply the plan transactionally.
CALL apply_execution_run(
    (
        SELECT run_id
        FROM execution_runs
        WHERE project_id = (
            SELECT project_id
            FROM projects
            WHERE project_name = 'web-platform-development'
        )
        AND run_number = 1
    )
);

-- 8. Verify state.
SELECT *
FROM v_resource_state
ORDER BY resource_type, resource_name;

-- 9. Generate outputs from managed resource attributes.
INSERT INTO infrastructure_outputs (
    project_id,
    output_name,
    output_value
)
SELECT
    r.project_id,
    'web_server_public_ip',
    r.attributes -> 'public_ip'
FROM resource_definitions r
WHERE r.resource_type = 'aws_instance'
  AND r.resource_name = 'web'
ON CONFLICT (project_id, output_name)
DO UPDATE SET
    output_value = EXCLUDED.output_value,
    updated_at = CURRENT_TIMESTAMP;

SELECT
    p.project_name,
    o.output_name,
    o.output_value,
    o.sensitive
FROM infrastructure_outputs o
JOIN projects p
    ON p.project_id = o.project_id;

-- 10. Aggregate resource counts.
SELECT
    p.project_name,
    COUNT(r.resource_id) AS total_resources,
    COUNT(s.resource_id) AS resources_with_state,
    COUNT(*) FILTER (
        WHERE s.state_status = 'managed'
    ) AS managed_resources,
    COUNT(*) FILTER (
        WHERE s.state_status = 'destroyed'
    ) AS destroyed_resources
FROM projects p
LEFT JOIN resource_definitions r
    ON r.project_id = p.project_id
LEFT JOIN resource_state s
    ON s.resource_id = r.resource_id
GROUP BY p.project_name;

-- 11. Detect drift by comparing desired and recorded state.
SELECT
    r.resource_type,
    r.resource_name,
    r.attributes AS desired,
    s.actual_attributes AS recorded,
    CASE
        WHEN s.resource_id IS NULL THEN 'missing_state'
        WHEN s.state_status = 'destroyed' THEN 'destroyed'
        WHEN r.attributes IS DISTINCT FROM s.actual_attributes
            THEN 'drift_detected'
        ELSE 'consistent'
    END AS validation_result
FROM resource_definitions r
LEFT JOIN resource_state s
    ON s.resource_id = r.resource_id;

-- 12. Record an externally detected difference.
-- This represents a refresh or provider observation.
INSERT INTO drift_events (
    resource_id,
    recorded_attributes,
    observed_attributes,
    drift_type
)
SELECT
    r.resource_id,
    s.actual_attributes,
    jsonb_set(
        s.actual_attributes,
        '{instance_type}',
        '"t3.small"'::jsonb
    ),
    'attribute_change'
FROM resource_definitions r
JOIN resource_state s
    ON s.resource_id = r.resource_id
WHERE r.resource_type = 'aws_instance'
  AND r.resource_name = 'web';

-- 13. Retrieve drift history.
SELECT
    r.resource_type,
    r.resource_name,
    d.drift_type,
    d.recorded_attributes,
    d.observed_attributes,
    d.detected_at
FROM drift_events d
JOIN resource_definitions r
    ON r.resource_id = d.resource_id
ORDER BY d.detected_at DESC;

-- 14. Execution reporting.
SELECT *
FROM v_run_summary
ORDER BY started_at DESC;

-- 15. Validate project resource count.
SELECT
    project_name,
    calculate_resource_count(project_id) AS resource_count
FROM projects;

-- 16. Example of a rejected operation:
-- Deleting a resource with prevent_destroy = TRUE raises an exception.
-- Run this statement separately if testing the protection mechanism:
--
-- BEGIN;
-- CALL destroy_project_resources(
--     (SELECT project_id FROM projects
--      WHERE project_name = 'web-platform-development')
-- );
-- ROLLBACK;
--
-- The procedure rejects the operation because the audit bucket
-- is protected against destruction.

-- The execution model retains destroyed state records for auditing.
-- A production implementation must also handle remote API failures,
-- provider retries, state locking across distributed workers,
-- encrypted state storage and dependency-aware destruction.
