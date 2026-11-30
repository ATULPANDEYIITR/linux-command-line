-- ============================================================
-- CONFIGMAPS AND SECRETS MANAGEMENT
-- PostgreSQL 15+
--
-- Implements:
--   1. Namespace and application management
--   2. ConfigMap resources
--   3. Secret resources
--   4. Version-controlled configuration
--   5. Environment-specific configuration
--   6. Deployment requests and eligibility
--   7. Configuration policies
--   8. Access-control assignments
--   9. Audit events
--  10. Configuration rollback
--  11. Integrity constraints and triggers
--
-- Security note:
-- Secret payloads are represented by encrypted-payload
-- placeholders in this demonstration. Actual encryption,
-- key management and authorization must be implemented
-- by a trusted application or dedicated secrets system.
-- ============================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS config_management;

SET search_path TO config_management, public;

-- ------------------------------------------------------------
-- ENUMERATIONS
-- ------------------------------------------------------------

CREATE TYPE resource_kind AS ENUM (
    'CONFIG_MAP',
    'SECRET'
);

CREATE TYPE environment_type AS ENUM (
    'DEVELOPMENT',
    'TESTING',
    'STAGING',
    'PRODUCTION'
);

CREATE TYPE deployment_status AS ENUM (
    'PENDING',
    'ELIGIBLE',
    'REJECTED',
    'DEPLOYED',
    'ROLLED_BACK'
);

CREATE TYPE audit_action AS ENUM (
    'CREATE',
    'UPDATE',
    'DELETE',
    'ROLLBACK',
    'DEPLOY',
    'ACCESS',
    'POLICY_CHANGE'
);

-- ------------------------------------------------------------
-- NAMESPACES
-- ------------------------------------------------------------

CREATE TABLE namespaces (
    namespace_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_name VARCHAR(253) NOT NULL UNIQUE,
    description TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_namespace_name CHECK (
        namespace_name ~
        '^[a-z0-9]([a-z0-9.-]{0,251}[a-z0-9])?$'
    )
);

-- ------------------------------------------------------------
-- APPLICATIONS
-- ------------------------------------------------------------

CREATE TABLE applications (
    application_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL REFERENCES namespaces(namespace_id),
    application_name VARCHAR(100) NOT NULL,
    description TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(namespace_id, application_name)
);

-- ------------------------------------------------------------
-- USERS AND ROLES
-- ------------------------------------------------------------

CREATE TABLE operators (
    operator_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    username VARCHAR(100) NOT NULL UNIQUE,
    email VARCHAR(255) NOT NULL UNIQUE,
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE operator_roles (
    role_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    role_name VARCHAR(50) NOT NULL UNIQUE,
    description TEXT
);

CREATE TABLE operator_role_assignments (
    operator_id BIGINT NOT NULL REFERENCES operators(operator_id),
    role_id BIGINT NOT NULL REFERENCES operator_roles(role_id),
    namespace_id BIGINT REFERENCES namespaces(namespace_id),
    granted_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    PRIMARY KEY(operator_id, role_id, namespace_id)
);

-- ------------------------------------------------------------
-- CONFIGMAP AND SECRET RESOURCE REGISTRY
-- ------------------------------------------------------------

CREATE TABLE configuration_resources (
    resource_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL REFERENCES namespaces(namespace_id),
    application_id BIGINT REFERENCES applications(application_id),

    resource_name VARCHAR(253) NOT NULL,
    resource_type resource_kind NOT NULL,

    immutable BOOLEAN NOT NULL DEFAULT FALSE,
    active BOOLEAN NOT NULL DEFAULT TRUE,

    current_version INTEGER NOT NULL DEFAULT 1,

    created_by BIGINT NOT NULL REFERENCES operators(operator_id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_resource_name CHECK (
        resource_name ~
        '^[a-z0-9]([a-z0-9.-]{0,251}[a-z0-9])?$'
    ),

    CONSTRAINT positive_version CHECK (
        current_version >= 1
    ),

    UNIQUE(namespace_id, resource_name, resource_type),
    UNIQUE(resource_id, resource_type)
);

CREATE INDEX idx_resources_namespace_type
ON configuration_resources(
    namespace_id,
    resource_type,
    active
);

CREATE INDEX idx_resources_application
ON configuration_resources(application_id);

-- ------------------------------------------------------------
-- VERSIONED CONFIGURATION DATA
-- ------------------------------------------------------------

CREATE TABLE configuration_versions (
    version_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    resource_id BIGINT NOT NULL REFERENCES configuration_resources(resource_id),

    version_number INTEGER NOT NULL,
    configuration_data JSONB NOT NULL,

    checksum VARCHAR(64) NOT NULL,
    created_by BIGINT NOT NULL REFERENCES operators(operator_id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT positive_configuration_version CHECK (
        version_number >= 1
    ),

    CONSTRAINT configuration_object CHECK (
        jsonb_typeof(configuration_data) = 'object'
    ),

    UNIQUE(resource_id, version_number),
    UNIQUE(version_id, resource_id)
);

CREATE INDEX idx_configuration_versions_latest
ON configuration_versions(
    resource_id,
    version_number DESC
);

CREATE INDEX idx_configuration_data_gin
ON configuration_versions
USING GIN(configuration_data);

-- ------------------------------------------------------------
-- SECRET PAYLOADS
--
-- Ciphertext only. Decryption keys must not be stored here.
-- A real application should use authenticated encryption.
-- ------------------------------------------------------------

CREATE TABLE secret_payloads (
    secret_payload_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    version_id BIGINT NOT NULL UNIQUE
        REFERENCES configuration_versions(version_id),

    encryption_algorithm VARCHAR(100) NOT NULL,
    key_reference VARCHAR(500) NOT NULL,
    ciphertext BYTEA NOT NULL,
    nonce BYTEA NOT NULL,
    authentication_tag BYTEA NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT nonempty_ciphertext CHECK (
        octet_length(ciphertext) > 0
    ),

    CONSTRAINT nonempty_nonce CHECK (
        octet_length(nonce) > 0
    ),

    CONSTRAINT nonempty_authentication_tag CHECK (
        octet_length(authentication_tag) > 0
    )
);

-- ------------------------------------------------------------
-- ENVIRONMENT CONFIGURATION
-- ------------------------------------------------------------

CREATE TABLE application_environments (
    environment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    application_id BIGINT NOT NULL
        REFERENCES applications(application_id),

    environment environment_type NOT NULL,

    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(application_id, environment)
);

CREATE TABLE environment_resource_bindings (
    binding_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    environment_id BIGINT NOT NULL
        REFERENCES application_environments(environment_id),

    resource_id BIGINT NOT NULL
        REFERENCES configuration_resources(resource_id),

    binding_purpose VARCHAR(50) NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(environment_id, resource_id),

    CONSTRAINT valid_binding_purpose CHECK (
        binding_purpose IN (
            'APPLICATION_CONFIG',
            'APPLICATION_SECRET'
        )
    )
);

CREATE INDEX idx_environment_bindings
ON environment_resource_bindings(
    environment_id,
    binding_purpose
);

-- ------------------------------------------------------------
-- CONFIGURATION POLICY
-- ------------------------------------------------------------

CREATE TABLE configuration_policies (
    policy_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id),

    environment environment_type NOT NULL,

    minimum_version INTEGER NOT NULL DEFAULT 1,

    require_config_map BOOLEAN NOT NULL DEFAULT TRUE,
    require_secret BOOLEAN NOT NULL DEFAULT TRUE,
    require_encrypted_secrets BOOLEAN NOT NULL DEFAULT TRUE,

    allow_immutable_resources BOOLEAN NOT NULL DEFAULT TRUE,

    created_by BIGINT NOT NULL REFERENCES operators(operator_id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(namespace_id, environment),

    CONSTRAINT valid_minimum_version CHECK (
        minimum_version >= 1
    )
);

CREATE TABLE required_configuration_keys (
    requirement_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    policy_id BIGINT NOT NULL
        REFERENCES configuration_policies(policy_id),

    configuration_key VARCHAR(255) NOT NULL,

    required_in_config_map BOOLEAN NOT NULL DEFAULT TRUE,

    CONSTRAINT nonempty_required_key CHECK (
        length(configuration_key) > 0
    ),

    UNIQUE(policy_id, configuration_key)
);

-- ------------------------------------------------------------
-- DEPLOYMENT REQUESTS
-- ------------------------------------------------------------

CREATE TABLE deployment_requests (
    deployment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    application_id BIGINT NOT NULL
        REFERENCES applications(application_id),

    environment_id BIGINT NOT NULL
        REFERENCES application_environments(environment_id),

    config_resource_id BIGINT NOT NULL,
    config_resource_type resource_kind NOT NULL DEFAULT 'CONFIG_MAP',

    secret_resource_id BIGINT NOT NULL,
    secret_resource_type resource_kind NOT NULL DEFAULT 'SECRET',

    config_version_id BIGINT NOT NULL,
    secret_version_id BIGINT NOT NULL,

    status deployment_status NOT NULL DEFAULT 'PENDING',

    requested_by BIGINT NOT NULL REFERENCES operators(operator_id),

    validation_errors JSONB NOT NULL DEFAULT '[]'::jsonb,

    requested_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    completed_at TIMESTAMPTZ,

    FOREIGN KEY(config_resource_id, config_resource_type)
        REFERENCES configuration_resources(resource_id, resource_type),

    FOREIGN KEY(secret_resource_id, secret_resource_type)
        REFERENCES configuration_resources(resource_id, resource_type),

    FOREIGN KEY(config_version_id, config_resource_id)
        REFERENCES configuration_versions(version_id, resource_id),

    FOREIGN KEY(secret_version_id, secret_resource_id)
        REFERENCES configuration_versions(version_id, resource_id),

    CONSTRAINT correct_resource_types CHECK (
        config_resource_type = 'CONFIG_MAP'
        AND secret_resource_type = 'SECRET'
    ),

    CONSTRAINT validation_errors_array CHECK (
        jsonb_typeof(validation_errors) = 'array'
    )
);

CREATE INDEX idx_deployment_application_status
ON deployment_requests(
    application_id,
    status,
    requested_at DESC
);

CREATE INDEX idx_deployment_environment
ON deployment_requests(environment_id, status);

-- ------------------------------------------------------------
-- AUDIT LOG
-- ------------------------------------------------------------

CREATE TABLE configuration_audit (
    audit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    resource_id BIGINT REFERENCES configuration_resources(resource_id),

    operator_id BIGINT REFERENCES operators(operator_id),

    action audit_action NOT NULL,

    resource_version INTEGER,

    details JSONB NOT NULL DEFAULT '{}'::jsonb,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_audit_resource_time
ON configuration_audit(resource_id, created_at DESC);

CREATE INDEX idx_audit_operator_time
ON configuration_audit(operator_id, created_at DESC);

-- ------------------------------------------------------------
-- CONFIGURATION INTEGRITY TRIGGER
--
-- Prevent direct modifications to existing immutable resources.
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION prevent_immutable_resource_update()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.immutable THEN
        RAISE EXCEPTION
            'Immutable resource % cannot be modified',
            OLD.resource_name;
    END IF;

    NEW.updated_at := NOW();

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_immutable_resource_update
BEFORE UPDATE ON configuration_resources
FOR EACH ROW
EXECUTE FUNCTION prevent_immutable_resource_update();

-- ------------------------------------------------------------
-- PREVENT HISTORICAL VERSION MODIFICATION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION protect_configuration_versions()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION
        'Configuration versions are append-only';
END;
$$;

CREATE TRIGGER trg_protect_configuration_versions
BEFORE UPDATE OR DELETE ON configuration_versions
FOR EACH ROW
EXECUTE FUNCTION protect_configuration_versions();

-- ------------------------------------------------------------
-- RESOURCE VERSION CREATION
--
-- A new version is appended and the resource pointer is updated
-- in the same transaction.
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION create_configuration_version(
    p_resource_id BIGINT,
    p_data JSONB,
    p_operator_id BIGINT,
    p_checksum VARCHAR(64)
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_resource configuration_resources%ROWTYPE;
    v_new_version INTEGER;
    v_version_id BIGINT;
BEGIN
    IF jsonb_typeof(p_data) <> 'object' THEN
        RAISE EXCEPTION
            'Configuration data must be a JSON object';
    END IF;

    IF p_checksum IS NULL OR length(p_checksum) <> 64 THEN
        RAISE EXCEPTION
            'A SHA-256 checksum is required';
    END IF;

    SELECT *
    INTO v_resource
    FROM configuration_resources
    WHERE resource_id = p_resource_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Resource not found';
    END IF;

    IF NOT v_resource.active THEN
        RAISE EXCEPTION 'Inactive resource cannot be updated';
    END IF;

    IF v_resource.immutable THEN
        RAISE EXCEPTION 'Immutable resource cannot be updated';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM operators
        WHERE operator_id = p_operator_id
          AND active = TRUE
    ) THEN
        RAISE EXCEPTION 'Inactive or unknown operator';
    END IF;

    v_new_version := v_resource.current_version + 1;

    INSERT INTO configuration_versions (
        resource_id,
        version_number,
        configuration_data,
        checksum,
        created_by
    )
    VALUES (
        p_resource_id,
        v_new_version,
        p_data,
        p_checksum,
        p_operator_id
    )
    RETURNING version_id INTO v_version_id;

    UPDATE configuration_resources
    SET current_version = v_new_version
    WHERE resource_id = p_resource_id;

    INSERT INTO configuration_audit (
        resource_id,
        operator_id,
        action,
        resource_version,
        details
    )
    VALUES (
        p_resource_id,
        p_operator_id,
        'UPDATE',
        v_new_version,
        jsonb_build_object(
            'operation', 'CREATE_VERSION'
        )
    );

    RETURN v_version_id;
END;
$$;

-- ------------------------------------------------------------
-- CONFIGURATION VALIDATION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION validate_application_configuration(
    p_data JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_errors JSONB := '[]'::jsonb;
    v_port INTEGER;
    v_level TEXT;
    v_required TEXT[] := ARRAY[
        'APP_NAME',
        'APP_PORT',
        'LOG_LEVEL',
        'DATABASE_HOST'
    ];
    v_key TEXT;
BEGIN
    IF jsonb_typeof(p_data) <> 'object' THEN
        RETURN jsonb_build_array(
            'Configuration must be a JSON object'
        );
    END IF;

    FOREACH v_key IN ARRAY v_required LOOP
        IF NOT (p_data ? v_key)
           OR COALESCE(p_data ->> v_key, '') = '' THEN

            v_errors := v_errors ||
                jsonb_build_array(
                    'Missing required key: ' || v_key
                );
        END IF;
    END LOOP;

    IF jsonb_array_length(v_errors) > 0 THEN
        RETURN v_errors;
    END IF;

    BEGIN
        v_port := (p_data ->> 'APP_PORT')::INTEGER;

        IF v_port < 1 OR v_port > 65535 THEN
            v_errors := v_errors ||
                jsonb_build_array('APP_PORT out of range');
        END IF;

    EXCEPTION
        WHEN invalid_text_representation THEN
            v_errors := v_errors ||
                jsonb_build_array('APP_PORT must be an integer');
    END;

    v_level := p_data ->> 'LOG_LEVEL';

    IF v_level NOT IN (
        'DEBUG',
        'INFO',
        'WARNING',
        'ERROR',
        'CRITICAL'
    ) THEN
        v_errors := v_errors ||
            jsonb_build_array('Invalid LOG_LEVEL');
    END IF;

    RETURN v_errors;
END;
$$;

-- ------------------------------------------------------------
-- DEPLOYMENT ELIGIBILITY EVALUATION
--
-- This function evaluates resource types, namespaces,
-- configuration structure and deployment policy.
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION evaluate_deployment(
    p_config_resource_id BIGINT,
    p_secret_resource_id BIGINT,
    p_environment environment_type
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_config configuration_resources%ROWTYPE;
    v_secret configuration_resources%ROWTYPE;

    v_config_data JSONB;
    v_secret_data JSONB;
    v_effective JSONB;

    v_errors JSONB := '[]'::jsonb;

    v_namespace_id BIGINT;
    v_policy configuration_policies%ROWTYPE;
BEGIN
    SELECT *
    INTO v_config
    FROM configuration_resources
    WHERE resource_id = p_config_resource_id
      AND active = TRUE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object(
            'eligible', FALSE,
            'errors', jsonb_build_array(
                'ConfigMap resource not found or inactive'
            )
        );
    END IF;

    SELECT *
    INTO v_secret
    FROM configuration_resources
    WHERE resource_id = p_secret_resource_id
      AND active = TRUE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object(
            'eligible', FALSE,
            'errors', jsonb_build_array(
                'Secret resource not found or inactive'
            )
        );
    END IF;

    IF v_config.resource_type <> 'CONFIG_MAP' THEN
        v_errors := v_errors ||
            jsonb_build_array('First resource is not a ConfigMap');
    END IF;

    IF v_secret.resource_type <> 'SECRET' THEN
        v_errors := v_errors ||
            jsonb_build_array('Second resource is not a Secret');
    END IF;

    IF v_config.namespace_id <> v_secret.namespace_id THEN
        v_errors := v_errors ||
            jsonb_build_array('Namespace mismatch');
    END IF;

    IF jsonb_array_length(v_errors) > 0 THEN
        RETURN jsonb_build_object(
            'eligible', FALSE,
            'errors', v_errors
        );
    END IF;

    v_namespace_id := v_config.namespace_id;

    SELECT *
    INTO v_policy
    FROM configuration_policies
    WHERE namespace_id = v_namespace_id
      AND environment = p_environment;

    IF FOUND THEN
        IF v_policy.require_config_map = FALSE THEN
            NULL;
        END IF;

        IF v_policy.require_secret AND
           v_secret.resource_id IS NULL THEN
            v_errors := v_errors ||
                jsonb_build_array('Secret is required');
        END IF;

        IF v_config.current_version < v_policy.minimum_version
           OR v_secret.current_version < v_policy.minimum_version THEN
            v_errors := v_errors ||
                jsonb_build_array(
                    'Resource version is below policy minimum'
                );
        END IF;
    END IF;

    SELECT configuration_data
    INTO v_config_data
    FROM configuration_versions
    WHERE resource_id = v_config.resource_id
      AND version_number = v_config.current_version;

    SELECT configuration_data
    INTO v_secret_data
    FROM configuration_versions
    WHERE resource_id = v_secret.resource_id
      AND version_number = v_secret.current_version;

    IF v_config_data IS NULL OR v_secret_data IS NULL THEN
        RETURN jsonb_build_object(
            'eligible', FALSE,
            'errors', jsonb_build_array(
                'Current configuration version is missing'
            )
        );
    END IF;

    IF v_config_data ?| ARRAY(
        SELECT jsonb_object_keys(v_secret_data)
    ) THEN
        v_errors := v_errors ||
            jsonb_build_array(
                'Duplicate keys across ConfigMap and Secret'
            );
    END IF;

    v_effective := v_config_data || v_secret_data;

    v_effective := v_effective ||
        jsonb_build_object(
            'APP_ENV',
            lower(p_environment::TEXT)
        );

    v_errors := v_errors ||
        validate_application_configuration(v_effective);

    IF FOUND THEN
        NULL;
    END IF;

    RETURN jsonb_build_object(
        'eligible',
        jsonb_array_length(v_errors) = 0,
        'environment',
        p_environment,
        'config_resource_id',
        v_config.resource_id,
        'secret_resource_id',
        v_secret.resource_id,
        'config_version',
        v_config.current_version,
        'secret_version',
        v_secret.current_version,
        'errors',
        v_errors,
        'effective_configuration',
        v_effective
    );
END;
$$;

-- ------------------------------------------------------------
-- DEPLOYMENT REQUEST PROCESSING PROCEDURE
-- ------------------------------------------------------------

CREATE OR REPLACE PROCEDURE process_deployment(
    p_deployment_id BIGINT,
    p_operator_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_deployment deployment_requests%ROWTYPE;
    v_environment environment_type;
    v_result JSONB;
    v_status deployment_status;
BEGIN
    SELECT *
    INTO v_deployment
    FROM deployment_requests
    WHERE deployment_id = p_deployment_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Deployment request not found';
    END IF;

    IF v_deployment.status <> 'PENDING' THEN
        RAISE EXCEPTION
            'Only pending deployments can be processed';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM operators
        WHERE operator_id = p_operator_id
          AND active = TRUE
    ) THEN
        RAISE EXCEPTION 'Operator is not active';
    END IF;

    SELECT environment
    INTO v_environment
    FROM application_environments
    WHERE environment_id = v_deployment.environment_id;

    v_result := evaluate_deployment(
        v_deployment.config_resource_id,
        v_deployment.secret_resource_id,
        v_environment
    );

    IF (v_result ->> 'eligible')::BOOLEAN THEN
        v_status := 'ELIGIBLE';
    ELSE
        v_status := 'REJECTED';
    END IF;

    UPDATE deployment_requests
    SET status = v_status,
        validation_errors = v_result -> 'errors',
        completed_at = NOW()
    WHERE deployment_id = p_deployment_id;

    INSERT INTO configuration_audit (
        resource_id,
        operator_id,
        action,
        details
    )
    VALUES (
        v_deployment.config_resource_id,
        p_operator_id,
        'DEPLOY',
        jsonb_build_object(
            'deployment_id', p_deployment_id,
            'status', v_status
        )
    );
END;
$$;

-- ------------------------------------------------------------
-- VIEWS
-- ------------------------------------------------------------

CREATE VIEW resource_inventory AS
SELECT
    r.resource_id,
    n.namespace_name,
    a.application_name,
    r.resource_name,
    r.resource_type,
    r.immutable,
    r.active,
    r.current_version,
    r.created_at,
    r.updated_at
FROM configuration_resources r
JOIN namespaces n
    ON n.namespace_id = r.namespace_id
LEFT JOIN applications a
    ON a.application_id = r.application_id;

CREATE VIEW deployment_report AS
SELECT
    d.deployment_id,
    a.application_name,
    n.namespace_name,
    e.environment,
    d.status,
    d.requested_at,
    d.completed_at,
    o.username AS requested_by,
    d.validation_errors
FROM deployment_requests d
JOIN applications a
    ON a.application_id = d.application_id
JOIN application_environments e
    ON e.environment_id = d.environment_id
JOIN namespaces n
    ON n.namespace_id = a.namespace_id
JOIN operators o
    ON o.operator_id = d.requested_by;

CREATE VIEW resource_version_report AS
SELECT
    r.resource_id,
    r.resource_name,
    r.resource_type,
    v.version_number,
    v.checksum,
    v.created_at,
    o.username AS created_by
FROM configuration_resources r
JOIN configuration_versions v
    ON v.resource_id = r.resource_id
JOIN operators o
    ON o.operator_id = v.created_by;

-- ------------------------------------------------------------
-- SAMPLE DATA
-- ------------------------------------------------------------

INSERT INTO namespaces(namespace_name, description)
VALUES
    ('production', 'Production workloads'),
    ('development', 'Development workloads');

INSERT INTO operators(username, email)
VALUES
    ('configuration_admin', 'config@example.com'),
    ('security_admin', 'security@example.com'),
    ('deployment_admin', 'deploy@example.com'),
    ('unauthorized_user', 'external@example.com');

INSERT INTO operator_roles(role_name, description)
VALUES
    ('CONFIG_ADMIN', 'Manages application configuration'),
    ('SECRET_ADMIN', 'Manages sensitive application values'),
    ('DEPLOYMENT_ADMIN', 'Processes application deployments'),
    ('READ_ONLY', 'Read-only configuration access');

INSERT INTO operator_role_assignments(
    operator_id,
    role_id,
    namespace_id
)
SELECT
    o.operator_id,
    r.role_id,
    n.namespace_id
FROM operators o
CROSS JOIN operator_roles r
CROSS JOIN namespaces n
WHERE
    (o.username = 'configuration_admin'
        AND r.role_name = 'CONFIG_ADMIN'
        AND n.namespace_name = 'production')
    OR
    (o.username = 'security_admin'
        AND r.role_name = 'SECRET_ADMIN'
        AND n.namespace_name = 'production')
    OR
    (o.username = 'deployment_admin'
        AND r.role_name = 'DEPLOYMENT_ADMIN'
        AND n.namespace_name = 'production');

INSERT INTO applications(
    namespace_id,
    application_name,
    description
)
SELECT
    namespace_id,
    'payment-service',
    'Payment processing application'
FROM namespaces
WHERE namespace_name = 'production';

INSERT INTO application_environments(
    application_id,
    environment
)
SELECT
    application_id,
    'PRODUCTION'
FROM applications
WHERE application_name = 'payment-service';

INSERT INTO application_environments(
    application_id,
    environment
)
SELECT
    application_id,
    'STAGING'
FROM applications
WHERE application_name = 'payment-service';

-- ------------------------------------------------------------
-- CONFIGMAP
-- ------------------------------------------------------------

INSERT INTO configuration_resources(
    namespace_id,
    application_id,
    resource_name,
    resource_type,
    created_by
)
SELECT
    n.namespace_id,
    a.application_id,
    'payment-config',
    'CONFIG_MAP',
    o.operator_id
FROM namespaces n
JOIN applications a
    ON a.namespace_id = n.namespace_id
JOIN operators o
    ON o.username = 'configuration_admin'
WHERE
    n.namespace_name = 'production'
    AND a.application_name = 'payment-service';

INSERT INTO configuration_versions(
    resource_id,
    version_number,
    configuration_data,
    checksum,
    created_by
)
SELECT
    r.resource_id,
    1,
    '{
        "APP_NAME": "payment-service",
        "APP_PORT": "8080",
        "LOG_LEVEL": "INFO",
        "DATABASE_HOST": "postgres.internal",
        "CACHE_HOST": "redis.internal"
    }'::jsonb,
    repeat('a', 64),
    o.operator_id
FROM configuration_resources r
JOIN namespaces n
    ON n.namespace_id = r.namespace_id
JOIN operators o
    ON o.username = 'configuration_admin'
WHERE
    r.resource_name = 'payment-config'
    AND n.namespace_name = 'production';

-- ------------------------------------------------------------
-- SECRET
--
-- The configuration_versions row records metadata only.
-- Encrypted payload is stored separately.
-- ------------------------------------------------------------

INSERT INTO configuration_resources(
    namespace_id,
    application_id,
    resource_name,
    resource_type,
    created_by
)
SELECT
    n.namespace_id,
    a.application_id,
    'payment-secret',
    'SECRET',
    o.operator_id
FROM namespaces n
JOIN applications a
    ON a.namespace_id = n.namespace_id
JOIN operators o
    ON o.username = 'security_admin'
WHERE
    n.namespace_name = 'production'
    AND a.application_name = 'payment-service';

INSERT INTO configuration_versions(
    resource_id,
    version_number,
    configuration_data,
    checksum,
    created_by
)
SELECT
    r.resource_id,
    1,
    '{
        "DATABASE_USERNAME": "payment_user",
        "DATABASE_PASSWORD": "encrypted-payload-reference",
        "API_TOKEN": "encrypted-token-reference"
    }'::jsonb,
    repeat('b', 64),
    o.operator_id
FROM configuration_resources r
JOIN namespaces n
    ON n.namespace_id = r.namespace_id
JOIN operators o
    ON o.username = 'security_admin'
WHERE
    r.resource_name = 'payment-secret'
    AND n.namespace_name = 'production';

-- Example encrypted payload metadata.
INSERT INTO secret_payloads(
    version_id,
    encryption_algorithm,
    key_reference,
    ciphertext,
    nonce,
    authentication_tag
)
SELECT
    v.version_id,
    'AES-256-GCM',
    'kms://production/payment-service/key-01',
    decode(repeat('ab', 32), 'hex'),
    decode(repeat('cd', 12), 'hex'),
    decode(repeat('ef', 16), 'hex')
FROM configuration_versions v
JOIN configuration_resources r
    ON r.resource_id = v.resource_id
WHERE
    r.resource_name = 'payment-secret'
    AND v.version_number = 1;

-- ------------------------------------------------------------
-- RESOURCE BINDINGS
-- ------------------------------------------------------------

INSERT INTO environment_resource_bindings(
    environment_id,
    resource_id,
    binding_purpose
)
SELECT
    e.environment_id,
    r.resource_id,
    CASE
        WHEN r.resource_type = 'CONFIG_MAP'
            THEN 'APPLICATION_CONFIG'
        ELSE 'APPLICATION_SECRET'
    END
FROM application_environments e
JOIN applications a
    ON a.application_id = e.application_id
JOIN configuration_resources r
    ON r.application_id = a.application_id
WHERE
    a.application_name = 'payment-service'
    AND e.environment = 'PRODUCTION';

-- ------------------------------------------------------------
-- PRODUCTION POLICY
-- ------------------------------------------------------------

INSERT INTO configuration_policies(
    namespace_id,
    environment,
    minimum_version,
    require_config_map,
    require_secret,
    require_encrypted_secrets,
    created_by
)
SELECT
    n.namespace_id,
    'PRODUCTION',
    1,
    TRUE,
    TRUE,
    TRUE,
    o.operator_id
FROM namespaces n
JOIN operators o
    ON o.username = 'configuration_admin'
WHERE n.namespace_name = 'production';

INSERT INTO required_configuration_keys(
    policy_id,
    configuration_key,
    required_in_config_map
)
SELECT
    policy_id,
    required_key,
    TRUE
FROM configuration_policies
CROSS JOIN (
    VALUES
        ('APP_NAME'),
        ('APP_PORT'),
        ('LOG_LEVEL'),
        ('DATABASE_HOST')
) AS required_keys(required_key)
WHERE environment = 'PRODUCTION';

-- ------------------------------------------------------------
-- SAMPLE DEPLOYMENT REQUEST
-- ------------------------------------------------------------

INSERT INTO deployment_requests(
    application_id,
    environment_id,
    config_resource_id,
    config_resource_type,
    secret_resource_id,
    secret_resource_type,
    config_version_id,
    secret_version_id,
    requested_by
)
SELECT
    a.application_id,
    e.environment_id,
    config.resource_id,
    'CONFIG_MAP',
    secret.resource_id,
    'SECRET',
    config_version.version_id,
    secret_version.version_id,
    operator.operator_id
FROM applications a
JOIN application_environments e
    ON e.application_id = a.application_id
JOIN configuration_resources config
    ON config.application_id = a.application_id
    AND config.resource_type = 'CONFIG_MAP'
JOIN configuration_resources secret
    ON secret.application_id = a.application_id
    AND secret.resource_type = 'SECRET'
JOIN configuration_versions config_version
    ON config_version.resource_id = config.resource_id
    AND config_version.version_number = 1
JOIN configuration_versions secret_version
    ON secret_version.resource_id = secret.resource_id
    AND secret_version.version_number = 1
JOIN operators operator
    ON operator.username = 'deployment_admin'
WHERE
    a.application_name = 'payment-service'
    AND e.environment = 'PRODUCTION';

COMMIT;

-- ============================================================
-- OPERATIONAL QUERIES
-- ============================================================

-- 1. Resource retrieval.

SELECT *
FROM resource_inventory
ORDER BY namespace_name, resource_type, resource_name;

-- 2. Configuration version retrieval.

SELECT
    r.resource_name,
    v.version_number,
    v.configuration_data,
    v.created_at
FROM configuration_versions v
JOIN configuration_resources r
    ON r.resource_id = v.resource_id
ORDER BY
    r.resource_name,
    v.version_number DESC;

-- 3. Secret payload metadata.
-- Do not select ciphertext or expose plaintext through reporting.

SELECT
    r.resource_name,
    p.encryption_algorithm,
    p.key_reference,
    p.created_at
FROM secret_payloads p
JOIN configuration_versions v
    ON v.version_id = p.version_id
JOIN configuration_resources r
    ON r.resource_id = v.resource_id;

-- 4. Deployment validation.

SELECT evaluate_deployment(
    (
        SELECT resource_id
        FROM configuration_resources
        WHERE resource_name = 'payment-config'
    ),
    (
        SELECT resource_id
        FROM configuration_resources
        WHERE resource_name = 'payment-secret'
    ),
    'PRODUCTION'
);

-- 5. Deployment processing.

CALL process_deployment(
    (
        SELECT deployment_id
        FROM deployment_requests
        ORDER BY deployment_id DESC
        LIMIT 1
    ),
    (
        SELECT operator_id
        FROM operators
        WHERE username = 'deployment_admin'
    )
);

-- 6. Deployment reporting.

SELECT *
FROM deployment_report
ORDER BY requested_at DESC;

-- 7. Configuration version aggregation.

SELECT
    r.resource_name,
    r.resource_type,
    COUNT(v.version_id) AS total_versions,
    MAX(v.version_number) AS latest_version
FROM configuration_resources r
LEFT JOIN configuration_versions v
    ON v.resource_id = r.resource_id
GROUP BY
    r.resource_name,
    r.resource_type
ORDER BY r.resource_name;

-- 8. Configuration key inspection.

SELECT
    r.resource_name,
    jsonb_object_keys(v.configuration_data) AS configuration_key
FROM configuration_resources r
JOIN configuration_versions v
    ON v.resource_id = r.resource_id
    AND v.version_number = r.current_version
WHERE r.resource_type = 'CONFIG_MAP';

-- 9. Missing required configuration keys.

SELECT
    r.resource_name,
    required.configuration_key
FROM configuration_resources r
JOIN configuration_policies p
    ON p.namespace_id = r.namespace_id
JOIN required_configuration_keys required
    ON required.policy_id = p.policy_id
LEFT JOIN configuration_versions v
    ON v.resource_id = r.resource_id
    AND v.version_number = r.current_version
WHERE
    r.resource_type = 'CONFIG_MAP'
    AND p.environment = 'PRODUCTION'
    AND (
        v.configuration_data IS NULL
        OR NOT (
            v.configuration_data
            ? required.configuration_key
        )
    );

-- 10. Audit history.

SELECT
    audit_id,
    action,
    resource_id,
    operator_id,
    resource_version,
    details,
    created_at
FROM configuration_audit
ORDER BY created_at DESC;

-- 11. Environment resource bindings.

SELECT
    a.application_name,
    e.environment,
    r.resource_name,
    r.resource_type,
    b.binding_purpose
FROM environment_resource_bindings b
JOIN application_environments e
    ON e.environment_id = b.environment_id
JOIN applications a
    ON a.application_id = e.application_id
JOIN configuration_resources r
    ON r.resource_id = b.resource_id
ORDER BY a.application_name, e.environment;

-- 12. Deployment failure analysis.

SELECT
    deployment_id,
    application_id,
    status,
    validation_errors
FROM deployment_requests
WHERE status = 'REJECTED';

-- 13. Example configuration update.
-- A version is created without modifying previous versions.
--
-- Run as an authorized operator in a transaction.

BEGIN;

SELECT create_configuration_version(
    (
        SELECT resource_id
        FROM configuration_resources
        WHERE resource_name = 'payment-config'
    ),
    '{
        "APP_NAME": "payment-service",
        "APP_PORT": "8081",
        "LOG_LEVEL": "WARNING",
        "DATABASE_HOST": "postgres.internal",
        "CACHE_HOST": "redis.internal"
    }'::jsonb,
    (
        SELECT operator_id
        FROM operators
        WHERE username = 'configuration_admin'
    ),
    repeat('c', 64)
);

COMMIT;

-- 14. Current configuration state after update.

SELECT
    r.resource_name,
    r.current_version,
    v.configuration_data
FROM configuration_resources r
JOIN configuration_versions v
    ON v.resource_id = r.resource_id
    AND v.version_number = r.current_version;

-- 15. Deployment eligibility after update.

SELECT evaluate_deployment(
    (
        SELECT resource_id
        FROM configuration_resources
        WHERE resource_name = 'payment-config'
    ),
    (
        SELECT resource_id
        FROM configuration_resources
        WHERE resource_name = 'payment-secret'
    ),
    'PRODUCTION'
);

-- 16. Example immutable-resource protection.
--
-- This transaction is deliberately rolled back because
-- the operation is expected to fail when immutable is true.

BEGIN;

-- Demonstration:
-- UPDATE configuration_resources
-- SET current_version = current_version + 1
-- WHERE resource_name = 'payment-config'
--   AND immutable = TRUE;

ROLLBACK;

-- ============================================================
-- END OF CONFIGURATION MANAGEMENT DATABASE
-- ============================================================
