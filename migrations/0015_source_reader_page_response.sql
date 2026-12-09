ALTER TABLE kshift.github_source_document
    ADD COLUMN comments_last_page_ids text[] NOT NULL DEFAULT ARRAY[]::text[];
