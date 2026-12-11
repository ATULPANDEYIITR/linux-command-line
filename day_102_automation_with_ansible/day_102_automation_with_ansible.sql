/*
 * ANSIBLE AUTOMATION MANAGEMENT DATABASE
 * PostgreSQL 14+
 *
 * Models:
 *   Inventories and host groups
 *   Inventory variables and precedence
 *   Playbooks and plays
 *   Roles and reusable tasks
 *   Templates
 *   Automation runs and execution events
 *   Handler notifications
 *   Check mode
 *   Idempotent task outcomes
 *
 * Sample workflow:
 *   Register inventory
 *   Register hosts
 *   Create reusable roles
 *   Define playbook tasks
 *   Execute a run
 *   Record task outcomes
 *   Generate operational reports
 *
 * Run with psql.
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS ansible_lab;

SET search_path TO ansible_lab, public;

-- =========================================================
-- ENUMERATIONS
-- =========================================================

CREATE TYPE host_status AS ENUM (
    'ready',
    'unreachable',
    'disabled'
);

CREATE TYPE task_module AS ENUM (
    'package',
    'service',
    'template',
    'command',
    'assert'
);

CREATE TYPE task_status AS ENUM (
    'ok',
    'changed',
    'failed',
    'skipped'
);

CREATE TYPE run_status AS ENUM (
    'pending',
    'running',
    'successful',
    'partially_failed',
    'failed',
    'cancelled'
);

CREATE TYPE desired_state AS ENUM (
    'present',
    'absent',
    'started',
    'stopped',
    'restarted'
);

-- =========================================================
-- INVENTORIES
-- =========================================================

CREATE TABLE inventories (
    inventory_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    inventory_name VARCHAR(150) NOT NULL UNIQUE,
    description TEXT NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CHECK (length(trim(inventory_name)) > 0)
);

CREATE TABLE inventory_groups (
    group_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    inventory_id BIGINT NOT NULL
        REFERENCES inventories(inventory_id) ON DELETE CASCADE,
    group_name VARCHAR(128) NOT NULL,
    parent_group_id BIGINT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (inventory_id, group_name),
    UNIQUE (group_id, inventory_id),
    FOREIGN KEY (parent_group_id, inventory_id)
        REFERENCES inventory_groups(group_id, inventory_id),
    CHECK (parent_group_id IS NULL OR parent_group_id <> group_id)
);

CREATE INDEX idx_inventory_groups_parent
    ON inventory_groups(inventory_id, parent_group_id);

CREATE TABLE hosts (
    host_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    inventory_id BIGINT NOT NULL
        REFERENCES inventories(inventory_id) ON DELETE CASCADE,
    hostname VARCHAR(253) NOT NULL,
    ansible_host INET NOT NULL,
    connection_type VARCHAR(32) NOT NULL DEFAULT 'ssh',
    ssh_port INTEGER NOT NULL DEFAULT 22,
    host_state host_status NOT NULL DEFAULT 'ready',
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (inventory_id, hostname),
    CHECK (ssh_port BETWEEN 1 AND 65535),
    CHECK (connection_type IN ('ssh', 'local', 'winrm', 'network_cli'))
);

CREATE INDEX idx_hosts_inventory_state
    ON hosts(inventory_id, host_state);

CREATE TABLE host_group_memberships (
    host_id BIGINT NOT NULL
        REFERENCES hosts(host_id) ON DELETE CASCADE,
    group_id BIGINT NOT NULL
        REFERENCES inventory_groups(group_id) ON DELETE CASCADE,
    PRIMARY KEY (host_id, group_id)
);

CREATE INDEX idx_memberships_group
    ON host_group_memberships(group_id, host_id);

-- =========================================================
-- VARIABLE MANAGEMENT
-- =========================================================

CREATE TABLE inventory_variables (
    variable_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    inventory_id BIGINT NOT NULL
        REFERENCES inventories(inventory_id) ON DELETE CASCADE,
    host_id BIGINT REFERENCES hosts(host_id) ON DELETE CASCADE,
    group_id BIGINT REFERENCES inventory_groups(group_id) ON DELETE CASCADE,
    variable_name VARCHAR(128) NOT NULL,
    variable_value JSONB NOT NULL,
    precedence_level SMALLINT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CHECK (
        (host_id IS NOT NULL)::INTEGER +
        (group_id IS NOT NULL)::INTEGER <= 1
    ),
    CHECK (length(trim(variable_name)) > 0)
);

CREATE INDEX idx_inventory_variables_host
    ON inventory_variables(host_id, variable_name)
    WHERE host_id IS NOT NULL;

CREATE INDEX idx_inventory_variables_group
    ON inventory_variables(group_id, variable_name)
    WHERE group_id IS NOT NULL;

-- =========================================================
-- PLAYBOOKS AND ROLES
-- =========================================================

CREATE TABLE playbooks (
    playbook_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    inventory_id BIGINT NOT NULL
        REFERENCES inventories(inventory_id),
    playbook_name VARCHAR(200) NOT NULL,
    description TEXT NOT NULL DEFAULT '',
    version INTEGER NOT NULL DEFAULT 1,
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (inventory_id, playbook_name),
    CHECK (version > 0)
);

CREATE TABLE plays (
    play_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    playbook_id BIGINT NOT NULL
        REFERENCES playbooks(playbook_id) ON DELETE CASCADE,
    play_name VARCHAR(200) NOT NULL,
    host_pattern VARCHAR(253) NOT NULL,
    serial_limit INTEGER NOT NULL DEFAULT 0,
    variables JSONB NOT NULL DEFAULT '{}'::JSONB,
    execution_order INTEGER NOT NULL,
    UNIQUE (playbook_id, execution_order),
    CHECK (serial_limit >= 0),
    CHECK (jsonb_typeof(variables) = 'object')
);

CREATE TABLE roles (
    role_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    role_name VARCHAR(150) NOT NULL UNIQUE,
    description TEXT NOT NULL DEFAULT '',
    version VARCHAR(30) NOT NULL DEFAULT '1.0.0',
    defaults JSONB NOT NULL DEFAULT '{}'::JSONB,
    UNIQUE (role_name, version),
    CHECK (jsonb_typeof(defaults) = 'object')
);

CREATE TABLE play_roles (
    play_id BIGINT NOT NULL
        REFERENCES plays(play_id) ON DELETE CASCADE,
    role_id BIGINT NOT NULL REFERENCES roles(role_id),
    execution_order INTEGER NOT NULL,
    PRIMARY KEY (play_id, role_id),
    UNIQUE (play_id, execution_order)
);

-- =========================================================
-- TASKS AND HANDLERS
-- =========================================================

CREATE TABLE automation_tasks (
    task_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    role_id BIGINT REFERENCES roles(role_id) ON DELETE CASCADE,
    play_id BIGINT REFERENCES plays(play_id) ON DELETE CASCADE,
    task_name VARCHAR(200) NOT NULL,
    module task_module NOT NULL,
    arguments JSONB NOT NULL DEFAULT '{}'::JSONB,
    task_tags TEXT[] NOT NULL DEFAULT ARRAY[]::TEXT[],
    is_handler BOOLEAN NOT NULL DEFAULT FALSE,
    execution_order INTEGER NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CHECK (
        (role_id IS NOT NULL)::INTEGER +
        (play_id IS NOT NULL)::INTEGER = 1
    ),
    CHECK (jsonb_typeof(arguments) = 'object'),
    CHECK (execution_order >= 0)
);

CREATE UNIQUE INDEX idx_role_task_order
    ON automation_tasks(role_id, execution_order)
    WHERE role_id IS NOT NULL;

CREATE UNIQUE INDEX idx_play_task_order
    ON automation_tasks(play_id, execution_order)
    WHERE play_id IS NOT NULL;

CREATE INDEX idx_tasks_module
    ON automation_tasks(module);

CREATE INDEX idx_tasks_tags
    ON automation_tasks USING GIN(task_tags);

CREATE TABLE task_dependencies (
    task_id BIGINT NOT NULL
        REFERENCES automation_tasks(task_id) ON DELETE CASCADE,
    depends_on_task_id BIGINT NOT NULL
        REFERENCES automation_tasks(task_id) ON DELETE CASCADE,
    PRIMARY KEY (task_id, depends_on_task_id),
    CHECK (task_id <> depends_on_task_id)
);

CREATE TABLE handler_notifications (
    notification_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    notifying_task_id BIGINT NOT NULL
        REFERENCES automation_tasks(task_id) ON DELETE CASCADE,
    handler_task_id BIGINT NOT NULL
        REFERENCES automation_tasks(task_id) ON DELETE CASCADE,
    UNIQUE (notifying_task_id, handler_task_id),
    CHECK (notifying_task_id <> handler_task_id)
);

-- =========================================================
-- TEMPLATES
-- =========================================================

CREATE TABLE automation_templates (
    template_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    role_id BIGINT REFERENCES roles(role_id) ON DELETE CASCADE,
    template_name VARCHAR(200) NOT NULL,
    source_content TEXT NOT NULL,
    destination_path TEXT NOT NULL,
    checksum CHAR(64),
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CHECK (left(destination_path, 1) = '/')
);

-- =========================================================
-- EXECUTION RUNS
-- =========================================================

CREATE TABLE automation_runs (
    run_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    playbook_id BIGINT NOT NULL
        REFERENCES playbooks(playbook_id),
    run_uuid UUID NOT NULL UNIQUE DEFAULT gen_random_uuid(),
    execution_status run_status NOT NULL DEFAULT 'pending',
    check_mode BOOLEAN NOT NULL DEFAULT FALSE,
    triggered_by VARCHAR(150) NOT NULL,
    started_at TIMESTAMPTZ,
    completed_at TIMESTAMPTZ,
    extra_variables JSONB NOT NULL DEFAULT '{}'::JSONB,
    error_message TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CHECK (jsonb_typeof(extra_variables) = 'object'),
    CHECK (
        completed_at IS NULL OR
        started_at IS NULL OR
        completed_at >= started_at
    )
);

CREATE INDEX idx_runs_playbook_date
    ON automation_runs(playbook_id, created_at DESC);

CREATE INDEX idx_runs_status
    ON automation_runs(execution_status, created_at DESC);

CREATE TABLE run_hosts (
    run_host_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    run_id BIGINT NOT NULL
        REFERENCES automation_runs(run_id) ON DELETE CASCADE,
    host_id BIGINT NOT NULL REFERENCES hosts(host_id),
    host_status host_status NOT NULL DEFAULT 'ready',
    ok_count INTEGER NOT NULL DEFAULT 0,
    changed_count INTEGER NOT NULL DEFAULT 0,
    failed_count INTEGER NOT NULL DEFAULT 0,
    skipped_count INTEGER NOT NULL DEFAULT 0,
    UNIQUE (run_id, host_id),
    CHECK (
        ok_count >= 0 AND changed_count >= 0 AND
        failed_count >= 0 AND skipped_count >= 0
    )
);

CREATE TABLE task_execution_events (
    event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    run_id BIGINT NOT NULL
        REFERENCES automation_runs(run_id) ON DELETE CASCADE,
    host_id BIGINT NOT NULL REFERENCES hosts(host_id),
    task_id BIGINT REFERENCES automation_tasks(task_id),
    task_name VARCHAR(200) NOT NULL,
    execution_status task_status NOT NULL,
    message TEXT NOT NULL DEFAULT '',
    execution_duration_ms BIGINT NOT NULL DEFAULT 0,
    check_mode BOOLEAN NOT NULL DEFAULT FALSE,
    executed_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CHECK (execution_duration_ms >= 0)
);

CREATE INDEX idx_events_run_host
    ON task_execution_events(run_id, host_id, executed_at);

CREATE INDEX idx_events_failed
    ON task_execution_events(run_id, executed_at DESC)
    WHERE execution_status = 'failed';

-- =========================================================
-- VARIABLE RESOLUTION
-- =========================================================

CREATE OR REPLACE FUNCTION resolve_host_variables(
    p_host_id BIGINT,
    p_play_variables JSONB DEFAULT '{}'::JSONB,
    p_extra_variables JSONB DEFAULT '{}'::JSONB
)
RETURNS JSONB
LANGUAGE SQL
STABLE
AS $$
    WITH group_values AS (
        SELECT iv.variable_name, iv.variable_value,
               iv.precedence_level
        FROM inventory_variables iv
        JOIN host_group_memberships hgm
            ON hgm.group_id = iv.group_id
        WHERE hgm.host_id = p_host_id
    ),
    host_values AS (
        SELECT variable_name, variable_value, precedence_level
        FROM inventory_variables
        WHERE host_id = p_host_id
    ),
    resolved AS (
        SELECT variable_name,
               variable_value,
               precedence_level
        FROM group_values

        UNION ALL

        SELECT variable_name,
               variable_value,
               precedence_level
        FROM host_values
    ),
    selected AS (
        SELECT DISTINCT ON (variable_name)
            variable_name,
            variable_value
        FROM resolved
        ORDER BY variable_name, precedence_level DESC
    )
    SELECT
        COALESCE(
            jsonb_object_agg(variable_name, variable_value),
            '{}'::JSONB
        )
        || COALESCE(p_play_variables, '{}'::JSONB)
        || COALESCE(p_extra_variables, '{}'::JSONB)
    FROM selected;
$$;

-- =========================================================
-- TASK VALIDATION
-- =========================================================

CREATE OR REPLACE FUNCTION validate_task_arguments()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.module = 'package' THEN
        IF NOT (NEW.arguments ? 'name') THEN
            RAISE EXCEPTION 'Package task requires name';
        END IF;

        IF COALESCE(NEW.arguments->>'state', 'present')
           NOT IN ('present', 'absent') THEN
            RAISE EXCEPTION 'Invalid package state';
        END IF;

    ELSIF NEW.module = 'service' THEN
        IF NOT (NEW.arguments ? 'name') THEN
            RAISE EXCEPTION 'Service task requires name';
        END IF;

        IF COALESCE(NEW.arguments->>'state', 'started')
           NOT IN ('started', 'stopped', 'restarted') THEN
            RAISE EXCEPTION 'Invalid service state';
        END IF;

    ELSIF NEW.module = 'template' THEN
        IF NOT (NEW.arguments ? 'destination') OR
           NOT (NEW.arguments ? 'content') THEN
            RAISE EXCEPTION 'Template requires destination and content';
        END IF;

        IF left(NEW.arguments->>'destination', 1) <> '/' THEN
            RAISE EXCEPTION 'Template destination must be absolute';
        END IF;

    ELSIF NEW.module = 'command' THEN
        IF NOT (NEW.arguments ? 'command') THEN
            RAISE EXCEPTION 'Command task requires command';
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_task
BEFORE INSERT OR UPDATE ON automation_tasks
FOR EACH ROW
EXECUTE FUNCTION validate_task_arguments();

-- =========================================================
-- EXECUTION EVENT VALIDATION
-- =========================================================

CREATE OR REPLACE FUNCTION validate_execution_event()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_inventory_id BIGINT;
    v_host_inventory_id BIGINT;
    v_status run_status;
BEGIN
    SELECT execution_status, p.inventory_id
    INTO v_status, v_inventory_id
    FROM automation_runs r
    JOIN playbooks p ON p.playbook_id = r.playbook_id
    WHERE r.run_id = NEW.run_id
    FOR UPDATE OF r;

    IF v_status <> 'running' THEN
        RAISE EXCEPTION 'Events require a running automation run';
    END IF;

    SELECT inventory_id
    INTO v_host_inventory_id
    FROM hosts
    WHERE host_id = NEW.host_id;

    IF v_inventory_id <> v_host_inventory_id THEN
        RAISE EXCEPTION
            'Execution host does not belong to playbook inventory';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_execution_event
BEFORE INSERT ON task_execution_events
FOR EACH ROW
EXECUTE FUNCTION validate_execution_event();

-- =========================================================
-- RUN MANAGEMENT
-- =========================================================

CREATE OR REPLACE PROCEDURE start_automation_run(
    p_playbook_id BIGINT,
    p_triggered_by VARCHAR(150),
    p_check_mode BOOLEAN DEFAULT FALSE,
    p_extra_variables JSONB DEFAULT '{}'::JSONB,
    INOUT p_run_id BIGINT DEFAULT NULL
)
LANGUAGE plpgsql
AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM playbooks
        WHERE playbook_id = p_playbook_id
          AND active = TRUE
    ) THEN
        RAISE EXCEPTION 'Playbook is missing or inactive';
    END IF;

    IF p_triggered_by IS NULL OR length(trim(p_triggered_by)) = 0 THEN
        RAISE EXCEPTION 'Trigger identity is required';
    END IF;

    INSERT INTO automation_runs (
        playbook_id,
        execution_status,
        check_mode,
        triggered_by,
        started_at,
        extra_variables
    )
    VALUES (
        p_playbook_id,
        'running',
        p_check_mode,
        p_triggered_by,
        CURRENT_TIMESTAMP,
        COALESCE(p_extra_variables, '{}'::JSONB)
    )
    RETURNING run_id INTO p_run_id;
END;
$$;

CREATE OR REPLACE FUNCTION finish_automation_run(
    p_run_id BIGINT
)
RETURNS run_status
LANGUAGE plpgsql
AS $$
DECLARE
    v_failed BIGINT;
    v_total BIGINT;
    v_result run_status;
BEGIN
    SELECT
        COUNT(*) FILTER (WHERE execution_status = 'failed'),
        COUNT(*)
    INTO v_failed, v_total
    FROM task_execution_events
    WHERE run_id = p_run_id;

    IF v_total = 0 THEN
        v_result := 'failed';
    ELSIF v_failed = 0 THEN
        v_result := 'successful';
    ELSIF v_failed < v_total THEN
        v_result := 'partially_failed';
    ELSE
        v_result := 'failed';
    END IF;

    UPDATE automation_runs
    SET execution_status = v_result,
        completed_at = CURRENT_TIMESTAMP
    WHERE run_id = p_run_id
      AND execution_status = 'running';

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Run is not in running state';
    END IF;

    RETURN v_result;
END;
$$;

-- =========================================================
-- EXECUTION REPORTING
-- =========================================================

CREATE OR REPLACE VIEW v_automation_run_summary AS
SELECT
    r.run_id,
    r.run_uuid,
    p.playbook_name,
    r.execution_status,
    r.check_mode,
    r.triggered_by,
    r.started_at,
    r.completed_at,
    COUNT(e.event_id) AS total_tasks,
    COUNT(e.event_id) FILTER (
        WHERE e.execution_status = 'ok'
    ) AS successful_tasks,
    COUNT(e.event_id) FILTER (
        WHERE e.execution_status = 'changed'
    ) AS changed_tasks,
    COUNT(e.event_id) FILTER (
        WHERE e.execution_status = 'failed'
    ) AS failed_tasks,
    COUNT(e.event_id) FILTER (
        WHERE e.execution_status = 'skipped'
    ) AS skipped_tasks
FROM automation_runs r
JOIN playbooks p ON p.playbook_id = r.playbook_id
LEFT JOIN task_execution_events e ON e.run_id = r.run_id
GROUP BY r.run_id, p.playbook_name;

CREATE OR REPLACE VIEW v_host_task_failures AS
SELECT
    r.run_id,
    p.playbook_name,
    h.hostname,
    e.task_name,
    e.message,
    e.executed_at
FROM task_execution_events e
JOIN automation_runs r ON r.run_id = e.run_id
JOIN playbooks p ON p.playbook_id = r.playbook_id
JOIN hosts h ON h.host_id = e.host_id
WHERE e.execution_status = 'failed';

-- =========================================================
-- DEMONSTRATION DATA
-- =========================================================

INSERT INTO inventories (inventory_name, description)
VALUES (
    'production',
    'Production web and database infrastructure'
);

INSERT INTO inventory_groups (
    inventory_id, group_name
)
SELECT inventory_id, 'webservers'
FROM inventories
WHERE inventory_name = 'production';

INSERT INTO inventory_groups (
    inventory_id, group_name
)
SELECT inventory_id, 'databases'
FROM inventories
WHERE inventory_name = 'production';

INSERT INTO hosts (
    inventory_id, hostname, ansible_host, host_state
)
SELECT inventory_id, 'web01', '192.0.2.10', 'ready'
FROM inventories WHERE inventory_name = 'production';

INSERT INTO hosts (
    inventory_id, hostname, ansible_host, host_state
)
SELECT inventory_id, 'web02', '192.0.2.11', 'ready'
FROM inventories WHERE inventory_name = 'production';

INSERT INTO hosts (
    inventory_id, hostname, ansible_host, host_state
)
SELECT inventory_id, 'db01', '192.0.2.20', 'ready'
FROM inventories WHERE inventory_name = 'production';

INSERT INTO hosts (
    inventory_id, hostname, ansible_host, host_state
)
SELECT inventory_id, 'web03', '192.0.2.12', 'unreachable'
FROM inventories WHERE inventory_name = 'production';

INSERT INTO host_group_memberships (host_id, group_id)
SELECT h.host_id, g.group_id
FROM hosts h
JOIN inventory_groups g
    ON g.inventory_id = h.inventory_id
WHERE
    (h.hostname LIKE 'web%' AND g.group_name = 'webservers')
    OR
    (h.hostname = 'db01' AND g.group_name = 'databases');

INSERT INTO inventory_variables (
    inventory_id, group_id, variable_name,
    variable_value, precedence_level
)
SELECT
    inventory_id, group_id, 'http_port',
    '8080'::JSONB, 10
FROM inventory_groups
WHERE group_name = 'webservers';

INSERT INTO inventory_variables (
    inventory_id, group_id, variable_name,
    variable_value, precedence_level
)
SELECT
    inventory_id, group_id, 'environment',
    '"production"'::JSONB, 10
FROM inventory_groups
WHERE group_name = 'webservers';

INSERT INTO inventory_variables (
    inventory_id, group_id, variable_name,
    variable_value, precedence_level
)
SELECT
    inventory_id, group_id, 'database_port',
    '5432'::JSONB, 10
FROM inventory_groups
WHERE group_name = 'databases';

INSERT INTO inventory_variables (
    inventory_id, host_id, variable_name,
    variable_value, precedence_level
)
SELECT
    inventory_id, host_id, 'server_name',
    to_jsonb(hostname || '.internal'), 20
FROM hosts
WHERE hostname LIKE 'web%';

INSERT INTO roles (
    role_name, description, defaults
)
VALUES (
    'webserver',
    'Installs and configures Nginx',
    '{"application_name":"inventory-api"}'::JSONB
);

INSERT INTO playbooks (
    inventory_id, playbook_name, description
)
SELECT
    inventory_id,
    'production-web-deployment',
    'Deploy and configure production web servers'
FROM inventories
WHERE inventory_name = 'production';

INSERT INTO plays (
    playbook_id,
    play_name,
    host_pattern,
    serial_limit,
    variables,
    execution_order
)
SELECT
    playbook_id,
    'Configure production web servers',
    'webservers',
    2,
    '{"http_port":8080}'::JSONB,
    1
FROM playbooks
WHERE playbook_name = 'production-web-deployment';

INSERT INTO play_roles (
    play_id, role_id, execution_order
)
SELECT p.play_id, r.role_id, 1
FROM plays p
JOIN playbooks pb ON pb.playbook_id = p.playbook_id
CROSS JOIN roles r
WHERE pb.playbook_name = 'production-web-deployment'
  AND r.role_name = 'webserver';

INSERT INTO automation_tasks (
    role_id, task_name, module, arguments,
    task_tags, execution_order
)
SELECT
    role_id,
    'Install Nginx',
    'package',
    '{"name":"nginx","state":"present"}'::JSONB,
    ARRAY['packages'],
    1
FROM roles WHERE role_name = 'webserver';

INSERT INTO automation_tasks (
    role_id, task_name, module, arguments,
    task_tags, execution_order
)
SELECT
    role_id,
    'Configure virtual host',
    'template',
    jsonb_build_object(
        'destination', '/etc/nginx/conf.d/app.conf',
        'content',
        E'server_name {{ server_name }};\nlisten {{ http_port }};\n'
    ),
    ARRAY['configuration'],
    2
FROM roles WHERE role_name = 'webserver';

INSERT INTO automation_tasks (
    role_id, task_name, module, arguments,
    is_handler, execution_order
)
SELECT
    role_id,
    'Restart Nginx',
    'service',
    '{"name":"nginx","state":"restarted","enabled":true}'::JSONB,
    TRUE,
    3
FROM roles WHERE role_name = 'webserver';

-- Link template changes to the restart handler.
INSERT INTO handler_notifications (
    notifying_task_id,
    handler_task_id
)
SELECT source.task_id, handler.task_id
FROM automation_tasks source
JOIN automation_tasks handler
    ON handler.role_id = source.role_id
WHERE source.task_name = 'Configure virtual host'
  AND handler.task_name = 'Restart Nginx';

-- =========================================================
-- SAMPLE EXECUTION
-- =========================================================

DO $$
DECLARE
    v_playbook_id BIGINT;
    v_run_id BIGINT;
    v_host RECORD;
    v_task RECORD;
    v_status task_status;
BEGIN
    SELECT playbook_id
    INTO v_playbook_id
    FROM playbooks
    WHERE playbook_name = 'production-web-deployment';

    CALL start_automation_run(
        v_playbook_id,
        'deployment-service',
        FALSE,
        '{"deployment_version":"1.0.0"}'::JSONB,
        v_run_id
    );

    -- One event is recorded per task and selected host.
    FOR v_host IN
        SELECT h.host_id, h.hostname, h.host_state
        FROM hosts h
        JOIN inventory_groups g
            ON g.inventory_id = h.inventory_id
        JOIN host_group_memberships m
            ON m.host_id = h.host_id
           AND m.group_id = g.group_id
        WHERE g.group_name = 'webservers'
        ORDER BY h.hostname
    LOOP
        INSERT INTO run_hosts (run_id, host_id, host_status)
        VALUES (
            v_run_id,
            v_host.host_id,
            v_host.host_state
        );

        IF v_host.host_state <> 'ready' THEN
            INSERT INTO task_execution_events (
                run_id, host_id, task_name,
                execution_status, message
            )
            VALUES (
                v_run_id,
                v_host.host_id,
                'Host connection',
                'failed',
                'Host unreachable'
            );

            CONTINUE;
        END IF;

        FOR v_task IN
            SELECT task_id, task_name, module, arguments
            FROM automation_tasks
            WHERE role_id = (
                SELECT role_id FROM roles
                WHERE role_name = 'webserver'
            )
              AND is_handler = FALSE
            ORDER BY execution_order
        LOOP
            IF v_task.module = 'assert' THEN
                v_status := 'ok';

            ELSIF v_task.module = 'package' THEN
                v_status := 'changed';

            ELSIF v_task.module = 'template' THEN
                v_status := 'changed';

            ELSE
                v_status := 'skipped';
            END IF;

            INSERT INTO task_execution_events (
                run_id,
                host_id,
                task_id,
                task_name,
                execution_status,
                message,
                check_mode
            )
            VALUES (
                v_run_id,
                v_host.host_id,
                v_task.task_id,
                v_task.task_name,
                v_status,
                CASE v_status
                    WHEN 'changed' THEN 'Desired state would be applied'
                    WHEN 'ok' THEN 'Validation passed'
                    ELSE 'Task not executed'
                END,
                FALSE
            );
        END LOOP;

        -- Handler execution follows changed configuration tasks.
        INSERT INTO task_execution_events (
            run_id,
            host_id,
            task_id,
            task_name,
            execution_status,
            message
        )
        SELECT
            v_run_id,
            v_host.host_id,
            handler.task_id,
            handler.task_name,
            'changed',
            'Handler notified by changed configuration'
        FROM automation_tasks handler
        JOIN roles r ON r.role_id = handler.role_id
        WHERE r.role_name = 'webserver'
          AND handler.is_handler = TRUE
          AND EXISTS (
              SELECT 1
              FROM handler_notifications hn
              JOIN automation_tasks source
                  ON source.task_id = hn.notifying_task_id
              WHERE hn.handler_task_id = handler.task_id
                AND source.task_name = 'Configure virtual host'
          );

        UPDATE run_hosts rh
        SET
            ok_count = counts.ok_count,
            changed_count = counts.changed_count,
            failed_count = counts.failed_count,
            skipped_count = counts.skipped_count
        FROM (
            SELECT
                COUNT(*) FILTER (
                    WHERE execution_status = 'ok'
                )::INTEGER AS ok_count,
                COUNT(*) FILTER (
                    WHERE execution_status = 'changed'
                )::INTEGER AS changed_count,
                COUNT(*) FILTER (
                    WHERE execution_status = 'failed'
                )::INTEGER AS failed_count,
                COUNT(*) FILTER (
                    WHERE execution_status = 'skipped'
                )::INTEGER AS skipped_count
            FROM task_execution_events
            WHERE run_id = v_run_id
              AND host_id = v_host.host_id
        ) counts
        WHERE rh.run_id = v_run_id
          AND rh.host_id = v_host.host_id;
    END LOOP;

    PERFORM finish_automation_run(v_run_id);

    RAISE NOTICE 'Completed automation run %', v_run_id;
END;
$$;

-- =========================================================
-- RETRIEVAL AND EVALUATION QUERIES
-- =========================================================

-- 1. Retrieve inventory hosts and group memberships.
SELECT
    h.hostname,
    h.ansible_host,
    h.host_state,
    g.group_name
FROM hosts h
LEFT JOIN host_group_memberships m ON m.host_id = h.host_id
LEFT JOIN inventory_groups g ON g.group_id = m.group_id
ORDER BY h.hostname, g.group_name;

-- 2. Resolve host variables with precedence.
SELECT
    h.hostname,
    resolve_host_variables(
        h.host_id,
        '{"http_port":8080}'::JSONB,
        '{"deployment_version":"1.0.0"}'::JSONB
    ) AS effective_variables
FROM hosts h
WHERE h.hostname LIKE 'web%';

-- 3. Retrieve playbook and role task definitions.
SELECT
    p.playbook_name,
    pl.play_name,
    r.role_name,
    t.task_name,
    t.module,
    t.arguments,
    t.task_tags
FROM playbooks p
JOIN plays pl ON pl.playbook_id = p.playbook_id
JOIN play_roles pr ON pr.play_id = pl.play_id
JOIN roles r ON r.role_id = pr.role_id
JOIN automation_tasks t ON t.role_id = r.role_id
ORDER BY p.playbook_name, t.execution_order;

-- 4. Retrieve execution report.
SELECT *
FROM v_automation_run_summary
ORDER BY run_id DESC;

-- 5. Retrieve failed tasks.
SELECT *
FROM v_host_task_failures
ORDER BY run_id DESC, hostname;

-- 6. Aggregate task statuses by host.
SELECT
    h.hostname,
    e.execution_status,
    COUNT(*) AS task_count
FROM task_execution_events e
JOIN hosts h ON h.host_id = e.host_id
GROUP BY h.hostname, e.execution_status
ORDER BY h.hostname, e.execution_status;

-- 7. Find unreachable hosts.
SELECT
    hostname,
    ansible_host
FROM hosts
WHERE host_state = 'unreachable';

-- 8. Find tasks that notify handlers.
SELECT
    source.task_name AS notifying_task,
    handler.task_name AS handler
FROM handler_notifications hn
JOIN automation_tasks source
    ON source.task_id = hn.notifying_task_id
JOIN automation_tasks handler
    ON handler.task_id = hn.handler_task_id;

-- 9. Compare check-mode and normal executions.
SELECT
    check_mode,
    execution_status,
    COUNT(*) AS run_count
FROM automation_runs
GROUP BY check_mode, execution_status;

-- 10. Identify hosts with failure events.
SELECT
    h.hostname,
    COUNT(*) AS failure_count
FROM task_execution_events e
JOIN hosts h ON h.host_id = e.host_id
WHERE e.execution_status = 'failed'
GROUP BY h.hostname
ORDER BY failure_count DESC;

COMMIT;
