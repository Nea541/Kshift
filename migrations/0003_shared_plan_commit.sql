-- Existing Done rows have no trustworthy transition timestamp. Leave them unknown.
ALTER TABLE kshift.task ADD COLUMN completed_at timestamptz;
ALTER TABLE kshift.plan_state ADD COLUMN shared_tasks jsonb;
ALTER TABLE kshift.audit_log ADD COLUMN project_revision bigint CHECK (project_revision > 0);

-- Before this migration, R3 advanced the project revision without updating the
-- ordinary task rows. When R3 was the last writer, carry those facts forward.
-- If an ordinary writer subsequently touched the fork, do not guess precedence.
CREATE TEMP TABLE legacy_r3_facts ON COMMIT DROP AS
SELECT s.project_id, s.revision, s.updated_at, h.actor_id, p, t.id,
       pr.current_revision,
       EXISTS (SELECT FROM jsonb_array_elements(COALESCE(s.payload->'reschedules', '[]'::jsonb)) r
               WHERE r->>'task_id' = p->>'id') AS was_rescheduled,
       (t.id IS NULL OR t.deleted_at IS NOT NULL
        OR t.version IS DISTINCT FROM (p->>'version')::bigint
        OR t.status IS DISTINCT FROM p->>'status'
        OR COALESCE(t.starts_on,t.planned_on) IS DISTINCT FROM (p->>'starts_on')::date
        OR COALESCE(t.due_on,t.planned_on) IS DISTINCT FROM (p->>'due_on')::date) AS diverges
FROM kshift.plan_snapshot s
JOIN kshift.project pr ON pr.id = s.project_id
JOIN kshift.plan_state h ON h.project_id = s.project_id AND h.revision = s.revision
CROSS JOIN LATERAL jsonb_array_elements(s.payload->'tasks') p
LEFT JOIN kshift.task t ON t.id::text = p->>'id' AND t.project_id = s.project_id
WHERE h.action IN ('status_changed', 'task_rescheduled', 'rollback');

DO $$
BEGIN
    IF EXISTS (SELECT FROM legacy_r3_facts WHERE diverges AND (current_revision <> revision OR id IS NULL))
       OR EXISTS (
            SELECT FROM kshift.plan_snapshot s
            JOIN kshift.project p ON p.id = s.project_id AND p.current_revision = s.revision
            JOIN kshift.plan_state h ON h.project_id = s.project_id AND h.revision = s.revision
            JOIN kshift.task t ON t.project_id = s.project_id AND t.deleted_at IS NULL
            WHERE h.action = 'rollback' AND NOT EXISTS (
                SELECT FROM legacy_r3_facts f WHERE f.project_id = s.project_id AND f.id = t.id
            )
       ) THEN
        RAISE EXCEPTION 'Divergent legacy R3 facts must be reconciled against kshift.task before migration 0003';
    END IF;
END $$;

UPDATE kshift.task t SET
    starts_on = CASE WHEN f.was_rescheduled THEN (f.p->>'starts_on')::date ELSE t.starts_on END,
    due_on = CASE WHEN f.was_rescheduled THEN (f.p->>'due_on')::date ELSE t.due_on END,
    planned_on = CASE WHEN f.was_rescheduled THEN
        GREATEST((f.p->>'starts_on')::date, LEAST((f.p->>'due_on')::date,t.planned_on))
        ELSE t.planned_on END,
    status = f.p->>'status', version = GREATEST(t.version, (f.p->>'version')::bigint),
    updated_by = f.actor_id, updated_at = f.updated_at,
    deleted_at = NULL, deleted_by = NULL
FROM legacy_r3_facts f
WHERE t.id = f.id AND t.project_id = f.project_id AND f.current_revision = f.revision AND f.diverges;
