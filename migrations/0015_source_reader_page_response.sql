ALTER TABLE kshift.github_source_document
    ADD COLUMN comments_last_page_ids text[] NOT NULL DEFAULT ARRAY[]::text[];

DO $$ BEGIN
    IF EXISTS (SELECT FROM pg_roles WHERE rolname = 'kshift_app') THEN
        GRANT UPDATE(comments_last_page_ids)
            ON kshift.github_source_document TO kshift_app;
    END IF;
END $$;
