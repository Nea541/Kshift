-- Materialize the bounded audit label projection so snapshot and task-history
-- reads do not detoast every before/after JSON payload. The expression is the
-- exact fallback order used by the existing read paths.
-- Persist revisions that are still recoverable from the retained outbox. This
-- keeps cold and warm audit reads equivalent after retention removes the event.
UPDATE kshift.audit_log a
SET project_revision = e.revision
FROM kshift.change_event e
WHERE a.project_revision IS NULL
  AND e.project_id = a.project_id
  AND e.command_id = a.command_id;

ALTER TABLE kshift.audit_log
ADD COLUMN summary_label text GENERATED ALWAYS AS (
    COALESCE(
        CASE WHEN jsonb_typeof(after_data->'title') = 'string'
             THEN after_data->>'title' END,
        CASE WHEN jsonb_typeof(after_data->'name') = 'string'
             THEN after_data->>'name' END,
        CASE WHEN jsonb_typeof(after_data->'display_name') = 'string'
             THEN after_data->>'display_name' END,
        CASE WHEN jsonb_typeof(before_data->'title') = 'string'
             THEN before_data->>'title' END,
        CASE WHEN jsonb_typeof(before_data->'name') = 'string'
             THEN before_data->>'name' END,
        CASE WHEN jsonb_typeof(before_data->'display_name') = 'string'
             THEN before_data->>'display_name' END
    )
) STORED;
