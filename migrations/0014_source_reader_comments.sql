ALTER TABLE kshift.github_source_document
    ADD COLUMN comments_are_truncated boolean NOT NULL DEFAULT true,
    ADD COLUMN comments_complete boolean NOT NULL DEFAULT false;

ALTER TABLE kshift.github_source_comment
    ADD COLUMN source_url text,
    ADD COLUMN deleted_at timestamptz;

CREATE INDEX github_source_comment_active_page_idx
    ON kshift.github_source_comment (object_id, provider_position, external_comment_id)
    WHERE deleted_at IS NULL;

DO $$ BEGIN
    IF EXISTS (SELECT FROM pg_roles WHERE rolname = 'kshift_app') THEN
        GRANT SELECT, INSERT, DELETE,
            UPDATE(parent_external_comment_id, author_login, body_markdown, body_sha256,
                   is_truncated, source_created_at, source_updated_at, provider_position,
                   source_url, fetched_at, deleted_at)
            ON kshift.github_source_comment TO kshift_app;
        GRANT SELECT, INSERT,
            UPDATE(body_markdown, body_sha256, is_truncated, fetched_at,
                   comments_are_truncated, comments_complete)
            ON kshift.github_source_document TO kshift_app;
    END IF;
END $$;
