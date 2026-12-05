-- No project is opted in by migration. Policy rows are sticky: suspension
-- never restores the old Execute route for the protected edge.
CREATE TABLE kshift.workflow_s3_policy (
    project_id uuid PRIMARY KEY REFERENCES kshift.project(id),
    active boolean NOT NULL,
    epoch bigint NOT NULL CHECK (epoch > 0),
    changed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    acceptance_ref text NOT NULL CHECK (length(btrim(acceptance_ref)) BETWEEN 1 AND 400)
);
CREATE FUNCTION kshift.workflow_s3_policy_gate() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' OR (TG_OP = 'UPDATE' AND OLD.project_id <> NEW.project_id) THEN
        RAISE EXCEPTION 'S3 policy is sticky; suspend instead of deleting';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('workflow-s3:' || NEW.project_id::text, 0));
    NEW.epoch := CASE WHEN TG_OP = 'INSERT' THEN 1 ELSE OLD.epoch + 1 END;
    NEW.changed_at := clock_timestamp();
    RETURN NEW;
END $$;
CREATE TRIGGER workflow_s3_policy_gate BEFORE INSERT OR UPDATE OR DELETE
    ON kshift.workflow_s3_policy FOR EACH ROW EXECUTE FUNCTION kshift.workflow_s3_policy_gate();

CREATE TABLE kshift.workflow_s3_credential (
    id uuid PRIMARY KEY,
    project_id uuid NOT NULL REFERENCES kshift.project(id),
    actor_id uuid NOT NULL REFERENCES kshift.app_user(id),
    -- P-256 SEC1 uncompressed public point. No private key or assertion stored.
    public_key bytea NOT NULL UNIQUE CHECK (octet_length(public_key) = 65 AND get_byte(public_key, 0) = 4),
    enrollment_ref text NOT NULL CHECK (length(btrim(enrollment_ref)) BETWEEN 1 AND 400),
    registered_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    revoked_at timestamptz
);
CREATE FUNCTION kshift.workflow_s3_revoke_only() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' OR OLD.revoked_at IS NOT NULL OR NEW.revoked_at IS NULL
        OR (to_jsonb(NEW) - 'revoked_at') <> (to_jsonb(OLD) - 'revoked_at') THEN
        RAISE EXCEPTION 'S3 credentials may only be revoked; register a distinct new key';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER workflow_s3_revoke_only BEFORE UPDATE OR DELETE
    ON kshift.workflow_s3_credential FOR EACH ROW EXECUTE FUNCTION kshift.workflow_s3_revoke_only();

CREATE TABLE kshift.workflow_s3_challenge (
    id uuid PRIMARY KEY,
    workflow_id uuid NOT NULL REFERENCES kshift.workflow_instance(id),
    credential_id uuid NOT NULL REFERENCES kshift.workflow_s3_credential(id),
    session_id uuid NOT NULL,
    policy_epoch bigint NOT NULL CHECK (policy_epoch > 0),
    client_id uuid NOT NULL,
    command_id uuid NOT NULL,
    command_sha256 bytea NOT NULL CHECK (octet_length(command_sha256) = 32),
    impact_sha256 bytea NOT NULL CHECK (octet_length(impact_sha256) = 32),
    signing_message bytea NOT NULL CHECK (octet_length(signing_message) = 32),
    expected_revision bigint NOT NULL CHECK (expected_revision >= 0),
    source_version text NOT NULL,
    binding_version bigint NOT NULL,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    expires_at timestamptz NOT NULL,
    event_id uuid UNIQUE REFERENCES kshift.workflow_event(event_id),
    consumed_at timestamptz,
    CHECK ((event_id IS NULL) = (consumed_at IS NULL))
);
CREATE INDEX workflow_s3_challenge_expiry_idx ON kshift.workflow_s3_challenge (credential_id,expires_at)
    WHERE event_id IS NULL;

-- Unpersisted preview tickets are authenticated across server restarts/replicas.
CREATE TABLE kshift.workflow_s3_ticket_key (
    singleton boolean PRIMARY KEY CHECK (singleton),
    key_bytes bytea NOT NULL CHECK (octet_length(key_bytes) = 32)
);
INSERT INTO kshift.workflow_s3_ticket_key VALUES (true,
    sha256(uuid_send(gen_random_uuid()) || uuid_send(gen_random_uuid()) || uuid_send(gen_random_uuid())));

CREATE FUNCTION kshift.cleanup_workflow_s3_challenges(p_credential uuid)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog AS $$
    DELETE FROM kshift.workflow_s3_challenge c
    USING kshift.workflow_s3_credential k, kshift.workflow_s3_policy p
    WHERE c.credential_id = p_credential AND k.id = c.credential_id
        AND p.project_id = k.project_id AND c.event_id IS NULL
        AND (c.policy_epoch < p.epoch OR c.expires_at <= clock_timestamp());
$$;
REVOKE ALL ON FUNCTION kshift.cleanup_workflow_s3_challenges(uuid) FROM PUBLIC;

CREATE FUNCTION kshift.cleanup_revoked_workflow_s3_challenges()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
    DELETE FROM kshift.workflow_s3_challenge WHERE credential_id = NEW.id AND event_id IS NULL;
    RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION kshift.cleanup_revoked_workflow_s3_challenges() FROM PUBLIC;
CREATE TRIGGER workflow_s3_cleanup_revoked AFTER UPDATE OF revoked_at
    ON kshift.workflow_s3_credential FOR EACH ROW EXECUTE FUNCTION kshift.cleanup_revoked_workflow_s3_challenges();

-- PostgreSQL row locking normally requires UPDATE. Keep enrollment and
-- revocation off the runtime role instead of granting update for the lock.
CREATE FUNCTION kshift.read_workflow_s3_credential(p_id uuid, p_project uuid, p_actor uuid)
RETURNS bytea LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT public_key FROM kshift.workflow_s3_credential
    WHERE id=p_id AND project_id=p_project AND actor_id=p_actor AND revoked_at IS NULL;
$$;
REVOKE ALL ON FUNCTION kshift.read_workflow_s3_credential(uuid, uuid, uuid) FROM PUBLIC;
CREATE FUNCTION kshift.lock_workflow_s3_credential(p_id uuid, p_project uuid, p_actor uuid, p_issue boolean)
RETURNS bytea LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE key_bytes bytea;
BEGIN
    IF p_issue THEN
      SELECT public_key INTO key_bytes FROM kshift.workflow_s3_credential
        WHERE id=p_id AND project_id=p_project AND actor_id=p_actor AND revoked_at IS NULL FOR UPDATE;
    ELSE
      SELECT public_key INTO key_bytes FROM kshift.workflow_s3_credential
        WHERE id=p_id AND project_id=p_project AND actor_id=p_actor AND revoked_at IS NULL FOR SHARE;
    END IF;
    RETURN key_bytes;
END $$;
REVOKE ALL ON FUNCTION kshift.lock_workflow_s3_credential(uuid, uuid, uuid, boolean) FROM PUBLIC;
CREATE FUNCTION kshift.lock_workflow_s3_principal(p_project uuid, p_actor uuid, p_role integer)
RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT 1 FROM kshift.workflow_principal p
        WHERE p.project_id=p_project AND p.role=p_role AND p.actor_id=p_actor AND p.human
        AND NOT EXISTS (SELECT 1 FROM kshift.workflow_principal other WHERE other.actor_id=p_actor AND NOT other.human)
        FOR SHARE OF p
    );
$$;
REVOKE ALL ON FUNCTION kshift.lock_workflow_s3_principal(uuid, uuid, integer) FROM PUBLIC;
DO $$ BEGIN
    IF EXISTS (SELECT FROM pg_roles WHERE rolname = 'kshift_app') THEN
        REVOKE ALL ON kshift.workflow_s3_policy,kshift.workflow_s3_credential,kshift.workflow_s3_challenge,kshift.workflow_s3_ticket_key FROM kshift_app;
        GRANT SELECT ON kshift.workflow_s3_policy,kshift.workflow_s3_ticket_key TO kshift_app;
        GRANT SELECT,INSERT,UPDATE (event_id,consumed_at) ON kshift.workflow_s3_challenge TO kshift_app;
        GRANT EXECUTE ON FUNCTION kshift.read_workflow_s3_credential(uuid, uuid, uuid), kshift.lock_workflow_s3_credential(uuid, uuid, uuid, boolean),
            kshift.lock_workflow_s3_principal(uuid, uuid, integer),kshift.cleanup_workflow_s3_challenges(uuid) TO kshift_app;
    END IF;
END $$;
