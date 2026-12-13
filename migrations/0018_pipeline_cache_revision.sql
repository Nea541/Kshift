-- Bounded, project-scoped invalidation token for delivery-pipeline snapshots.
-- Statement-level transition-table triggers cover source, project and workflow
-- changes without adding one revision update per changed provider row.
CREATE TABLE kshift.pipeline_cache_revision (
    project_id uuid PRIMARY KEY REFERENCES kshift.project(id) ON DELETE CASCADE,
    revision bigint NOT NULL DEFAULT 0 CHECK (revision >= 0),
    updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

INSERT INTO kshift.pipeline_cache_revision(project_id, revision, updated_at)
SELECT id, 0, clock_timestamp()
FROM kshift.project
ON CONFLICT DO NOTHING;

CREATE OR REPLACE FUNCTION kshift.bump_pipeline_cache_project_rows()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, kshift
AS $$
BEGIN
    INSERT INTO kshift.pipeline_cache_revision(project_id, revision, updated_at)
    SELECT rows.project_id, 1, clock_timestamp()
    FROM (SELECT DISTINCT project_id FROM changed WHERE project_id IS NOT NULL) AS rows
    ON CONFLICT (project_id) DO UPDATE
    SET revision = kshift.pipeline_cache_revision.revision + 1,
        updated_at = clock_timestamp();
    RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION kshift.bump_pipeline_cache_project_identity_rows()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, kshift
AS $$
BEGIN
    INSERT INTO kshift.pipeline_cache_revision(project_id, revision, updated_at)
    SELECT rows.id, 1, clock_timestamp()
    FROM (SELECT DISTINCT id FROM changed WHERE id IS NOT NULL) AS rows
    ON CONFLICT (project_id) DO UPDATE
    SET revision = kshift.pipeline_cache_revision.revision + 1,
        updated_at = clock_timestamp();
    RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION kshift.bump_pipeline_cache_binding_rows()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, kshift
AS $$
BEGIN
    INSERT INTO kshift.pipeline_cache_revision(project_id, revision, updated_at)
    SELECT b.project_id, 1, clock_timestamp()
    FROM (SELECT DISTINCT binding_id FROM changed WHERE binding_id IS NOT NULL) AS rows
    JOIN kshift.github_project_binding b ON b.id = rows.binding_id
    ON CONFLICT (project_id) DO UPDATE
    SET revision = kshift.pipeline_cache_revision.revision + 1,
        updated_at = clock_timestamp();
    RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION kshift.bump_pipeline_cache_binding_identity_rows()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, kshift
AS $$
BEGIN
    INSERT INTO kshift.pipeline_cache_revision(project_id, revision, updated_at)
    SELECT rows.project_id, 1, clock_timestamp()
    FROM (SELECT DISTINCT project_id FROM changed WHERE project_id IS NOT NULL) AS rows
    ON CONFLICT (project_id) DO UPDATE
    SET revision = kshift.pipeline_cache_revision.revision + 1,
        updated_at = clock_timestamp();
    RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION kshift.bump_pipeline_cache_source_document_rows()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, kshift
AS $$
BEGIN
    INSERT INTO kshift.pipeline_cache_revision(project_id, revision, updated_at)
    SELECT b.project_id, 1, clock_timestamp()
    FROM (SELECT DISTINCT object_id FROM changed WHERE object_id IS NOT NULL) AS rows
    JOIN kshift.github_external_object o ON o.id = rows.object_id
    JOIN kshift.github_project_binding b ON b.id = o.binding_id
    ON CONFLICT (project_id) DO UPDATE
    SET revision = kshift.pipeline_cache_revision.revision + 1,
        updated_at = clock_timestamp();
    RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION kshift.bump_pipeline_cache_attestation_rows()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, kshift
AS $$
BEGIN
    INSERT INTO kshift.pipeline_cache_revision(project_id, revision, updated_at)
    SELECT w.project_id, 1, clock_timestamp()
    FROM (SELECT DISTINCT workflow_id FROM changed WHERE workflow_id IS NOT NULL) AS rows
    JOIN kshift.workflow_instance w ON w.id = rows.workflow_id
    ON CONFLICT (project_id) DO UPDATE
    SET revision = kshift.pipeline_cache_revision.revision + 1,
        updated_at = clock_timestamp();
    RETURN NULL;
END;
$$;

-- Project-owned tables use project_id directly.
CREATE TRIGGER project_pipeline_cache_insert AFTER INSERT ON kshift.project
REFERENCING NEW TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_project_identity_rows();
CREATE TRIGGER project_pipeline_cache_update AFTER UPDATE ON kshift.project
REFERENCING NEW TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_project_identity_rows();

CREATE TRIGGER project_member_pipeline_cache_insert AFTER INSERT ON kshift.project_member
REFERENCING NEW TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_project_rows();
CREATE TRIGGER project_member_pipeline_cache_update AFTER UPDATE ON kshift.project_member
REFERENCING NEW TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_project_rows();
CREATE TRIGGER project_member_pipeline_cache_delete AFTER DELETE ON kshift.project_member
REFERENCING OLD TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_project_rows();

-- Binding-owned source tables use binding_id.
CREATE TRIGGER github_binding_pipeline_cache_insert AFTER INSERT ON kshift.github_project_binding
REFERENCING NEW TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_binding_identity_rows();
CREATE TRIGGER github_binding_pipeline_cache_update AFTER UPDATE ON kshift.github_project_binding
REFERENCING NEW TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_binding_identity_rows();
CREATE TRIGGER github_binding_pipeline_cache_delete AFTER DELETE ON kshift.github_project_binding
REFERENCING OLD TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_binding_identity_rows();

CREATE TRIGGER github_object_pipeline_cache_insert AFTER INSERT ON kshift.github_external_object
REFERENCING NEW TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_binding_rows();
CREATE TRIGGER github_object_pipeline_cache_update AFTER UPDATE ON kshift.github_external_object
REFERENCING NEW TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_binding_rows();
CREATE TRIGGER github_object_pipeline_cache_delete AFTER DELETE ON kshift.github_external_object
REFERENCING OLD TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_binding_rows();

CREATE TRIGGER github_relation_pipeline_cache_insert AFTER INSERT ON kshift.github_object_relation
REFERENCING NEW TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_binding_rows();
CREATE TRIGGER github_relation_pipeline_cache_update AFTER UPDATE ON kshift.github_object_relation
REFERENCING NEW TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_binding_rows();
CREATE TRIGGER github_relation_pipeline_cache_delete AFTER DELETE ON kshift.github_object_relation
REFERENCING OLD TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_binding_rows();

CREATE TRIGGER github_comment_pipeline_cache_insert AFTER INSERT ON kshift.github_source_comment
REFERENCING NEW TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_binding_rows();
CREATE TRIGGER github_comment_pipeline_cache_update AFTER UPDATE ON kshift.github_source_comment
REFERENCING NEW TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_binding_rows();
CREATE TRIGGER github_comment_pipeline_cache_delete AFTER DELETE ON kshift.github_source_comment
REFERENCING OLD TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_binding_rows();

CREATE TRIGGER github_sync_state_pipeline_cache_insert AFTER INSERT ON kshift.github_sync_state
REFERENCING NEW TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_binding_rows();
CREATE TRIGGER github_sync_state_pipeline_cache_update AFTER UPDATE ON kshift.github_sync_state
REFERENCING NEW TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_binding_rows();
CREATE TRIGGER github_sync_state_pipeline_cache_delete AFTER DELETE ON kshift.github_sync_state
REFERENCING OLD TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_binding_rows();

-- Source documents identify their project through the external object.
CREATE TRIGGER github_document_pipeline_cache_insert AFTER INSERT ON kshift.github_source_document
REFERENCING NEW TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_source_document_rows();
CREATE TRIGGER github_document_pipeline_cache_update AFTER UPDATE ON kshift.github_source_document
REFERENCING NEW TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_source_document_rows();
CREATE TRIGGER github_document_pipeline_cache_delete AFTER DELETE ON kshift.github_source_document
REFERENCING OLD TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_source_document_rows();

-- Workflow instances and deployment-managed principals are project-owned;
-- attestations resolve through their immutable workflow identity.
CREATE TRIGGER workflow_instance_pipeline_cache_insert AFTER INSERT ON kshift.workflow_instance
REFERENCING NEW TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_project_rows();
CREATE TRIGGER workflow_instance_pipeline_cache_update AFTER UPDATE ON kshift.workflow_instance
REFERENCING NEW TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_project_rows();
CREATE TRIGGER workflow_instance_pipeline_cache_delete AFTER DELETE ON kshift.workflow_instance
REFERENCING OLD TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_project_rows();

CREATE TRIGGER workflow_principal_pipeline_cache_insert AFTER INSERT ON kshift.workflow_principal
REFERENCING NEW TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_project_rows();
CREATE TRIGGER workflow_principal_pipeline_cache_update AFTER UPDATE ON kshift.workflow_principal
REFERENCING NEW TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_project_rows();
CREATE TRIGGER workflow_principal_pipeline_cache_delete AFTER DELETE ON kshift.workflow_principal
REFERENCING OLD TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_project_rows();

CREATE TRIGGER workflow_attestation_pipeline_cache_insert AFTER INSERT ON kshift.workflow_attestation
REFERENCING NEW TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_attestation_rows();
CREATE TRIGGER workflow_attestation_pipeline_cache_update AFTER UPDATE ON kshift.workflow_attestation
REFERENCING NEW TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_attestation_rows();
CREATE TRIGGER workflow_attestation_pipeline_cache_delete AFTER DELETE ON kshift.workflow_attestation
REFERENCING OLD TABLE AS changed FOR EACH STATEMENT
EXECUTE FUNCTION kshift.bump_pipeline_cache_attestation_rows();

DO $$ BEGIN
    IF EXISTS (SELECT FROM pg_roles WHERE rolname = 'kshift_app') THEN
        GRANT SELECT, INSERT, UPDATE ON kshift.pipeline_cache_revision TO kshift_app;
    END IF;
END $$;
