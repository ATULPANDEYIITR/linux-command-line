-- ============================================================
-- ADVANCED TERRAFORM INFRASTRUCTURE GOVERNANCE DATABASE
-- PostgreSQL 15+
--
-- Models:
-- 1. Infrastructure projects and environments
-- 2. Terraform workspaces
-- 3. Infrastructure resources and dependencies
-- 4. Resource versions and state transitions
-- 5. Provisioner execution
-- 6. Infrastructure plans and changes
-- 7. Lifecycle policies
-- 8. Infrastructure drift
-- 9. Module versions
-- 10. Deployment eligibility and audit history
--
-- The database represents Terraform-style governance.
-- It is not a replacement for Terraform's native state engine.
-- ============================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS terraform_governance;

SET search_path TO terraform_governance, public;

-- ============================================================
-- 1. ENUM TYPES
-- ============================================================

CREATE TYPE environment_type AS ENUM (
    'development',
    'testing',
    'staging',
    'production'
);

CREATE TYPE workspace_status AS ENUM (
    'active',
    'locked',
    'archived'
);

CREATE TYPE resource_status AS ENUM (
    'planned',
    'active',
    'updating',
    'destroyed',
    'failed',
    'drifted'
);

CREATE TYPE plan_action AS ENUM (
    'create',
    'update',
    'replace',
    'destroy',
    'no_op'
);

CREATE TYPE deployment_status AS ENUM (
    'pending',
    'planned',
    'applying',
    'completed',
    'failed',
    'cancelled'
);

CREATE TYPE provisioner_type AS ENUM (
    'local_exec',
    'remote_exec'
);

CREATE TYPE provisioner_status AS ENUM (
    'pending',
    'running',
    'succeeded',
    'failed'
);

CREATE TYPE drift_status AS ENUM (
    'detected',
    'acknowledged',
    'remediated',
    'ignored'
);

-- ============================================================
-- 2. PROJECTS
-- ============================================================

CREATE TABLE projects (
    project_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    project_key VARCHAR(80) NOT NULL UNIQUE,

    project_name VARCHAR(200) NOT NULL,

    description TEXT,

    owner VARCHAR(150) NOT NULL,

    repository_url TEXT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_project_key
        CHECK (project_key ~ '^[a-zA-Z0-9_-]+$'),

    CONSTRAINT valid_repository_url
        CHECK (
            repository_url IS NULL
            OR repository_url ~ '^https?://'
        )
);

-- ============================================================
-- 3. TERRAFORM WORKSPACES
-- ============================================================

CREATE TABLE workspaces (
    workspace_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    project_id BIGINT NOT NULL
        REFERENCES projects(project_id),

    workspace_name VARCHAR(100) NOT NULL,

    environment environment_type NOT NULL,

    status workspace_status NOT NULL DEFAULT 'active',

    state_version BIGINT NOT NULL DEFAULT 0,

    state_serial BIGINT NOT NULL DEFAULT 0,

    locked_by VARCHAR(150),

    locked_at TIMESTAMPTZ,

    backend_type VARCHAR(50) NOT NULL DEFAULT 'remote',

    backend_location TEXT NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT unique_workspace
        UNIQUE(project_id, workspace_name),

    CONSTRAINT valid_workspace_name
        CHECK (
            workspace_name ~ '^[a-zA-Z0-9_-]{1,100}$'
        ),

    CONSTRAINT valid_lock_state
        CHECK (
            (status = 'locked' AND locked_by IS NOT NULL
             AND locked_at IS NOT NULL)
            OR
            (status <> 'locked' AND locked_by IS NULL
             AND locked_at IS NULL)
        ),

    CONSTRAINT nonnegative_state_version
        CHECK (state_version >= 0 AND state_serial >= 0)
);

CREATE INDEX idx_workspace_environment
    ON workspaces(project_id, environment, status);

-- ============================================================
-- 4. INFRASTRUCTURE MODULES
-- ============================================================

CREATE TABLE modules (
    module_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    module_name VARCHAR(150) NOT NULL,

    source_location TEXT NOT NULL,

    version VARCHAR(50) NOT NULL,

    source_hash VARCHAR(128),

    description TEXT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT unique_module_version
        UNIQUE(module_name, version)
);

CREATE TABLE workspace_modules (
    workspace_id BIGINT NOT NULL
        REFERENCES workspaces(workspace_id),

    module_id BIGINT NOT NULL
        REFERENCES modules(module_id),

    module_alias VARCHAR(100) NOT NULL,

    input_variables JSONB NOT NULL DEFAULT '{}'::JSONB,

    PRIMARY KEY(workspace_id, module_alias),

    CONSTRAINT valid_module_inputs
        CHECK (jsonb_typeof(input_variables) = 'object')
);

-- ============================================================
-- 5. INFRASTRUCTURE RESOURCES
-- ============================================================

CREATE TABLE infrastructure_resources (
    resource_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    workspace_id BIGINT NOT NULL
        REFERENCES workspaces(workspace_id),

    resource_address VARCHAR(255) NOT NULL,

    resource_type VARCHAR(100) NOT NULL,

    module_id BIGINT
        REFERENCES modules(module_id),

    provider_name VARCHAR(100) NOT NULL,

    provider_version VARCHAR(50),

    attributes JSONB NOT NULL DEFAULT '{}'::JSONB,

    status resource_status NOT NULL DEFAULT 'planned',

    lifecycle_create_before_destroy BOOLEAN
        NOT NULL DEFAULT FALSE,

    lifecycle_prevent_destroy BOOLEAN
        NOT NULL DEFAULT FALSE,

    lifecycle_ignore_changes JSONB
        NOT NULL DEFAULT '[]'::JSONB,

    resource_external_id VARCHAR(255),

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT unique_resource_address
        UNIQUE(workspace_id, resource_address),

    CONSTRAINT valid_resource_attributes
        CHECK (jsonb_typeof(attributes) = 'object'),

    CONSTRAINT valid_ignore_changes
        CHECK (jsonb_typeof(lifecycle_ignore_changes) = 'array'),

    CONSTRAINT valid_resource_address
        CHECK (
            resource_address ~ '^[A-Za-z0-9_.\[\]-]+$'
        )
);

CREATE INDEX idx_resources_workspace_status
    ON infrastructure_resources(workspace_id, status);

CREATE INDEX idx_resources_type
    ON infrastructure_resources(resource_type);

CREATE INDEX idx_resources_attributes
    ON infrastructure_resources USING GIN(attributes);

-- ============================================================
-- 6. RESOURCE DEPENDENCIES
-- ============================================================

CREATE TABLE resource_dependencies (
    workspace_id BIGINT NOT NULL,

    dependent_resource_id BIGINT NOT NULL
        REFERENCES infrastructure_resources(resource_id)
        ON DELETE CASCADE,

    dependency_resource_id BIGINT NOT NULL
        REFERENCES infrastructure_resources(resource_id)
        ON DELETE CASCADE,

    dependency_type VARCHAR(30) NOT NULL DEFAULT 'explicit',

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    PRIMARY KEY(
        dependent_resource_id,
        dependency_resource_id
    ),

    CONSTRAINT no_self_dependency
        CHECK (
            dependent_resource_id <> dependency_resource_id
        ),

    CONSTRAINT valid_dependency_type
        CHECK (
            dependency_type IN (
                'explicit',
                'implicit',
                'module'
            )
        )
);

CREATE INDEX idx_dependency_parent
    ON resource_dependencies(dependency_resource_id);

CREATE INDEX idx_dependency_workspace
    ON resource_dependencies(workspace_id);

-- ============================================================
-- 7. RESOURCE STATE HISTORY
-- ============================================================

CREATE TABLE resource_state_history (
    history_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    resource_id BIGINT NOT NULL
        REFERENCES infrastructure_resources(resource_id),

    state_version BIGINT NOT NULL,

    previous_attributes JSONB,

    current_attributes JSONB NOT NULL,

    change_action plan_action NOT NULL,

    changed_by VARCHAR(150) NOT NULL,

    changed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_state_version
        CHECK (state_version > 0)
);

CREATE INDEX idx_state_history_resource
    ON resource_state_history(resource_id, state_version DESC);

-- ============================================================
-- 8. INFRASTRUCTURE PLANS
-- ============================================================

CREATE TABLE infrastructure_plans (
    plan_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    workspace_id BIGINT NOT NULL
        REFERENCES workspaces(workspace_id),

    plan_reference UUID NOT NULL DEFAULT gen_random_uuid(),

    status deployment_status NOT NULL DEFAULT 'pending',

    configuration_hash VARCHAR(128) NOT NULL,

    base_state_version BIGINT NOT NULL,

    requested_by VARCHAR(150) NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    applied_at TIMESTAMPTZ,

    error_message TEXT,

    CONSTRAINT unique_plan_reference
        UNIQUE(plan_reference),

    CONSTRAINT valid_plan_version
        CHECK (base_state_version >= 0)
);

CREATE INDEX idx_plans_workspace_status
    ON infrastructure_plans(workspace_id, status, created_at DESC);

-- ============================================================
-- 9. PLAN CHANGES
-- ============================================================

CREATE TABLE plan_changes (
    change_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    plan_id BIGINT NOT NULL
        REFERENCES infrastructure_plans(plan_id)
        ON DELETE CASCADE,

    resource_id BIGINT NOT NULL
        REFERENCES infrastructure_resources(resource_id),

    action plan_action NOT NULL,

    before_attributes JSONB,

    after_attributes JSONB,

    requires_replacement BOOLEAN NOT NULL DEFAULT FALSE,

    reason TEXT NOT NULL,

    CONSTRAINT valid_replacement_action
        CHECK (
            NOT requires_replacement
            OR action = 'replace'
        )
);

CREATE INDEX idx_plan_changes_plan
    ON plan_changes(plan_id, action);

-- ============================================================
-- 10. PROVISIONERS
-- ============================================================

CREATE TABLE provisioner_executions (
    execution_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    resource_id BIGINT NOT NULL
        REFERENCES infrastructure_resources(resource_id),

    plan_id BIGINT
        REFERENCES infrastructure_plans(plan_id),

    provisioner provisioner_type NOT NULL,

    command_reference VARCHAR(255) NOT NULL,

    status provisioner_status NOT NULL DEFAULT 'pending',

    exit_code INTEGER,

    started_at TIMESTAMPTZ,

    completed_at TIMESTAMPTZ,

    error_message TEXT,

    CONSTRAINT valid_provisioner_exit_code
        CHECK (
            status <> 'succeeded'
            OR exit_code = 0
        )
);

CREATE INDEX idx_provisioner_resource
    ON provisioner_executions(resource_id, status);

-- ============================================================
-- 11. DRIFT MANAGEMENT
-- ============================================================

CREATE TABLE infrastructure_drift (
    drift_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    resource_id BIGINT NOT NULL
        REFERENCES infrastructure_resources(resource_id),

    expected_attributes JSONB NOT NULL,

    observed_attributes JSONB NOT NULL,

    status drift_status NOT NULL DEFAULT 'detected',

    detected_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    resolved_at TIMESTAMPTZ,

    resolution_note TEXT,

    CONSTRAINT valid_drift_attributes
        CHECK (
            jsonb_typeof(expected_attributes) = 'object'
            AND jsonb_typeof(observed_attributes) = 'object'
        )
);

CREATE INDEX idx_drift_status
    ON infrastructure_drift(status, detected_at DESC);

-- ============================================================
-- 12. INFRASTRUCTURE AUDIT
-- ============================================================

CREATE TABLE infrastructure_audit (
    audit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    workspace_id BIGINT
        REFERENCES workspaces(workspace_id),

    actor VARCHAR(150) NOT NULL,

    operation VARCHAR(100) NOT NULL,

    entity_type VARCHAR(100) NOT NULL,

    entity_id BIGINT,

    details JSONB NOT NULL DEFAULT '{}'::JSONB,

    occurred_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_audit_workspace_time
    ON infrastructure_audit(workspace_id, occurred_at DESC);

-- ============================================================
-- 13. WORKSPACE LOCK MANAGEMENT
-- ============================================================

CREATE OR REPLACE FUNCTION lock_workspace(
    p_workspace_id BIGINT,
    p_actor VARCHAR
)
RETURNS BOOLEAN
LANGUAGE plpgsql
AS $$
DECLARE
    affected INTEGER;
BEGIN
    IF p_actor IS NULL OR length(trim(p_actor)) = 0 THEN
        RAISE EXCEPTION 'Lock owner is required';
    END IF;

    UPDATE workspaces
    SET
        status = 'locked',
        locked_by = p_actor,
        locked_at = NOW(),
        updated_at = NOW()
    WHERE workspace_id = p_workspace_id
      AND status = 'active';

    GET DIAGNOSTICS affected = ROW_COUNT;

    IF affected = 0 THEN
        RAISE EXCEPTION
            'Workspace does not exist or is already locked';
    END IF;

    INSERT INTO infrastructure_audit(
        workspace_id,
        actor,
        operation,
        entity_type,
        entity_id
    )
    VALUES (
        p_workspace_id,
        p_actor,
        'WORKSPACE_LOCK',
        'workspace',
        p_workspace_id
    );

    RETURN TRUE;
END;
$$;

CREATE OR REPLACE FUNCTION unlock_workspace(
    p_workspace_id BIGINT,
    p_actor VARCHAR
)
RETURNS BOOLEAN
LANGUAGE plpgsql
AS $$
DECLARE
    affected INTEGER;
BEGIN
    UPDATE workspaces
    SET
        status = 'active',
        locked_by = NULL,
        locked_at = NULL,
        updated_at = NOW()
    WHERE workspace_id = p_workspace_id
      AND status = 'locked'
      AND locked_by = p_actor;

    GET DIAGNOSTICS affected = ROW_COUNT;

    IF affected = 0 THEN
        RAISE EXCEPTION
            'Workspace lock does not exist or belongs to another actor';
    END IF;

    INSERT INTO infrastructure_audit(
        workspace_id,
        actor,
        operation,
        entity_type,
        entity_id
    )
    VALUES (
        p_workspace_id,
        p_actor,
        'WORKSPACE_UNLOCK',
        'workspace',
        p_workspace_id
    );

    RETURN TRUE;
END;
$$;

-- ============================================================
-- 14. RESOURCE DEPENDENCY VALIDATION
-- ============================================================

CREATE OR REPLACE FUNCTION validate_resource_dependency()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    dependent_workspace BIGINT;
    dependency_workspace BIGINT;
BEGIN
    SELECT workspace_id
    INTO dependent_workspace
    FROM infrastructure_resources
    WHERE resource_id = NEW.dependent_resource_id;

    SELECT workspace_id
    INTO dependency_workspace
    FROM infrastructure_resources
    WHERE resource_id = NEW.dependency_resource_id;

    IF dependent_workspace IS NULL
       OR dependency_workspace IS NULL THEN
        RAISE EXCEPTION 'Referenced resource does not exist';
    END IF;

    IF dependent_workspace <> dependency_workspace THEN
        RAISE EXCEPTION
            'Cross-workspace resource dependencies are forbidden';
    END IF;

    IF NEW.workspace_id <> dependent_workspace THEN
        RAISE EXCEPTION
            'Dependency workspace does not match resource workspace';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_dependency
BEFORE INSERT OR UPDATE ON resource_dependencies
FOR EACH ROW
EXECUTE FUNCTION validate_resource_dependency();

-- ============================================================
-- 15. RESOURCE STATE HISTORY TRIGGER
-- ============================================================

CREATE OR REPLACE FUNCTION record_resource_state_change()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    next_version BIGINT;
BEGIN
    IF NEW.attributes IS DISTINCT FROM OLD.attributes
       OR NEW.status IS DISTINCT FROM OLD.status THEN

        UPDATE workspaces
        SET
            state_version = state_version + 1,
            updated_at = NOW()
        WHERE workspace_id = NEW.workspace_id
        RETURNING state_version INTO next_version;

        INSERT INTO resource_state_history(
            resource_id,
            state_version,
            previous_attributes,
            current_attributes,
            change_action,
            changed_by
        )
        VALUES (
            NEW.resource_id,
            next_version,
            OLD.attributes,
            NEW.attributes,
            CASE
                WHEN NEW.status = 'destroyed'
                    THEN 'destroy'
                ELSE 'update'
            END,
            current_user
        );
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_resource_state_history
AFTER UPDATE ON infrastructure_resources
FOR EACH ROW
EXECUTE FUNCTION record_resource_state_change();

-- ============================================================
-- 16. PLAN ELIGIBILITY FUNCTION
-- ============================================================

CREATE OR REPLACE FUNCTION evaluate_plan_eligibility(
    p_plan_id BIGINT
)
RETURNS TABLE (
    eligible BOOLEAN,
    reason TEXT
)
LANGUAGE plpgsql
AS $$
DECLARE
    plan_record infrastructure_plans%ROWTYPE;
    workspace_record workspaces%ROWTYPE;
    blocked_resource TEXT;
BEGIN
    SELECT *
    INTO plan_record
    FROM infrastructure_plans
    WHERE plan_id = p_plan_id;

    IF NOT FOUND THEN
        RETURN QUERY
        SELECT FALSE, 'Plan does not exist';
        RETURN;
    END IF;

    SELECT *
    INTO workspace_record
    FROM workspaces
    WHERE workspace_id = plan_record.workspace_id;

    IF workspace_record.status <> 'active' THEN
        RETURN QUERY
        SELECT FALSE, 'Workspace is not active';
        RETURN;
    END IF;

    IF workspace_record.state_version <>
       plan_record.base_state_version THEN
        RETURN QUERY
        SELECT FALSE, 'State version changed after plan creation';
        RETURN;
    END IF;

    IF plan_record.status NOT IN ('planned', 'pending') THEN
        RETURN QUERY
        SELECT FALSE, 'Plan is not in an applicable state';
        RETURN;
    END IF;

    SELECT r.resource_address
    INTO blocked_resource
    FROM plan_changes pc
    JOIN infrastructure_resources r
      ON r.resource_id = pc.resource_id
    WHERE pc.plan_id = p_plan_id
      AND pc.action IN ('destroy', 'replace')
      AND r.lifecycle_prevent_destroy
    LIMIT 1;

    IF blocked_resource IS NOT NULL THEN
        RETURN QUERY
        SELECT FALSE,
            'Destructive operation blocked: ' || blocked_resource;
        RETURN;
    END IF;

    RETURN QUERY
    SELECT TRUE, 'Plan passes database governance checks';
END;
$$;

-- ============================================================
-- 17. APPLY PLAN PROCEDURE
-- ============================================================

CREATE OR REPLACE PROCEDURE apply_infrastructure_plan(
    p_plan_id BIGINT,
    p_actor VARCHAR
)
LANGUAGE plpgsql
AS $$
DECLARE
    plan_record infrastructure_plans%ROWTYPE;
    eligibility RECORD;
BEGIN
    SELECT *
    INTO plan_record
    FROM infrastructure_plans
    WHERE plan_id = p_plan_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Plan not found';
    END IF;

    -- Serialize operations against workspace state.
    PERFORM 1
    FROM workspaces
    WHERE workspace_id = plan_record.workspace_id
    FOR UPDATE;

    SELECT *
    INTO eligibility
    FROM evaluate_plan_eligibility(p_plan_id);

    IF NOT eligibility.eligible THEN
        RAISE EXCEPTION
            'Plan application rejected: %',
            eligibility.reason;
    END IF;

    UPDATE infrastructure_plans
    SET status = 'applying'
    WHERE plan_id = p_plan_id;

    -- Destruction is performed in reverse dependency order by
    -- a real infrastructure executor. This database procedure
    -- records the approved plan transition.
    UPDATE infrastructure_plans
    SET
        status = 'completed',
        applied_at = NOW()
    WHERE plan_id = p_plan_id;

    UPDATE workspaces
    SET
        state_version = state_version + 1,
        state_serial = state_serial + 1,
        updated_at = NOW()
    WHERE workspace_id = plan_record.workspace_id;

    INSERT INTO infrastructure_audit(
        workspace_id,
        actor,
        operation,
        entity_type,
        entity_id,
        details
    )
    VALUES (
        plan_record.workspace_id,
        p_actor,
        'PLAN_APPLIED',
        'infrastructure_plan',
        p_plan_id,
        jsonb_build_object(
            'plan_reference', plan_record.plan_reference,
            'base_state_version', plan_record.base_state_version
        )
    );
END;
$$;

-- ============================================================
-- 18. INFRASTRUCTURE REPORTING VIEWS
-- ============================================================

CREATE OR REPLACE VIEW workspace_resource_inventory AS
SELECT
    p.project_key,
    p.project_name,
    w.workspace_name,
    w.environment,
    r.resource_address,
    r.resource_type,
    r.provider_name,
    r.status,
    r.lifecycle_create_before_destroy,
    r.lifecycle_prevent_destroy,
    r.updated_at
FROM projects p
JOIN workspaces w
    ON w.project_id = p.project_id
LEFT JOIN infrastructure_resources r
    ON r.workspace_id = w.workspace_id;

CREATE OR REPLACE VIEW infrastructure_dependency_report AS
SELECT
    dependent.resource_address AS dependent_resource,
    dependency.resource_address AS dependency_resource,
    rd.dependency_type,
    rd.workspace_id
FROM resource_dependencies rd
JOIN infrastructure_resources dependent
    ON dependent.resource_id = rd.dependent_resource_id
JOIN infrastructure_resources dependency
    ON dependency.resource_id = rd.dependency_resource_id;

CREATE OR REPLACE VIEW infrastructure_drift_report AS
SELECT
    p.project_key,
    w.workspace_name,
    r.resource_address,
    d.status,
    d.expected_attributes,
    d.observed_attributes,
    d.detected_at,
    d.resolved_at
FROM infrastructure_drift d
JOIN infrastructure_resources r
    ON r.resource_id = d.resource_id
JOIN workspaces w
    ON w.workspace_id = r.workspace_id
JOIN projects p
    ON p.project_id = w.project_id;

CREATE OR REPLACE VIEW plan_change_summary AS
SELECT
    p.plan_id,
    w.workspace_name,
    p.status,
    COUNT(pc.change_id) AS total_changes,
    COUNT(*) FILTER (
        WHERE pc.action = 'create'
    ) AS creates,
    COUNT(*) FILTER (
        WHERE pc.action = 'update'
    ) AS updates,
    COUNT(*) FILTER (
        WHERE pc.action = 'replace'
    ) AS replacements,
    COUNT(*) FILTER (
        WHERE pc.action = 'destroy'
    ) AS destructions,
    COUNT(*) FILTER (
        WHERE pc.action = 'no_op'
    ) AS no_operations
FROM infrastructure_plans p
JOIN workspaces w
    ON w.workspace_id = p.workspace_id
LEFT JOIN plan_changes pc
    ON pc.plan_id = p.plan_id
GROUP BY
    p.plan_id,
    w.workspace_name,
    p.status;

-- ============================================================
-- 19. SAMPLE INFRASTRUCTURE DATA
-- ============================================================

INSERT INTO projects(
    project_key,
    project_name,
    description,
    owner,
    repository_url
)
VALUES (
    'cloud-platform',
    'Enterprise Cloud Platform',
    'Multi-environment infrastructure management',
    'platform-team',
    'https://github.com/example/cloud-platform'
);

INSERT INTO workspaces(
    project_id,
    workspace_name,
    environment,
    backend_type,
    backend_location
)
SELECT
    project_id,
    'development',
    'development',
    'remote',
    'terraform-state/cloud-platform/development'
FROM projects
WHERE project_key = 'cloud-platform';

INSERT INTO workspaces(
    project_id,
    workspace_name,
    environment,
    backend_type,
    backend_location
)
SELECT
    project_id,
    'production',
    'production',
    'remote',
    'terraform-state/cloud-platform/production'
FROM projects
WHERE project_key = 'cloud-platform';

INSERT INTO modules(
    module_name,
    source_location,
    version,
    description
)
VALUES
(
    'network-module',
    'git::https://github.com/example/modules.git//network',
    '2.1.0',
    'Reusable virtual network infrastructure'
),
(
    'compute-module',
    'git::https://github.com/example/modules.git//compute',
    '3.0.0',
    'Reusable compute infrastructure'
),
(
    'database-module',
    'git::https://github.com/example/modules.git//database',
    '1.4.0',
    'Encrypted managed database infrastructure'
);

INSERT INTO infrastructure_resources(
    workspace_id,
    resource_address,
    resource_type,
    provider_name,
    provider_version,
    attributes,
    status,
    lifecycle_prevent_destroy
)
SELECT
    w.workspace_id,
    sample.resource_address,
    sample.resource_type,
    'aws',
    '6.0',
    sample.attributes,
    'active',
    sample.prevent_destroy
FROM workspaces w
CROSS JOIN (
    VALUES
    (
        'aws_vpc.main',
        'aws_vpc',
        '{"cidr":"10.0.0.0/16","region":"ap-south-1"}'::JSONB,
        TRUE
    ),
    (
        'aws_subnet.application',
        'aws_subnet',
        '{"cidr":"10.0.1.0/24","availability_zone":"ap-south-1a"}'::JSONB,
        FALSE
    ),
    (
        'aws_instance.application',
        'aws_instance',
        '{"instance_type":"medium","encrypted":true}'::JSONB,
        FALSE
    ),
    (
        'aws_db_instance.primary',
        'aws_db_instance',
        '{"engine":"postgresql","version":"17","encrypted":true}'::JSONB,
        TRUE
    )
) AS sample(
    resource_address,
    resource_type,
    attributes,
    prevent_destroy
)
WHERE w.workspace_name = 'development';

-- Production resources are independent from development state.
INSERT INTO infrastructure_resources(
    workspace_id,
    resource_address,
    resource_type,
    provider_name,
    attributes,
    status,
    lifecycle_prevent_destroy
)
SELECT
    w.workspace_id,
    sample.resource_address,
    sample.resource_type,
    'aws',
    sample.attributes,
    'active',
    sample.prevent_destroy
FROM workspaces w
CROSS JOIN (
    VALUES
    (
        'aws_vpc.main',
        'aws_vpc',
        '{"cidr":"10.20.0.0/16","region":"ap-south-1"}'::JSONB,
        TRUE
    ),
    (
        'aws_db_instance.primary',
        'aws_db_instance',
        '{"engine":"postgresql","version":"17","encrypted":true}'::JSONB,
        TRUE
    )
) AS sample(
    resource_address,
    resource_type,
    attributes,
    prevent_destroy
)
WHERE w.workspace_name = 'production';

-- ============================================================
-- 20. MODULE ATTACHMENT
-- ============================================================

INSERT INTO workspace_modules(
    workspace_id,
    module_id,
    module_alias,
    input_variables
)
SELECT
    w.workspace_id,
    m.module_id,
    'network',
    '{"cidr":"10.0.0.0/16"}'::JSONB
FROM workspaces w
JOIN modules m
    ON m.module_name = 'network-module'
WHERE w.workspace_name = 'development';

INSERT INTO workspace_modules(
    workspace_id,
    module_id,
    module_alias,
    input_variables
)
SELECT
    w.workspace_id,
    m.module_id,
    'compute',
    '{"instance_type":"medium"}'::JSONB
FROM workspaces w
JOIN modules m
    ON m.module_name = 'compute-module'
WHERE w.workspace_name = 'development';

-- ============================================================
-- 21. RESOURCE DEPENDENCIES
-- ============================================================

INSERT INTO resource_dependencies(
    workspace_id,
    dependent_resource_id,
    dependency_resource_id,
    dependency_type
)
SELECT
    dependent.workspace_id,
    dependent.resource_id,
    dependency.resource_id,
    'explicit'
FROM infrastructure_resources dependent
JOIN infrastructure_resources dependency
    ON dependency.workspace_id = dependent.workspace_id
WHERE
    (
        dependent.resource_address = 'aws_subnet.application'
        AND dependency.resource_address = 'aws_vpc.main'
    )
    OR
    (
        dependent.resource_address = 'aws_instance.application'
        AND dependency.resource_address = 'aws_subnet.application'
    )
    OR
    (
        dependent.resource_address = 'aws_db_instance.primary'
        AND dependency.resource_address = 'aws_vpc.main'
    );

-- ============================================================
-- 22. PLAN SAMPLE
-- ============================================================

INSERT INTO infrastructure_plans(
    workspace_id,
    status,
    configuration_hash,
    base_state_version,
    requested_by
)
SELECT
    workspace_id,
    'planned',
    'sha256-development-configuration-v1',
    state_version,
    'platform-engineer'
FROM workspaces
WHERE workspace_name = 'development';

-- Create a mutable resource change.
INSERT INTO plan_changes(
    plan_id,
    resource_id,
    action,
    before_attributes,
    after_attributes,
    reason
)
SELECT
    p.plan_id,
    r.resource_id,
    'update',
    r.attributes,
    r.attributes || '{"instance_type":"large"}'::JSONB,
    'Compute capacity adjustment'
FROM infrastructure_plans p
JOIN workspaces w
    ON w.workspace_id = p.workspace_id
JOIN infrastructure_resources r
    ON r.workspace_id = w.workspace_id
WHERE
    p.configuration_hash = 'sha256-development-configuration-v1'
    AND r.resource_address = 'aws_instance.application';

-- A separate plan demonstrates replacement governance.
INSERT INTO infrastructure_plans(
    workspace_id,
    status,
    configuration_hash,
    base_state_version,
    requested_by
)
SELECT
    workspace_id,
    'planned',
    'sha256-production-replacement-v1',
    state_version,
    'production-engineer'
FROM workspaces
WHERE workspace_name = 'production';

INSERT INTO plan_changes(
    plan_id,
    resource_id,
    action,
    before_attributes,
    after_attributes,
    requires_replacement,
    reason
)
SELECT
    p.plan_id,
    r.resource_id,
    'replace',
    r.attributes,
    r.attributes || '{"engine":"mysql"}'::JSONB,
    TRUE,
    'Database engine migration requires replacement'
FROM infrastructure_plans p
JOIN workspaces w
    ON w.workspace_id = p.workspace_id
JOIN infrastructure_resources r
    ON r.workspace_id = w.workspace_id
WHERE
    p.configuration_hash = 'sha256-production-replacement-v1'
    AND r.resource_address = 'aws_db_instance.primary';

-- ============================================================
-- 23. DRIFT SAMPLE
-- ============================================================

INSERT INTO infrastructure_drift(
    resource_id,
    expected_attributes,
    observed_attributes,
    status
)
SELECT
    resource_id,
    attributes,
    attributes || '{"instance_type":"large"}'::JSONB,
    'detected'
FROM infrastructure_resources
WHERE resource_address = 'aws_instance.application'
  AND workspace_id = (
      SELECT workspace_id
      FROM workspaces
      WHERE workspace_name = 'development'
  );

-- ============================================================
-- 24. PROVISIONER SAMPLE
-- ============================================================

INSERT INTO provisioner_executions(
    resource_id,
    provisioner,
    command_reference,
    status
)
SELECT
    resource_id,
    'local_exec',
    'deployment-validation-script',
    'pending'
FROM infrastructure_resources
WHERE resource_address = 'aws_instance.application'
  AND workspace_id = (
      SELECT workspace_id
      FROM workspaces
      WHERE workspace_name = 'development'
  );

-- ============================================================
-- 25. RETRIEVAL QUERIES
-- ============================================================

-- Complete resource inventory.
SELECT *
FROM workspace_resource_inventory
ORDER BY project_key, workspace_name, resource_address;

-- Dependency relationships.
SELECT *
FROM infrastructure_dependency_report
ORDER BY workspace_id, dependent_resource;

-- Workspace isolation.
SELECT
    w.workspace_name,
    w.environment,
    COUNT(r.resource_id) AS resource_count,
    w.state_version
FROM workspaces w
LEFT JOIN infrastructure_resources r
    ON r.workspace_id = w.workspace_id
GROUP BY
    w.workspace_id,
    w.workspace_name,
    w.environment,
    w.state_version
ORDER BY w.workspace_name;

-- ============================================================
-- 26. VALIDATION QUERIES
-- ============================================================

-- Identify resources with incomplete encryption configuration.
SELECT
    resource_address,
    attributes
FROM infrastructure_resources
WHERE resource_type IN ('aws_db_instance', 'aws_instance')
  AND COALESCE(
      (attributes ->> 'encrypted')::BOOLEAN,
      FALSE
  ) = FALSE;

-- Detect cross-environment production resource anomalies.
SELECT
    p.project_key,
    w.workspace_name,
    r.resource_address,
    r.status
FROM infrastructure_resources r
JOIN workspaces w
    ON w.workspace_id = r.workspace_id
JOIN projects p
    ON p.project_id = w.project_id
WHERE w.environment = 'production'
  AND r.status <> 'active';

-- Detect dependency cycles using recursive traversal.
WITH RECURSIVE dependency_walk AS (
    SELECT
        dependent_resource_id AS start_id,
        dependency_resource_id AS current_id,
        ARRAY[
            dependent_resource_id,
            dependency_resource_id
        ] AS visited,
        dependent_resource_id = dependency_resource_id AS cycle
    FROM resource_dependencies

    UNION ALL

    SELECT
        walk.start_id,
        edge.dependency_resource_id,
        walk.visited || edge.dependency_resource_id,
        edge.dependency_resource_id = ANY(walk.visited)
    FROM dependency_walk walk
    JOIN resource_dependencies edge
        ON edge.dependent_resource_id = walk.current_id
    WHERE NOT walk.cycle
      AND cardinality(walk.visited) < 100
)
SELECT DISTINCT start_id, current_id, cycle
FROM dependency_walk
WHERE cycle;

-- ============================================================
-- 27. ELIGIBILITY EVALUATION
-- ============================================================

SELECT
    p.plan_id,
    w.workspace_name,
    eligibility.eligible,
    eligibility.reason
FROM infrastructure_plans p
JOIN workspaces w
    ON w.workspace_id = p.workspace_id
CROSS JOIN LATERAL
    evaluate_plan_eligibility(p.plan_id) eligibility
ORDER BY p.plan_id;

-- ============================================================
-- 28. AGGREGATION AND REPORTING
-- ============================================================

SELECT *
FROM plan_change_summary
ORDER BY plan_id;

SELECT
    resource_type,
    status,
    COUNT(*) AS resource_count
FROM infrastructure_resources
GROUP BY resource_type, status
ORDER BY resource_type, status;

SELECT
    status,
    COUNT(*) AS drift_count
FROM infrastructure_drift
GROUP BY status
ORDER BY status;

SELECT
    provisioner,
    status,
    COUNT(*) AS execution_count
FROM provisioner_executions
GROUP BY provisioner, status
ORDER BY provisioner, status;

-- ============================================================
-- 29. WORKSPACE LOCK TRANSACTION
-- ============================================================

DO $$
DECLARE
    development_workspace BIGINT;
BEGIN
    SELECT workspace_id
    INTO development_workspace
    FROM workspaces
    WHERE workspace_name = 'development';

    PERFORM lock_workspace(
        development_workspace,
        'deployment-controller'
    );

    PERFORM unlock_workspace(
        development_workspace,
        'deployment-controller'
    );
END;
$$;

-- ============================================================
-- 30. ELIGIBLE PLAN APPLICATION
-- ============================================================

DO $$
DECLARE
    eligible_plan BIGINT;
    eligibility RECORD;
BEGIN
    SELECT p.plan_id
    INTO eligible_plan
    FROM infrastructure_plans p
    JOIN workspaces w
        ON w.workspace_id = p.workspace_id
    WHERE w.workspace_name = 'development'
      AND p.configuration_hash =
          'sha256-development-configuration-v1';

    SELECT *
    INTO eligibility
    FROM evaluate_plan_eligibility(eligible_plan);

    IF eligibility.eligible THEN
        CALL apply_infrastructure_plan(
            eligible_plan,
            'deployment-controller'
        );
    ELSE
        RAISE NOTICE
            'Plan rejected: %',
            eligibility.reason;
    END IF;
END;
$$;

-- ============================================================
-- 31. FAILURE CASE: PROTECTED RESOURCE REPLACEMENT
-- ============================================================

-- This query demonstrates why the production plan is ineligible.
SELECT
    p.plan_id,
    eligibility.eligible,
    eligibility.reason
FROM infrastructure_plans p
CROSS JOIN LATERAL
    evaluate_plan_eligibility(p.plan_id) eligibility
WHERE p.configuration_hash =
    'sha256-production-replacement-v1';

-- ============================================================
-- 32. FINAL AUDIT REPORT
-- ============================================================

SELECT
    audit_id,
    actor,
    operation,
    entity_type,
    entity_id,
    details,
    occurred_at
FROM infrastructure_audit
ORDER BY occurred_at DESC;

COMMIT;
