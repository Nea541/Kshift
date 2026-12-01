CREATE TABLE kshift.github_connection (
    id uuid PRIMARY KEY,
    host text NOT NULL CHECK (length(host) BETWEEN 1 AND 255),
    web_base text NOT NULL CHECK (web_base LIKE 'https://%'),
    rest_base text NOT NULL CHECK (rest_base LIKE 'https://%'),
    graphql_url text NOT NULL CHECK (graphql_url LIKE 'https://%'),
    provider_version text NOT NULL,
    capability_profile text NOT NULL,
    app_id bigint NOT NULL CHECK (app_id > 0),
    client_id text NOT NULL CHECK (length(client_id) BETWEEN 1 AND 255),
    installation_id bigint NOT NULL CHECK (installation_id > 0),
    app_private_key_ref text NOT NULL,
    client_secret_ref text NOT NULL,
    webhook_secret_ref text,
    state text NOT NULL CHECK (
        state IN ('configuring', 'active', 'unauthorized', 'disabled', 'error')
    ),
    permission_snapshot jsonb NOT NULL DEFAULT '{}'::jsonb,
    created_by uuid NOT NULL REFERENCES kshift.app_user(id),
    created_at timestamptz NOT NULL,
    updated_at timestamptz NOT NULL,
    UNIQUE (host, installation_id)
);

CREATE TABLE kshift.github_repository (
    id uuid PRIMARY KEY,
    connection_id uuid NOT NULL REFERENCES kshift.github_connection(id),
    repository_id bigint NOT NULL CHECK (repository_id > 0),
    full_name text NOT NULL,
    visibility text NOT NULL,
    default_branch text NOT NULL,
    archived boolean NOT NULL DEFAULT false,
    allowlisted boolean NOT NULL DEFAULT false,
    source_url text NOT NULL,
    external_updated_at timestamptz,
    last_synced_at timestamptz,
    metadata_sha256 bytea,
    created_at timestamptz NOT NULL,
    updated_at timestamptz NOT NULL,
    UNIQUE (connection_id, repository_id),
    CHECK (metadata_sha256 IS NULL OR octet_length(metadata_sha256) = 32)
);

CREATE TABLE kshift.github_project_binding (
    id uuid PRIMARY KEY,
    project_id uuid NOT NULL REFERENCES kshift.project(id) ON DELETE CASCADE,
    connection_id uuid NOT NULL REFERENCES kshift.github_connection(id),
    repository_uuid uuid NOT NULL REFERENCES kshift.github_repository(id),
    role text NOT NULL DEFAULT 'read' CHECK (role IN ('read')),
    is_primary boolean NOT NULL DEFAULT true,
    state text NOT NULL CHECK (state IN ('enabled', 'disabled')),
    freshness text NOT NULL CHECK (
        freshness IN ('backfilling', 'fresh', 'stale', 'unauthorized', 'error', 'disabled')
    ),
    projection_revision bigint NOT NULL DEFAULT 0 CHECK (projection_revision >= 0),
    last_success_at timestamptz,
    last_attempt_at timestamptz,
    last_error_class text,
    last_error_summary text,
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    created_by uuid NOT NULL REFERENCES kshift.app_user(id),
    created_at timestamptz NOT NULL,
    updated_at timestamptz NOT NULL,
    UNIQUE (project_id, repository_uuid)
);

CREATE UNIQUE INDEX github_binding_one_active_project_idx
    ON kshift.github_project_binding (project_id)
    WHERE state <> 'disabled';

CREATE UNIQUE INDEX github_binding_one_active_repository_idx
    ON kshift.github_project_binding (repository_uuid)
    WHERE state <> 'disabled';

CREATE INDEX github_binding_project_idx
    ON kshift.github_project_binding (project_id, state);

CREATE TABLE kshift.github_user_identity (
    id uuid PRIMARY KEY,
    user_id uuid NOT NULL REFERENCES kshift.app_user(id) ON DELETE CASCADE,
    connection_id uuid NOT NULL REFERENCES kshift.github_connection(id),
    host text NOT NULL,
    github_user_id bigint NOT NULL CHECK (github_user_id > 0),
    login text NOT NULL,
    state text NOT NULL CHECK (state IN ('active', 'reauth_required', 'revoked')),
    access_secret_ref text NOT NULL,
    refresh_secret_ref text NOT NULL,
    access_expires_at timestamptz NOT NULL,
    refresh_expires_at timestamptz,
    granted_permissions jsonb NOT NULL DEFAULT '{}'::jsonb,
    refresh_generation bigint NOT NULL DEFAULT 0 CHECK (refresh_generation >= 0),
    last_verified_at timestamptz,
    created_at timestamptz NOT NULL,
    updated_at timestamptz NOT NULL,
    CHECK (access_secret_ref LIKE 'envelope:%'),
    CHECK (refresh_secret_ref LIKE 'envelope:%'),
    UNIQUE (user_id, host),
    UNIQUE (host, github_user_id)
);

CREATE TABLE kshift.github_repository_access (
    user_identity_id uuid NOT NULL REFERENCES kshift.github_user_identity(id) ON DELETE CASCADE,
    repository_uuid uuid NOT NULL REFERENCES kshift.github_repository(id) ON DELETE CASCADE,
    effective_access text NOT NULL CHECK (effective_access IN ('none', 'read', 'write', 'admin')),
    permission_sha256 bytea,
    checked_at timestamptz NOT NULL,
    PRIMARY KEY (user_identity_id, repository_uuid),
    CHECK (permission_sha256 IS NULL OR octet_length(permission_sha256) = 32)
);

CREATE TABLE kshift.github_external_object (
    id uuid PRIMARY KEY,
    binding_id uuid NOT NULL REFERENCES kshift.github_project_binding(id) ON DELETE CASCADE,
    kind text NOT NULL CHECK (
        kind IN ('repository', 'issue', 'discussion', 'pull_request', 'commit', 'review', 'check_run')
    ),
    external_object_id text NOT NULL,
    parent_external_object_id text,
    source_version text NOT NULL,
    payload_digest bytea NOT NULL CHECK (octet_length(payload_digest) = 32),
    title text,
    workflow_state text,
    author_login text,
    source_url text NOT NULL,
    external_updated_at timestamptz,
    last_synced_at timestamptz NOT NULL,
    freshness text NOT NULL CHECK (
        freshness IN ('backfilling', 'fresh', 'stale', 'unauthorized', 'error', 'disabled')
    ),
    metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
    is_truncated boolean NOT NULL DEFAULT false,
    visibility text NOT NULL CHECK (
        visibility IN ('visible', 'inaccessible', 'deleted', 'unknown')
    ),
    tombstoned_at timestamptz,
    last_seen_generation bigint NOT NULL DEFAULT 0 CHECK (last_seen_generation >= 0),
    created_at timestamptz NOT NULL,
    updated_at timestamptz NOT NULL,
    UNIQUE (binding_id, kind, external_object_id)
);

CREATE INDEX github_external_object_list_idx
    ON kshift.github_external_object (
        binding_id, visibility, external_updated_at DESC, external_object_id
    );

CREATE INDEX github_external_object_kind_idx
    ON kshift.github_external_object (binding_id, kind, visibility);

CREATE TABLE kshift.github_object_relation (
    id uuid PRIMARY KEY,
    binding_id uuid NOT NULL REFERENCES kshift.github_project_binding(id) ON DELETE CASCADE,
    source_object_id uuid NOT NULL REFERENCES kshift.github_external_object(id) ON DELETE CASCADE,
    target_external_object_id text NOT NULL,
    target_object_id uuid REFERENCES kshift.github_external_object(id) ON DELETE SET NULL,
    relation_kind text NOT NULL,
    authority text NOT NULL CHECK (authority IN ('github_native', 'kshift_local')),
    created_at timestamptz NOT NULL,
    UNIQUE (binding_id, source_object_id, relation_kind, target_external_object_id)
);

CREATE INDEX github_object_relation_target_idx
    ON kshift.github_object_relation (binding_id, target_object_id);

CREATE TABLE kshift.github_source_document (
    object_id uuid PRIMARY KEY REFERENCES kshift.github_external_object(id) ON DELETE CASCADE,
    body_markdown text NOT NULL CHECK (octet_length(body_markdown) <= 524288),
    body_sha256 bytea NOT NULL CHECK (octet_length(body_sha256) = 32),
    is_truncated boolean NOT NULL DEFAULT false,
    fetched_at timestamptz NOT NULL
);

CREATE TABLE kshift.github_source_comment (
    id uuid PRIMARY KEY,
    binding_id uuid NOT NULL REFERENCES kshift.github_project_binding(id) ON DELETE CASCADE,
    object_id uuid NOT NULL REFERENCES kshift.github_external_object(id) ON DELETE CASCADE,
    external_comment_id text NOT NULL,
    parent_external_comment_id text,
    author_login text,
    body_markdown text NOT NULL CHECK (octet_length(body_markdown) <= 131072),
    body_sha256 bytea NOT NULL CHECK (octet_length(body_sha256) = 32),
    is_truncated boolean NOT NULL DEFAULT false,
    source_created_at timestamptz,
    source_updated_at timestamptz,
    provider_position bigint NOT NULL CHECK (provider_position >= 0),
    fetched_at timestamptz NOT NULL,
    UNIQUE (binding_id, object_id, external_comment_id)
);

CREATE INDEX github_source_comment_page_idx
    ON kshift.github_source_comment (object_id, provider_position, external_comment_id);

CREATE TABLE kshift.github_sync_state (
    binding_id uuid PRIMARY KEY REFERENCES kshift.github_project_binding(id) ON DELETE CASCADE,
    scan_generation bigint NOT NULL DEFAULT 0 CHECK (scan_generation >= 0),
    backfill_complete boolean NOT NULL DEFAULT false,
    last_full_scan_at timestamptz,
    last_success_at timestamptz,
    last_attempt_at timestamptz,
    next_poll_at timestamptz,
    reconcile_requested boolean NOT NULL DEFAULT false,
    lease_owner uuid,
    lease_expires_at timestamptz,
    consecutive_failures integer NOT NULL DEFAULT 0 CHECK (consecutive_failures >= 0),
    error_class text,
    error_summary text,
    rate_limit_remaining integer,
    rate_limit_reset_at timestamptz,
    projection_bytes bigint NOT NULL DEFAULT 0 CHECK (projection_bytes >= 0),
    updated_at timestamptz NOT NULL
);

CREATE INDEX github_sync_state_due_idx
    ON kshift.github_sync_state (next_poll_at, binding_id);

CREATE TABLE kshift.github_sync_cursor (
    binding_id uuid NOT NULL REFERENCES kshift.github_project_binding(id) ON DELETE CASCADE,
    stream_kind text NOT NULL CHECK (
        stream_kind IN ('repository', 'issue', 'discussion', 'pull_request', 'commit', 'review', 'check_run')
    ),
    scope_key text NOT NULL,
    query_fingerprint text NOT NULL,
    scan_generation bigint NOT NULL CHECK (scan_generation >= 0),
    page_cursor text,
    etag text,
    stream_completed boolean NOT NULL DEFAULT false,
    pages_processed integer NOT NULL DEFAULT 0 CHECK (pages_processed >= 0),
    last_run_id uuid,
    updated_at timestamptz NOT NULL,
    PRIMARY KEY (binding_id, stream_kind, scope_key)
);

CREATE TABLE kshift.github_sync_run (
    id uuid PRIMARY KEY,
    binding_id uuid NOT NULL REFERENCES kshift.github_project_binding(id) ON DELETE CASCADE,
    trigger text NOT NULL,
    mode text NOT NULL CHECK (mode IN ('backfill', 'incremental', 'reconcile')),
    state text NOT NULL CHECK (state IN ('running', 'complete', 'partial', 'failed', 'unauthorized')),
    scan_generation bigint NOT NULL CHECK (scan_generation >= 0),
    pages_seen integer NOT NULL DEFAULT 0 CHECK (pages_seen >= 0),
    objects_seen integer NOT NULL DEFAULT 0 CHECK (objects_seen >= 0),
    objects_changed integer NOT NULL DEFAULT 0 CHECK (objects_changed >= 0),
    objects_tombstoned integer NOT NULL DEFAULT 0 CHECK (objects_tombstoned >= 0),
    started_at timestamptz NOT NULL,
    finished_at timestamptz,
    error_class text,
    error_summary text
);

CREATE INDEX github_sync_run_binding_time_idx
    ON kshift.github_sync_run (binding_id, started_at DESC);

CREATE TABLE kshift.github_delivery (
    connection_id uuid NOT NULL REFERENCES kshift.github_connection(id) ON DELETE CASCADE,
    delivery_id text NOT NULL,
    event_name text NOT NULL,
    object_kind text,
    object_external_id text,
    payload_sha256 bytea NOT NULL CHECK (octet_length(payload_sha256) = 32),
    state text NOT NULL CHECK (state IN ('received', 'processing', 'processed', 'duplicate', 'ignored', 'failed')),
    received_at timestamptz NOT NULL,
    processed_at timestamptz,
    attempts integer NOT NULL DEFAULT 0 CHECK (attempts >= 0),
    error_class text,
    PRIMARY KEY (connection_id, delivery_id)
);

CREATE INDEX github_delivery_state_idx
    ON kshift.github_delivery (state, received_at);

CREATE TABLE kshift.github_projection_event (
    id bigserial PRIMARY KEY,
    binding_id uuid NOT NULL REFERENCES kshift.github_project_binding(id) ON DELETE CASCADE,
    revision bigint NOT NULL CHECK (revision > 0),
    event_kind text NOT NULL,
    payload bytea NOT NULL CHECK (octet_length(payload) <= 262144),
    created_at timestamptz NOT NULL,
    expires_at timestamptz NOT NULL,
    UNIQUE (binding_id, revision)
);

CREATE INDEX github_projection_event_binding_revision_idx
    ON kshift.github_projection_event (binding_id, revision);

CREATE INDEX github_projection_event_expiry_idx
    ON kshift.github_projection_event (expires_at);

CREATE TABLE kshift.github_rate_limit (
    host text NOT NULL,
    credential_kind text NOT NULL,
    credential_identity text NOT NULL,
    resource text NOT NULL,
    remaining integer,
    reset_at timestamptz,
    retry_after_seconds integer,
    updated_at timestamptz NOT NULL,
    PRIMARY KEY (host, credential_kind, credential_identity, resource)
);
