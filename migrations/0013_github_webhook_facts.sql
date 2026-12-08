-- Webhook-first GitHub fact ingestion. Existing polling/import tables remain the
-- single source of normalized provider objects and projection revisions.
ALTER TABLE kshift.github_delivery
    ADD COLUMN action text,
    ADD COLUMN provider_identity text,
    ADD COLUMN provider_version text,
    ADD COLUMN occurred_at timestamptz,
    ADD COLUMN provider_event_key text,
    ADD COLUMN duplicate_of_delivery_id text,
    ADD COLUMN fact_object_id uuid REFERENCES kshift.github_external_object(id) ON DELETE SET NULL,
    ADD COLUMN projection_revision bigint CHECK (projection_revision IS NULL OR projection_revision > 0),
    ADD COLUMN disposition text CHECK (
        disposition IS NULL OR disposition IN (
            'applied', 'duplicate', 'stale', 'reconcile_required', 'ignored', 'failed'
        )
    ),
    ADD COLUMN latency_ms integer CHECK (latency_ms IS NULL OR latency_ms >= 0),
    ADD COLUMN payload_bytes integer CHECK (payload_bytes IS NULL OR payload_bytes >= 0),
    ADD COLUMN signature_verified boolean NOT NULL DEFAULT false,
    ADD COLUMN reconcile_requested boolean NOT NULL DEFAULT false,
    ADD COLUMN degradation text;

ALTER TABLE kshift.github_sync_state
    ADD COLUMN reconcile_reason text,
    ADD COLUMN reconcile_requested_at timestamptz;

ALTER TABLE kshift.github_external_object
    ADD COLUMN source_document_dirty boolean NOT NULL DEFAULT false,
    ADD COLUMN source_document_generation bigint NOT NULL DEFAULT 0
        CHECK (source_document_generation >= 0),
    ADD COLUMN source_conflict_pending boolean NOT NULL DEFAULT false,
    ADD COLUMN fact_source text NOT NULL DEFAULT 'poll'
        CHECK (fact_source IN ('poll', 'webhook'));

CREATE TABLE kshift.github_delivery_replay_guard (
    connection_id uuid NOT NULL REFERENCES kshift.github_connection(id) ON DELETE CASCADE,
    delivery_id text NOT NULL,
    payload_sha256 bytea NOT NULL CHECK (octet_length(payload_sha256) = 32),
    first_seen_at timestamptz NOT NULL,
    last_seen_at timestamptz NOT NULL,
    attempts bigint NOT NULL DEFAULT 1 CHECK (attempts > 0),
    replay_attempts bigint NOT NULL DEFAULT 0 CHECK (replay_attempts >= 0),
    conflict_attempts bigint NOT NULL DEFAULT 0 CHECK (conflict_attempts >= 0),
    PRIMARY KEY (connection_id, delivery_id)
);

CREATE TABLE kshift.github_fact_invalidation (
    binding_id uuid NOT NULL REFERENCES kshift.github_project_binding(id) ON DELETE CASCADE,
    kind text NOT NULL,
    external_object_id text NOT NULL,
    invalidated_at timestamptz NOT NULL,
    delivery_id text NOT NULL,
    reason text NOT NULL,
    PRIMARY KEY (binding_id, kind, external_object_id)
);

ALTER TABLE kshift.github_delivery
    ADD CONSTRAINT github_delivery_duplicate_reference_check CHECK (
        (duplicate_of_delivery_id IS NULL AND provider_event_key IS NOT NULL)
        OR duplicate_of_delivery_id IS NOT NULL
    ) NOT VALID;

CREATE UNIQUE INDEX github_delivery_provider_event_idx
    ON kshift.github_delivery (connection_id, provider_event_key)
    WHERE provider_event_key IS NOT NULL;

CREATE INDEX github_delivery_provider_object_idx
    ON kshift.github_delivery (connection_id, object_kind, object_external_id, occurred_at DESC);

-- One row per minute/connection is the webhook audit batch. The view is
-- intentionally derived from retained delivery rows, so no second event store
-- or mutable aggregate can drift from the idempotency ledger.
CREATE VIEW kshift.github_webhook_audit AS
SELECT
    connection_id,
    date_trunc('minute', received_at) AS batch_start,
    count(*) AS deliveries,
    count(*) FILTER (WHERE disposition = 'applied') AS applied,
    COALESCE(sum(GREATEST(attempts, CASE WHEN state = 'duplicate' OR disposition = 'duplicate' THEN 1 ELSE 0 END)), 0)::bigint
        AS duplicates,
    count(*) FILTER (WHERE disposition = 'stale') AS stale,
    count(*) FILTER (WHERE disposition = 'reconcile_required') AS reconcile_required,
    count(*) FILTER (WHERE disposition = 'ignored') AS ignored,
    count(*) FILTER (WHERE state = 'failed' OR error_class = 'replay_conflict') AS failed,
    max(latency_ms) AS max_latency_ms,
    max(GREATEST(0, floor(extract(epoch FROM (received_at - occurred_at)) * 1000)))::bigint
        AS max_event_lag_ms,
    provider_identity,
    max(degradation) AS degradation_reason,
    max(projection_revision) AS latest_projection_revision,
    max(processed_at) AS last_processed_at
FROM kshift.github_delivery
WHERE signature_verified = true
GROUP BY connection_id, provider_identity, date_trunc('minute', received_at);

CREATE VIEW kshift.github_webhook_replay_audit AS
SELECT connection_id,
       count(*) AS guarded_deliveries,
       COALESCE(sum(replay_attempts), 0)::bigint AS replay_attempts,
       COALESCE(sum(conflict_attempts), 0)::bigint AS conflict_attempts,
       max(last_seen_at) AS last_seen_at
FROM kshift.github_delivery_replay_guard
GROUP BY connection_id;

DO $$ BEGIN
    IF EXISTS (SELECT FROM pg_roles WHERE rolname = 'kshift_app') THEN
        GRANT SELECT, INSERT,
            UPDATE(state, processed_at, attempts, error_class, action, provider_identity,
                   provider_version, occurred_at, provider_event_key,
                   duplicate_of_delivery_id, fact_object_id, projection_revision,
                   disposition, latency_ms, payload_bytes, signature_verified,
                   reconcile_requested, degradation)
            ON kshift.github_delivery TO kshift_app;
        GRANT SELECT ON kshift.github_webhook_audit,
            kshift.github_webhook_replay_audit TO kshift_app;
        GRANT SELECT, INSERT ON kshift.github_projection_event TO kshift_app;
        GRANT UPDATE(next_poll_at, reconcile_requested, reconcile_reason,
                     reconcile_requested_at, updated_at)
            ON kshift.github_sync_state TO kshift_app;
        GRANT UPDATE(source_document_dirty, source_document_generation,
                     source_conflict_pending, fact_source, freshness, updated_at)
            ON kshift.github_external_object TO kshift_app;
        GRANT SELECT, INSERT, DELETE,
            UPDATE(invalidated_at, delivery_id, reason)
            ON kshift.github_fact_invalidation TO kshift_app;
        GRANT SELECT, INSERT, UPDATE(last_seen_at, attempts, replay_attempts,
                                     conflict_attempts)
            ON kshift.github_delivery_replay_guard TO kshift_app;
        GRANT UPDATE(projection_revision, updated_at)
            ON kshift.github_project_binding TO kshift_app;
    END IF;
END $$;
