-- Provisioned by operators, never by a public application RPC. Store only the
-- hash of an independent random 256-bit secret, not the normal application token.
CREATE TABLE kshift.workflow_binding_gui_session (
    id uuid PRIMARY KEY,
    actor_id uuid NOT NULL REFERENCES kshift.app_user(id),
    token_sha256 bytea NOT NULL UNIQUE CHECK (octet_length(token_sha256) = 32),
    expires_at timestamptz NOT NULL,
    revoked_at timestamptz
);

CREATE TABLE kshift.workflow_binding_receipt (
    receipt_id uuid PRIMARY KEY,
    workflow_id uuid NOT NULL UNIQUE REFERENCES kshift.workflow_instance(id),
    actor_id uuid NOT NULL REFERENCES kshift.app_user(id),
    session_id uuid NOT NULL REFERENCES kshift.workflow_binding_gui_session(id),
    command_id uuid NOT NULL,
    request_sha256 bytea NOT NULL CHECK (octet_length(request_sha256) = 32),
    response bytea NOT NULL,
    bound_at timestamptz NOT NULL,
    UNIQUE (actor_id, command_id)
);

CREATE INDEX github_import_binding_audit_idx ON kshift.audit_log (project_id, entity_id)
    WHERE command_name = 'import_github_repository' AND entity_type = 'github_binding';

-- Row locks serialize revocation with a binding transaction without granting
-- the app role read access to secret digests or UPDATE access to either grant.
CREATE FUNCTION kshift.lock_workflow_binding_operator(actor uuid, project uuid, token_digest bytea)
RETURNS uuid LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT s.id FROM kshift.workflow_binding_gui_session s
    JOIN kshift.workflow_principal p ON p.actor_id = s.actor_id
    WHERE s.actor_id = actor AND s.token_sha256 = token_digest
      AND s.revoked_at IS NULL AND s.expires_at > clock_timestamp()
      AND p.project_id = project AND p.role = 1 AND p.human
      AND NOT EXISTS (SELECT FROM kshift.workflow_principal o WHERE o.actor_id = actor AND NOT o.human)
    FOR SHARE OF s, p;
$$;
REVOKE ALL ON FUNCTION kshift.lock_workflow_binding_operator(uuid, uuid, bytea) FROM PUBLIC;

DO $$ BEGIN
    IF EXISTS (SELECT FROM pg_roles WHERE rolname = 'kshift_app') THEN
        REVOKE ALL ON kshift.workflow_binding_gui_session, kshift.workflow_binding_receipt FROM kshift_app;
        GRANT SELECT, INSERT ON kshift.workflow_binding_receipt TO kshift_app;
        GRANT EXECUTE ON FUNCTION kshift.lock_workflow_binding_operator(uuid, uuid, bytea) TO kshift_app;
    END IF;
    IF EXISTS (SELECT FROM pg_roles WHERE rolname = 'kshift_admin') THEN
        GRANT SELECT, INSERT, UPDATE ON kshift.workflow_binding_gui_session TO kshift_admin;
    END IF;
END $$;
