ALTER TABLE kshift.github_source_document
    ADD COLUMN comments_are_truncated boolean NOT NULL DEFAULT true,
    ADD COLUMN comments_complete boolean NOT NULL DEFAULT false,
    ADD COLUMN comments_sync_id uuid,
    ADD COLUMN comments_snapshot_version text,
    ADD COLUMN comments_next_cursor text,
    ADD COLUMN comments_last_cursor text,
    ADD COLUMN comments_pages_fetched integer NOT NULL DEFAULT 0
        CHECK (comments_pages_fetched >= 0),
    ADD COLUMN comments_page_size integer NOT NULL DEFAULT 0
        CHECK (comments_page_size >= 0),
    ADD COLUMN comments_provider_count bigint
        CHECK (comments_provider_count IS NULL OR comments_provider_count >= 0);

ALTER TABLE kshift.github_source_comment
    ADD COLUMN source_url text,
    ADD COLUMN deleted_at timestamptz,
    ADD COLUMN comments_sync_id uuid;

CREATE INDEX github_source_comment_active_page_idx
    ON kshift.github_source_comment (object_id, provider_position, external_comment_id)
    WHERE deleted_at IS NULL;

DO $$ BEGIN
    IF EXISTS (SELECT FROM pg_roles WHERE rolname = 'kshift_app') THEN
        GRANT SELECT, INSERT, DELETE,
            UPDATE(parent_external_comment_id, author_login, body_markdown, body_sha256,
                   is_truncated, source_created_at, source_updated_at, provider_position,
                   source_url, fetched_at, deleted_at, comments_sync_id)
            ON kshift.github_source_comment TO kshift_app;
        GRANT SELECT, INSERT,
            UPDATE(body_markdown, body_sha256, is_truncated, fetched_at,
                   comments_are_truncated, comments_complete, comments_sync_id,
                   comments_snapshot_version, comments_next_cursor,
                   comments_last_cursor, comments_pages_fetched,
                   comments_page_size, comments_provider_count)
            ON kshift.github_source_document TO kshift_app;
    END IF;
END $$;
