/*
 * Infrastructure Automation Management System
 *
 * PostgreSQL 14+
 *
 * Manages:
 * 1. Infrastructure repositories.
 * 2. Terraform validation and provisioning stages.
 * 3. Ansible configuration stages.
 * 4. Git repository inspection.
 * 5. Pipeline execution history.
 * 6. Individual step results.
 * 7. Failure tracking and execution summaries.
 *
 * This database records and manages automation workflows.
 * It does not execute external infrastructure commands.
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS infrastructure;

SET search_path TO infrastructure, public;


/* =========================================================
   1. ENUM TYPES
   ========================================================= */

CREATE TYPE pipeline_status AS ENUM (
    'PENDING',
    'RUNNING',
    'PASSED',
    'FAILED',
    'CANCELLED'
);

CREATE TYPE component_type AS ENUM (
    'GIT',
    'TERRAFORM',
    'ANSIBLE'
);

CREATE TYPE step_status AS ENUM (
    'PENDING',
    'RUNNING',
    'PASSED',
    'FAILED',
    'SKIPPED'
);


/* =========================================================
   2. REPOSITORY REGISTRY
   ========================================================= */

CREATE TABLE IF NOT EXISTS infrastructure_repositories (
    repository_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    repository_name VARCHAR(150) NOT NULL,

    repository_path TEXT NOT NULL,

    git_remote_url TEXT,

    default_branch VARCHAR(255)
        NOT NULL DEFAULT 'main',

    terraform_directory TEXT
        NOT NULL DEFAULT 'terraform',

    ansible_directory TEXT
        NOT NULL DEFAULT 'ansible',

    ansible_playbook TEXT
        NOT NULL DEFAULT 'site.yml',

    ansible_inventory TEXT
        NOT NULL DEFAULT 'inventory.ini',

    is_active BOOLEAN
        NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ
        NOT NULL DEFAULT CURRENT_TIMESTAMP,

    updated_at TIMESTAMPTZ
        NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT repository_name_not_empty
        CHECK (length(trim(repository_name)) > 0),

    CONSTRAINT repository_path_not_empty
        CHECK (length(trim(repository_path)) > 0),

    CONSTRAINT repository_name_unique
        UNIQUE (repository_name),

    CONSTRAINT valid_relative_directories
        CHECK (
            terraform_directory !~ '(^/|(^|/)\.\.(/|$))'
            AND ansible_directory !~ '(^/|(^|/)\.\.(/|$))'
            AND ansible_playbook !~ '(^/|(^|/)\.\.(/|$))'
            AND ansible_inventory !~ '(^/|(^|/)\.\.(/|$))'
        )
);


/* =========================================================
   3. PIPELINE EXECUTIONS
   ========================================================= */

CREATE TABLE IF NOT EXISTS pipeline_runs (
    run_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    repository_id BIGINT NOT NULL
        REFERENCES infrastructure_repositories(repository_id)
        ON DELETE RESTRICT,

    status pipeline_status
        NOT NULL DEFAULT 'PENDING',

    triggered_by VARCHAR(150) NOT NULL,

    commit_hash VARCHAR(64),

    branch_name VARCHAR(255),

    started_at TIMESTAMPTZ,

    completed_at TIMESTAMPTZ,

    total_steps INTEGER NOT NULL DEFAULT 0,

    passed_steps INTEGER NOT NULL DEFAULT 0,

    failed_steps INTEGER NOT NULL DEFAULT 0,

    error_message TEXT,

    created_at TIMESTAMPTZ
        NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_step_counts
        CHECK (
            total_steps >= 0
            AND passed_steps >= 0
            AND failed_steps >= 0
            AND passed_steps + failed_steps <= total_steps
        ),

    CONSTRAINT valid_commit_hash
        CHECK (
            commit_hash IS NULL
            OR commit_hash ~ '^[0-9a-fA-F]{7,64}$'
        ),

    CONSTRAINT valid_completion_time
        CHECK (
            completed_at IS NULL
            OR started_at IS NULL
            OR completed_at >= started_at
        )
);


/* =========================================================
   4. PIPELINE STEP DEFINITIONS
   ========================================================= */

CREATE TABLE IF NOT EXISTS pipeline_step_definitions (
    step_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    component component_type NOT NULL,

    step_name VARCHAR(150) NOT NULL,

    step_order INTEGER NOT NULL,

    description TEXT NOT NULL,

    is_enabled BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ
        NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT unique_component_step
        UNIQUE (component, step_name),

    CONSTRAINT unique_step_order
        UNIQUE (component, step_order),

    CONSTRAINT positive_step_order
        CHECK (step_order > 0)
);


/* =========================================================
   5. PIPELINE STEP EXECUTION HISTORY
   ========================================================= */

CREATE TABLE IF NOT EXISTS pipeline_step_runs (
    step_run_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    run_id BIGINT NOT NULL
        REFERENCES pipeline_runs(run_id)
        ON DELETE CASCADE,

    step_id BIGINT NOT NULL
        REFERENCES pipeline_step_definitions(step_id)
        ON DELETE RESTRICT,

    status step_status
        NOT NULL DEFAULT 'PENDING',

    command_name VARCHAR(255) NOT NULL,

    exit_code INTEGER,

    output_summary TEXT,

    error_details TEXT,

    started_at TIMESTAMPTZ,

    completed_at TIMESTAMPTZ,

    created_at TIMESTAMPTZ
        NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT unique_run_step
        UNIQUE (run_id, step_id),

    CONSTRAINT valid_step_completion
        CHECK (
            completed_at IS NULL
            OR started_at IS NULL
            OR completed_at >= started_at
        ),

    CONSTRAINT valid_step_exit_code
        CHECK (
            status <> 'PASSED'
            OR exit_code = 0
        )
);


/* =========================================================
   6. AUDIT LOG
   ========================================================= */

CREATE TABLE IF NOT EXISTS infrastructure_audit_log (
    audit_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    run_id BIGINT
        REFERENCES pipeline_runs(run_id)
        ON DELETE SET NULL,

    event_type VARCHAR(100) NOT NULL,

    event_description TEXT NOT NULL,

    actor VARCHAR(150) NOT NULL,

    event_timestamp TIMESTAMPTZ
        NOT NULL DEFAULT CURRENT_TIMESTAMP
);


/* =========================================================
   7. INDEXES
   ========================================================= */

CREATE INDEX IF NOT EXISTS idx_pipeline_runs_repository
    ON pipeline_runs(repository_id);

CREATE INDEX IF NOT EXISTS idx_pipeline_runs_status
    ON pipeline_runs(status);

CREATE INDEX IF NOT EXISTS idx_pipeline_runs_created
    ON pipeline_runs(created_at DESC);

CREATE INDEX IF NOT EXISTS idx_step_runs_execution
    ON pipeline_step_runs(run_id, status);

CREATE INDEX IF NOT EXISTS idx_audit_run_timestamp
    ON infrastructure_audit_log(run_id, event_timestamp DESC);


/* =========================================================
   8. AUDIT TRIGGER
   ========================================================= */

CREATE OR REPLACE FUNCTION update_repository_timestamp()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at := CURRENT_TIMESTAMP;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE TRIGGER repository_updated_at
BEFORE UPDATE ON infrastructure_repositories
FOR EACH ROW
EXECUTE FUNCTION update_repository_timestamp();


/* =========================================================
   9. AUDIT EVENT FUNCTION
   ========================================================= */

CREATE OR REPLACE FUNCTION write_audit_event(
    p_run_id BIGINT,
    p_event_type VARCHAR,
    p_description TEXT,
    p_actor VARCHAR
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    new_audit_id BIGINT;
BEGIN
    IF p_event_type IS NULL OR length(trim(p_event_type)) = 0 THEN
        RAISE EXCEPTION 'Event type is required';
    END IF;

    IF p_actor IS NULL OR length(trim(p_actor)) = 0 THEN
        RAISE EXCEPTION 'Actor is required';
    END IF;

    IF p_description IS NULL OR length(trim(p_description)) = 0 THEN
        RAISE EXCEPTION 'Description is required';
    END IF;

    INSERT INTO infrastructure_audit_log (
        run_id,
        event_type,
        event_description,
        actor
    )
    VALUES (
        p_run_id,
        p_event_type,
        p_description,
        p_actor
    )
    RETURNING audit_id INTO new_audit_id;

    RETURN new_audit_id;
END;
$$;


/* =========================================================
   10. REGISTER A REPOSITORY
   ========================================================= */

CREATE OR REPLACE FUNCTION register_repository(
    p_name VARCHAR,
    p_path TEXT,
    p_remote TEXT,
    p_branch VARCHAR DEFAULT 'main'
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    new_repository_id BIGINT;
BEGIN
    IF p_name IS NULL OR length(trim(p_name)) = 0 THEN
        RAISE EXCEPTION 'Repository name is required';
    END IF;

    IF p_path IS NULL OR length(trim(p_path)) = 0 THEN
        RAISE EXCEPTION 'Repository path is required';
    END IF;

    INSERT INTO infrastructure_repositories (
        repository_name,
        repository_path,
        git_remote_url,
        default_branch
    )
    VALUES (
        p_name,
        p_path,
        p_remote,
        COALESCE(NULLIF(trim(p_branch), ''), 'main')
    )
    RETURNING repository_id INTO new_repository_id;

    RETURN new_repository_id;
END;
$$;


/* =========================================================
   11. START A PIPELINE
   ========================================================= */

CREATE OR REPLACE FUNCTION start_pipeline(
    p_repository_id BIGINT,
    p_actor VARCHAR,
    p_commit_hash VARCHAR DEFAULT NULL,
    p_branch VARCHAR DEFAULT NULL
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    new_run_id BIGINT;
BEGIN
    IF p_actor IS NULL OR length(trim(p_actor)) = 0 THEN
        RAISE EXCEPTION 'Pipeline actor is required';
    END IF;

    PERFORM 1
    FROM infrastructure_repositories
    WHERE repository_id = p_repository_id
      AND is_active = TRUE
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Active repository not found';
    END IF;

    INSERT INTO pipeline_runs (
        repository_id,
        status,
        triggered_by,
        commit_hash,
        branch_name,
        started_at
    )
    VALUES (
        p_repository_id,
        'RUNNING',
        p_actor,
        p_commit_hash,
        p_branch,
        CURRENT_TIMESTAMP
    )
    RETURNING run_id INTO new_run_id;

    PERFORM write_audit_event(
        new_run_id,
        'PIPELINE_STARTED',
        'Infrastructure automation pipeline started.',
        p_actor
    );

    RETURN new_run_id;
END;
$$;


/* =========================================================
   12. REGISTER A PIPELINE STEP
   ========================================================= */

CREATE OR REPLACE FUNCTION register_pipeline_step(
    p_run_id BIGINT,
    p_step_id BIGINT,
    p_command VARCHAR
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    new_step_run_id BIGINT;
BEGIN
    IF p_command IS NULL OR length(trim(p_command)) = 0 THEN
        RAISE EXCEPTION 'Command name is required';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM pipeline_runs
        WHERE run_id = p_run_id
          AND status = 'RUNNING'
    ) THEN
        RAISE EXCEPTION 'Pipeline is not running';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM pipeline_step_definitions
        WHERE step_id = p_step_id
          AND is_enabled = TRUE
    ) THEN
        RAISE EXCEPTION 'Enabled step definition not found';
    END IF;

    INSERT INTO pipeline_step_runs (
        run_id,
        step_id,
        command_name
    )
    VALUES (
        p_run_id,
        p_step_id,
        p_command
    )
    RETURNING step_run_id INTO new_step_run_id;

    UPDATE pipeline_runs
    SET total_steps = total_steps + 1
    WHERE run_id = p_run_id;

    RETURN new_step_run_id;
END;
$$;


/* =========================================================
   13. UPDATE STEP RESULT
   ========================================================= */

CREATE OR REPLACE FUNCTION complete_pipeline_step(
    p_step_run_id BIGINT,
    p_status step_status,
    p_exit_code INTEGER,
    p_output TEXT DEFAULT NULL,
    p_error TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    current_run_id BIGINT;
    current_status step_status;
BEGIN
    IF p_status NOT IN ('PASSED', 'FAILED', 'SKIPPED') THEN
        RAISE EXCEPTION 'Invalid terminal step status';
    END IF;

    SELECT run_id, status
    INTO current_run_id, current_status
    FROM pipeline_step_runs
    WHERE step_run_id = p_step_run_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Step execution not found';
    END IF;

    IF current_status IN ('PASSED', 'FAILED', 'SKIPPED') THEN
        RAISE EXCEPTION 'Step already completed';
    END IF;

    IF p_status = 'PASSED' AND p_exit_code IS DISTINCT FROM 0 THEN
        RAISE EXCEPTION 'Successful step must have exit code zero';
    END IF;

    UPDATE pipeline_step_runs
    SET
        status = p_status,
        exit_code = p_exit_code,
        output_summary = p_output,
        error_details = p_error,
        started_at = COALESCE(started_at, CURRENT_TIMESTAMP),
        completed_at = CURRENT_TIMESTAMP
    WHERE step_run_id = p_step_run_id;

    UPDATE pipeline_runs
    SET
        passed_steps = passed_steps +
            CASE WHEN p_status = 'PASSED' THEN 1 ELSE 0 END,

        failed_steps = failed_steps +
            CASE WHEN p_status = 'FAILED' THEN 1 ELSE 0 END
    WHERE run_id = current_run_id;
END;
$$;


/* =========================================================
   14. FINISH A PIPELINE
   ========================================================= */

CREATE OR REPLACE FUNCTION finish_pipeline(
    p_run_id BIGINT,
    p_actor VARCHAR
)
RETURNS pipeline_status
LANGUAGE plpgsql
AS $$
DECLARE
    final_status pipeline_status;
    unfinished_count INTEGER;
    failure_count INTEGER;
BEGIN
    SELECT COUNT(*)
    INTO unfinished_count
    FROM pipeline_step_runs
    WHERE run_id = p_run_id
      AND status IN ('PENDING', 'RUNNING');

    IF unfinished_count > 0 THEN
        RAISE EXCEPTION
            'Cannot finish pipeline: % unfinished steps',
            unfinished_count;
    END IF;

    SELECT COUNT(*)
    INTO failure_count
    FROM pipeline_step_runs
    WHERE run_id = p_run_id
      AND status = 'FAILED';

    final_status :=
        CASE
            WHEN failure_count > 0 THEN 'FAILED'::pipeline_status
            ELSE 'PASSED'::pipeline_status
        END;

    UPDATE pipeline_runs
    SET
        status = final_status,
        completed_at = CURRENT_TIMESTAMP
    WHERE run_id = p_run_id
      AND status = 'RUNNING';

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Running pipeline not found';
    END IF;

    PERFORM write_audit_event(
        p_run_id,
        'PIPELINE_FINISHED',
        'Pipeline finished with status ' || final_status,
        p_actor
    );

    RETURN final_status;
END;
$$;


/* =========================================================
   15. DEFAULT PIPELINE STEP DEFINITIONS
   ========================================================= */

INSERT INTO pipeline_step_definitions (
    component,
    step_name,
    step_order,
    description
)
VALUES
    ('GIT', 'repository_status', 1,
     'Inspect Git working tree and repository status.'),

    ('TERRAFORM', 'format_check', 1,
     'Validate Terraform formatting.'),

    ('TERRAFORM', 'initialize', 2,
     'Initialize Terraform providers and configuration.'),

    ('TERRAFORM', 'validate', 3,
     'Validate Terraform configuration.'),

    ('TERRAFORM', 'plan', 4,
     'Generate infrastructure execution plan.'),

    ('ANSIBLE', 'syntax_check', 1,
     'Validate Ansible playbook syntax.')

ON CONFLICT (component, step_name) DO NOTHING;


/* =========================================================
   16. PIPELINE MONITORING VIEW
   ========================================================= */

CREATE OR REPLACE VIEW pipeline_execution_summary AS
SELECT
    pr.run_id,
    ir.repository_name,
    pr.triggered_by,
    pr.commit_hash,
    pr.branch_name,
    pr.status,
    pr.total_steps,
    pr.passed_steps,
    pr.failed_steps,
    pr.started_at,
    pr.completed_at,
    CASE
        WHEN pr.completed_at IS NOT NULL
        THEN EXTRACT(
            EPOCH FROM (pr.completed_at - pr.started_at)
        )
        ELSE NULL
    END AS execution_seconds
FROM pipeline_runs pr
JOIN infrastructure_repositories ir
    ON ir.repository_id = pr.repository_id;


/* =========================================================
   17. COMPONENT PERFORMANCE VIEW
   ========================================================= */

CREATE OR REPLACE VIEW component_execution_summary AS
SELECT
    psd.component,
    psd.step_name,
    COUNT(psr.step_run_id) AS total_executions,
    COUNT(*) FILTER (
        WHERE psr.status = 'PASSED'
    ) AS successful_executions,
    COUNT(*) FILTER (
        WHERE psr.status = 'FAILED'
    ) AS failed_executions
FROM pipeline_step_definitions psd
LEFT JOIN pipeline_step_runs psr
    ON psr.step_id = psd.step_id
GROUP BY
    psd.component,
    psd.step_name;


/* =========================================================
   18. EXAMPLE QUERIES
   ========================================================= */

-- Register a repository:
-- SELECT register_repository(
--     'cloud-infrastructure',
--     '/projects/cloud-infrastructure',
--     'https://github.com/example/cloud-infrastructure',
--     'main'
-- );

-- Start a pipeline:
-- SELECT start_pipeline(1, 'automation-user');

-- Inspect recent executions:
-- SELECT *
-- FROM pipeline_execution_summary
-- ORDER BY run_id DESC;

-- Inspect step performance:
-- SELECT *
-- FROM component_execution_summary
-- ORDER BY component, step_name;

COMMIT;
