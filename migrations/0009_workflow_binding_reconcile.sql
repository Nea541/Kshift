-- Bind confirmation signatures to the database so exact, expired envelopes
-- can be independently verified across process restarts and replicas.
CREATE TABLE kshift.workflow_binding_signing_key (
    singleton boolean PRIMARY KEY CHECK (singleton),
    key_bytes bytea NOT NULL CHECK (octet_length(key_bytes) = 32)
);
INSERT INTO kshift.workflow_binding_signing_key VALUES (true,
    sha256(uuid_send(gen_random_uuid()) || uuid_send(gen_random_uuid()) || uuid_send(gen_random_uuid())));

-- Terminal non-commit audit. Core writes this with the same actor/command
-- transaction lock used for receipts, so a not-committed command stays closed.
CREATE TABLE kshift.workflow_binding_noncommit (
    terminal_id uuid PRIMARY KEY,
    project_id uuid NOT NULL REFERENCES kshift.project(id),
    workflow_id uuid NOT NULL,
    actor_id uuid NOT NULL REFERENCES kshift.app_user(id),
    session_id uuid NOT NULL REFERENCES kshift.workflow_binding_gui_session(id),
    command_id uuid NOT NULL,
    request_sha256 bytea NOT NULL CHECK (octet_length(request_sha256) = 32),
    response bytea NOT NULL,
    closed_at timestamptz NOT NULL,
    UNIQUE (actor_id, command_id)
);

DO $$ BEGIN
    IF EXISTS (SELECT FROM pg_roles WHERE rolname = 'kshift_app') THEN
        REVOKE ALL ON kshift.workflow_binding_signing_key, kshift.workflow_binding_noncommit FROM kshift_app;
        GRANT SELECT ON kshift.workflow_binding_signing_key TO kshift_app;
        GRANT SELECT, INSERT ON kshift.workflow_binding_noncommit TO kshift_app;
    END IF;
    IF EXISTS (SELECT FROM pg_roles WHERE rolname = 'kshift_admin') THEN
        GRANT SELECT ON kshift.workflow_binding_noncommit, kshift.workflow_binding_receipt TO kshift_admin;
    END IF;
END $$;
