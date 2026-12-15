/*
============================================================
DEVOPS FUNDAMENTALS ASSESSMENT
PostgreSQL 14+

Purpose:
Evaluate development and operations collaboration,
delivery performance, reliability, and automation.

The function returns:
- Individual metric scores
- Overall maturity score
- Maturity classification
- Improvement recommendations
============================================================
*/

CREATE OR REPLACE FUNCTION assess_devops_maturity(
    p_deployments_per_week NUMERIC,
    p_lead_time_hours NUMERIC,
    p_change_failure_rate NUMERIC,
    p_mttr_hours NUMERIC,
    p_automated_stages NUMERIC,
    p_total_stages NUMERIC,
    p_shared_practices NUMERIC
)
RETURNS TABLE (
    deployment_score NUMERIC,
    lead_time_score NUMERIC,
    failure_rate_score NUMERIC,
    recovery_score NUMERIC,
    automation_score NUMERIC,
    collaboration_score NUMERIC,
    overall_score NUMERIC,
    maturity_level TEXT,
    recommendations TEXT[]
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_automation_score NUMERIC;
    v_overall_score NUMERIC;
    v_recommendations TEXT[] := ARRAY[]::TEXT[];
BEGIN

    /*
    --------------------------------------------------------
    1. Input validation
    --------------------------------------------------------
    */

    IF p_deployments_per_week IS NULL
       OR p_lead_time_hours IS NULL
       OR p_change_failure_rate IS NULL
       OR p_mttr_hours IS NULL
       OR p_automated_stages IS NULL
       OR p_total_stages IS NULL
       OR p_shared_practices IS NULL THEN

        RAISE EXCEPTION
            'All assessment inputs are required.';
    END IF;

    IF p_deployments_per_week < 0
       OR p_lead_time_hours < 0
       OR p_change_failure_rate < 0
       OR p_mttr_hours < 0
       OR p_automated_stages < 0
       OR p_total_stages < 0
       OR p_shared_practices < 0 THEN

        RAISE EXCEPTION
            'Assessment inputs cannot be negative.';
    END IF;

    IF p_change_failure_rate > 100 THEN
        RAISE EXCEPTION
            'Change failure rate cannot exceed 100 percent.';
    END IF;

    IF p_automated_stages > p_total_stages THEN
        RAISE EXCEPTION
            'Automated stages cannot exceed total stages.';
    END IF;

    IF p_shared_practices > 5 THEN
        RAISE EXCEPTION
            'Shared practices must be between 0 and 5.';
    END IF;

    /*
    --------------------------------------------------------
    2. Calculate automation score
    --------------------------------------------------------
    */

    IF p_total_stages = 0 THEN
        v_automation_score := 0;
    ELSE
        v_automation_score :=
            (p_automated_stages / p_total_stages) * 100;
    END IF;

    /*
    --------------------------------------------------------
    3. Calculate individual metric scores
    --------------------------------------------------------
    */

    deployment_score :=
        LEAST(p_deployments_per_week / 20 * 100, 100);

    lead_time_score :=
        GREATEST(
            0,
            100 * (1 - LEAST(p_lead_time_hours / 168, 1))
        );

    failure_rate_score :=
        GREATEST(
            0,
            100 * (1 - LEAST(p_change_failure_rate / 30, 1))
        );

    recovery_score :=
        GREATEST(
            0,
            100 * (1 - LEAST(p_mttr_hours / 72, 1))
        );

    automation_score := v_automation_score;

    collaboration_score :=
        p_shared_practices / 5 * 100;

    /*
    --------------------------------------------------------
    4. Calculate overall score
    --------------------------------------------------------
    */

    overall_score := ROUND(
        (
            deployment_score
            + lead_time_score
            + failure_rate_score
            + recovery_score
            + automation_score
            + collaboration_score
        ) / 6,
        2
    );

    /*
    --------------------------------------------------------
    5. Classify DevOps maturity
    --------------------------------------------------------
    */

    maturity_level :=
        CASE
            WHEN overall_score >= 85 THEN 'Advanced'
            WHEN overall_score >= 70 THEN 'Established'
            WHEN overall_score >= 50 THEN 'Developing'
            ELSE 'Initial'
        END;

    /*
    --------------------------------------------------------
    6. Generate recommendations
    --------------------------------------------------------
    */

    IF p_deployments_per_week < 5 THEN
        v_recommendations := array_append(
            v_recommendations,
            'Increase deployment frequency through smaller releases.'
        );
    END IF;

    IF p_lead_time_hours > 24 THEN
        v_recommendations := array_append(
            v_recommendations,
            'Reduce lead time through continuous integration.'
        );
    END IF;

    IF p_change_failure_rate > 15 THEN
        v_recommendations := array_append(
            v_recommendations,
            'Improve automated testing and deployment validation.'
        );
    END IF;

    IF p_mttr_hours > 24 THEN
        v_recommendations := array_append(
            v_recommendations,
            'Introduce monitoring, alerting, and incident runbooks.'
        );
    END IF;

    IF automation_score < 80 THEN
        v_recommendations := array_append(
            v_recommendations,
            'Automate additional pipeline stages.'
        );
    END IF;

    IF p_shared_practices < 4 THEN
        v_recommendations := array_append(
            v_recommendations,
            'Improve shared ownership and cross-team collaboration.'
        );
    END IF;

    IF cardinality(v_recommendations) = 0 THEN
        v_recommendations := ARRAY[
            'Maintain current practices and continuously improve.'
        ];
    END IF;

    RETURN NEXT;

END;
$$;


/*
============================================================
EXECUTION EXAMPLE
============================================================
*/

SELECT *
FROM assess_devops_maturity(
    12,     -- Deployments per week
    18,     -- Lead time in hours
    8,      -- Change failure rate percentage
    6,      -- Mean time to recovery in hours
    4,      -- Automated pipeline stages
    5,      -- Total pipeline stages
    4       -- Shared DevOps practices
);


/*
============================================================
ADDITIONAL TEST CASES
============================================================
*/

-- Strong DevOps maturity
SELECT *
FROM assess_devops_maturity(
    25, 4, 2, 2, 5, 5, 5
);

-- Developing DevOps maturity
SELECT *
FROM assess_devops_maturity(
    3, 48, 20, 36, 2, 5, 2
);

-- Initial DevOps maturity
SELECT *
FROM assess_devops_maturity(
    0, 168, 30, 72, 0, 5, 0
);

-- Zero-stage automation edge case
SELECT *
FROM assess_devops_maturity(
    5, 24, 10, 12, 0, 0, 3
);

-- Invalid inputs raise descriptive exceptions
-- SELECT * FROM assess_devops_maturity(
--     5, 24, 110, 12, 2, 5, 3
-- );
