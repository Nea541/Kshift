-- Deployment-managed identity/role assignment; no workflow RPC can grant roles.
CREATE TABLE kshift.workflow_principal (
    project_id uuid NOT NULL REFERENCES kshift.project(id) ON DELETE CASCADE,
    role integer NOT NULL CHECK (role BETWEEN 1 AND 7),
    actor_id uuid NOT NULL REFERENCES kshift.app_user(id),
    human boolean NOT NULL,
    PRIMARY KEY (project_id, role),
    FOREIGN KEY (project_id, actor_id) REFERENCES kshift.project_member(project_id, user_id) ON DELETE CASCADE,
    CHECK (human = (role <> 7))
);

CREATE TABLE kshift.workflow_instance (
    id uuid PRIMARY KEY,
    project_id uuid NOT NULL REFERENCES kshift.project(id) ON DELETE CASCADE,
    binding_id uuid NOT NULL,
    discussion_external_id text NOT NULL,
    revision bigint NOT NULL CHECK (revision >= 0),
    snapshot bytea NOT NULL,
    last_locked_intake bytea,
    UNIQUE (binding_id, discussion_external_id)
);

CREATE TABLE kshift.workflow_attestation (
    workflow_id uuid NOT NULL REFERENCES kshift.workflow_instance(id) ON DELETE CASCADE,
    stage integer NOT NULL,
    attempt bigint NOT NULL CHECK (attempt > 0),
    gate_key text NOT NULL,
    platform_key text NOT NULL,
    id uuid NOT NULL UNIQUE,
    actor_id uuid NOT NULL REFERENCES kshift.app_user(id),
    input bytea NOT NULL,
    recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    PRIMARY KEY (workflow_id, stage, attempt, gate_key, platform_key)
);

CREATE TABLE kshift.workflow_event (
    workflow_id uuid NOT NULL REFERENCES kshift.workflow_instance(id) ON DELETE CASCADE,
    revision bigint NOT NULL CHECK (revision > 0),
    event_id uuid NOT NULL UNIQUE,
    client_id uuid NOT NULL,
    command_id uuid NOT NULL,
    actor_id uuid NOT NULL REFERENCES kshift.app_user(id),
    request bytea NOT NULL,
    response bytea NOT NULL,
    PRIMARY KEY (workflow_id, revision),
    UNIQUE (workflow_id, client_id, command_id)
);

-- The GitHub queue owns remote retries/reconciliation once operation_id is set.
CREATE TABLE kshift.workflow_writeback (
    event_id uuid PRIMARY KEY REFERENCES kshift.workflow_event(event_id) ON DELETE CASCADE,
    idempotency_key text NOT NULL UNIQUE,
    body text NOT NULL,
    frozen_request bytea,
    operation_id uuid,
    last_error_code text,
    next_attempt_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX workflow_writeback_due_idx ON kshift.workflow_writeback(next_attempt_at, event_id)
    WHERE operation_id IS NULL;

-- The runtime can read grants and append audit/evidence, but cannot rewrite them.
DO $$ BEGIN
    IF EXISTS (SELECT FROM pg_roles WHERE rolname = 'kshift_app') THEN
        REVOKE ALL ON kshift.workflow_principal, kshift.workflow_attestation, kshift.workflow_event FROM kshift_app;
        GRANT SELECT ON kshift.workflow_principal TO kshift_app;
        GRANT SELECT, INSERT ON kshift.workflow_attestation, kshift.workflow_event TO kshift_app;
    END IF;
END $$;
