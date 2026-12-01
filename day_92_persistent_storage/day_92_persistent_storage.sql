-- ============================================================
-- PERSISTENT STORAGE MANAGEMENT
-- PostgreSQL 15+
--
-- Domain:
-- PersistentVolumes
-- PersistentVolumeClaims
-- StorageClasses
-- StatefulSets
-- Pod-to-claim relationships
-- Storage provisioning and binding
-- Reclaim policies
-- Volume expansion
-- Storage governance and reporting
--
-- This database models Kubernetes storage control-plane state.
-- It does not provision actual disks or mount filesystems.
-- ============================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS persistent_storage;

SET search_path TO persistent_storage, public;

-- ============================================================
-- ENUMERATED DOMAIN TYPES
-- ============================================================

CREATE TYPE pv_status AS ENUM (
    'Available',
    'Bound',
    'Released',
    'Failed'
);

CREATE TYPE pvc_status AS ENUM (
    'Pending',
    'Bound',
    'Lost'
);

CREATE TYPE reclaim_policy AS ENUM (
    'Retain',
    'Delete'
);

CREATE TYPE binding_mode AS ENUM (
    'Immediate',
    'WaitForFirstConsumer'
);

CREATE TYPE volume_mode AS ENUM (
    'Filesystem',
    'Block'
);

CREATE TYPE access_mode AS ENUM (
    'ReadWriteOnce',
    'ReadWriteMany',
    'ReadOnlyMany',
    'ReadWriteOncePod'
);

CREATE TYPE pod_status AS ENUM (
    'Pending',
    'Running',
    'Terminating',
    'Failed'
);

CREATE TYPE operation_status AS ENUM (
    'Pending',
    'Succeeded',
    'Failed'
);

-- ============================================================
-- STORAGE CLASSES
-- ============================================================

CREATE TABLE storage_classes (
    storage_class_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    name VARCHAR(63) NOT NULL UNIQUE,

    provisioner VARCHAR(255) NOT NULL,

    reclaim_policy reclaim_policy NOT NULL
        DEFAULT 'Delete',

    binding_mode binding_mode NOT NULL
        DEFAULT 'Immediate',

    allow_volume_expansion BOOLEAN NOT NULL
        DEFAULT FALSE,

    parameters JSONB NOT NULL DEFAULT '{}'::JSONB,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT storage_class_name_valid
        CHECK (
            name ~ '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$'
        ),

    CONSTRAINT provisioner_not_empty
        CHECK (LENGTH(TRIM(provisioner)) > 0),

    CONSTRAINT parameters_object
        CHECK (JSONB_TYPEOF(parameters) = 'object')
);

-- ============================================================
-- REPOSITORIES OF PHYSICAL OR LOGICAL VOLUMES
-- ============================================================

CREATE TABLE persistent_volumes (
    pv_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    name VARCHAR(63) NOT NULL UNIQUE,

    capacity_gib INTEGER NOT NULL,

    storage_class_id BIGINT
        REFERENCES storage_classes(storage_class_id)
        ON DELETE RESTRICT,

    status pv_status NOT NULL DEFAULT 'Available',

    reclaim_policy reclaim_policy NOT NULL DEFAULT 'Retain',

    volume_mode volume_mode NOT NULL DEFAULT 'Filesystem',

    node_affinity VARCHAR(63),

    storage_backend_id VARCHAR(255),

    claim_uid UUID UNIQUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT pv_capacity_positive
        CHECK (capacity_gib > 0),

    CONSTRAINT pv_name_valid
        CHECK (
            name ~ '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$'
        ),

    CONSTRAINT pv_binding_consistency
        CHECK (
            (status = 'Bound' AND claim_uid IS NOT NULL)
            OR
            (status <> 'Bound')
        )
);

-- A volume can advertise multiple access modes.
CREATE TABLE pv_access_modes (
    pv_id BIGINT NOT NULL
        REFERENCES persistent_volumes(pv_id)
        ON DELETE CASCADE,

    mode access_mode NOT NULL,

    PRIMARY KEY (pv_id, mode)
);

-- ============================================================
-- PERSISTENT VOLUME CLAIMS
-- ============================================================

CREATE TABLE persistent_volume_claims (
    pvc_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    name VARCHAR(63) NOT NULL,

    namespace VARCHAR(63) NOT NULL,

    uid UUID NOT NULL UNIQUE DEFAULT gen_random_uuid(),

    requested_gib INTEGER NOT NULL,

    storage_class_id BIGINT
        REFERENCES storage_classes(storage_class_id)
        ON DELETE RESTRICT,

    volume_mode volume_mode NOT NULL DEFAULT 'Filesystem',

    status pvc_status NOT NULL DEFAULT 'Pending',

    pv_id BIGINT UNIQUE
        REFERENCES persistent_volumes(pv_id)
        ON DELETE RESTRICT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT pvc_name_namespace_unique
        UNIQUE (namespace, name),

    CONSTRAINT pvc_capacity_positive
        CHECK (requested_gib > 0),

    CONSTRAINT pvc_name_valid
        CHECK (
            name ~ '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$'
        ),

    CONSTRAINT pvc_namespace_valid
        CHECK (
            namespace ~ '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$'
        ),

    CONSTRAINT pvc_binding_consistency
        CHECK (
            (status = 'Bound' AND pv_id IS NOT NULL)
            OR
            (status <> 'Bound')
        )
);

CREATE TABLE pvc_access_modes (
    pvc_id BIGINT NOT NULL
        REFERENCES persistent_volume_claims(pvc_id)
        ON DELETE CASCADE,

    mode access_mode NOT NULL,

    PRIMARY KEY (pvc_id, mode)
);

-- ============================================================
-- STATEFULSETS
-- ============================================================

CREATE TABLE stateful_sets (
    stateful_set_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    name VARCHAR(63) NOT NULL,

    namespace VARCHAR(63) NOT NULL,

    service_name VARCHAR(63) NOT NULL,

    replicas INTEGER NOT NULL DEFAULT 1,

    claim_template VARCHAR(63) NOT NULL,

    storage_class_id BIGINT NOT NULL
        REFERENCES storage_classes(storage_class_id)
        ON DELETE RESTRICT,

    volume_capacity_gib INTEGER NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT stateful_set_name_unique
        UNIQUE (namespace, name),

    CONSTRAINT stateful_set_replicas_valid
        CHECK (replicas BETWEEN 0 AND 100),

    CONSTRAINT stateful_set_capacity_valid
        CHECK (volume_capacity_gib > 0)
);

-- ============================================================
-- STATEFUL POD IDENTITIES
-- ============================================================

CREATE TABLE stateful_pods (
    pod_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    stateful_set_id BIGINT NOT NULL
        REFERENCES stateful_sets(stateful_set_id)
        ON DELETE CASCADE,

    ordinal INTEGER NOT NULL,

    name VARCHAR(127) NOT NULL UNIQUE,

    status pod_status NOT NULL DEFAULT 'Pending',

    pvc_id BIGINT NOT NULL
        REFERENCES persistent_volume_claims(pvc_id)
        ON DELETE RESTRICT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT stateful_pod_ordinal_unique
        UNIQUE (stateful_set_id, ordinal),

    CONSTRAINT ordinal_nonnegative
        CHECK (ordinal >= 0)
);

-- ============================================================
-- STORAGE PROVISIONING AUDIT
-- ============================================================

CREATE TABLE storage_operations (
    operation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    pvc_id BIGINT
        REFERENCES persistent_volume_claims(pvc_id)
        ON DELETE SET NULL,

    pv_id BIGINT
        REFERENCES persistent_volumes(pv_id)
        ON DELETE SET NULL,

    operation_type VARCHAR(50) NOT NULL,

    status operation_status NOT NULL DEFAULT 'Pending',

    error_message TEXT,

    metadata JSONB NOT NULL DEFAULT '{}'::JSONB,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    completed_at TIMESTAMPTZ,

    CONSTRAINT operation_type_not_empty
        CHECK (LENGTH(TRIM(operation_type)) > 0)
);

-- ============================================================
-- INDEXES
-- ============================================================

CREATE INDEX idx_pv_available_capacity
    ON persistent_volumes (
        storage_class_id,
        capacity_gib
    )
    WHERE status = 'Available';

CREATE INDEX idx_pv_status
    ON persistent_volumes(status);

CREATE INDEX idx_pvc_namespace_status
    ON persistent_volume_claims(namespace, status);

CREATE INDEX idx_pvc_storage_class
    ON persistent_volume_claims(storage_class_id);

CREATE INDEX idx_stateful_pods_set
    ON stateful_pods(stateful_set_id, ordinal);

CREATE INDEX idx_storage_operations_created
    ON storage_operations(created_at DESC);

CREATE INDEX idx_storage_operations_failed
    ON storage_operations(created_at DESC)
    WHERE status = 'Failed';

-- ============================================================
-- AUTOMATIC UPDATED_AT MANAGEMENT
-- ============================================================

CREATE OR REPLACE FUNCTION update_modified_timestamp()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at := NOW();
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_pv_updated_at
BEFORE UPDATE ON persistent_volumes
FOR EACH ROW
EXECUTE FUNCTION update_modified_timestamp();

CREATE TRIGGER trg_pvc_updated_at
BEFORE UPDATE ON persistent_volume_claims
FOR EACH ROW
EXECUTE FUNCTION update_modified_timestamp();

-- ============================================================
-- VALIDATE VOLUME AND CLAIM COMPATIBILITY
-- ============================================================

CREATE OR REPLACE FUNCTION validate_volume_binding()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v persistent_volumes%ROWTYPE;
    pvc_mode_count INTEGER;
    pv_mode_count INTEGER;
BEGIN
    IF NEW.status <> 'Bound' THEN
        RETURN NEW;
    END IF;

    IF NEW.pv_id IS NULL THEN
        RAISE EXCEPTION 'Bound PVC requires a PV';
    END IF;

    SELECT *
    INTO v
    FROM persistent_volumes
    WHERE pv_id = NEW.pv_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'PersistentVolume does not exist';
    END IF;

    IF v.status <> 'Available' THEN
        RAISE EXCEPTION 'PV % is not Available', v.name;
    END IF;

    IF v.capacity_gib < NEW.requested_gib THEN
        RAISE EXCEPTION 'PV capacity is insufficient';
    END IF;

    IF v.storage_class_id IS DISTINCT FROM NEW.storage_class_id THEN
        RAISE EXCEPTION 'StorageClass mismatch';
    END IF;

    IF v.volume_mode <> NEW.volume_mode THEN
        RAISE EXCEPTION 'VolumeMode mismatch';
    END IF;

    SELECT COUNT(*)
    INTO pvc_mode_count
    FROM pvc_access_modes
    WHERE pvc_id = NEW.pvc_id;

    SELECT COUNT(*)
    INTO pv_mode_count
    FROM pv_access_modes
    WHERE pv_id = NEW.pv_id;

    IF pvc_mode_count = 0 OR pv_mode_count = 0 THEN
        RAISE EXCEPTION 'Access modes must be configured';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM pvc_access_modes claim_mode
        WHERE claim_mode.pvc_id = NEW.pvc_id
          AND NOT EXISTS (
              SELECT 1
              FROM pv_access_modes volume_mode
              WHERE volume_mode.pv_id = NEW.pv_id
                AND volume_mode.mode = claim_mode.mode
          )
    ) THEN
        RAISE EXCEPTION 'Access mode compatibility failure';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_volume_binding
BEFORE INSERT OR UPDATE OF status, pv_id
ON persistent_volume_claims
FOR EACH ROW
EXECUTE FUNCTION validate_volume_binding();

-- ============================================================
-- SYNCHRONIZE PV BINDING STATE WITH PVC
-- ============================================================

CREATE OR REPLACE FUNCTION synchronize_pv_binding()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NEW.status = 'Bound' THEN
            UPDATE persistent_volumes
            SET status = 'Bound',
                claim_uid = NEW.uid
            WHERE pv_id = NEW.pv_id;
        END IF;

        RETURN NEW;
    END IF;

    IF OLD.status = 'Bound' AND NEW.status <> 'Bound' THEN
        UPDATE persistent_volumes
        SET status = 'Released',
            claim_uid = NULL
        WHERE pv_id = OLD.pv_id;
    END IF;

    IF NEW.status = 'Bound' THEN
        UPDATE persistent_volumes
        SET status = 'Bound',
            claim_uid = NEW.uid
        WHERE pv_id = NEW.pv_id;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_synchronize_pv_binding
AFTER INSERT OR UPDATE OF status, pv_id
ON persistent_volume_claims
FOR EACH ROW
EXECUTE FUNCTION synchronize_pv_binding();

-- ============================================================
-- STORAGE CLASS REGISTRATION
-- ============================================================

INSERT INTO storage_classes (
    name,
    provisioner,
    reclaim_policy,
    binding_mode,
    allow_volume_expansion,
    parameters
)
VALUES
(
    'fast-ssd',
    'csi.example.com',
    'Retain',
    'WaitForFirstConsumer',
    TRUE,
    '{"type":"ssd","encrypted":"true"}'
),
(
    'standard-hdd',
    'csi.example.com',
    'Delete',
    'Immediate',
    FALSE,
    '{"type":"hdd"}'
),
(
    'shared-nfs',
    'nfs.csi.k8s.io',
    'Retain',
    'Immediate',
    TRUE,
    '{"server":"nfs.internal","path":"/exports"}'
);

-- ============================================================
-- ACCESS MODE CONFIGURATION
-- ============================================================

-- ============================================================
-- STATIC PERSISTENT VOLUMES
-- ============================================================

INSERT INTO persistent_volumes (
    name,
    capacity_gib,
    storage_class_id,
    status,
    reclaim_policy,
    volume_mode,
    node_affinity,
    storage_backend_id
)
VALUES
(
    'database-pv-01',
    100,
    (SELECT storage_class_id FROM storage_classes
     WHERE name = 'fast-ssd'),
    'Available',
    'Retain',
    'Filesystem',
    'worker-1',
    'disk-db-001'
),
(
    'database-pv-02',
    200,
    (SELECT storage_class_id FROM storage_classes
     WHERE name = 'fast-ssd'),
    'Available',
    'Retain',
    'Filesystem',
    'worker-2',
    'disk-db-002'
),
(
    'archive-pv-01',
    500,
    (SELECT storage_class_id FROM storage_classes
     WHERE name = 'standard-hdd'),
    'Available',
    'Delete',
    'Filesystem',
    NULL,
    'disk-archive-001'
);

INSERT INTO pv_access_modes (pv_id, mode)
SELECT pv_id, 'ReadWriteOnce'
FROM persistent_volumes
WHERE name IN ('database-pv-01', 'database-pv-02');

INSERT INTO pv_access_modes (pv_id, mode)
SELECT pv_id, 'ReadWriteMany'
FROM persistent_volumes
WHERE name = 'archive-pv-01';

-- ============================================================
-- SAMPLE PERSISTENT VOLUME CLAIMS
-- ============================================================

INSERT INTO persistent_volume_claims (
    name,
    namespace,
    requested_gib,
    storage_class_id,
    volume_mode,
    status
)
VALUES
(
    'postgres-data',
    'production',
    80,
    (SELECT storage_class_id FROM storage_classes
     WHERE name = 'fast-ssd'),
    'Filesystem',
    'Pending'
),
(
    'archive-data',
    'backup',
    300,
    (SELECT storage_class_id FROM storage_classes
     WHERE name = 'standard-hdd'),
    'Filesystem',
    'Pending'
);

INSERT INTO pvc_access_modes (pvc_id, mode)
SELECT pvc_id, 'ReadWriteOnce'
FROM persistent_volume_claims
WHERE name = 'postgres-data';

INSERT INTO pvc_access_modes (pvc_id, mode)
SELECT pvc_id, 'ReadWriteMany'
FROM persistent_volume_claims
WHERE name = 'archive-data';

-- ============================================================
-- TRANSACTIONAL STATIC BINDING
-- ============================================================

DO $$
DECLARE
    selected_pv BIGINT;
    selected_pvc BIGINT;
BEGIN
    SELECT pvc_id
    INTO selected_pvc
    FROM persistent_volume_claims
    WHERE namespace = 'production'
      AND name = 'postgres-data'
    FOR UPDATE;

    SELECT pv.pv_id
    INTO selected_pv
    FROM persistent_volumes pv
    WHERE pv.status = 'Available'
      AND pv.capacity_gib >= 80
      AND pv.storage_class_id = (
          SELECT storage_class_id
          FROM persistent_volume_claims
          WHERE pvc_id = selected_pvc
      )
      AND EXISTS (
          SELECT 1
          FROM pv_access_modes pvm
          WHERE pvm.pv_id = pv.pv_id
            AND pvm.mode = 'ReadWriteOnce'
      )
      AND NOT EXISTS (
          SELECT 1
          FROM pvc_access_modes cm
          WHERE cm.pvc_id = selected_pvc
            AND NOT EXISTS (
                SELECT 1
                FROM pv_access_modes pm
                WHERE pm.pv_id = pv.pv_id
                  AND pm.mode = cm.mode
            )
      )
    ORDER BY pv.capacity_gib, pv.pv_id
    LIMIT 1
    FOR UPDATE OF pv SKIP LOCKED;

    IF selected_pv IS NULL THEN
        RAISE NOTICE 'No static PV available for postgres-data';
    ELSE
        UPDATE persistent_volume_claims
        SET pv_id = selected_pv,
            status = 'Bound'
        WHERE pvc_id = selected_pvc;

        INSERT INTO storage_operations (
            pvc_id,
            pv_id,
            operation_type,
            status,
            completed_at
        )
        VALUES (
            selected_pvc,
            selected_pv,
            'STATIC_BIND',
            'Succeeded',
            NOW()
        );
    END IF;
END;
$$;

-- ============================================================
-- DYNAMIC PROVISIONING FUNCTION
-- ============================================================

CREATE OR REPLACE FUNCTION provision_persistent_volume(
    p_pvc_id BIGINT,
    p_node_affinity VARCHAR DEFAULT NULL
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    claim persistent_volume_claims%ROWTYPE;
    policy storage_classes%ROWTYPE;
    new_pv_id BIGINT;
    new_pv_name VARCHAR(63);
BEGIN
    SELECT *
    INTO claim
    FROM persistent_volume_claims
    WHERE pvc_id = p_pvc_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'PVC not found';
    END IF;

    IF claim.status <> 'Pending' THEN
        RAISE EXCEPTION 'Only Pending PVCs can be provisioned';
    END IF;

    SELECT *
    INTO policy
    FROM storage_classes
    WHERE storage_class_id = claim.storage_class_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'StorageClass not found';
    END IF;

    IF policy.binding_mode = 'WaitForFirstConsumer'
       AND p_node_affinity IS NULL THEN
        RAISE EXCEPTION
            'Consumer scheduling context is required';
    END IF;

    IF LENGTH(TRIM(policy.provisioner)) = 0 THEN
        RAISE EXCEPTION 'Provisioner is unavailable';
    END IF;

    new_pv_name := 'dynamic-' ||
        SUBSTRING(MD5(RANDOM()::TEXT || CLOCK_TIMESTAMP()::TEXT), 1, 12);

    INSERT INTO persistent_volumes (
        name,
        capacity_gib,
        storage_class_id,
        status,
        reclaim_policy,
        volume_mode,
        node_affinity,
        claim_uid
    )
    VALUES (
        new_pv_name,
        claim.requested_gib,
        claim.storage_class_id,
        'Available',
        policy.reclaim_policy,
        claim.volume_mode,
        p_node_affinity,
        NULL
    )
    RETURNING pv_id INTO new_pv_id;

    INSERT INTO pv_access_modes (pv_id, mode)
    SELECT new_pv_id, mode
    FROM pvc_access_modes
    WHERE pvc_id = p_pvc_id;

    UPDATE persistent_volume_claims
    SET pv_id = new_pv_id,
        status = 'Bound'
    WHERE pvc_id = p_pvc_id;

    INSERT INTO storage_operations (
        pvc_id,
        pv_id,
        operation_type,
        status,
        completed_at
    )
    VALUES (
        p_pvc_id,
        new_pv_id,
        'DYNAMIC_PROVISION',
        'Succeeded',
        NOW()
    );

    RETURN new_pv_id;
END;
$$;

-- ============================================================
-- CLAIM EXPANSION
-- ============================================================

CREATE OR REPLACE FUNCTION expand_persistent_volume_claim(
    p_pvc_id BIGINT,
    p_new_capacity INTEGER
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    claim persistent_volume_claims%ROWTYPE;
    policy storage_classes%ROWTYPE;
BEGIN
    IF p_new_capacity <= 0 THEN
        RAISE EXCEPTION 'Capacity must be positive';
    END IF;

    SELECT *
    INTO claim
    FROM persistent_volume_claims
    WHERE pvc_id = p_pvc_id
    FOR UPDATE;

    IF NOT FOUND OR claim.status <> 'Bound' THEN
        RAISE EXCEPTION 'A bound PVC is required';
    END IF;

    SELECT *
    INTO policy
    FROM storage_classes
    WHERE storage_class_id = claim.storage_class_id;

    IF NOT policy.allow_volume_expansion THEN
        RAISE EXCEPTION 'Expansion is disabled';
    END IF;

    IF p_new_capacity < claim.requested_gib THEN
        RAISE EXCEPTION 'Volume shrinking is unsupported';
    END IF;

    UPDATE persistent_volumes
    SET capacity_gib = p_new_capacity
    WHERE pv_id = claim.pv_id;

    UPDATE persistent_volume_claims
    SET requested_gib = p_new_capacity
    WHERE pvc_id = p_pvc_id;

    INSERT INTO storage_operations (
        pvc_id,
        pv_id,
        operation_type,
        status,
        completed_at,
        metadata
    )
    VALUES (
        p_pvc_id,
        claim.pv_id,
        'VOLUME_EXPANSION',
        'Succeeded',
        NOW(),
        JSONB_BUILD_OBJECT(
            'new_capacity_gib',
            p_new_capacity
        )
    );
END;
$$;

-- ============================================================
-- STATEFULSET REGISTRATION
-- ============================================================

INSERT INTO stateful_sets (
    name,
    namespace,
    service_name,
    replicas,
    claim_template,
    storage_class_id,
    volume_capacity_gib
)
VALUES (
    'postgres',
    'production',
    'postgres-headless',
    3,
    'data',
    (
        SELECT storage_class_id
        FROM storage_classes
        WHERE name = 'fast-ssd'
    ),
    25
);

-- ============================================================
-- STATEFULSET POD AND PVC PROVISIONING
-- ============================================================

CREATE OR REPLACE PROCEDURE create_stateful_pod(
    p_stateful_set_id BIGINT,
    p_ordinal INTEGER,
    p_node VARCHAR DEFAULT NULL
)
LANGUAGE plpgsql
AS $$
DECLARE
    stateful_set stateful_sets%ROWTYPE;
    pvc_id_result BIGINT;
    pv_id_result BIGINT;
    claim_name VARCHAR(63);
    pod_name VARCHAR(127);
BEGIN
    SELECT *
    INTO stateful_set
    FROM stateful_sets
    WHERE stateful_set_id = p_stateful_set_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'StatefulSet not found';
    END IF;

    IF p_ordinal < 0 OR p_ordinal >= 100 THEN
        RAISE EXCEPTION 'Invalid pod ordinal';
    END IF;

    claim_name :=
        stateful_set.claim_template || '-' ||
        stateful_set.name || '-' || p_ordinal;

    pod_name :=
        stateful_set.name || '-' || p_ordinal;

    IF EXISTS (
        SELECT 1
        FROM stateful_pods
        WHERE stateful_set_id = p_stateful_set_id
          AND ordinal = p_ordinal
    ) THEN
        RAISE EXCEPTION 'Pod ordinal already exists';
    END IF;

    INSERT INTO persistent_volume_claims (
        name,
        namespace,
        requested_gib,
        storage_class_id,
        status,
        volume_mode
    )
    VALUES (
        claim_name,
        stateful_set.namespace,
        stateful_set.volume_capacity_gib,
        stateful_set.storage_class_id,
        'Pending',
        'Filesystem'
    )
    RETURNING pvc_id INTO pvc_id_result;

    INSERT INTO pvc_access_modes (pvc_id, mode)
    VALUES (pvc_id_result, 'ReadWriteOnce');

    pv_id_result := provision_persistent_volume(
        pvc_id_result,
        p_node
    );

    INSERT INTO stateful_pods (
        stateful_set_id,
        ordinal,
        name,
        status,
        pvc_id
    )
    VALUES (
        p_stateful_set_id,
        p_ordinal,
        pod_name,
        'Running',
        pvc_id_result
    );

    INSERT INTO storage_operations (
        pvc_id,
        pv_id,
        operation_type,
        status,
        completed_at
    )
    VALUES (
        pvc_id_result,
        pv_id_result,
        'STATEFUL_POD_STORAGE_CREATED',
        'Succeeded',
        NOW()
    );
END;
$$;

-- ============================================================
-- STATEFULSET SCALE-DOWN
-- PVCs remain available after pod removal.
-- ============================================================

CREATE OR REPLACE PROCEDURE scale_down_stateful_set(
    p_stateful_set_id BIGINT,
    p_desired_replicas INTEGER
)
LANGUAGE plpgsql
AS $$
DECLARE
    current_replicas INTEGER;
    pod_record RECORD;
BEGIN
    IF p_desired_replicas < 0 THEN
        RAISE EXCEPTION 'Replica count cannot be negative';
    END IF;

    SELECT COUNT(*)
    INTO current_replicas
    FROM stateful_pods
    WHERE stateful_set_id = p_stateful_set_id;

    IF p_desired_replicas > current_replicas THEN
        RAISE EXCEPTION 'Use ordered pod creation for scale-up';
    END IF;

    FOR pod_record IN
        SELECT pod_id, ordinal, pvc_id
        FROM stateful_pods
        WHERE stateful_set_id = p_stateful_set_id
          AND ordinal >= p_desired_replicas
        ORDER BY ordinal DESC
    LOOP
        UPDATE stateful_pods
        SET status = 'Terminating'
        WHERE pod_id = pod_record.pod_id;

        -- Deleting the pod does not delete its PVC.
        DELETE FROM stateful_pods
        WHERE pod_id = pod_record.pod_id;
    END LOOP;

    UPDATE stateful_sets
    SET replicas = p_desired_replicas
    WHERE stateful_set_id = p_stateful_set_id;
END;
$$;

-- ============================================================
-- RECLAIM RETAINED VOLUME
-- ============================================================

CREATE OR REPLACE FUNCTION reclaim_persistent_volume(
    p_pv_id BIGINT,
    p_data_sanitized BOOLEAN
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    IF NOT p_data_sanitized THEN
        RAISE EXCEPTION
            'Explicit data sanitization confirmation required';
    END IF;

    UPDATE persistent_volumes
    SET status = 'Available'
    WHERE pv_id = p_pv_id
      AND status = 'Released'
      AND claim_uid IS NULL;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'PV is not eligible for reclamation';
    END IF;
END;
$$;

-- ============================================================
-- VIEW: STORAGE CAPACITY AND BINDING
-- ============================================================

CREATE OR REPLACE VIEW storage_capacity_report AS
SELECT
    sc.name AS storage_class,
    COUNT(pv.pv_id) AS total_volumes,
    COUNT(pv.pv_id) FILTER (
        WHERE pv.status = 'Available'
    ) AS available_volumes,
    COUNT(pv.pv_id) FILTER (
        WHERE pv.status = 'Bound'
    ) AS bound_volumes,
    COUNT(pv.pv_id) FILTER (
        WHERE pv.status = 'Released'
    ) AS released_volumes,
    COALESCE(
        SUM(pv.capacity_gib) FILTER (
            WHERE pv.status = 'Available'
        ),
        0
    ) AS available_gib,
    COALESCE(
        SUM(pv.capacity_gib) FILTER (
            WHERE pv.status = 'Bound'
        ),
        0
    ) AS bound_gib
FROM storage_classes sc
LEFT JOIN persistent_volumes pv
    ON pv.storage_class_id = sc.storage_class_id
GROUP BY sc.storage_class_id, sc.name;

-- ============================================================
-- VIEW: CLAIM AND VOLUME RELATIONSHIP
-- ============================================================

CREATE OR REPLACE VIEW pvc_binding_report AS
SELECT
    pvc.namespace,
    pvc.name AS pvc_name,
    pvc.status AS pvc_status,
    pvc.requested_gib,
    sc.name AS storage_class,
    pv.name AS pv_name,
    pv.capacity_gib AS pv_capacity_gib,
    pv.status AS pv_status,
    pv.reclaim_policy
FROM persistent_volume_claims pvc
LEFT JOIN storage_classes sc
    ON sc.storage_class_id = pvc.storage_class_id
LEFT JOIN persistent_volumes pv
    ON pv.pv_id = pvc.pv_id;

-- ============================================================
-- QUERY: AVAILABLE VOLUMES
-- ============================================================

SELECT
    pv.name,
    pv.capacity_gib,
    sc.name AS storage_class,
    pv.status,
    pv.node_affinity
FROM persistent_volumes pv
JOIN storage_classes sc
    ON sc.storage_class_id = pv.storage_class_id
WHERE pv.status = 'Available'
ORDER BY pv.capacity_gib;

-- ============================================================
-- QUERY: PVC BINDING STATUS
-- ============================================================

SELECT *
FROM pvc_binding_report
ORDER BY namespace, pvc_name;

-- ============================================================
-- QUERY: STORAGE AGGREGATION
-- ============================================================

SELECT *
FROM storage_capacity_report
ORDER BY storage_class;

-- ============================================================
-- QUERY: UNRESOLVED CLAIMS
-- ============================================================

SELECT
    namespace,
    name,
    requested_gib,
    status
FROM persistent_volume_claims
WHERE status IN ('Pending', 'Lost')
ORDER BY created_at;

-- ============================================================
-- QUERY: STATEFULSET POD IDENTITY
-- ============================================================

SELECT
    ss.name AS stateful_set,
    ss.namespace,
    pod.name AS pod_name,
    pod.ordinal,
    pod.status,
    pvc.name AS persistent_volume_claim,
    pv.name AS persistent_volume
FROM stateful_sets ss
JOIN stateful_pods pod
    ON pod.stateful_set_id = ss.stateful_set_id
JOIN persistent_volume_claims pvc
    ON pvc.pvc_id = pod.pvc_id
LEFT JOIN persistent_volumes pv
    ON pv.pv_id = pvc.pv_id
ORDER BY ss.name, pod.ordinal;

-- ============================================================
-- QUERY: CLAIM ELIGIBILITY EVALUATION
-- ============================================================

WITH pending_claims AS (
    SELECT *
    FROM persistent_volume_claims
    WHERE status = 'Pending'
),
eligible_volumes AS (
    SELECT
        pvc.pvc_id,
        pv.pv_id,
        pv.name AS pv_name,
        pv.capacity_gib,
        ROW_NUMBER() OVER (
            PARTITION BY pvc.pvc_id
            ORDER BY pv.capacity_gib, pv.pv_id
        ) AS candidate_rank
    FROM pending_claims pvc
    JOIN persistent_volumes pv
        ON pv.status = 'Available'
       AND pv.storage_class_id = pvc.storage_class_id
       AND pv.capacity_gib >= pvc.requested_gib
       AND pv.volume_mode = pvc.volume_mode
    WHERE NOT EXISTS (
        SELECT 1
        FROM pvc_access_modes requested
        WHERE requested.pvc_id = pvc.pvc_id
          AND NOT EXISTS (
              SELECT 1
              FROM pv_access_modes supported
              WHERE supported.pv_id = pv.pv_id
                AND supported.mode = requested.mode
          )
    )
)
SELECT
    pvc.pvc_id,
    pvc.name,
    pvc.namespace,
    pvc.requested_gib,
    candidate.pv_name AS best_candidate
FROM pending_claims pvc
LEFT JOIN eligible_volumes candidate
    ON candidate.pvc_id = pvc.pvc_id
   AND candidate.candidate_rank = 1;

-- ============================================================
-- QUERY: PROVISIONING FAILURE REPORT
-- ============================================================

SELECT
    operation_id,
    operation_type,
    status,
    error_message,
    created_at
FROM storage_operations
WHERE status = 'Failed'
ORDER BY created_at DESC;

-- ============================================================
-- QUERY: STORAGE UTILIZATION
-- ============================================================

SELECT
    sc.name AS storage_class,
    SUM(pv.capacity_gib) AS provisioned_gib,
    SUM(pv.capacity_gib) FILTER (
        WHERE pv.status = 'Bound'
    ) AS bound_gib,
    ROUND(
        100.0 *
        SUM(pv.capacity_gib) FILTER (
            WHERE pv.status = 'Bound'
        ) /
        NULLIF(SUM(pv.capacity_gib), 0),
        2
    ) AS bound_capacity_percentage
FROM storage_classes sc
LEFT JOIN persistent_volumes pv
    ON pv.storage_class_id = sc.storage_class_id
GROUP BY sc.name;

-- ============================================================
-- QUERY: RETAINED VOLUMES REQUIRING ADMINISTRATIVE REVIEW
-- ============================================================

SELECT
    name,
    capacity_gib,
    status,
    reclaim_policy,
    storage_backend_id
FROM persistent_volumes
WHERE status = 'Released'
  AND reclaim_policy = 'Retain';

COMMIT;

-- ============================================================
-- EXAMPLE TRANSACTION: DYNAMIC PROVISIONING
-- ============================================================

BEGIN;

DO $$
DECLARE
    selected_pvc BIGINT;
    new_pv BIGINT;
BEGIN
    INSERT INTO persistent_volume_claims (
        name,
        namespace,
        requested_gib,
        storage_class_id,
        status
    )
    VALUES (
        'redis-cache',
        'production',
        30,
        (
            SELECT storage_class_id
            FROM storage_classes
            WHERE name = 'fast-ssd'
        ),
        'Pending'
    )
    RETURNING pvc_id INTO selected_pvc;

    INSERT INTO pvc_access_modes (pvc_id, mode)
    VALUES (selected_pvc, 'ReadWriteOnce');

    new_pv := provision_persistent_volume(
        selected_pvc,
        'worker-1'
    );

    RAISE NOTICE
        'PVC % dynamically bound to PV %',
        selected_pvc,
        new_pv;
END;
$$;

COMMIT;

-- ============================================================
-- EXAMPLE TRANSACTION: VOLUME EXPANSION
-- ============================================================

BEGIN;

SELECT expand_persistent_volume_claim(
    (
        SELECT pvc_id
        FROM persistent_volume_claims
        WHERE namespace = 'production'
          AND name = 'postgres-data'
    ),
    150
);

COMMIT;

-- ============================================================
-- FINAL REPORTING QUERIES
-- ============================================================

SELECT * FROM storage_capacity_report;

SELECT * FROM pvc_binding_report;

SELECT
    name,
    namespace,
    replicas,
    service_name,
    claim_template
FROM stateful_sets;

SELECT
    operation_type,
    status,
    COUNT(*) AS operation_count
FROM storage_operations
GROUP BY operation_type, status
ORDER BY operation_type, status;
