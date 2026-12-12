/*
============================================================
INFRASTRUCTURE TESTING AND SECURITY POLICY SCANNER
Database: PostgreSQL 14+
============================================================

Purpose:
1. Validate infrastructure resource configurations.
2. Enforce security policies.
3. Identify public resource exposure.
4. Validate encryption and backup controls.
5. Validate audit logging.
6. Validate infrastructure version pinning.
7. Produce machine-readable policy findings.

Execution:
psql -U postgres -d infrastructure_db -f infrastructure_testing.sql
*/

BEGIN;

CREATE SCHEMA IF NOT EXISTS infrastructure_security;

SET search_path TO infrastructure_security, public;

-- ========================================================
-- 1. RESOURCE INVENTORY
-- ========================================================

CREATE TABLE IF NOT EXISTS infrastructure_resources (
    resource_id VARCHAR(100) PRIMARY KEY,

    resource_type VARCHAR(20) NOT NULL,

    is_public BOOLEAN NOT NULL,

    encrypted BOOLEAN NOT NULL,

    logging_enabled BOOLEAN NOT NULL,

    version_pinned BOOLEAN NOT NULL,

    backup_enabled BOOLEAN NOT NULL,

    environment VARCHAR(20) NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_resource_id CHECK (
        resource_id ~ '^[A-Za-z0-9._-]{1,100}$'
    ),

    CONSTRAINT valid_resource_type CHECK (
        resource_type IN (
            'storage',
            'database',
            'compute',
            'container',
            'network'
        )
    ),

    CONSTRAINT valid_environment CHECK (
        environment IN (
            'dev',
            'test',
            'staging',
            'prod'
        )
    )
);

-- ========================================================
-- 2. SECURITY POLICY DEFINITIONS
-- ========================================================

CREATE TABLE IF NOT EXISTS security_policies (
    policy_id VARCHAR(10) PRIMARY KEY,

    policy_name VARCHAR(100) NOT NULL,

    description TEXT NOT NULL,

    severity VARCHAR(10) NOT NULL,

    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    CONSTRAINT valid_severity CHECK (
        severity IN ('LOW', 'MEDIUM', 'HIGH', 'CRITICAL')
    )
);

INSERT INTO security_policies (
    policy_id,
    policy_name,
    description,
    severity
)
VALUES
(
    'SEC001',
    'Public Exposure Prevention',
    'Public internet exposure is prohibited.',
    'CRITICAL'
),
(
    'SEC002',
    'Encryption at Rest',
    'Storage and database resources must enable encryption.',
    'HIGH'
),
(
    'SEC003',
    'Audit Logging',
    'Every infrastructure resource must enable audit logging.',
    'HIGH'
),
(
    'SEC004',
    'Version Pinning',
    'Compute and container resources must use pinned versions.',
    'MEDIUM'
),
(
    'OPS001',
    'Backup Configuration',
    'Storage and database resources must enable backups.',
    'HIGH'
)
ON CONFLICT (policy_id)
DO UPDATE SET
    policy_name = EXCLUDED.policy_name,
    description = EXCLUDED.description,
    severity = EXCLUDED.severity;

-- ========================================================
-- 3. SAMPLE INFRASTRUCTURE DATA
-- ========================================================

INSERT INTO infrastructure_resources (
    resource_id,
    resource_type,
    is_public,
    encrypted,
    logging_enabled,
    version_pinned,
    backup_enabled,
    environment
)
VALUES
(
    'storage-prod-01',
    'storage',
    FALSE,
    TRUE,
    TRUE,
    TRUE,
    TRUE,
    'prod'
),
(
    'database-prod-01',
    'database',
    FALSE,
    FALSE,
    TRUE,
    TRUE,
    FALSE,
    'prod'
),
(
    'compute-prod-01',
    'compute',
    TRUE,
    TRUE,
    FALSE,
    FALSE,
    TRUE,
    'prod'
),
(
    'container-dev-01',
    'container',
    FALSE,
    TRUE,
    TRUE,
    FALSE,
    TRUE,
    'dev'
),
(
    'network-prod-01',
    'network',
    FALSE,
    TRUE,
    TRUE,
    TRUE,
    TRUE,
    'prod'
)
ON CONFLICT (resource_id)
DO UPDATE SET
    resource_type = EXCLUDED.resource_type,
    is_public = EXCLUDED.is_public,
    encrypted = EXCLUDED.encrypted,
    logging_enabled = EXCLUDED.logging_enabled,
    version_pinned = EXCLUDED.version_pinned,
    backup_enabled = EXCLUDED.backup_enabled,
    environment = EXCLUDED.environment;

-- ========================================================
-- 4. POLICY FINDINGS TABLE
-- ========================================================

CREATE TABLE IF NOT EXISTS policy_findings (
    finding_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    resource_id VARCHAR(100) NOT NULL,

    policy_id VARCHAR(10) NOT NULL,

    detected_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT finding_resource_fk
        FOREIGN KEY (resource_id)
        REFERENCES infrastructure_resources(resource_id)
        ON DELETE CASCADE,

    CONSTRAINT finding_policy_fk
        FOREIGN KEY (policy_id)
        REFERENCES security_policies(policy_id),

    CONSTRAINT unique_resource_policy
        UNIQUE (resource_id, policy_id)
);

-- ========================================================
-- 5. POLICY VALIDATION VIEW
-- ========================================================

CREATE OR REPLACE VIEW infrastructure_policy_violations AS

SELECT
    r.resource_id,
    r.resource_type,
    r.environment,
    p.policy_id,
    p.policy_name,
    p.severity,
    p.description

FROM infrastructure_resources r

CROSS JOIN security_policies p

WHERE p.enabled = TRUE

AND (
    (
        p.policy_id = 'SEC001'
        AND r.is_public = TRUE
    )

    OR

    (
        p.policy_id = 'SEC002'
        AND r.resource_type IN ('storage', 'database')
        AND r.encrypted = FALSE
    )

    OR

    (
        p.policy_id = 'SEC003'
        AND r.logging_enabled = FALSE
    )

    OR

    (
        p.policy_id = 'SEC004'
        AND r.resource_type IN ('compute', 'container')
        AND r.version_pinned = FALSE
    )

    OR

    (
        p.policy_id = 'OPS001'
        AND r.resource_type IN ('storage', 'database')
        AND r.backup_enabled = FALSE
    )
);

-- ========================================================
-- 6. REFRESH FINDINGS
-- ========================================================

DELETE FROM policy_findings;

INSERT INTO policy_findings (
    resource_id,
    policy_id
)
SELECT
    resource_id,
    policy_id
FROM infrastructure_policy_violations;

-- ========================================================
-- 7. RESOURCE-LEVEL VALIDATION REPORT
-- ========================================================

SELECT
    r.resource_id,
    r.resource_type,
    r.environment,

    COUNT(v.policy_id) AS violation_count,

    CASE
        WHEN COUNT(v.policy_id) = 0 THEN 'PASSED'
        ELSE 'FAILED'
    END AS validation_status

FROM infrastructure_resources r

LEFT JOIN infrastructure_policy_violations v
    ON r.resource_id = v.resource_id

GROUP BY
    r.resource_id,
    r.resource_type,
    r.environment

ORDER BY r.resource_id;

-- ========================================================
-- 8. DETAILED SECURITY FINDINGS
-- ========================================================

SELECT
    resource_id,
    resource_type,
    environment,
    policy_id,
    policy_name,
    severity,
    description

FROM infrastructure_policy_violations

ORDER BY
    CASE severity
        WHEN 'CRITICAL' THEN 1
        WHEN 'HIGH' THEN 2
        WHEN 'MEDIUM' THEN 3
        ELSE 4
    END,
    resource_id,
    policy_id;

-- ========================================================
-- 9. SECURITY SCAN SUMMARY
-- ========================================================

SELECT
    COUNT(DISTINCT r.resource_id) AS total_resources,

    COUNT(DISTINCT v.resource_id) AS affected_resources,

    COUNT(v.policy_id) AS total_violations,

    COUNT(DISTINCT CASE
        WHEN v.severity = 'CRITICAL'
        THEN v.resource_id
    END) AS critical_affected_resources,

    CASE
        WHEN COUNT(v.policy_id) = 0
        THEN 'PASSED'
        ELSE 'FAILED'
    END AS scan_status

FROM infrastructure_resources r

LEFT JOIN infrastructure_policy_violations v
    ON r.resource_id = v.resource_id;

-- ========================================================
-- 10. POLICY COMPLIANCE PERCENTAGE
-- ========================================================

SELECT
    COUNT(*) AS total_resources,

    COUNT(*) FILTER (
        WHERE NOT EXISTS (
            SELECT 1
            FROM infrastructure_policy_violations v
            WHERE v.resource_id = r.resource_id
        )
    ) AS compliant_resources,

    ROUND(
        100.0 *
        COUNT(*) FILTER (
            WHERE NOT EXISTS (
                SELECT 1
                FROM infrastructure_policy_violations v
                WHERE v.resource_id = r.resource_id
            )
        ) /
        NULLIF(COUNT(*), 0),
        2
    ) AS compliance_percentage

FROM infrastructure_resources r;

-- ========================================================
-- 11. PERFORMANCE INDEXES
-- ========================================================

CREATE INDEX IF NOT EXISTS idx_resources_type
    ON infrastructure_resources(resource_type);

CREATE INDEX IF NOT EXISTS idx_resources_environment
    ON infrastructure_resources(environment);

CREATE INDEX IF NOT EXISTS idx_findings_policy
    ON policy_findings(policy_id);

CREATE INDEX IF NOT EXISTS idx_findings_detected
    ON policy_findings(detected_at);

-- ========================================================
-- 12. FINAL RESULT
-- ========================================================

SELECT
    CASE
        WHEN EXISTS (
            SELECT 1
            FROM infrastructure_policy_violations
        )
        THEN 'INFRASTRUCTURE TESTING FAILED'
        ELSE 'INFRASTRUCTURE TESTING PASSED'
    END AS final_status;

COMMIT;
