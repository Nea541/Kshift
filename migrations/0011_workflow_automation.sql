-- Default-off, machine-only Workflow Automation Authorization.
-- Deployment/IaC owns principals, bot identities, grants and policies.
CREATE TABLE kshift.workflow_automation_principal (
    id uuid PRIMARY KEY,
    project_id uuid NOT NULL REFERENCES kshift.project(id),
    service_actor_id uuid NOT NULL,
    workflow_role integer NOT NULL CHECK (workflow_role = 2),
    credential_ref text NOT NULL CHECK (length(btrim(credential_ref)) BETWEEN 1 AND 400),
    credential_version bigint NOT NULL CHECK (credential_version > 0),
    active boolean NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    revoked_at timestamptz,
    UNIQUE (project_id, service_actor_id),
    CHECK ((active AND revoked_at IS NULL) OR (NOT active AND revoked_at IS NOT NULL))
);

CREATE FUNCTION kshift.workflow_automation_revoke_only() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        PERFORM pg_advisory_xact_lock(hashtextextended('workflow-automation-principal:' || NEW.id::text, 0));
    END IF;
    IF TG_OP = 'DELETE' OR (TG_OP = 'UPDATE' AND (
        NEW.id <> OLD.id OR NEW.project_id <> OLD.project_id OR NEW.service_actor_id <> OLD.service_actor_id
        OR NEW.workflow_role <> OLD.workflow_role OR NEW.credential_ref <> OLD.credential_ref
        OR NEW.credential_version <> OLD.credential_version OR OLD.revoked_at IS NOT NULL
        OR NEW.active OR NEW.revoked_at IS NULL
    )) THEN
        RAISE EXCEPTION 'automation principals may only be revoked';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER workflow_automation_principal_revoke_only BEFORE UPDATE OR DELETE
    ON kshift.workflow_automation_principal FOR EACH ROW EXECUTE FUNCTION kshift.workflow_automation_revoke_only();

CREATE TABLE kshift.workflow_automation_github_identity (
    id uuid PRIMARY KEY,
    project_id uuid NOT NULL REFERENCES kshift.project(id),
    principal_id uuid NOT NULL REFERENCES kshift.workflow_automation_principal(id),
    github_identity text NOT NULL,
    app_installation_ref text NOT NULL,
    active boolean NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    revoked_at timestamptz,
    UNIQUE (project_id, github_identity),
    UNIQUE (project_id, principal_id, github_identity),
    CHECK ((active AND revoked_at IS NULL) OR (NOT active AND revoked_at IS NOT NULL))
);
CREATE FUNCTION kshift.workflow_automation_github_identity_revoke_only() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        PERFORM pg_advisory_xact_lock(hashtextextended('workflow-automation-identity:' || NEW.id::text, 0));
    END IF;
    IF TG_OP = 'DELETE' OR (TG_OP = 'UPDATE' AND (
        NEW.id <> OLD.id OR NEW.project_id <> OLD.project_id OR NEW.principal_id <> OLD.principal_id
        OR NEW.github_identity <> OLD.github_identity OR NEW.app_installation_ref <> OLD.app_installation_ref
        OR OLD.revoked_at IS NOT NULL OR NEW.active OR NEW.revoked_at IS NULL
    )) THEN
        RAISE EXCEPTION 'automation bot identities may only be revoked';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER workflow_automation_github_identity_revoke_only BEFORE UPDATE OR DELETE
    ON kshift.workflow_automation_github_identity FOR EACH ROW EXECUTE FUNCTION kshift.workflow_automation_github_identity_revoke_only();

CREATE TABLE kshift.workflow_automation_binding_grant (
    principal_id uuid NOT NULL REFERENCES kshift.workflow_automation_principal(id),
    binding_id uuid NOT NULL REFERENCES kshift.github_project_binding(id),
    project_id uuid NOT NULL REFERENCES kshift.project(id),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    revoked_at timestamptz,
    PRIMARY KEY (principal_id, binding_id)
);
CREATE FUNCTION kshift.workflow_automation_binding_grant_check() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        PERFORM pg_advisory_xact_lock(hashtextextended('workflow-automation-grant:' || NEW.principal_id::text || ':' || NEW.binding_id::text, 0));
    END IF;
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'automation binding grants are append-only; revoke instead';
    END IF;
    IF TG_OP = 'UPDATE' AND (
        NEW.principal_id <> OLD.principal_id OR NEW.binding_id <> OLD.binding_id
        OR NEW.project_id <> OLD.project_id OR OLD.revoked_at IS NOT NULL OR NEW.revoked_at IS NULL
    ) THEN
        RAISE EXCEPTION 'automation binding grants may only be revoked';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM kshift.workflow_automation_principal p
        JOIN kshift.github_project_binding b ON b.id = NEW.binding_id
        WHERE p.id = NEW.principal_id AND p.project_id = NEW.project_id AND b.project_id = NEW.project_id
    ) THEN
        RAISE EXCEPTION 'binding grant project mismatch';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER workflow_automation_binding_grant_check BEFORE INSERT OR UPDATE OR DELETE
    ON kshift.workflow_automation_binding_grant FOR EACH ROW EXECUTE FUNCTION kshift.workflow_automation_binding_grant_check();

CREATE TABLE kshift.workflow_automation_policy (
    id uuid PRIMARY KEY,
    project_id uuid NOT NULL UNIQUE REFERENCES kshift.project(id),
    principal_id uuid NOT NULL REFERENCES kshift.workflow_automation_principal(id),
    binding_id uuid NOT NULL REFERENCES kshift.github_project_binding(id),
    github_identity_id uuid NOT NULL REFERENCES kshift.workflow_automation_github_identity(id),
    template_key text NOT NULL,
    template_version integer NOT NULL CHECK (template_version > 0),
    template_sha256 bytea NOT NULL CHECK (octet_length(template_sha256) = 32),
    mode text NOT NULL CHECK (mode IN ('observe','enforce','suspended')),
    epoch bigint NOT NULL CHECK (epoch > 0),
    max_executions integer NOT NULL CHECK (max_executions > 0),
    max_pending_intents integer NOT NULL CHECK (max_pending_intents > 0),
    max_per_minute integer NOT NULL CHECK (max_per_minute > 0),
    max_intent_ttl_seconds integer NOT NULL CHECK (max_intent_ttl_seconds BETWEEN 1 AND 300),
    expires_at timestamptz,
    acceptance_ref text NOT NULL CHECK (length(btrim(acceptance_ref)) BETWEEN 1 AND 400),
    changed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    UNIQUE (project_id, principal_id)
);

CREATE TABLE kshift.workflow_automation_policy_history (
    policy_id uuid NOT NULL REFERENCES kshift.workflow_automation_policy(id),
    project_id uuid NOT NULL REFERENCES kshift.project(id),
    epoch bigint NOT NULL CHECK (epoch > 0),
    principal_id uuid NOT NULL REFERENCES kshift.workflow_automation_principal(id),
    binding_id uuid NOT NULL REFERENCES kshift.github_project_binding(id),
    github_identity_id uuid NOT NULL REFERENCES kshift.workflow_automation_github_identity(id),
    template_key text NOT NULL,
    template_version integer NOT NULL,
    template_sha256 bytea NOT NULL CHECK (octet_length(template_sha256) = 32),
    mode text NOT NULL CHECK (mode IN ('observe','enforce','suspended')),
    max_executions integer NOT NULL,
    max_pending_intents integer NOT NULL,
    max_per_minute integer NOT NULL,
    max_intent_ttl_seconds integer NOT NULL,
    expires_at timestamptz,
    acceptance_ref text NOT NULL,
    changed_at timestamptz NOT NULL,
    PRIMARY KEY (policy_id, epoch)
);
CREATE FUNCTION kshift.workflow_automation_policy_gate() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'automation policy is sticky; suspend instead';
    END IF;
    IF TG_OP = 'UPDATE' AND (
        NEW.id <> OLD.id OR NEW.project_id <> OLD.project_id OR NEW.principal_id <> OLD.principal_id
        OR NEW.binding_id <> OLD.binding_id OR NEW.github_identity_id <> OLD.github_identity_id
        OR NEW.template_key <> OLD.template_key OR NEW.template_version <> OLD.template_version
        OR NEW.template_sha256 <> OLD.template_sha256
    ) THEN
        RAISE EXCEPTION 'automation policy identity fields are immutable';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('workflow-automation-policy:' || NEW.project_id::text, 0));
    NEW.epoch := CASE WHEN TG_OP = 'INSERT' THEN 1 ELSE OLD.epoch + 1 END;
    NEW.changed_at := clock_timestamp();
    RETURN NEW;
END $$;
CREATE TRIGGER workflow_automation_policy_gate BEFORE INSERT OR UPDATE OR DELETE
    ON kshift.workflow_automation_policy FOR EACH ROW EXECUTE FUNCTION kshift.workflow_automation_policy_gate();

CREATE FUNCTION kshift.workflow_automation_policy_history_append() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO kshift.workflow_automation_policy_history(
        policy_id,project_id,epoch,principal_id,binding_id,github_identity_id,
        template_key,template_version,template_sha256,mode,max_executions,
        max_pending_intents,max_per_minute,max_intent_ttl_seconds,expires_at,
        acceptance_ref,changed_at
    ) VALUES (
        NEW.id,NEW.project_id,NEW.epoch,NEW.principal_id,NEW.binding_id,NEW.github_identity_id,
        NEW.template_key,NEW.template_version,NEW.template_sha256,NEW.mode,NEW.max_executions,
        NEW.max_pending_intents,NEW.max_per_minute,NEW.max_intent_ttl_seconds,NEW.expires_at,
        NEW.acceptance_ref,NEW.changed_at
    );
    RETURN NEW;
END $$;
CREATE TRIGGER workflow_automation_policy_history_append AFTER INSERT OR UPDATE
    ON kshift.workflow_automation_policy FOR EACH ROW EXECUTE FUNCTION kshift.workflow_automation_policy_history_append();
CREATE FUNCTION kshift.workflow_automation_policy_history_no_rewrite() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'automation policy history is append-only';
END $$;
CREATE TRIGGER workflow_automation_policy_history_no_rewrite BEFORE UPDATE OR DELETE
    ON kshift.workflow_automation_policy_history FOR EACH ROW EXECUTE FUNCTION kshift.workflow_automation_policy_history_no_rewrite();

CREATE TABLE kshift.workflow_automation_intent (
    intent_id uuid PRIMARY KEY,
    project_id uuid NOT NULL REFERENCES kshift.project(id),
    workflow_id uuid NOT NULL REFERENCES kshift.workflow_instance(id),
    binding_id uuid NOT NULL REFERENCES kshift.github_project_binding(id),
    principal_id uuid NOT NULL REFERENCES kshift.workflow_automation_principal(id),
    policy_id uuid NOT NULL REFERENCES kshift.workflow_automation_policy(id),
    policy_epoch bigint NOT NULL CHECK (policy_epoch > 0),
    client_id uuid NOT NULL,
    command_id uuid NOT NULL,
    command_sha256 bytea NOT NULL CHECK (octet_length(command_sha256) = 32),
    impact_sha256 bytea NOT NULL CHECK (octet_length(impact_sha256) = 32),
    impact bytea NOT NULL,
    expected_revision bigint NOT NULL CHECK (expected_revision >= 0),
    source_stage integer NOT NULL,
    source_attempt bigint NOT NULL CHECK (source_attempt > 0),
    expected_source_version text NOT NULL,
    binding_version bigint NOT NULL,
    workflow_role integer NOT NULL CHECK (workflow_role = 2),
    authorization_basis integer NOT NULL CHECK (authorization_basis = 2),
    prepared_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    expires_at timestamptz NOT NULL,
    state integer NOT NULL CHECK (state IN (1,2,3)),
    event_id uuid UNIQUE REFERENCES kshift.workflow_event(event_id),
    consumed_at timestamptz,
    closed_at timestamptz,
    UNIQUE (project_id, workflow_id, client_id, command_id),
    CHECK (expires_at > prepared_at),
    CHECK ((state = 1 AND event_id IS NULL AND consumed_at IS NULL AND closed_at IS NULL)
        OR (state = 2 AND event_id IS NOT NULL AND consumed_at IS NOT NULL AND closed_at IS NULL)
        OR (state = 3 AND event_id IS NULL AND consumed_at IS NULL AND closed_at IS NOT NULL))
);

CREATE TABLE kshift.workflow_automation_recovery_observation (
    observation_id uuid PRIMARY KEY,
    project_id uuid NOT NULL REFERENCES kshift.project(id),
    workflow_id uuid NOT NULL REFERENCES kshift.workflow_instance(id),
    principal_id uuid NOT NULL REFERENCES kshift.workflow_automation_principal(id),
    policy_id uuid NOT NULL REFERENCES kshift.workflow_automation_policy(id),
    policy_epoch bigint NOT NULL CHECK (policy_epoch > 0),
    intent_id uuid NOT NULL,
    client_id uuid NOT NULL,
    command_id uuid NOT NULL,
    command_sha256 bytea NOT NULL CHECK (octet_length(command_sha256) = 32),
    first_seen_at timestamptz NOT NULL,
    expires_at timestamptz NOT NULL,
    state integer NOT NULL CHECK (state IN (1,2)),
    closed_at timestamptz,
    terminal_id uuid UNIQUE,
    UNIQUE (project_id, workflow_id, client_id, command_id),
    CHECK (expires_at > first_seen_at),
    CHECK ((state = 1 AND closed_at IS NULL AND terminal_id IS NULL)
        OR (state = 2 AND closed_at IS NOT NULL AND terminal_id IS NOT NULL))
);

CREATE TABLE kshift.workflow_automation_receipt (
    receipt_id uuid PRIMARY KEY,
    project_id uuid NOT NULL REFERENCES kshift.project(id),
    workflow_id uuid NOT NULL REFERENCES kshift.workflow_instance(id),
    intent_id uuid NOT NULL UNIQUE REFERENCES kshift.workflow_automation_intent(intent_id),
    principal_id uuid NOT NULL REFERENCES kshift.workflow_automation_principal(id),
    policy_id uuid NOT NULL REFERENCES kshift.workflow_automation_policy(id),
    policy_epoch bigint NOT NULL CHECK (policy_epoch > 0),
    client_id uuid NOT NULL,
    command_id uuid NOT NULL,
    command_sha256 bytea NOT NULL CHECK (octet_length(command_sha256) = 32),
    impact_sha256 bytea NOT NULL CHECK (octet_length(impact_sha256) = 32),
    revision bigint NOT NULL CHECK (revision > 0),
    event_id uuid NOT NULL UNIQUE REFERENCES kshift.workflow_event(event_id),
    response bytea NOT NULL,
    committed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    UNIQUE (project_id, workflow_id, client_id, command_id)
);

CREATE TABLE kshift.workflow_automation_closed_uncommitted (
    terminal_id uuid PRIMARY KEY,
    observation_id uuid NOT NULL UNIQUE REFERENCES kshift.workflow_automation_recovery_observation(observation_id),
    project_id uuid NOT NULL REFERENCES kshift.project(id),
    workflow_id uuid NOT NULL REFERENCES kshift.workflow_instance(id),
    intent_id uuid NOT NULL,
    principal_id uuid NOT NULL REFERENCES kshift.workflow_automation_principal(id),
    policy_id uuid NOT NULL REFERENCES kshift.workflow_automation_policy(id),
    policy_epoch bigint NOT NULL CHECK (policy_epoch > 0),
    client_id uuid NOT NULL,
    command_id uuid NOT NULL,
    command_sha256 bytea NOT NULL CHECK (octet_length(command_sha256) = 32),
    closed_at timestamptz NOT NULL,
    response bytea NOT NULL,
    UNIQUE (project_id, workflow_id, client_id, command_id)
);

CREATE TABLE kshift.workflow_automation_audit (
    id uuid PRIMARY KEY,
    project_id uuid,
    workflow_id uuid,
    principal_id uuid,
    policy_id uuid,
    policy_epoch bigint,
    client_id uuid NOT NULL,
    command_id uuid NOT NULL,
    command_sha256 bytea NOT NULL CHECK (octet_length(command_sha256) = 32),
    intent_id uuid,
    binding_id uuid,
    source_version text,
    impact_sha256 bytea CHECK (impact_sha256 IS NULL OR octet_length(impact_sha256) = 32),
    github_bot_identity text,
    event_id uuid,
    receipt_id uuid,
    outbox_event_id uuid,
    observation_id uuid,
    terminal_id uuid,
    operation text NOT NULL,
    outcome text NOT NULL,
    error_code text,
    occurred_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE FUNCTION kshift.workflow_automation_audit_no_rewrite() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'automation audit is append-only';
END $$;
CREATE TRIGGER workflow_automation_audit_no_rewrite BEFORE UPDATE OR DELETE
    ON kshift.workflow_automation_audit FOR EACH ROW EXECUTE FUNCTION kshift.workflow_automation_audit_no_rewrite();

-- Persist automation attribution on the shared workflow event/outbox rows.
ALTER TABLE kshift.workflow_event ALTER COLUMN actor_id DROP NOT NULL;
ALTER TABLE kshift.workflow_event
    ADD COLUMN authorization_basis integer NOT NULL DEFAULT 1,
    ADD COLUMN automation_principal_id uuid REFERENCES kshift.workflow_automation_principal(id),
    ADD COLUMN automation_policy_id uuid REFERENCES kshift.workflow_automation_policy(id),
    ADD COLUMN automation_policy_epoch bigint,
    ADD COLUMN automation_workflow_role integer,
    ADD COLUMN github_bot_identity text;
ALTER TABLE kshift.workflow_event ADD CONSTRAINT workflow_event_authorization_basis_check CHECK (
    (authorization_basis = 1 AND actor_id IS NOT NULL AND automation_principal_id IS NULL
        AND automation_policy_id IS NULL AND automation_policy_epoch IS NULL
        AND automation_workflow_role IS NULL AND github_bot_identity IS NULL)
    OR
    (authorization_basis = 2 AND actor_id IS NULL AND automation_principal_id IS NOT NULL
        AND automation_policy_id IS NOT NULL AND automation_policy_epoch > 0
        AND automation_workflow_role = 2 AND github_bot_identity IS NOT NULL)
);
ALTER TABLE kshift.workflow_writeback
    ADD COLUMN automation_principal_id uuid REFERENCES kshift.workflow_automation_principal(id),
    ADD COLUMN automation_policy_id uuid REFERENCES kshift.workflow_automation_policy(id),
    ADD COLUMN automation_policy_epoch bigint,
    ADD COLUMN github_bot_identity_id uuid REFERENCES kshift.workflow_automation_github_identity(id),
    ADD CONSTRAINT workflow_writeback_automation_identity_check CHECK (
        (automation_principal_id IS NULL AND automation_policy_id IS NULL
            AND automation_policy_epoch IS NULL AND github_bot_identity_id IS NULL)
        OR
        (automation_principal_id IS NOT NULL AND automation_policy_id IS NOT NULL
            AND automation_policy_epoch > 0 AND github_bot_identity_id IS NOT NULL)
    );
CREATE INDEX workflow_automation_intent_pending_idx
    ON kshift.workflow_automation_intent(policy_id,prepared_at) WHERE state=1;
CREATE INDEX workflow_automation_observation_pending_idx
    ON kshift.workflow_automation_recovery_observation(observation_id,expires_at) WHERE state=1;
CREATE INDEX workflow_automation_receipt_policy_idx
    ON kshift.workflow_automation_receipt(policy_id,committed_at);

DO $$ BEGIN
    IF EXISTS (SELECT FROM pg_roles WHERE rolname = 'kshift_app') THEN
        REVOKE ALL ON kshift.workflow_automation_principal,kshift.workflow_automation_github_identity,
            kshift.workflow_automation_binding_grant,kshift.workflow_automation_policy,
            kshift.workflow_automation_policy_history,kshift.workflow_automation_intent,
            kshift.workflow_automation_recovery_observation,kshift.workflow_automation_receipt,
            kshift.workflow_automation_closed_uncommitted,kshift.workflow_automation_audit FROM kshift_app;
        GRANT SELECT ON kshift.workflow_automation_principal,kshift.workflow_automation_github_identity,
            kshift.workflow_automation_binding_grant,kshift.workflow_automation_policy,
            kshift.workflow_automation_policy_history TO kshift_app;
        GRANT SELECT,INSERT,UPDATE(state,event_id,consumed_at,closed_at) ON kshift.workflow_automation_intent TO kshift_app;
        GRANT SELECT,INSERT,UPDATE(state,closed_at,terminal_id) ON kshift.workflow_automation_recovery_observation TO kshift_app;
        GRANT SELECT,INSERT ON kshift.workflow_automation_receipt,kshift.workflow_automation_closed_uncommitted TO kshift_app;
        GRANT SELECT,INSERT ON kshift.workflow_automation_audit TO kshift_app;
        GRANT SELECT,INSERT ON kshift.workflow_event TO kshift_app;
        GRANT SELECT,INSERT,UPDATE(operation_id,last_error_code,next_attempt_at,frozen_request) ON kshift.workflow_writeback TO kshift_app;
    END IF;
END $$;
