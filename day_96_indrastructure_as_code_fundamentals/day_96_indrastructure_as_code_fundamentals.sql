-- ============================================================
-- INFRASTRUCTURE AS CODE
-- Declarative Infrastructure Management and Governance
--
-- PostgreSQL 14+
--
-- Capabilities:
-- 1. Infrastructure configuration management
-- 2. Repositories and configuration versions
-- 3. Resources and dependencies
-- 4. Infrastructure plans
-- 5. Deployment approval
-- 6. Automated status checks
-- 7. Infrastructure state
-- 8. Drift detection
-- 9. Security policies
-- 10. Deployment authorization
-- 11. Transactional state updates
-- 12. Audit logging
-- ============================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS iac;

SET search_path TO iac, public;


-- ============================================================
-- 1. ENUMERATIONS
-- ============================================================

CREATE TYPE resource_type AS ENUM (
    'network',
    'firewall',
    'server',
    'database',
    'storage'
);

CREATE TYPE action_type AS ENUM (
    'create',
    'update',
    'delete',
    'no_change'
);

CREATE TYPE deployment_status AS ENUM (
    'pending',
    'validating',
    'planned',
    'approved',
    'applying',
    'succeeded',
    'failed',
    'rejected'
);

CREATE TYPE review_decision AS ENUM (
    'pending',
    'approved',
    'rejected',
    'changes_requested'
);

CREATE TYPE check_status AS ENUM (
    'pending',
    'passed',
    'failed',
    'missing'
);

CREATE TYPE drift_status AS ENUM (
    'missing',
    'modified',
    'unmanaged',
    'compliant'
);


-- ============================================================
-- 2. ORGANIZATIONAL USERS
-- ============================================================

CREATE TABLE iac.users (
    user_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    username VARCHAR(100) NOT NULL UNIQUE,

    email VARCHAR(255) NOT NULL UNIQUE,

    role VARCHAR(30) NOT NULL CHECK (
        role IN (
            'administrator',
            'infrastructure_engineer',
            'security_reviewer',
            'auditor'
        )
    ),

    active BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);


-- ============================================================
-- 3. INFRASTRUCTURE REPOSITORIES
-- ============================================================

CREATE TABLE iac.repositories (
    repository_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    repository_name VARCHAR(150) NOT NULL UNIQUE,

    description TEXT,

    default_branch VARCHAR(100) NOT NULL DEFAULT 'main',

    owner_id BIGINT NOT NULL REFERENCES iac.users(user_id),

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CHECK (repository_name ~ '^[a-zA-Z0-9_-]+$')
);


-- ============================================================
-- 4. CONFIGURATION BRANCHES
-- ============================================================

CREATE TABLE iac.branches (
    branch_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    repository_id BIGINT NOT NULL
        REFERENCES iac.repositories(repository_id)
        ON DELETE CASCADE,

    branch_name VARCHAR(150) NOT NULL,

    protected BOOLEAN NOT NULL DEFAULT FALSE,

    head_commit_id BIGINT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE(repository_id, branch_name)
);


-- ============================================================
-- 5. CONFIGURATION COMMITS
-- ============================================================

CREATE TABLE iac.commits (
    commit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    repository_id BIGINT NOT NULL
        REFERENCES iac.repositories(repository_id)
        ON DELETE CASCADE,

    branch_id BIGINT NOT NULL
        REFERENCES iac.branches(branch_id),

    author_id BIGINT NOT NULL
        REFERENCES iac.users(user_id),

    commit_hash CHAR(64) NOT NULL UNIQUE,

    configuration_hash CHAR(64) NOT NULL,

    message TEXT NOT NULL,

    committed_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE(commit_id, repository_id),

    CHECK (commit_hash ~ '^[0-9a-f]{64}$'),

    CHECK (configuration_hash ~ '^[0-9a-f]{64}$')
);

ALTER TABLE iac.branches
ADD CONSTRAINT fk_branch_head_commit
FOREIGN KEY (head_commit_id)
REFERENCES iac.commits(commit_id)
DEFERRABLE INITIALLY DEFERRED;


-- ============================================================
-- 6. INFRASTRUCTURE CONFIGURATION VERSIONS
-- ============================================================

CREATE TABLE iac.configurations (
    configuration_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    repository_id BIGINT NOT NULL
        REFERENCES iac.repositories(repository_id)
        ON DELETE CASCADE,

    commit_id BIGINT NOT NULL
        REFERENCES iac.commits(commit_id),

    version_number INTEGER NOT NULL CHECK (version_number > 0),

    configuration_document JSONB NOT NULL,

    configuration_hash CHAR(64) NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE(repository_id, version_number),

    CHECK (jsonb_typeof(configuration_document) = 'object'),

    CHECK (configuration_hash ~ '^[0-9a-f]{64}$')
);


-- ============================================================
-- 7. INFRASTRUCTURE RESOURCES
-- ============================================================

CREATE TABLE iac.resources (
    resource_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    configuration_id BIGINT NOT NULL
        REFERENCES iac.configurations(configuration_id)
        ON DELETE CASCADE,

    logical_id VARCHAR(150) NOT NULL,

    resource_type iac.resource_type NOT NULL,

    properties JSONB NOT NULL,

    resource_hash CHAR(64) NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE(configuration_id, logical_id),

    CHECK (jsonb_typeof(properties) = 'object'),

    CHECK (resource_hash ~ '^[0-9a-f]{64}$')
);


-- ============================================================
-- 8. RESOURCE DEPENDENCIES
-- ============================================================

CREATE TABLE iac.resource_dependencies (
    resource_id BIGINT NOT NULL
        REFERENCES iac.resources(resource_id)
        ON DELETE CASCADE,

    depends_on_resource_id BIGINT NOT NULL
        REFERENCES iac.resources(resource_id)
        ON DELETE CASCADE,

    PRIMARY KEY(resource_id, depends_on_resource_id),

    CHECK (resource_id <> depends_on_resource_id)
);

CREATE INDEX idx_resource_dependencies_target
ON iac.resource_dependencies(depends_on_resource_id);


-- ============================================================
-- 9. BRANCH PROTECTION POLICIES
-- ============================================================

CREATE TABLE iac.branch_protection (
    protection_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    branch_id BIGINT NOT NULL UNIQUE
        REFERENCES iac.branches(branch_id)
        ON DELETE CASCADE,

    require_approval BOOLEAN NOT NULL DEFAULT TRUE,

    required_approvals INTEGER NOT NULL DEFAULT 1
        CHECK (required_approvals >= 0),

    require_status_checks BOOLEAN NOT NULL DEFAULT TRUE,

    prohibit_direct_push BOOLEAN NOT NULL DEFAULT TRUE,

    prohibit_force_push BOOLEAN NOT NULL DEFAULT TRUE,

    prohibit_deletion BOOLEAN NOT NULL DEFAULT TRUE,

    require_encryption BOOLEAN NOT NULL DEFAULT TRUE,

    require_plan_review BOOLEAN NOT NULL DEFAULT TRUE,

    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);


-- ============================================================
-- 10. REQUIRED AUTOMATED CHECK DEFINITIONS
-- ============================================================

CREATE TABLE iac.required_checks (
    required_check_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    protection_id BIGINT NOT NULL
        REFERENCES iac.branch_protection(protection_id)
        ON DELETE CASCADE,

    check_name VARCHAR(150) NOT NULL,

    mandatory BOOLEAN NOT NULL DEFAULT TRUE,

    UNIQUE(protection_id, check_name)
);


-- ============================================================
-- 11. DEPLOYMENT RECORDS
-- ============================================================

CREATE TABLE iac.deployments (
    deployment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    repository_id BIGINT NOT NULL
        REFERENCES iac.repositories(repository_id),

    branch_id BIGINT NOT NULL
        REFERENCES iac.branches(branch_id),

    configuration_id BIGINT NOT NULL
        REFERENCES iac.configurations(configuration_id),

    requested_by BIGINT NOT NULL
        REFERENCES iac.users(user_id),

    deployment_status iac.deployment_status NOT NULL DEFAULT 'pending',

    expected_state_revision BIGINT NOT NULL DEFAULT 0
        CHECK (expected_state_revision >= 0),

    configuration_hash CHAR(64) NOT NULL,

    started_at TIMESTAMPTZ,

    completed_at TIMESTAMPTZ,

    error_message TEXT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CHECK (configuration_hash ~ '^[0-9a-f]{64}$'),

    CHECK (
        completed_at IS NULL
        OR started_at IS NULL
        OR completed_at >= started_at
    )
);


-- ============================================================
-- 12. DEPLOYMENT PLAN
-- ============================================================

CREATE TABLE iac.deployment_plan (
    plan_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES iac.deployments(deployment_id)
        ON DELETE CASCADE,

    resource_id BIGINT
        REFERENCES iac.resources(resource_id)
        ON DELETE SET NULL,

    logical_resource_id VARCHAR(150) NOT NULL,

    action iac.action_type NOT NULL,

    previous_properties JSONB,

    desired_properties JSONB,

    approved BOOLEAN NOT NULL DEFAULT FALSE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CHECK (
        action <> 'create'
        OR desired_properties IS NOT NULL
    ),

    CHECK (
        action <> 'update'
        OR (
            previous_properties IS NOT NULL
            AND desired_properties IS NOT NULL
        )
    ),

    CHECK (
        action <> 'delete'
        OR previous_properties IS NOT NULL
    )
);


CREATE INDEX idx_deployment_plan_deployment
ON iac.deployment_plan(deployment_id, action);


-- ============================================================
-- 13. DEPLOYMENT REVIEW DECISIONS
-- ============================================================

CREATE TABLE iac.deployment_reviews (
    review_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES iac.deployments(deployment_id)
        ON DELETE CASCADE,

    reviewer_id BIGINT NOT NULL
        REFERENCES iac.users(user_id),

    decision iac.review_decision NOT NULL DEFAULT 'pending',

    review_comment TEXT,

    reviewed_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE(deployment_id, reviewer_id)
);


CREATE INDEX idx_deployment_reviews_decision
ON iac.deployment_reviews(deployment_id, decision);


-- ============================================================
-- 14. AUTOMATED STATUS CHECK RESULTS
-- ============================================================

CREATE TABLE iac.status_checks (
    check_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES iac.deployments(deployment_id)
        ON DELETE CASCADE,

    check_name VARCHAR(150) NOT NULL,

    status iac.check_status NOT NULL DEFAULT 'pending',

    details JSONB NOT NULL DEFAULT '{}'::JSONB,

    executed_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE(deployment_id, check_name),

    CHECK (jsonb_typeof(details) = 'object')
);


CREATE INDEX idx_status_checks_deployment
ON iac.status_checks(deployment_id, status);


-- ============================================================
-- 15. CURRENT INFRASTRUCTURE STATE
-- ============================================================

CREATE TABLE iac.infrastructure_state (
    state_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    repository_id BIGINT NOT NULL UNIQUE
        REFERENCES iac.repositories(repository_id),

    revision BIGINT NOT NULL DEFAULT 0
        CHECK (revision >= 0),

    last_deployment_id BIGINT
        REFERENCES iac.deployments(deployment_id),

    state_document JSONB NOT NULL DEFAULT '{}'::JSONB,

    state_hash CHAR(64),

    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CHECK (jsonb_typeof(state_document) = 'object'),

    CHECK (
        state_hash IS NULL
        OR state_hash ~ '^[0-9a-f]{64}$'
    )
);


-- ============================================================
-- 16. DRIFT DETECTION RECORDS
-- ============================================================

CREATE TABLE iac.drift_records (
    drift_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    repository_id BIGINT NOT NULL
        REFERENCES iac.repositories(repository_id),

    logical_resource_id VARCHAR(150) NOT NULL,

    status iac.drift_status NOT NULL,

    expected_properties JSONB,

    actual_properties JSONB,

    detected_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    resolved_at TIMESTAMPTZ
);


CREATE INDEX idx_drift_repository_status
ON iac.drift_records(repository_id, status, detected_at DESC);


-- ============================================================
-- 17. AUDIT EVENTS
-- ============================================================

CREATE TABLE iac.audit_events (
    audit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    repository_id BIGINT NOT NULL
        REFERENCES iac.repositories(repository_id),

    deployment_id BIGINT
        REFERENCES iac.deployments(deployment_id),

    actor_id BIGINT
        REFERENCES iac.users(user_id),

    event_type VARCHAR(100) NOT NULL,

    event_details JSONB NOT NULL DEFAULT '{}'::JSONB,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CHECK (jsonb_typeof(event_details) = 'object')
);


CREATE INDEX idx_audit_repository_created
ON iac.audit_events(repository_id, created_at DESC);


-- ============================================================
-- 18. REVIEWER ELIGIBILITY
-- ============================================================

CREATE OR REPLACE FUNCTION iac.is_eligible_reviewer(
    p_reviewer_id BIGINT,
    p_requester_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE SQL
STABLE
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM iac.users reviewer
        WHERE reviewer.user_id = p_reviewer_id
          AND reviewer.active = TRUE
          AND reviewer.user_id <> p_requester_id
          AND reviewer.role IN (
              'administrator',
              'security_reviewer'
          )
    );
$$;


-- ============================================================
-- 19. DEPLOYMENT REVIEW VALIDATION TRIGGER
-- ============================================================

CREATE OR REPLACE FUNCTION iac.validate_deployment_review()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    requester BIGINT;
BEGIN
    SELECT requested_by
    INTO requester
    FROM iac.deployments
    WHERE deployment_id = NEW.deployment_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Deployment does not exist.';
    END IF;

    IF NOT iac.is_eligible_reviewer(
        NEW.reviewer_id,
        requester
    ) THEN
        RAISE EXCEPTION
            'Reviewer is inactive, ineligible, or is the requester.';
    END IF;

    RETURN NEW;
END;
$$;


CREATE TRIGGER trg_validate_deployment_review
BEFORE INSERT OR UPDATE
ON iac.deployment_reviews
FOR EACH ROW
EXECUTE FUNCTION iac.validate_deployment_review();


-- ============================================================
-- 20. IMMUTABLE COMMIT RECORDS
-- ============================================================

CREATE OR REPLACE FUNCTION iac.prevent_commit_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION
        'Committed configuration records cannot be modified or deleted.';
END;
$$;


CREATE TRIGGER trg_immutable_commits
BEFORE UPDATE OR DELETE
ON iac.commits
FOR EACH ROW
EXECUTE FUNCTION iac.prevent_commit_mutation();


-- ============================================================
-- 21. DEPLOYMENT ELIGIBILITY FUNCTION
-- ============================================================

CREATE OR REPLACE FUNCTION iac.check_deployment_eligibility(
    p_deployment_id BIGINT
)
RETURNS TABLE (
    eligible BOOLEAN,
    reason TEXT
)
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    deployment_record iac.deployments%ROWTYPE;
    protection iac.branch_protection%ROWTYPE;

    approval_count INTEGER;
    failed_checks INTEGER;
    missing_checks INTEGER;
    unapproved_plans INTEGER;
    invalid_requester BOOLEAN;
BEGIN

    SELECT *
    INTO deployment_record
    FROM iac.deployments
    WHERE deployment_id = p_deployment_id;

    IF NOT FOUND THEN
        RETURN QUERY
        SELECT FALSE, 'Deployment does not exist.';
        RETURN;
    END IF;

    SELECT *
    INTO protection
    FROM iac.branch_protection
    WHERE branch_id = deployment_record.branch_id
      AND enabled = TRUE;

    IF NOT FOUND THEN
        RETURN QUERY
        SELECT TRUE, 'No active branch protection policy.';
        RETURN;
    END IF;

    SELECT EXISTS (
        SELECT 1
        FROM iac.users
        WHERE user_id = deployment_record.requested_by
          AND active = TRUE
          AND role IN (
              'administrator',
              'infrastructure_engineer'
          )
    )
    INTO invalid_requester;

    IF NOT invalid_requester THEN
        RETURN QUERY
        SELECT FALSE, 'Requester is not authorized.';
        RETURN;
    END IF;

    SELECT COUNT(*)
    INTO approval_count
    FROM iac.deployment_reviews
    WHERE deployment_id = p_deployment_id
      AND decision = 'approved'
      AND iac.is_eligible_reviewer(
          reviewer_id,
          deployment_record.requested_by
      );

    IF protection.require_approval
       AND approval_count < protection.required_approvals THEN

        RETURN QUERY
        SELECT FALSE, 'Required deployment approvals are missing.';
        RETURN;
    END IF;

    SELECT COUNT(*)
    INTO failed_checks
    FROM iac.status_checks
    WHERE deployment_id = p_deployment_id
      AND status IN ('failed', 'missing');

    IF protection.require_status_checks
       AND failed_checks > 0 THEN

        RETURN QUERY
        SELECT FALSE, 'One or more status checks failed.';
        RETURN;
    END IF;

    SELECT COUNT(*)
    INTO missing_checks
    FROM iac.required_checks required
    JOIN iac.branch_protection bp
      ON bp.protection_id = required.protection_id
    LEFT JOIN iac.status_checks actual
      ON actual.deployment_id = p_deployment_id
     AND actual.check_name = required.check_name
    WHERE bp.branch_id = deployment_record.branch_id
      AND required.mandatory = TRUE
      AND actual.check_id IS NULL;

    IF protection.require_status_checks
       AND missing_checks > 0 THEN

        RETURN QUERY
        SELECT FALSE, 'Mandatory status checks are missing.';
        RETURN;
    END IF;

    SELECT COUNT(*)
    INTO unapproved_plans
    FROM iac.deployment_plan
    WHERE deployment_id = p_deployment_id
      AND action <> 'no_change'
      AND approved = FALSE;

    IF protection.require_plan_review
       AND unapproved_plans > 0 THEN

        RETURN QUERY
        SELECT FALSE, 'Infrastructure plan contains unapproved changes.';
        RETURN;
    END IF;

    RETURN QUERY
    SELECT TRUE, 'All deployment conditions satisfied.';

END;
$$;


-- ============================================================
-- 22. CONFIGURATION DEPENDENCY CYCLE DETECTION
-- ============================================================

CREATE OR REPLACE FUNCTION iac.detect_dependency_cycle(
    p_configuration_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE SQL
STABLE
AS $$
    WITH RECURSIVE dependency_path(
        start_id,
        current_id,
        visited,
        has_cycle
    ) AS (
        SELECT
            resource_id,
            resource_id,
            ARRAY[resource_id],
            FALSE
        FROM iac.resources
        WHERE configuration_id = p_configuration_id

        UNION ALL

        SELECT
            path.start_id,
            dependency.depends_on_resource_id,
            path.visited || dependency.depends_on_resource_id,
            dependency.depends_on_resource_id = ANY(path.visited)
        FROM dependency_path path
        JOIN iac.resource_dependencies dependency
          ON dependency.resource_id = path.current_id
        JOIN iac.resources target
          ON target.resource_id = dependency.depends_on_resource_id
         AND target.configuration_id = p_configuration_id
        WHERE NOT path.has_cycle
          AND cardinality(path.visited) <= (
              SELECT COUNT(*)
              FROM iac.resources
              WHERE configuration_id = p_configuration_id
          )
    )
    SELECT COALESCE(bool_or(has_cycle), FALSE)
    FROM dependency_path;
$$;


-- ============================================================
-- 23. DEPLOYMENT PROCESSING PROCEDURE
-- ============================================================

CREATE OR REPLACE PROCEDURE iac.process_deployment(
    p_deployment_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    deployment_record iac.deployments%ROWTYPE;
    eligibility_record RECORD;
    current_revision BIGINT;
    updated_rows INTEGER;
BEGIN

    SELECT *
    INTO deployment_record
    FROM iac.deployments
    WHERE deployment_id = p_deployment_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Deployment not found.';
    END IF;

    IF deployment_record.deployment_status IN (
        'succeeded',
        'failed',
        'rejected'
    ) THEN
        RAISE EXCEPTION
            'Terminal deployment cannot be processed again.';
    END IF;

    UPDATE iac.deployments
    SET deployment_status = 'validating',
        started_at = COALESCE(started_at, CURRENT_TIMESTAMP)
    WHERE deployment_id = p_deployment_id;

    SELECT revision
    INTO current_revision
    FROM iac.infrastructure_state
    WHERE repository_id = deployment_record.repository_id
    FOR UPDATE;

    IF NOT FOUND THEN
        INSERT INTO iac.infrastructure_state (
            repository_id,
            revision
        )
        VALUES (
            deployment_record.repository_id,
            0
        );

        current_revision := 0;
    END IF;

    IF current_revision <> deployment_record.expected_state_revision THEN
        UPDATE iac.deployments
        SET deployment_status = 'rejected',
            completed_at = CURRENT_TIMESTAMP,
            error_message = 'State revision conflict.'
        WHERE deployment_id = p_deployment_id;

        RAISE EXCEPTION 'Infrastructure state revision conflict.';
    END IF;

    IF iac.detect_dependency_cycle(
        deployment_record.configuration_id
    ) THEN
        UPDATE iac.deployments
        SET deployment_status = 'rejected',
            completed_at = CURRENT_TIMESTAMP,
            error_message = 'Infrastructure dependency cycle detected.'
        WHERE deployment_id = p_deployment_id;

        RAISE EXCEPTION 'Infrastructure dependency cycle detected.';
    END IF;

    SELECT *
    INTO eligibility_record
    FROM iac.check_deployment_eligibility(
        p_deployment_id
    );

    IF NOT eligibility_record.eligible THEN
        UPDATE iac.deployments
        SET deployment_status = 'rejected',
            completed_at = CURRENT_TIMESTAMP,
            error_message = eligibility_record.reason
        WHERE deployment_id = p_deployment_id;

        RAISE EXCEPTION
            'Deployment rejected: %',
            eligibility_record.reason;
    END IF;

    UPDATE iac.deployments
    SET deployment_status = 'approved'
    WHERE deployment_id = p_deployment_id;

    UPDATE iac.deployments
    SET deployment_status = 'applying'
    WHERE deployment_id = p_deployment_id;

    -- The database transaction protects the state document.
    -- Actual cloud API execution belongs to the deployment worker.
    UPDATE iac.infrastructure_state
    SET revision = revision + 1,
        last_deployment_id = p_deployment_id,
        state_hash = deployment_record.configuration_hash,
        updated_at = CURRENT_TIMESTAMP
    WHERE repository_id = deployment_record.repository_id
      AND revision = deployment_record.expected_state_revision;

    GET DIAGNOSTICS updated_rows = ROW_COUNT;

    IF updated_rows <> 1 THEN
        RAISE EXCEPTION 'Concurrent infrastructure state modification.';
    END IF;

    UPDATE iac.deployments
    SET deployment_status = 'succeeded',
        completed_at = CURRENT_TIMESTAMP
    WHERE deployment_id = p_deployment_id;

    INSERT INTO iac.audit_events (
        repository_id,
        deployment_id,
        actor_id,
        event_type,
        event_details
    )
    VALUES (
        deployment_record.repository_id,
        p_deployment_id,
        deployment_record.requested_by,
        'DEPLOYMENT_SUCCEEDED',
        jsonb_build_object(
            'configuration_hash',
            deployment_record.configuration_hash,
            'new_revision',
            current_revision + 1
        )
    );

END;
$$;


-- ============================================================
-- 24. REPORTING VIEW
-- ============================================================

CREATE OR REPLACE VIEW iac.deployment_report AS
SELECT
    d.deployment_id,
    r.repository_name,
    b.branch_name,
    u.username AS requested_by,
    d.deployment_status,
    d.configuration_hash,
    d.expected_state_revision,

    COUNT(DISTINCT p.plan_id) AS planned_changes,

    COUNT(DISTINCT p.plan_id)
        FILTER (WHERE p.action = 'create') AS resources_to_create,

    COUNT(DISTINCT p.plan_id)
        FILTER (WHERE p.action = 'update') AS resources_to_update,

    COUNT(DISTINCT p.plan_id)
        FILTER (WHERE p.action = 'delete') AS resources_to_delete,

    COUNT(DISTINCT sr.check_id)
        FILTER (WHERE sr.status = 'passed') AS passed_checks,

    COUNT(DISTINCT sr.check_id)
        FILTER (WHERE sr.status = 'failed') AS failed_checks,

    COUNT(DISTINCT rv.review_id)
        FILTER (WHERE rv.decision = 'approved') AS approvals,

    d.created_at,
    d.completed_at

FROM iac.deployments d

JOIN iac.repositories r
    ON r.repository_id = d.repository_id

JOIN iac.branches b
    ON b.branch_id = d.branch_id

JOIN iac.users u
    ON u.user_id = d.requested_by

LEFT JOIN iac.deployment_plan p
    ON p.deployment_id = d.deployment_id

LEFT JOIN iac.status_checks sr
    ON sr.deployment_id = d.deployment_id

LEFT JOIN iac.deployment_reviews rv
    ON rv.deployment_id = d.deployment_id

GROUP BY
    d.deployment_id,
    r.repository_name,
    b.branch_name,
    u.username;


-- ============================================================
-- 25. SAMPLE ORGANIZATIONAL USERS
-- ============================================================

INSERT INTO iac.users (
    username,
    email,
    role
)
VALUES
(
    'infra_engineer',
    'infra@example.org',
    'infrastructure_engineer'
),
(
    'security_reviewer',
    'security@example.org',
    'security_reviewer'
),
(
    'platform_admin',
    'admin@example.org',
    'administrator'
),
(
    'auditor',
    'audit@example.org',
    'auditor'
);


-- ============================================================
-- 26. SAMPLE REPOSITORY AND BRANCHES
-- ============================================================

INSERT INTO iac.repositories (
    repository_name,
    description,
    owner_id
)
SELECT
    'production-infrastructure',
    'Declarative production infrastructure configuration.',
    user_id
FROM iac.users
WHERE username = 'platform_admin';


INSERT INTO iac.branches (
    repository_id,
    branch_name,
    protected
)
SELECT
    repository_id,
    'main',
    TRUE
FROM iac.repositories
WHERE repository_name = 'production-infrastructure';


INSERT INTO iac.branches (
    repository_id,
    branch_name,
    protected
)
SELECT
    repository_id,
    'feature/network-hardening',
    FALSE
FROM iac.repositories
WHERE repository_name = 'production-infrastructure';


-- ============================================================
-- 27. SAMPLE CONFIGURATION COMMIT
-- ============================================================

INSERT INTO iac.commits (
    repository_id,
    branch_id,
    author_id,
    commit_hash,
    configuration_hash,
    message
)
SELECT
    r.repository_id,
    b.branch_id,
    u.user_id,
    repeat('a', 64),
    repeat('b', 64),
    'Initial declarative infrastructure configuration.'
FROM iac.repositories r
JOIN iac.branches b
    ON b.repository_id = r.repository_id
   AND b.branch_name = 'main'
JOIN iac.users u
    ON u.username = 'platform_admin'
WHERE r.repository_name = 'production-infrastructure';


UPDATE iac.branches
SET head_commit_id = (
    SELECT commit_id
    FROM iac.commits
    WHERE commit_hash = repeat('a', 64)
)
WHERE branch_name = 'main';


-- ============================================================
-- 28. SAMPLE VERSIONED CONFIGURATION
-- ============================================================

INSERT INTO iac.configurations (
    repository_id,
    commit_id,
    version_number,
    configuration_document,
    configuration_hash
)
SELECT
    c.repository_id,
    c.commit_id,
    1,
    '{
        "provider": "generic-cloud",
        "region": "ap-south-1",
        "environment": "production",
        "resources": [
            "network",
            "firewall",
            "application-server",
            "database",
            "storage"
        ]
    }'::JSONB,
    repeat('b', 64)
FROM iac.commits c
WHERE c.commit_hash = repeat('a', 64);


-- ============================================================
-- 29. SAMPLE INFRASTRUCTURE RESOURCES
-- ============================================================

INSERT INTO iac.resources (
    configuration_id,
    logical_id,
    resource_type,
    properties,
    resource_hash
)
SELECT
    configuration_id,
    'production-network',
    'network',
    '{
        "cidr": "10.60.0.0/16",
        "region": "ap-south-1"
    }'::JSONB,
    repeat('1', 64)
FROM iac.configurations
WHERE version_number = 1;


INSERT INTO iac.resources (
    configuration_id,
    logical_id,
    resource_type,
    properties,
    resource_hash
)
SELECT
    configuration_id,
    'production-firewall',
    'firewall',
    '{
        "https_only": true,
        "ssh_restricted": true
    }'::JSONB,
    repeat('2', 64)
FROM iac.configurations
WHERE version_number = 1;


INSERT INTO iac.resources (
    configuration_id,
    logical_id,
    resource_type,
    properties,
    resource_hash
)
SELECT
    configuration_id,
    'application-server',
    'server',
    '{
        "size": "medium",
        "public_ip": false,
        "monitoring": true
    }'::JSONB,
    repeat('3', 64)
FROM iac.configurations
WHERE version_number = 1;


INSERT INTO iac.resources (
    configuration_id,
    logical_id,
    resource_type,
    properties,
    resource_hash
)
SELECT
    configuration_id,
    'application-database',
    'database',
    '{
        "engine": "postgresql",
        "encryption": true,
        "public_access": false
    }'::JSONB,
    repeat('4', 64)
FROM iac.configurations
WHERE version_number = 1;


INSERT INTO iac.resources (
    configuration_id,
    logical_id,
    resource_type,
    properties,
    resource_hash
)
SELECT
    configuration_id,
    'application-storage',
    'storage',
    '{
        "encryption": true,
        "versioning": true,
        "public_access": false
    }'::JSONB,
    repeat('5', 64)
FROM iac.configurations
WHERE version_number = 1;


-- ============================================================
-- 30. RESOURCE DEPENDENCIES
-- ============================================================

INSERT INTO iac.resource_dependencies (
    resource_id,
    depends_on_resource_id
)
SELECT
    child.resource_id,
    parent.resource_id
FROM iac.resources child
JOIN iac.resources parent
    ON parent.configuration_id = child.configuration_id
WHERE
    (
        child.logical_id = 'production-firewall'
        AND parent.logical_id = 'production-network'
    )
    OR
    (
        child.logical_id = 'application-server'
        AND parent.logical_id IN (
            'production-network',
            'production-firewall'
        )
    )
    OR
    (
        child.logical_id = 'application-database'
        AND parent.logical_id = 'production-network'
    );


-- ============================================================
-- 31. BRANCH PROTECTION CONFIGURATION
-- ============================================================

INSERT INTO iac.branch_protection (
    branch_id,
    require_approval,
    required_approvals,
    require_status_checks,
    prohibit_direct_push,
    prohibit_force_push,
    prohibit_deletion,
    require_encryption,
    require_plan_review,
    enabled
)
SELECT
    branch_id,
    TRUE,
    1,
    TRUE,
    TRUE,
    TRUE,
    TRUE,
    TRUE,
    TRUE,
    TRUE
FROM iac.branches
WHERE branch_name = 'main';


INSERT INTO iac.required_checks (
    protection_id,
    check_name,
    mandatory
)
SELECT
    protection_id,
    check_name,
    TRUE
FROM iac.branch_protection
CROSS JOIN (
    VALUES
        ('configuration-validation'),
        ('security-policy'),
        ('dependency-validation'),
        ('infrastructure-plan')
) AS checks(check_name);


-- ============================================================
-- 32. SAMPLE DEPLOYMENT
-- ============================================================

INSERT INTO iac.infrastructure_state (
    repository_id,
    revision,
    state_document
)
SELECT
    repository_id,
    0,
    '{}'::JSONB
FROM iac.repositories
WHERE repository_name = 'production-infrastructure';


INSERT INTO iac.deployments (
    repository_id,
    branch_id,
    configuration_id,
    requested_by,
    deployment_status,
    expected_state_revision,
    configuration_hash
)
SELECT
    r.repository_id,
    b.branch_id,
    c.configuration_id,
    u.user_id,
    'pending',
    0,
    repeat('b', 64)
FROM iac.repositories r
JOIN iac.branches b
    ON b.repository_id = r.repository_id
   AND b.branch_name = 'main'
JOIN iac.configurations c
    ON c.repository_id = r.repository_id
   AND c.version_number = 1
JOIN iac.users u
    ON u.username = 'infra_engineer'
WHERE r.repository_name = 'production-infrastructure';


-- ============================================================
-- 33. SAMPLE INFRASTRUCTURE PLAN
-- ============================================================

INSERT INTO iac.deployment_plan (
    deployment_id,
    resource_id,
    logical_resource_id,
    action,
    desired_properties,
    approved
)
SELECT
    d.deployment_id,
    r.resource_id,
    r.logical_id,
    'create',
    r.properties,
    TRUE
FROM iac.deployments d
JOIN iac.resources r
    ON r.configuration_id = d.configuration_id
WHERE d.expected_state_revision = 0;


-- ============================================================
-- 34. SAMPLE REVIEW APPROVAL
-- ============================================================

INSERT INTO iac.deployment_reviews (
    deployment_id,
    reviewer_id,
    decision,
    review_comment
)
SELECT
    d.deployment_id,
    reviewer.user_id,
    'approved',
    'Configuration and security requirements reviewed.'
FROM iac.deployments d
JOIN iac.users reviewer
    ON reviewer.username = 'security_reviewer';


-- ============================================================
-- 35. SAMPLE AUTOMATED CHECKS
-- ============================================================

INSERT INTO iac.status_checks (
    deployment_id,
    check_name,
    status,
    details
)
SELECT
    d.deployment_id,
    check_name,
    'passed',
    jsonb_build_object(
        'result',
        'Validation successful'
    )
FROM iac.deployments d
CROSS JOIN (
    VALUES
        ('configuration-validation'),
        ('security-policy'),
        ('dependency-validation'),
        ('infrastructure-plan')
) AS checks(check_name);


-- ============================================================
-- 36. SAMPLE DRIFT RECORDS
-- ============================================================

INSERT INTO iac.drift_records (
    repository_id,
    logical_resource_id,
    status,
    expected_properties,
    actual_properties
)
SELECT
    repository_id,
    'application-server',
    'modified',
    '{"size":"medium"}'::JSONB,
    '{"size":"large"}'::JSONB
FROM iac.repositories
WHERE repository_name = 'production-infrastructure';


INSERT INTO iac.drift_records (
    repository_id,
    logical_resource_id,
    status,
    actual_properties
)
SELECT
    repository_id,
    'manually-created-server',
    'unmanaged',
    '{"size":"small"}'::JSONB
FROM iac.repositories
WHERE repository_name = 'production-infrastructure';


-- ============================================================
-- 37. CONFIGURATION RETRIEVAL
-- ============================================================

SELECT
    r.repository_name,
    c.version_number,
    c.configuration_hash,
    c.configuration_document
FROM iac.configurations c
JOIN iac.repositories r
    ON r.repository_id = c.repository_id
ORDER BY c.version_number;


-- ============================================================
-- 38. RESOURCE RETRIEVAL
-- ============================================================

SELECT
    logical_id,
    resource_type,
    properties,
    resource_hash
FROM iac.resources
WHERE configuration_id = (
    SELECT configuration_id
    FROM iac.configurations
    WHERE version_number = 1
)
ORDER BY logical_id;


-- ============================================================
-- 39. DEPENDENCY VALIDATION
-- ============================================================

SELECT
    child.logical_id AS resource,
    parent.logical_id AS depends_on
FROM iac.resource_dependencies dependency
JOIN iac.resources child
    ON child.resource_id = dependency.resource_id
JOIN iac.resources parent
    ON parent.resource_id = dependency.depends_on_resource_id
ORDER BY child.logical_id, parent.logical_id;


-- ============================================================
-- 40. DEPENDENCY CYCLE EVALUATION
-- ============================================================

SELECT
    configuration_id,
    iac.detect_dependency_cycle(configuration_id) AS has_cycle
FROM iac.configurations;


-- ============================================================
-- 41. SECURITY POLICY VALIDATION
-- ============================================================

SELECT
    logical_id,
    resource_type,
    CASE
        WHEN resource_type = 'database'
         AND properties ->> 'encryption' <> 'true'
        THEN 'FAIL: ENCRYPTION REQUIRED'

        WHEN resource_type = 'database'
         AND properties ->> 'public_access' = 'true'
        THEN 'FAIL: PUBLIC DATABASE ACCESS'

        WHEN resource_type = 'server'
         AND properties ->> 'public_ip' = 'true'
        THEN 'FAIL: PUBLIC SERVER ACCESS'

        WHEN resource_type = 'storage'
         AND properties ->> 'public_access' = 'true'
        THEN 'FAIL: PUBLIC STORAGE ACCESS'

        ELSE 'PASS'
    END AS validation_result
FROM iac.resources;


-- ============================================================
-- 42. DEPLOYMENT ELIGIBILITY
-- ============================================================

SELECT *
FROM iac.check_deployment_eligibility(
    (
        SELECT deployment_id
        FROM iac.deployments
        LIMIT 1
    )
);


-- ============================================================
-- 43. DEPLOYMENT AGGREGATION
-- ============================================================

SELECT
    deployment_status,
    COUNT(*) AS deployment_count
FROM iac.deployments
GROUP BY deployment_status
ORDER BY deployment_status;


-- ============================================================
-- 44. PLAN AGGREGATION
-- ============================================================

SELECT
    action,
    COUNT(*) AS resource_count
FROM iac.deployment_plan
GROUP BY action
ORDER BY action;


-- ============================================================
-- 45. DRIFT REPORTING
-- ============================================================

SELECT
    repository_id,
    status,
    COUNT(*) AS drift_count
FROM iac.drift_records
GROUP BY repository_id, status
ORDER BY repository_id, status;


-- ============================================================
-- 46. DEPLOYMENT REPORT
-- ============================================================

SELECT *
FROM iac.deployment_report
ORDER BY created_at DESC;


-- ============================================================
-- 47. REVIEW HISTORY
-- ============================================================

SELECT
    d.deployment_id,
    reviewer.username,
    review.decision,
    review.review_comment,
    review.reviewed_at
FROM iac.deployment_reviews review
JOIN iac.deployments d
    ON d.deployment_id = review.deployment_id
JOIN iac.users reviewer
    ON reviewer.user_id = review.reviewer_id
ORDER BY review.reviewed_at DESC;


-- ============================================================
-- 48. TRANSACTIONAL DEPLOYMENT
--
-- The stored procedure increments the state revision and
-- records the deployment in one database transaction.
--
-- In production, an external deployment worker must perform
-- cloud API operations and report their actual outcomes.
-- ============================================================

DO $$
DECLARE
    target_deployment BIGINT;
BEGIN

    SELECT deployment_id
    INTO target_deployment
    FROM iac.deployments
    ORDER BY deployment_id
    LIMIT 1;

    IF target_deployment IS NOT NULL THEN
        CALL iac.process_deployment(target_deployment);
    END IF;

END;
$$;


-- ============================================================
-- 49. POST-DEPLOYMENT STATE VERIFICATION
-- ============================================================

SELECT
    repository.repository_name,
    state.revision,
    state.state_hash,
    state.last_deployment_id,
    state.updated_at
FROM iac.infrastructure_state state
JOIN iac.repositories repository
    ON repository.repository_id = state.repository_id;


-- ============================================================
-- 50. AUDIT HISTORY
-- ============================================================

SELECT
    audit.event_type,
    users.username AS actor,
    audit.event_details,
    audit.created_at
FROM iac.audit_events audit
LEFT JOIN iac.users users
    ON users.user_id = audit.actor_id
ORDER BY audit.created_at DESC;


-- ============================================================
-- 51. SAFE DEPLOYMENT PLAN RECONCILIATION
--
-- This query identifies the actions required to reconcile
-- desired resource definitions with a recorded state document.
-- ============================================================

SELECT
    resource.logical_id,
    CASE
        WHEN state.state_document -> resource.logical_id IS NULL
            THEN 'CREATE'

        WHEN state.state_document -> resource.logical_id
             <> resource.properties
            THEN 'UPDATE'

        ELSE 'NO_CHANGE'
    END AS reconciliation_action
FROM iac.resources resource
JOIN iac.configurations configuration
    ON configuration.configuration_id = resource.configuration_id
JOIN iac.infrastructure_state state
    ON state.repository_id = configuration.repository_id
WHERE configuration.version_number = 1
ORDER BY resource.logical_id;


COMMIT;
