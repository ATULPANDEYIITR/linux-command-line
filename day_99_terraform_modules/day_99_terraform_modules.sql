-- ============================================================
-- TERRAFORM MODULES: RELATIONAL INFRASTRUCTURE REGISTRY
-- PostgreSQL 14+
-- ============================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS terraform_lab;

SET search_path TO terraform_lab, public;

-- ------------------------------------------------------------
-- ENUM TYPES
-- ------------------------------------------------------------

CREATE TYPE module_status AS ENUM (
    'draft',
    'published',
    'deprecated',
    'archived'
);

CREATE TYPE input_type AS ENUM (
    'string',
    'integer',
    'number',
    'boolean',
    'list',
    'map'
);

CREATE TYPE deployment_status AS ENUM (
    'planned',
    'approved',
    'applying',
    'completed',
    'failed',
    'rejected'
);

CREATE TYPE resource_action AS ENUM (
    'create',
    'update',
    'replace',
    'delete',
    'no_change'
);

-- ------------------------------------------------------------
-- MODULE DEFINITIONS
-- A logical module can have multiple immutable versions.
-- ------------------------------------------------------------

CREATE TABLE modules (
    module_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    module_name VARCHAR(100) NOT NULL UNIQUE,
    description TEXT NOT NULL,
    owner VARCHAR(100) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_module_name CHECK (
        module_name ~ '^[a-zA-Z][a-zA-Z0-9_-]{0,99}$'
    )
);

CREATE TABLE module_versions (
    module_version_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    module_id BIGINT NOT NULL
        REFERENCES modules(module_id),
    version_major INTEGER NOT NULL CHECK (version_major >= 0),
    version_minor INTEGER NOT NULL CHECK (version_minor >= 0),
    version_patch INTEGER NOT NULL CHECK (version_patch >= 0),
    status module_status NOT NULL DEFAULT 'draft',
    source_path TEXT NOT NULL,
    documentation TEXT NOT NULL DEFAULT '',
    checksum CHAR(64),
    published_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT unique_module_version UNIQUE (
        module_id,
        version_major,
        version_minor,
        version_patch
    ),

    CONSTRAINT valid_checksum CHECK (
        checksum IS NULL OR checksum ~ '^[0-9a-f]{64}$'
    ),

    CONSTRAINT publication_timestamp CHECK (
        status <> 'published' OR published_at IS NOT NULL
    )
);

CREATE INDEX idx_module_versions_status
    ON module_versions(status, module_id);

CREATE INDEX idx_module_versions_semver
    ON module_versions(
        module_id,
        version_major DESC,
        version_minor DESC,
        version_patch DESC
    );

-- ------------------------------------------------------------
-- MODULE INPUT DEFINITIONS
-- ------------------------------------------------------------

CREATE TABLE module_inputs (
    input_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    module_version_id BIGINT NOT NULL
        REFERENCES module_versions(module_version_id)
        ON DELETE CASCADE,
    input_name VARCHAR(100) NOT NULL,
    data_type input_type NOT NULL,
    required BOOLEAN NOT NULL DEFAULT TRUE,
    default_value JSONB,
    validation_rules JSONB NOT NULL DEFAULT '{}'::jsonb,
    sensitive BOOLEAN NOT NULL DEFAULT FALSE,
    description TEXT NOT NULL DEFAULT '',

    UNIQUE(module_version_id, input_name),

    CHECK (
        input_name ~ '^[a-zA-Z][a-zA-Z0-9_]*$'
    ),

    CHECK (
        required = FALSE OR default_value IS NULL
    )
);

CREATE INDEX idx_module_inputs_version
    ON module_inputs(module_version_id);

-- ------------------------------------------------------------
-- MODULE OUTPUT DEFINITIONS
-- ------------------------------------------------------------

CREATE TABLE module_outputs (
    output_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    module_version_id BIGINT NOT NULL
        REFERENCES module_versions(module_version_id)
        ON DELETE CASCADE,
    output_name VARCHAR(100) NOT NULL,
    description TEXT NOT NULL,
    sensitive BOOLEAN NOT NULL DEFAULT FALSE,
    UNIQUE(module_version_id, output_name)
);

-- ------------------------------------------------------------
-- MODULE DEPENDENCIES
-- A dependency points to another module version.
-- ------------------------------------------------------------

CREATE TABLE module_dependencies (
    dependency_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    module_version_id BIGINT NOT NULL
        REFERENCES module_versions(module_version_id)
        ON DELETE CASCADE,
    depends_on_version_id BIGINT NOT NULL
        REFERENCES module_versions(module_version_id),
    version_constraint VARCHAR(50) NOT NULL,
    UNIQUE(module_version_id, depends_on_version_id),

    CHECK(module_version_id <> depends_on_version_id)
);

CREATE INDEX idx_dependencies_parent
    ON module_dependencies(module_version_id);

CREATE INDEX idx_dependencies_child
    ON module_dependencies(depends_on_version_id);

-- ------------------------------------------------------------
-- REPOSITORIES AND BRANCHES
-- ------------------------------------------------------------

CREATE TABLE repositories (
    repository_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    repository_name VARCHAR(150) NOT NULL UNIQUE,
    provider VARCHAR(50) NOT NULL,
    owner VARCHAR(100) NOT NULL,
    default_branch VARCHAR(100) NOT NULL DEFAULT 'main',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE branches (
    branch_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    repository_id BIGINT NOT NULL
        REFERENCES repositories(repository_id)
        ON DELETE CASCADE,
    branch_name VARCHAR(150) NOT NULL,
    protected BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE(repository_id, branch_name)
);

-- ------------------------------------------------------------
-- INFRASTRUCTURE ENVIRONMENTS
-- ------------------------------------------------------------

CREATE TABLE environments (
    environment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    environment_name VARCHAR(50) NOT NULL UNIQUE,
    description TEXT NOT NULL DEFAULT '',
    requires_approval BOOLEAN NOT NULL DEFAULT TRUE,
    maximum_changes INTEGER NOT NULL DEFAULT 100
        CHECK(maximum_changes > 0),
    allow_deletions BOOLEAN NOT NULL DEFAULT FALSE,

    CHECK (
        environment_name IN (
            'development',
            'staging',
            'production'
        )
    )
);

-- ------------------------------------------------------------
-- MODULE INSTANCES
-- Instances represent module composition in a root project.
-- ------------------------------------------------------------

CREATE TABLE module_instances (
    instance_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    repository_id BIGINT NOT NULL
        REFERENCES repositories(repository_id),
    branch_id BIGINT NOT NULL
        REFERENCES branches(branch_id),
    module_version_id BIGINT NOT NULL
        REFERENCES module_versions(module_version_id),
    instance_name VARCHAR(100) NOT NULL,
    environment_id BIGINT NOT NULL
        REFERENCES environments(environment_id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(repository_id, branch_id, instance_name),

    CHECK (
        instance_name ~ '^[a-zA-Z][a-zA-Z0-9_-]{0,99}$'
    )
);

CREATE INDEX idx_instances_repository
    ON module_instances(repository_id, branch_id);

CREATE INDEX idx_instances_module
    ON module_instances(module_version_id);

-- ------------------------------------------------------------
-- MODULE INSTANCE INPUT VALUES
-- Sensitive values should be stored through an external
-- secrets manager rather than as plaintext database values.
-- ------------------------------------------------------------

CREATE TABLE instance_inputs (
    instance_input_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    instance_id BIGINT NOT NULL
        REFERENCES module_instances(instance_id)
        ON DELETE CASCADE,
    input_id BIGINT NOT NULL
        REFERENCES module_inputs(input_id),
    input_value JSONB,
    secret_reference TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(instance_id, input_id),

    CHECK (
        input_value IS NULL OR secret_reference IS NULL
    )
);

CREATE INDEX idx_instance_inputs_instance
    ON instance_inputs(instance_id);

-- ------------------------------------------------------------
-- DEPLOYMENT RECORDS
-- ------------------------------------------------------------

CREATE TABLE deployments (
    deployment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    repository_id BIGINT NOT NULL
        REFERENCES repositories(repository_id),
    branch_id BIGINT NOT NULL
        REFERENCES branches(branch_id),
    environment_id BIGINT NOT NULL
        REFERENCES environments(environment_id),
    deployment_status deployment_status NOT NULL DEFAULT 'planned',
    requested_by VARCHAR(100) NOT NULL,
    approved_by VARCHAR(100),
    approval_timestamp TIMESTAMPTZ,
    started_at TIMESTAMPTZ,
    completed_at TIMESTAMPTZ,
    error_message TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (
        approved_by IS NOT NULL OR
        approval_timestamp IS NULL
    ),

    CHECK (
        deployment_status <> 'completed' OR
        completed_at IS NOT NULL
    )
);

CREATE INDEX idx_deployments_repository
    ON deployments(repository_id, created_at DESC);

CREATE INDEX idx_deployments_status
    ON deployments(deployment_status, created_at DESC);

-- ------------------------------------------------------------
-- RESOURCE CHANGE RECORDS
-- ------------------------------------------------------------

CREATE TABLE resource_changes (
    change_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id)
        ON DELETE CASCADE,
    instance_id BIGINT
        REFERENCES module_instances(instance_id),
    resource_address TEXT NOT NULL,
    resource_type VARCHAR(150) NOT NULL,
    action resource_action NOT NULL,
    before_state JSONB,
    after_state JSONB,
    reason TEXT NOT NULL,

    UNIQUE(deployment_id, resource_address)
);

CREATE INDEX idx_resource_changes_deployment
    ON resource_changes(deployment_id, action);

-- ------------------------------------------------------------
-- VALIDATE INPUT TYPE AND ALLOWED VALUES
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION validate_module_input(
    p_type input_type,
    p_value JSONB,
    p_rules JSONB
)
RETURNS BOOLEAN
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    allowed JSONB;
BEGIN
    IF p_value IS NULL THEN
        RETURN FALSE;
    END IF;

    CASE p_type
        WHEN 'string' THEN
            IF jsonb_typeof(p_value) <> 'string' THEN
                RETURN FALSE;
            END IF;

        WHEN 'integer' THEN
            IF jsonb_typeof(p_value) <> 'number' THEN
                RETURN FALSE;
            END IF;

            IF (p_value::text)::numeric <>
               trunc((p_value::text)::numeric) THEN
                RETURN FALSE;
            END IF;

        WHEN 'number' THEN
            IF jsonb_typeof(p_value) <> 'number' THEN
                RETURN FALSE;
            END IF;

        WHEN 'boolean' THEN
            IF jsonb_typeof(p_value) <> 'boolean' THEN
                RETURN FALSE;
            END IF;

        WHEN 'list' THEN
            IF jsonb_typeof(p_value) <> 'array' THEN
                RETURN FALSE;
            END IF;

        WHEN 'map' THEN
            IF jsonb_typeof(p_value) <> 'object' THEN
                RETURN FALSE;
            END IF;
    END CASE;

    IF p_type = 'string' AND
       trim(both '"' from p_value::text) = '' THEN
        RETURN FALSE;
    END IF;

    allowed := p_rules -> 'allowed_values';

    IF allowed IS NOT NULL AND
       jsonb_typeof(allowed) = 'array' THEN

        IF NOT allowed @> jsonb_build_array(p_value) THEN
            RETURN FALSE;
        END IF;
    END IF;

    RETURN TRUE;
END;
$$;

-- ------------------------------------------------------------
-- VALIDATE ALL INPUTS FOR A MODULE INSTANCE
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION validate_instance_inputs(
    p_instance_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
AS $$
DECLARE
    v_module_version_id BIGINT;
    v_input RECORD;
    v_supplied JSONB;
BEGIN
    SELECT module_version_id
    INTO v_module_version_id
    FROM module_instances
    WHERE instance_id = p_instance_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Module instance % does not exist',
            p_instance_id;
    END IF;

    FOR v_input IN
        SELECT *
        FROM module_inputs
        WHERE module_version_id = v_module_version_id
    LOOP
        SELECT input_value
        INTO v_supplied
        FROM instance_inputs
        WHERE instance_id = p_instance_id
          AND input_id = v_input.input_id;

        IF NOT FOUND THEN
            IF v_input.required AND
               v_input.default_value IS NULL THEN
                RAISE EXCEPTION
                    'Required input % is missing',
                    v_input.input_name;
            END IF;

            CONTINUE;
        END IF;

        IF v_input.sensitive THEN
            IF NOT EXISTS (
                SELECT 1
                FROM instance_inputs
                WHERE instance_id = p_instance_id
                  AND input_id = v_input.input_id
                  AND secret_reference IS NOT NULL
                  AND input_value IS NULL
            ) THEN
                RAISE EXCEPTION
                    'Sensitive input % must use a secret reference',
                    v_input.input_name;
            END IF;

            CONTINUE;
        END IF;

        IF NOT validate_module_input(
            v_input.data_type,
            v_supplied,
            v_input.validation_rules
        ) THEN
            RAISE EXCEPTION
                'Invalid value for input %',
                v_input.input_name;
        END IF;
    END LOOP;

    RETURN TRUE;
END;
$$;

-- ------------------------------------------------------------
-- VALIDATE DEPENDENCY GRAPH
-- Recursive traversal detects cycles.
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION validate_dependency_graph(
    p_module_version_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
AS $$
DECLARE
    has_cycle BOOLEAN;
BEGIN
    WITH RECURSIVE dependency_path(
        current_id,
        path,
        cycle
    ) AS (
        SELECT
            p_module_version_id,
            ARRAY[p_module_version_id],
            FALSE

        UNION ALL

        SELECT
            dependency.depends_on_version_id,
            path.path || dependency.depends_on_version_id,
            dependency.depends_on_version_id = ANY(path.path)
        FROM dependency_path path
        JOIN module_dependencies dependency
          ON dependency.module_version_id = path.current_id
        WHERE NOT path.cycle
    )
    SELECT EXISTS(
        SELECT 1
        FROM dependency_path
        WHERE cycle
    )
    INTO has_cycle;

    IF has_cycle THEN
        RAISE EXCEPTION
            'Circular module dependency detected for version %',
            p_module_version_id;
    END IF;

    RETURN TRUE;
END;
$$;

-- ------------------------------------------------------------
-- PREVENT DIRECT DEPENDENCY CYCLES
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION check_dependency_cycle()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    PERFORM validate_dependency_graph(
        NEW.module_version_id
    );

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_dependency_cycle
AFTER INSERT OR UPDATE ON module_dependencies
FOR EACH ROW
EXECUTE FUNCTION check_dependency_cycle();

-- ------------------------------------------------------------
-- PREVENT MODIFICATION OF PUBLISHED MODULE VERSIONS
-- New changes must be published under a new version.
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION protect_published_module()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    current_status module_status;
BEGIN
    SELECT status
    INTO current_status
    FROM module_versions
    WHERE module_version_id = OLD.module_version_id;

    IF current_status = 'published' THEN
        RAISE EXCEPTION
            'Published module definitions are immutable.';
    END IF;

    RETURN OLD;
END;
$$;

CREATE TRIGGER trg_protect_module_inputs
BEFORE UPDATE OR DELETE ON module_inputs
FOR EACH ROW
EXECUTE FUNCTION protect_published_module();

CREATE TRIGGER trg_protect_module_outputs
BEFORE UPDATE OR DELETE ON module_outputs
FOR EACH ROW
EXECUTE FUNCTION protect_published_module();

CREATE TRIGGER trg_protect_module_dependencies
BEFORE UPDATE OR DELETE ON module_dependencies
FOR EACH ROW
EXECUTE FUNCTION protect_published_module();

-- ------------------------------------------------------------
-- DEPLOYMENT ELIGIBILITY FUNCTION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION check_deployment_eligibility(
    p_deployment_id BIGINT
)
RETURNS TABLE (
    eligible BOOLEAN,
    reason TEXT,
    total_changes BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    deployment_row RECORD;
    change_count BIGINT;
    deletion_count BIGINT;
BEGIN
    SELECT
        d.deployment_status,
        d.approved_by,
        d.approval_timestamp,
        e.requires_approval,
        e.maximum_changes,
        e.allow_deletions
    INTO deployment_row
    FROM deployments d
    JOIN environments e
      ON e.environment_id = d.environment_id
    WHERE d.deployment_id = p_deployment_id;

    IF NOT FOUND THEN
        RETURN QUERY
        SELECT FALSE, 'Deployment does not exist', 0::BIGINT;
        RETURN;
    END IF;

    SELECT
        COUNT(*),
        COUNT(*) FILTER (
            WHERE action = 'delete'
        )
    INTO change_count, deletion_count
    FROM resource_changes
    WHERE deployment_id = p_deployment_id;

    IF deployment_row.deployment_status IN (
        'completed',
        'failed',
        'rejected',
        'applying'
    ) THEN
        RETURN QUERY
        SELECT FALSE, 'Deployment is not in a plannable state',
               change_count;
        RETURN;
    END IF;

    IF deployment_row.requires_approval AND
       deployment_row.approved_by IS NULL THEN
        RETURN QUERY
        SELECT FALSE, 'Required deployment approval is missing',
               change_count;
        RETURN;
    END IF;

    IF change_count > deployment_row.maximum_changes THEN
        RETURN QUERY
        SELECT FALSE, 'Maximum change limit exceeded',
               change_count;
        RETURN;
    END IF;

    IF deletion_count > 0 AND
       NOT deployment_row.allow_deletions THEN
        RETURN QUERY
        SELECT FALSE, 'Resource deletion is prohibited',
               change_count;
        RETURN;
    END IF;

    RETURN QUERY
    SELECT TRUE, 'Deployment is eligible', change_count;
END;
$$;

-- ------------------------------------------------------------
-- DEPLOYMENT APPROVAL PROCEDURE
-- ------------------------------------------------------------

CREATE OR REPLACE PROCEDURE approve_deployment(
    p_deployment_id BIGINT,
    p_approver VARCHAR(100)
)
LANGUAGE plpgsql
AS $$
DECLARE
    current_status deployment_status;
BEGIN
    IF p_approver IS NULL OR trim(p_approver) = '' THEN
        RAISE EXCEPTION 'Approver identity is required';
    END IF;

    SELECT deployment_status
    INTO current_status
    FROM deployments
    WHERE deployment_id = p_deployment_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Deployment does not exist';
    END IF;

    IF current_status <> 'planned' THEN
        RAISE EXCEPTION
            'Only planned deployments can be approved';
    END IF;

    UPDATE deployments
    SET approved_by = p_approver,
        approval_timestamp = NOW(),
        deployment_status = 'approved'
    WHERE deployment_id = p_deployment_id;
END;
$$;

-- ------------------------------------------------------------
-- PROCESS DEPLOYMENT
-- The caller controls the surrounding transaction.
-- ------------------------------------------------------------

CREATE OR REPLACE PROCEDURE process_deployment(
    p_deployment_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    eligibility RECORD;
BEGIN
    SELECT *
    INTO eligibility
    FROM check_deployment_eligibility(p_deployment_id);

    IF NOT eligibility.eligible THEN
        RAISE EXCEPTION
            'Deployment rejected: %',
            eligibility.reason;
    END IF;

    UPDATE deployments
    SET deployment_status = 'applying',
        started_at = NOW()
    WHERE deployment_id = p_deployment_id
      AND deployment_status IN ('planned', 'approved');

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Deployment state changed before processing';
    END IF;

    -- This records the accepted workflow transition.
    -- Actual cloud API execution belongs to a provider worker.
    UPDATE deployments
    SET deployment_status = 'completed',
        completed_at = NOW()
    WHERE deployment_id = p_deployment_id;
END;
$$;

-- ------------------------------------------------------------
-- REPORTING VIEWS
-- ------------------------------------------------------------

CREATE OR REPLACE VIEW module_catalog AS
SELECT
    m.module_name,
    m.owner,
    mv.version_major,
    mv.version_minor,
    mv.version_patch,
    mv.status,
    mv.source_path,
    COUNT(DISTINCT mi.input_id) AS input_count,
    COUNT(DISTINCT mo.output_id) AS output_count
FROM modules m
JOIN module_versions mv
  ON mv.module_id = m.module_id
LEFT JOIN module_inputs mi
  ON mi.module_version_id = mv.module_version_id
LEFT JOIN module_outputs mo
  ON mo.module_version_id = mv.module_version_id
GROUP BY
    m.module_name,
    m.owner,
    mv.module_version_id,
    mv.version_major,
    mv.version_minor,
    mv.version_patch,
    mv.status,
    mv.source_path;

CREATE OR REPLACE VIEW deployment_report AS
SELECT
    d.deployment_id,
    r.repository_name,
    e.environment_name,
    d.deployment_status,
    d.requested_by,
    d.approved_by,
    COUNT(rc.change_id) AS total_changes,
    COUNT(*) FILTER (
        WHERE rc.action = 'create'
    ) AS creates,
    COUNT(*) FILTER (
        WHERE rc.action = 'update'
    ) AS updates,
    COUNT(*) FILTER (
        WHERE rc.action = 'replace'
    ) AS replacements,
    COUNT(*) FILTER (
        WHERE rc.action = 'delete'
    ) AS deletions,
    d.created_at
FROM deployments d
JOIN repositories r
  ON r.repository_id = d.repository_id
JOIN environments e
  ON e.environment_id = d.environment_id
LEFT JOIN resource_changes rc
  ON rc.deployment_id = d.deployment_id
GROUP BY
    d.deployment_id,
    r.repository_name,
    e.environment_name,
    d.deployment_status,
    d.requested_by,
    d.approved_by,
    d.created_at;

-- ------------------------------------------------------------
-- SAMPLE MODULE DEFINITIONS
-- ------------------------------------------------------------

INSERT INTO modules (
    module_name,
    description,
    owner
)
VALUES
(
    'network',
    'Reusable cloud network infrastructure.',
    'platform-engineering'
),
(
    'compute',
    'Reusable virtual machine infrastructure.',
    'platform-engineering'
);

INSERT INTO module_versions (
    module_id,
    version_major,
    version_minor,
    version_patch,
    status,
    source_path,
    documentation,
    checksum,
    published_at
)
SELECT
    module_id,
    1,
    2,
    0,
    'published',
    'modules/network',
    'Creates reusable network infrastructure.',
    repeat('a', 64),
    NOW()
FROM modules
WHERE module_name = 'network';

INSERT INTO module_versions (
    module_id,
    version_major,
    version_minor,
    version_patch,
    status,
    source_path,
    documentation,
    checksum,
    published_at
)
SELECT
    module_id,
    2,
    1,
    0,
    'published',
    'modules/compute',
    'Creates reusable compute infrastructure.',
    repeat('b', 64),
    NOW()
FROM modules
WHERE module_name = 'compute';

INSERT INTO module_inputs (
    module_version_id,
    input_name,
    data_type,
    required,
    validation_rules,
    description
)
SELECT
    mv.module_version_id,
    'cidr',
    'string',
    TRUE,
    '{"pattern": "IPv4 CIDR"}',
    'Network address range'
FROM module_versions mv
JOIN modules m ON m.module_id = mv.module_id
WHERE m.module_name = 'network';

INSERT INTO module_inputs (
    module_version_id,
    input_name,
    data_type,
    required,
    validation_rules,
    description
)
SELECT
    mv.module_version_id,
    'environment',
    'string',
    TRUE,
    '{"allowed_values": ["dev", "staging", "production"]}',
    'Deployment environment'
FROM module_versions mv
JOIN modules m ON m.module_id = mv.module_id
WHERE m.module_name = 'network';

INSERT INTO module_inputs (
    module_version_id,
    input_name,
    data_type,
    required,
    validation_rules,
    description
)
SELECT
    mv.module_version_id,
    'instance_type',
    'string',
    TRUE,
    '{"allowed_values": ["t3.micro", "t3.small", "t3.medium"]}',
    'Compute instance type'
FROM module_versions mv
JOIN modules m ON m.module_id = mv.module_id
WHERE m.module_name = 'compute';

INSERT INTO module_inputs (
    module_version_id,
    input_name,
    data_type,
    required,
    default_value,
    validation_rules,
    description
)
SELECT
    mv.module_version_id,
    'instance_count',
    'integer',
    FALSE,
    '2'::jsonb,
    '{"minimum": 1, "maximum": 20}',
    'Number of compute instances'
FROM module_versions mv
JOIN modules m ON m.module_id = mv.module_id
WHERE m.module_name = 'compute';

INSERT INTO module_outputs (
    module_version_id,
    output_name,
    description,
    sensitive
)
SELECT
    mv.module_version_id,
    'network_id',
    'Network resource identifier',
    FALSE
FROM module_versions mv
JOIN modules m ON m.module_id = mv.module_id
WHERE m.module_name = 'network';

INSERT INTO module_outputs (
    module_version_id,
    output_name,
    description,
    sensitive
)
SELECT
    mv.module_version_id,
    'instance_ids',
    'Compute instance identifiers',
    FALSE
FROM module_versions mv
JOIN modules m ON m.module_id = mv.module_id
WHERE m.module_name = 'compute';

INSERT INTO module_outputs (
    module_version_id,
    output_name,
    description,
    sensitive
)
SELECT
    mv.module_version_id,
    'admin_secret',
    'Administrative secret reference',
    TRUE
FROM module_versions mv
JOIN modules m ON m.module_id = mv.module_id
WHERE m.module_name = 'compute';

-- ------------------------------------------------------------
-- SAMPLE DEPENDENCY
-- ------------------------------------------------------------

INSERT INTO module_dependencies (
    module_version_id,
    depends_on_version_id,
    version_constraint
)
SELECT
    compute.module_version_id,
    network.module_version_id,
    '~> 1.2.0'
FROM module_versions compute
JOIN modules cm ON cm.module_id = compute.module_id
JOIN module_versions network
  ON network.version_major = 1
 AND network.version_minor = 2
JOIN modules nm ON nm.module_id = network.module_id
WHERE cm.module_name = 'compute'
  AND nm.module_name = 'network';

-- ------------------------------------------------------------
-- SAMPLE REPOSITORY
-- ------------------------------------------------------------

INSERT INTO repositories (
    repository_name,
    provider,
    owner
)
VALUES (
    'enterprise-infrastructure',
    'git',
    'platform-engineering'
);

INSERT INTO branches (
    repository_id,
    branch_name,
    protected
)
SELECT
    repository_id,
    'main',
    TRUE
FROM repositories
WHERE repository_name = 'enterprise-infrastructure';

INSERT INTO branches (
    repository_id,
    branch_name,
    protected
)
SELECT
    repository_id,
    'development',
    FALSE
FROM repositories
WHERE repository_name = 'enterprise-infrastructure';

INSERT INTO environments (
    environment_name,
    description,
    requires_approval,
    maximum_changes,
    allow_deletions
)
VALUES
(
    'development',
    'Development infrastructure',
    FALSE,
    100,
    TRUE
),
(
    'staging',
    'Staging infrastructure',
    TRUE,
    50,
    FALSE
),
(
    'production',
    'Production infrastructure',
    TRUE,
    20,
    FALSE
);

-- ------------------------------------------------------------
-- SAMPLE MODULE COMPOSITION
-- ------------------------------------------------------------

INSERT INTO module_instances (
    repository_id,
    branch_id,
    module_version_id,
    instance_name,
    environment_id
)
SELECT
    r.repository_id,
    b.branch_id,
    mv.module_version_id,
    'production_network',
    e.environment_id
FROM repositories r
JOIN branches b
  ON b.repository_id = r.repository_id
JOIN modules m
  ON m.module_name = 'network'
JOIN module_versions mv
  ON mv.module_id = m.module_id
 AND mv.version_major = 1
 AND mv.version_minor = 2
 AND mv.version_patch = 0
JOIN environments e
  ON e.environment_name = 'production'
WHERE r.repository_name = 'enterprise-infrastructure'
  AND b.branch_name = 'main';

INSERT INTO module_instances (
    repository_id,
    branch_id,
    module_version_id,
    instance_name,
    environment_id
)
SELECT
    r.repository_id,
    b.branch_id,
    mv.module_version_id,
    'production_compute',
    e.environment_id
FROM repositories r
JOIN branches b
  ON b.repository_id = r.repository_id
JOIN modules m
  ON m.module_name = 'compute'
JOIN module_versions mv
  ON mv.module_id = m.module_id
 AND mv.version_major = 2
 AND mv.version_minor = 1
 AND mv.version_patch = 0
JOIN environments e
  ON e.environment_name = 'production'
WHERE r.repository_name = 'enterprise-infrastructure'
  AND b.branch_name = 'main';

-- ------------------------------------------------------------
-- SAMPLE INPUT VALUES
-- ------------------------------------------------------------

INSERT INTO instance_inputs (
    instance_id,
    input_id,
    input_value
)
SELECT
    mi.instance_id,
    input.input_id,
    '"10.0.0.0/16"'::jsonb
FROM module_instances mi
JOIN module_inputs input
  ON input.module_version_id = mi.module_version_id
WHERE mi.instance_name = 'production_network'
  AND input.input_name = 'cidr';

INSERT INTO instance_inputs (
    instance_id,
    input_id,
    input_value
)
SELECT
    mi.instance_id,
    input.input_id,
    '"production"'::jsonb
FROM module_instances mi
JOIN module_inputs input
  ON input.module_version_id = mi.module_version_id
WHERE mi.instance_name = 'production_network'
  AND input.input_name = 'environment';

INSERT INTO instance_inputs (
    instance_id,
    input_id,
    input_value
)
SELECT
    mi.instance_id,
    input.input_id,
    '"t3.small"'::jsonb
FROM module_instances mi
JOIN module_inputs input
  ON input.module_version_id = mi.module_version_id
WHERE mi.instance_name = 'production_compute'
  AND input.input_name = 'instance_type';

INSERT INTO instance_inputs (
    instance_id,
    input_id,
    input_value
)
SELECT
    mi.instance_id,
    input.input_id,
    '3'::jsonb
FROM module_instances mi
JOIN module_inputs input
  ON input.module_version_id = mi.module_version_id
WHERE mi.instance_name = 'production_compute'
  AND input.input_name = 'instance_count';

-- ------------------------------------------------------------
-- SAMPLE DEPLOYMENTS
-- ------------------------------------------------------------

INSERT INTO deployments (
    repository_id,
    branch_id,
    environment_id,
    deployment_status,
    requested_by
)
SELECT
    r.repository_id,
    b.branch_id,
    e.environment_id,
    'planned',
    'infrastructure-engineer'
FROM repositories r
JOIN branches b
  ON b.repository_id = r.repository_id
JOIN environments e
  ON e.environment_name = 'production'
WHERE r.repository_name = 'enterprise-infrastructure'
  AND b.branch_name = 'main';

-- ------------------------------------------------------------
-- SAMPLE RESOURCE CHANGES
-- ------------------------------------------------------------

INSERT INTO resource_changes (
    deployment_id,
    instance_id,
    resource_address,
    resource_type,
    action,
    after_state,
    reason
)
SELECT
    d.deployment_id,
    mi.instance_id,
    'production_network.vpc',
    'aws_vpc',
    'create',
    '{"cidr_block": "10.0.0.0/16"}'::jsonb,
    'Initial network creation'
FROM deployments d
JOIN repositories r
  ON r.repository_id = d.repository_id
JOIN module_instances mi
  ON mi.repository_id = d.repository_id
 AND mi.instance_name = 'production_network'
WHERE r.repository_name = 'enterprise-infrastructure';

INSERT INTO resource_changes (
    deployment_id,
    instance_id,
    resource_address,
    resource_type,
    action,
    after_state,
    reason
)
SELECT
    d.deployment_id,
    mi.instance_id,
    'production_compute.server',
    'aws_instance',
    'create',
    '{"instance_type": "t3.small", "count": 3}'::jsonb,
    'Initial compute creation'
FROM deployments d
JOIN repositories r
  ON r.repository_id = d.repository_id
JOIN module_instances mi
  ON mi.repository_id = d.repository_id
 AND mi.instance_name = 'production_compute'
WHERE r.repository_name = 'enterprise-infrastructure';

-- ------------------------------------------------------------
-- TRANSACTIONAL APPROVAL AND PROCESSING
-- ------------------------------------------------------------

DO $$
DECLARE
    deployment_key BIGINT;
BEGIN
    SELECT deployment_id
    INTO deployment_key
    FROM deployments
    WHERE deployment_status = 'planned'
    ORDER BY deployment_id
    LIMIT 1;

    IF deployment_key IS NOT NULL THEN
        CALL approve_deployment(
            deployment_key,
            'platform-manager'
        );

        CALL process_deployment(deployment_key);
    END IF;
END;
$$;

-- ------------------------------------------------------------
-- QUERY 1: MODULE CATALOG
-- ------------------------------------------------------------

SELECT *
FROM module_catalog
ORDER BY module_name, version_major DESC,
         version_minor DESC, version_patch DESC;

-- ------------------------------------------------------------
-- QUERY 2: DEPENDENCY RELATIONSHIPS
-- ------------------------------------------------------------

SELECT
    parent.module_name AS parent_module,
    parent_version.version_major || '.' ||
    parent_version.version_minor || '.' ||
    parent_version.version_patch AS parent_version,
    child.module_name AS dependency_module,
    child_version.version_major || '.' ||
    child_version.version_minor || '.' ||
    child_version.version_patch AS dependency_version,
    dependency.version_constraint
FROM module_dependencies dependency
JOIN module_versions parent_version
  ON parent_version.module_version_id =
     dependency.module_version_id
JOIN modules parent
  ON parent.module_id = parent_version.module_id
JOIN module_versions child_version
  ON child_version.module_version_id =
     dependency.depends_on_version_id
JOIN modules child
  ON child.module_id = child_version.module_id;

-- ------------------------------------------------------------
-- QUERY 3: VALIDATE ALL MODULE INSTANCES
-- ------------------------------------------------------------

SELECT
    instance_id,
    instance_name,
    validate_instance_inputs(instance_id) AS inputs_valid
FROM module_instances;

-- ------------------------------------------------------------
-- QUERY 4: DEPLOYMENT ELIGIBILITY
-- ------------------------------------------------------------

SELECT
    d.deployment_id,
    eligibility.eligible,
    eligibility.reason,
    eligibility.total_changes
FROM deployments d
CROSS JOIN LATERAL check_deployment_eligibility(
    d.deployment_id
) eligibility;

-- ------------------------------------------------------------
-- QUERY 5: DEPLOYMENT AGGREGATION
-- ------------------------------------------------------------

SELECT
    environment_name,
    deployment_status,
    COUNT(*) AS deployments,
    SUM(total_changes) AS total_resource_changes
FROM deployment_report
GROUP BY environment_name, deployment_status
ORDER BY environment_name, deployment_status;

-- ------------------------------------------------------------
-- QUERY 6: RESOURCE ACTION DISTRIBUTION
-- ------------------------------------------------------------

SELECT
    action,
    COUNT(*) AS resource_count
FROM resource_changes
GROUP BY action
ORDER BY action;

-- ------------------------------------------------------------
-- QUERY 7: MODULE REUSE
-- ------------------------------------------------------------

SELECT
    m.module_name,
    mv.version_major,
    mv.version_minor,
    mv.version_patch,
    COUNT(mi.instance_id) AS instance_count,
    COUNT(DISTINCT mi.repository_id) AS repository_count
FROM modules m
JOIN module_versions mv
  ON mv.module_id = m.module_id
LEFT JOIN module_instances mi
  ON mi.module_version_id = mv.module_version_id
GROUP BY
    m.module_name,
    mv.module_version_id,
    mv.version_major,
    mv.version_minor,
    mv.version_patch
ORDER BY instance_count DESC, m.module_name;

-- ------------------------------------------------------------
-- QUERY 8: SENSITIVE OUTPUT INVENTORY
-- Only metadata is reported, never secret values.
-- ------------------------------------------------------------

SELECT
    m.module_name,
    mv.version_major,
    mv.version_minor,
    mv.version_patch,
    output.output_name,
    output.description
FROM module_outputs output
JOIN module_versions mv
  ON mv.module_version_id = output.module_version_id
JOIN modules m
  ON m.module_id = mv.module_id
WHERE output.sensitive = TRUE;

COMMIT;
