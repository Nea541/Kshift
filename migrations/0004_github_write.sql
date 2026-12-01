CREATE TABLE kshift.github_outbound_operation (
    id uuid PRIMARY KEY,
    client_id uuid NOT NULL,
    command_id uuid NOT NULL,
    project_id uuid NOT NULL REFERENCES kshift.project(id) ON DELETE CASCADE,
    binding_id uuid NOT NULL REFERENCES kshift.github_project_binding(id) ON DELETE CASCADE,
    actor_id uuid NOT NULL REFERENCES kshift.app_user(id),
    github_actor_id bigint,
    github_actor_login text,
    mutation_kind text NOT NULL CHECK (
        mutation_kind IN (
            'create_issue', 'create_discussion', 'add_comment',
            'set_labels', 'set_assignees', 'set_milestone', 'set_state',
            'create_pull_request'
        )
    ),
    target_object_id uuid REFERENCES kshift.github_external_object(id) ON DELETE SET NULL,
    expected_projection_revision bigint CHECK (
        expected_projection_revision IS NULL OR expected_projection_revision >= 0
    ),
    expected_source_version text,
    request_digest bytea NOT NULL CHECK (octet_length(request_digest) = 32),
    request_payload bytea NOT NULL CHECK (octet_length(request_payload) <= 1048576),
    request_summary jsonb NOT NULL,
    payload_expires_at timestamptz,
    state text NOT NULL CHECK (state IN ('pending', 'confirmed', 'failed', 'unknown')),
    attempt_count integer NOT NULL DEFAULT 0 CHECK (attempt_count >= 0),
    next_attempt_at timestamptz,
    lease_owner uuid,
    lease_expires_at timestamptz,
    reconcile_requested boolean NOT NULL DEFAULT false,
    retryable boolean NOT NULL DEFAULT false,
    error_class text,
    error_message text,
    result_external_object_id text,
    result_external_number bigint,
    result_source_url text,
    result_source_version text,
    result_summary jsonb,
    response_sha256 bytea CHECK (response_sha256 IS NULL OR octet_length(response_sha256) = 32),
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    created_at timestamptz NOT NULL,
    updated_at timestamptz NOT NULL,
    completed_at timestamptz,
    UNIQUE (client_id, command_id)
);

CREATE INDEX github_outbound_operation_queue_idx
    ON kshift.github_outbound_operation (state, next_attempt_at, created_at)
    WHERE state = 'pending' OR reconcile_requested = true;

CREATE INDEX github_outbound_operation_project_idx
    ON kshift.github_outbound_operation (project_id, created_at DESC, id);

CREATE INDEX github_outbound_operation_binding_idx
    ON kshift.github_outbound_operation (binding_id, state, updated_at DESC);

CREATE TABLE kshift.github_outbound_attempt (
    id uuid PRIMARY KEY,
    operation_id uuid NOT NULL REFERENCES kshift.github_outbound_operation(id) ON DELETE CASCADE,
    attempt_no integer NOT NULL CHECK (attempt_no > 0),
    started_at timestamptz NOT NULL,
    finished_at timestamptz,
    outcome text NOT NULL CHECK (
        outcome IN ('in_flight', 'confirmed', 'failed', 'unknown', 'permission_denied', 'rate_limited')
    ),
    http_status integer,
    github_request_id text,
    retry_after_seconds integer CHECK (retry_after_seconds IS NULL OR retry_after_seconds >= 0),
    rate_limit_reset_at timestamptz,
    error_class text,
    error_message text,
    response_sha256 bytea CHECK (response_sha256 IS NULL OR octet_length(response_sha256) = 32),
    UNIQUE (operation_id, attempt_no)
);

CREATE INDEX github_outbound_attempt_operation_idx
    ON kshift.github_outbound_attempt (operation_id, attempt_no DESC);

CREATE TABLE kshift.github_operation_event (
    id bigserial PRIMARY KEY,
    operation_id uuid NOT NULL REFERENCES kshift.github_outbound_operation(id) ON DELETE CASCADE,
    version bigint NOT NULL CHECK (version > 0),
    state text NOT NULL CHECK (state IN ('pending', 'confirmed', 'failed', 'unknown')),
    payload bytea NOT NULL CHECK (octet_length(payload) <= 262144),
    created_at timestamptz NOT NULL,
    expires_at timestamptz NOT NULL,
    UNIQUE (operation_id, version)
);

CREATE INDEX github_operation_event_expiry_idx
    ON kshift.github_operation_event (expires_at);

CREATE INDEX github_operation_event_operation_idx
    ON kshift.github_operation_event (operation_id, version);
