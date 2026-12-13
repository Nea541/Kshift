-- Legacy audit rows recover revisions through their command outbox event.
-- Support the exact project-scoped command lookup without scanning all events.
CREATE INDEX change_event_project_command_idx
    ON kshift.change_event (project_id, command_id);

-- The bounded snapshot/audit query orders both columns explicitly. Replace the
-- prefix-only index so PostgreSQL can satisfy the full ORDER BY from one index.
DROP INDEX kshift.audit_project_time_idx;
CREATE INDEX audit_project_time_idx
    ON kshift.audit_log (project_id, occurred_at DESC, id DESC);
