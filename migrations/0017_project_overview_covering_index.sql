CREATE INDEX task_project_overview_idx
    ON kshift.task (project_id, status, priority)
    WHERE deleted_at IS NULL;
