/*
 * GitOps Fundamentals: PostgreSQL Deployment Gate
 *
 * Compatible with PostgreSQL 14+.
 *
 * Evaluates:
 * 1. Declarative infrastructure manifest validation.
 * 2. Automated CI test results.
 * 3. Immutable container image references.
 * 4. Protected target branches.
 * 5. Merged pull requests.
 * 6. Required pull request approvals.
 * 7. Infrastructure drift detection.
 */

CREATE SCHEMA IF NOT EXISTS gitops;

CREATE OR REPLACE FUNCTION gitops.evaluate_deployment(
    p_manifest_valid BOOLEAN,
    p_tests_passed BOOLEAN,
    p_image_pinned BOOLEAN,
    p_protected_branch BOOLEAN,
    p_pr_merged BOOLEAN,
    p_approvals INTEGER,
    p_required_approvals INTEGER,
    p_drift_detected BOOLEAN
)
RETURNS TABLE (
    workflow TEXT,
    status TEXT,
    action TEXT,
    deployment_allowed BOOLEAN,
    received_approvals INTEGER,
    required_approvals INTEGER,
    drift_detected BOOLEAN,
    blockers TEXT[]
)
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v_blockers TEXT[] := ARRAY[]::TEXT[];
    v_status TEXT;
    v_action TEXT;
BEGIN
    /*
     * Reject missing values rather than silently treating
     * unknown deployment conditions as successful.
     */
    IF p_manifest_valid IS NULL
       OR p_tests_passed IS NULL
       OR p_image_pinned IS NULL
       OR p_protected_branch IS NULL
       OR p_pr_merged IS NULL
       OR p_approvals IS NULL
       OR p_required_approvals IS NULL
       OR p_drift_detected IS NULL THEN

        RAISE EXCEPTION
            'All deployment evaluation parameters are required.'
            USING ERRCODE = '22004';
    END IF;

    IF p_approvals < 0 OR p_required_approvals < 0 THEN
        RAISE EXCEPTION
            'Approval counts cannot be negative.'
            USING ERRCODE = '22023';
    END IF;

    IF NOT p_manifest_valid THEN
        v_blockers := array_append(
            v_blockers,
            'Infrastructure manifest validation failed.'
        );
    END IF;

    IF NOT p_tests_passed THEN
        v_blockers := array_append(
            v_blockers,
            'Automated CI tests failed.'
        );
    END IF;

    IF NOT p_image_pinned THEN
        v_blockers := array_append(
            v_blockers,
            'Container image must use an immutable version or digest.'
        );
    END IF;

    IF NOT p_protected_branch THEN
        v_blockers := array_append(
            v_blockers,
            'Target branch must have branch protection enabled.'
        );
    END IF;

    IF NOT p_pr_merged THEN
        v_blockers := array_append(
            v_blockers,
            'Pull request must be merged before deployment.'
        );
    END IF;

    IF p_approvals < p_required_approvals THEN
        v_blockers := array_append(
            v_blockers,
            'Required pull request approvals have not been obtained.'
        );
    END IF;

    IF cardinality(v_blockers) > 0 THEN
        v_status := 'BLOCKED';
        v_action := 'NONE';

    ELSIF p_drift_detected THEN
        v_status := 'DRIFT_RECONCILIATION';
        v_action := 'RECONCILE_DESIRED_STATE';

    ELSE
        v_status := 'APPROVED_TO_DEPLOY';
        v_action := 'SYNC_DESIRED_STATE';
    END IF;

    RETURN QUERY
    SELECT
        'GitOps'::TEXT,
        v_status,
        v_action,
        cardinality(v_blockers) = 0,
        p_approvals,
        p_required_approvals,
        p_drift_detected,
        v_blockers;
END;
$$;


/*
 * Example 1: Successful GitOps deployment.
 */
SELECT *
FROM gitops.evaluate_deployment(
    TRUE,   -- Manifest valid
    TRUE,   -- CI tests passed
    TRUE,   -- Image pinned
    TRUE,   -- Branch protected
    TRUE,   -- Pull request merged
    2,      -- Received approvals
    2,      -- Required approvals
    FALSE   -- No infrastructure drift
);


/*
 * Example 2: Infrastructure drift reconciliation.
 */
SELECT *
FROM gitops.evaluate_deployment(
    TRUE,
    TRUE,
    TRUE,
    TRUE,
    TRUE,
    2,
    2,
    TRUE
);


/*
 * Example 3: Blocked deployment due to failed checks.
 */
SELECT *
FROM gitops.evaluate_deployment(
    TRUE,
    FALSE,
    FALSE,
    TRUE,
    FALSE,
    1,
    2,
    FALSE
);


/*
 * Example 4: Verify invalid approval input is rejected.
 * Uncomment to test the exception.
 *
 * SELECT *
 * FROM gitops.evaluate_deployment(
 *     TRUE, TRUE, TRUE, TRUE, TRUE, -1, 2, FALSE
 * );
 */


/*
 * Restrict execution in production environments.
 * Replace deployment_operator with an existing database role.
 *
 * GRANT USAGE ON SCHEMA gitops TO deployment_operator;
 *
 * GRANT EXECUTE ON FUNCTION gitops.evaluate_deployment(
 *     BOOLEAN, BOOLEAN, BOOLEAN, BOOLEAN,
 *     BOOLEAN, INTEGER, INTEGER, BOOLEAN
 * ) TO deployment_operator;
 */
