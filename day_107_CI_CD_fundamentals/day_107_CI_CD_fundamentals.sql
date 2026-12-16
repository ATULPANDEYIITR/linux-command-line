/*
===============================================================================
CI/CD FUNDAMENTALS - POSTGRESQL PIPELINE SIMULATOR
===============================================================================

Demonstrates:
1. Continuous integration
2. Source checkout
3. Automated builds
4. Automated testing
5. Artifact packaging
6. Continuous delivery deployment gates
7. Pipeline execution history
8. Failure handling and reporting

Requirements:
PostgreSQL 14+

Execution:
Run this entire script in pgAdmin or with psql.

===============================================================================
*/

BEGIN;

CREATE SCHEMA IF NOT EXISTS cicd;

CREATE TABLE IF NOT EXISTS cicd.pipeline_runs (
    pipeline_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    commit_hash VARCHAR(40) NOT NULL,
    branch_name VARCHAR(100) NOT NULL,

    pipeline_status VARCHAR(20) NOT NULL DEFAULT 'PENDING',

    artifact_name VARCHAR(255),

    started_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    completed_at TIMESTAMPTZ,

    CONSTRAINT valid_commit_hash CHECK (
        commit_hash ~ '^[a-fA-F0-9]{7,40}$'
    ),

    CONSTRAINT valid_branch_name CHECK (
        branch_name ~ '^[a-zA-Z0-9._/-]{1,100}$'
        AND POSITION('..' IN branch_name) = 0
    ),

    CONSTRAINT valid_pipeline_status CHECK (
        pipeline_status IN (
            'PENDING',
            'RUNNING',
            'SUCCESS',
            'FAILED'
        )
    )
);

CREATE TABLE IF NOT EXISTS cicd.pipeline_stages (
    stage_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    pipeline_id UUID NOT NULL
        REFERENCES cicd.pipeline_runs(pipeline_id)
        ON DELETE CASCADE,

    stage_name VARCHAR(30) NOT NULL,

    stage_order INTEGER NOT NULL,

    stage_status VARCHAR(20) NOT NULL DEFAULT 'PENDING',

    message TEXT NOT NULL DEFAULT '',

    executed_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_stage_status CHECK (
        stage_status IN (
            'PENDING',
            'RUNNING',
            'SUCCESS',
            'FAILED',
            'SKIPPED'
        )
    ),

    CONSTRAINT valid_stage_order CHECK (
        stage_order > 0
    ),

    CONSTRAINT unique_pipeline_stage
        UNIQUE (pipeline_id, stage_name),

    CONSTRAINT unique_pipeline_order
        UNIQUE (pipeline_id, stage_order)
);

CREATE INDEX IF NOT EXISTS idx_pipeline_commit
ON cicd.pipeline_runs(commit_hash);

CREATE INDEX IF NOT EXISTS idx_pipeline_status
ON cicd.pipeline_runs(pipeline_status);

CREATE INDEX IF NOT EXISTS idx_pipeline_stage_status
ON cicd.pipeline_stages(pipeline_id, stage_status);


/*
===============================================================================
PIPELINE EXECUTION FUNCTION
===============================================================================

Parameters:
p_commit_hash       Source commit identifier.
p_branch_name       Git branch name.
p_build_success     Simulated build result.
p_tests_success     Simulated automated test result.
p_deploy_requested  Whether deployment is requested.

The function returns the generated pipeline UUID.

A failed build or test prevents subsequent stages.
Deployment is restricted to the main branch.
===============================================================================
*/

CREATE OR REPLACE FUNCTION cicd.run_pipeline(
    p_commit_hash TEXT,
    p_branch_name TEXT DEFAULT 'main',
    p_build_success BOOLEAN DEFAULT TRUE,
    p_tests_success BOOLEAN DEFAULT TRUE,
    p_deploy_requested BOOLEAN DEFAULT TRUE
)
RETURNS UUID
LANGUAGE plpgsql
AS $$
DECLARE
    v_pipeline_id UUID;
    v_artifact_name TEXT;
    v_pipeline_status TEXT := 'RUNNING';
    v_stage_name TEXT;
    v_stage_order INTEGER;
    v_stage_status TEXT;
    v_message TEXT;
BEGIN

    /*
     * Input validation.
     */

    IF p_commit_hash IS NULL
       OR p_commit_hash !~ '^[a-fA-F0-9]{7,40}$' THEN
        RAISE EXCEPTION
            'Invalid commit hash. Expected 7-40 hexadecimal characters.';
    END IF;

    IF p_branch_name IS NULL
       OR p_branch_name !~ '^[a-zA-Z0-9._/-]{1,100}$'
       OR POSITION('..' IN p_branch_name) > 0 THEN
        RAISE EXCEPTION 'Invalid branch name.';
    END IF;

    IF p_build_success IS NULL
       OR p_tests_success IS NULL
       OR p_deploy_requested IS NULL THEN
        RAISE EXCEPTION 'Pipeline flags cannot be NULL.';
    END IF;

    /*
     * Create pipeline execution record.
     */

    INSERT INTO cicd.pipeline_runs (
        commit_hash,
        branch_name,
        pipeline_status
    )
    VALUES (
        LOWER(p_commit_hash),
        p_branch_name,
        'RUNNING'
    )
    RETURNING pipeline_id INTO v_pipeline_id;

    /*
     * Initialize pipeline stages.
     */

    INSERT INTO cicd.pipeline_stages (
        pipeline_id,
        stage_name,
        stage_order
    )
    VALUES
        (v_pipeline_id, 'checkout', 1),
        (v_pipeline_id, 'build', 2),
        (v_pipeline_id, 'test', 3),
        (v_pipeline_id, 'package', 4),
        (v_pipeline_id, 'deploy', 5);

    /*
     * Stage 1: Source checkout.
     */

    UPDATE cicd.pipeline_stages
    SET
        stage_status = 'SUCCESS',
        message = 'Source commit checked out successfully.',
        executed_at = CURRENT_TIMESTAMP
    WHERE pipeline_id = v_pipeline_id
      AND stage_name = 'checkout';

    /*
     * Stage 2: Build.
     */

    UPDATE cicd.pipeline_stages
    SET
        stage_status = CASE
            WHEN p_build_success THEN 'SUCCESS'
            ELSE 'FAILED'
        END,

        message = CASE
            WHEN p_build_success
                THEN 'Application build completed.'
            ELSE 'Build command failed.'
        END,

        executed_at = CURRENT_TIMESTAMP

    WHERE pipeline_id = v_pipeline_id
      AND stage_name = 'build';

    IF NOT p_build_success THEN

        UPDATE cicd.pipeline_stages
        SET
            stage_status = 'SKIPPED',
            message = 'Skipped because the build failed.'
        WHERE pipeline_id = v_pipeline_id
          AND stage_order > 2;

        v_pipeline_status := 'FAILED';

    ELSE

        /*
         * Stage 3: Automated tests.
         */

        UPDATE cicd.pipeline_stages
        SET
            stage_status = CASE
                WHEN p_tests_success THEN 'SUCCESS'
                ELSE 'FAILED'
            END,

            message = CASE
                WHEN p_tests_success
                    THEN 'All automated tests passed.'
                ELSE 'Automated tests failed.'
            END,

            executed_at = CURRENT_TIMESTAMP

        WHERE pipeline_id = v_pipeline_id
          AND stage_name = 'test';

        IF NOT p_tests_success THEN

            UPDATE cicd.pipeline_stages
            SET
                stage_status = 'SKIPPED',
                message = 'Skipped because automated tests failed.'
            WHERE pipeline_id = v_pipeline_id
              AND stage_order > 3;

            v_pipeline_status := 'FAILED';

        ELSE

            /*
             * Stage 4: Artifact packaging.
             */

            v_artifact_name :=
                'application-' ||
                SUBSTRING(LOWER(p_commit_hash), 1, 12) ||
                '.tar.gz';

            UPDATE cicd.pipeline_stages
            SET
                stage_status = 'SUCCESS',
                message = 'Created artifact: ' || v_artifact_name,
                executed_at = CURRENT_TIMESTAMP
            WHERE pipeline_id = v_pipeline_id
              AND stage_name = 'package';

            UPDATE cicd.pipeline_runs
            SET artifact_name = v_artifact_name
            WHERE pipeline_id = v_pipeline_id;

            /*
             * Stage 5: Deployment gate.
             */

            IF NOT p_deploy_requested THEN

                UPDATE cicd.pipeline_stages
                SET
                    stage_status = 'SKIPPED',
                    message = 'Deployment was not requested.'
                WHERE pipeline_id = v_pipeline_id
                  AND stage_name = 'deploy';

            ELSIF p_branch_name <> 'main' THEN

                UPDATE cicd.pipeline_stages
                SET
                    stage_status = 'SKIPPED',
                    message = 'Deployment restricted to the main branch.'
                WHERE pipeline_id = v_pipeline_id
                  AND stage_name = 'deploy';

            ELSE

                UPDATE cicd.pipeline_stages
                SET
                    stage_status = 'SUCCESS',
                    message = 'Deployment completed successfully.',
                    executed_at = CURRENT_TIMESTAMP
                WHERE pipeline_id = v_pipeline_id
                  AND stage_name = 'deploy';

            END IF;

            v_pipeline_status := 'SUCCESS';

        END IF;

    END IF;

    /*
     * Final pipeline status.
     */

    UPDATE cicd.pipeline_runs
    SET
        pipeline_status = v_pipeline_status,
        completed_at = CURRENT_TIMESTAMP
    WHERE pipeline_id = v_pipeline_id;

    RETURN v_pipeline_id;

EXCEPTION
    WHEN OTHERS THEN
        /*
         * PostgreSQL rolls back the failed function statement.
         * No incomplete pipeline execution is committed.
         */
        RAISE;
END;
$$;


/*
===============================================================================
EXECUTE SAMPLE PIPELINES
===============================================================================
*/

-- Successful CI/CD pipeline with deployment.
SELECT cicd.run_pipeline(
    'a1b2c3d4e5f6',
    'main',
    TRUE,
    TRUE,
    TRUE
) AS successful_pipeline_id;


-- Build failure: subsequent stages are skipped.
SELECT cicd.run_pipeline(
    'b1c2d3e4f5a6',
    'main',
    FALSE,
    TRUE,
    TRUE
) AS failed_build_pipeline_id;


-- Test failure: packaging and deployment are skipped.
SELECT cicd.run_pipeline(
    'c1d2e3f4a5b6',
    'main',
    TRUE,
    FALSE,
    TRUE
) AS failed_test_pipeline_id;


-- Feature branch: CI succeeds, deployment is skipped.
SELECT cicd.run_pipeline(
    'd1e2f3a4b5c6',
    'feature/cicd',
    TRUE,
    TRUE,
    TRUE
) AS feature_pipeline_id;


-- Continuous integration without deployment.
SELECT cicd.run_pipeline(
    'e1f2a3b4c5d6',
    'main',
    TRUE,
    TRUE,
    FALSE
) AS ci_only_pipeline_id;


/*
===============================================================================
REPORTING QUERIES
===============================================================================
*/

-- 1. Pipeline execution history.

SELECT
    pipeline_id,
    commit_hash,
    branch_name,
    pipeline_status,
    artifact_name,
    started_at,
    completed_at
FROM cicd.pipeline_runs
ORDER BY started_at DESC;


-- 2. Individual stage execution report.

SELECT
    r.pipeline_id,
    r.commit_hash,
    r.branch_name,
    s.stage_order,
    s.stage_name,
    s.stage_status,
    s.message,
    s.executed_at
FROM cicd.pipeline_runs r
JOIN cicd.pipeline_stages s
    ON r.pipeline_id = s.pipeline_id
ORDER BY
    r.started_at DESC,
    s.stage_order;


-- 3. Pipeline success and failure statistics.

SELECT
    pipeline_status,
    COUNT(*) AS total_pipelines
FROM cicd.pipeline_runs
GROUP BY pipeline_status
ORDER BY pipeline_status;


-- 4. Failed pipeline details.

SELECT
    r.pipeline_id,
    r.commit_hash,
    r.branch_name,
    s.stage_name,
    s.message
FROM cicd.pipeline_runs r
JOIN cicd.pipeline_stages s
    ON r.pipeline_id = s.pipeline_id
WHERE r.pipeline_status = 'FAILED'
  AND s.stage_status = 'FAILED'
ORDER BY r.started_at DESC;


-- 5. Stage success statistics.

SELECT
    stage_name,
    COUNT(*) AS total_executions,
    COUNT(*) FILTER (
        WHERE stage_status = 'SUCCESS'
    ) AS successful_executions,
    COUNT(*) FILTER (
        WHERE stage_status = 'FAILED'
    ) AS failed_executions,
    COUNT(*) FILTER (
        WHERE stage_status = 'SKIPPED'
    ) AS skipped_executions
FROM cicd.pipeline_stages
GROUP BY stage_name
ORDER BY MIN(stage_order);


COMMIT;
