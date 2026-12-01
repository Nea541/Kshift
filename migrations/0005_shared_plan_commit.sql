-- Existing Done rows have no trustworthy transition timestamp. Leave them unknown.
ALTER TABLE kshift.task ADD COLUMN completed_at timestamptz;
ALTER TABLE kshift.plan_state ADD COLUMN shared_tasks jsonb;
ALTER TABLE kshift.audit_log ADD COLUMN project_revision bigint CHECK (project_revision > 0);

-- v2 retained only the response projection, not the original command
-- fingerprint. Reserve identities; do not invent replayable results.
CREATE TABLE kshift.legacy_plan_request (
    project_id uuid NOT NULL REFERENCES kshift.project(id) ON DELETE CASCADE,
    request_id uuid NOT NULL,
    PRIMARY KEY (project_id, request_id)
);
INSERT INTO kshift.legacy_plan_request (project_id, request_id)
SELECT project_id, (payload->'history'->0->>'id')::uuid
FROM kshift.plan_state
WHERE action IN ('status_changed', 'task_rescheduled', 'rollback')
  AND payload->'history'->0->>'action' = action
  AND payload->'history'->0->>'revision' = revision::text
  AND payload->'history'->0->>'id' ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
ON CONFLICT DO NOTHING;

ALTER TABLE kshift.plan_state ADD COLUMN legacy_checkpoint boolean NOT NULL DEFAULT true;
ALTER TABLE kshift.plan_state ALTER COLUMN legacy_checkpoint SET DEFAULT false;
ALTER TABLE kshift.project ADD COLUMN legacy_watch_floor bigint CHECK (legacy_watch_floor > 0);

-- The old writers did not share a project lock. Identical head revisions
-- do not prove the ordinary and R3 commits were the same transaction.
DO $$
BEGIN
    IF EXISTS (
        SELECT FROM kshift.plan_state h
        JOIN kshift.change_event e ON e.project_id = h.project_id AND e.revision = h.revision
        WHERE h.action IN ('status_changed', 'task_rescheduled', 'rollback')
    ) OR EXISTS (
        SELECT FROM kshift.plan_snapshot s
        JOIN kshift.plan_state h ON h.project_id = s.project_id AND h.revision = s.revision
        JOIN kshift.audit_log a ON a.project_id = h.project_id
        LEFT JOIN LATERAL (
            SELECT seed.payload->'history' AS history
            FROM kshift.plan_state seed
            WHERE seed.project_id = h.project_id AND seed.action = 'seeded'
              AND seed.revision < h.revision
            ORDER BY seed.revision LIMIT 1
        ) baseline ON true
        WHERE h.action IN ('status_changed', 'task_rescheduled', 'rollback')
          -- The old initializer copied these exact audit IDs from its
          -- repeatable-read snapshot. Timestamps are sampled before commit
          -- and cannot prove whether a missing audit row preceded that read.
          AND NOT EXISTS (
              SELECT FROM jsonb_array_elements(COALESCE(baseline.history, '[]'::jsonb)) entry
              WHERE entry->>'id' = a.id::text
                AND entry->>'actor_id' = a.actor_id::text
                AND entry->>'action' = a.command_name
          )
    ) THEN
        RAISE EXCEPTION 'Ordinary and legacy R3 writes overlap; reconcile before migration 0005';
    END IF;
END $$;

-- Recover exact ordinary fields from the pre-cutover baseline only when it
-- still matches the seeded projection and the R3 chain is complete. Preserve
-- the legacy payload and checksum verbatim; add facts in the new column.
WITH seed AS (
    SELECT h.project_id, h.revision, h.created_at, h.payload, s.revision AS head
    FROM kshift.plan_state h
    JOIN kshift.plan_snapshot s USING (project_id)
    JOIN kshift.project pr ON pr.id = s.project_id AND pr.current_revision = s.revision
    WHERE h.action = 'seeded'
      AND h.revision = (SELECT min(a.revision) FROM kshift.plan_state a WHERE a.project_id = h.project_id)
      AND NOT EXISTS (SELECT FROM kshift.change_event e WHERE e.project_id = h.project_id AND e.revision > h.revision)
      AND NOT EXISTS (SELECT FROM kshift.task t WHERE t.project_id = h.project_id AND t.updated_at > h.created_at)
      AND (SELECT count(*) FROM kshift.plan_state a WHERE a.project_id = h.project_id
           AND a.revision > h.revision AND a.revision <= s.revision
           AND a.action IN ('status_changed', 'task_rescheduled', 'rollback')) = s.revision - h.revision
), facts AS (
    SELECT t.*, p.task, COALESCE(a.ids,'[]'::jsonb) AS assignees, COALESCE(d.ids,'[]'::jsonb) AS dependencies
    FROM seed s
    JOIN kshift.task t ON t.project_id = s.project_id AND t.deleted_at IS NULL
    LEFT JOIN LATERAL (SELECT value AS task FROM jsonb_array_elements(s.payload->'tasks')
                       WHERE value->>'id' = t.id::text) p ON true
    LEFT JOIN LATERAL (SELECT jsonb_agg(user_id ORDER BY user_id) AS ids FROM kshift.task_assignee
                       WHERE task_id = t.id) a ON true
    LEFT JOIN LATERAL (SELECT jsonb_agg(depends_on_task_id ORDER BY depends_on_task_id) AS ids FROM kshift.task_dependency
                       WHERE task_id = t.id) d ON true
), trusted_seed AS (
    SELECT s.* FROM seed s
    WHERE jsonb_array_length(s.payload->'tasks') = (SELECT count(*) FROM facts f WHERE f.project_id = s.project_id)
      AND NOT EXISTS (
          SELECT FROM facts f WHERE f.project_id = s.project_id AND (
              f.task IS NULL OR f.task->>'project_id' IS DISTINCT FROM f.project_id::text
              OR f.task->>'status' IS DISTINCT FROM f.status
              OR f.task->>'version' IS DISTINCT FROM f.version::text
              OR f.task->>'title' IS DISTINCT FROM f.title
              OR f.task->>'description_markdown' IS DISTINCT FROM f.description_markdown
              OR f.task->>'parent_id' IS DISTINCT FROM f.parent_task_id::text
              OR f.task->>'assignee_id' IS DISTINCT FROM (f.assignees->>0)
              OR f.task->>'priority' IS DISTINCT FROM (ARRAY['low','low','medium','high','urgent'])[f.priority]
              OR (f.task->>'starts_on')::date IS DISTINCT FROM COALESCE(f.starts_on,f.planned_on)
              OR (f.task->>'due_on')::date IS DISTINCT FROM COALESCE(f.due_on,f.planned_on)
              OR f.dependencies IS DISTINCT FROM COALESCE((SELECT jsonb_agg(e->>'depends_on_task_id' ORDER BY e->>'depends_on_task_id')
                  FROM jsonb_array_elements(s.payload->'dependencies') e WHERE e->>'task_id' = f.id::text),'[]'::jsonb)
          )
      )
), restored AS (
    SELECT h.project_id, h.revision,
           COALESCE(jsonb_agg(jsonb_build_object(
               'id',f.id,'project_id',f.project_id,'title',f.title,'description_markdown',f.description_markdown,
               'status',p.task->>'status','priority',(ARRAY['none','low','medium','high','urgent'])[f.priority],'assignee_ids',f.assignees,
               'planned_on',CASE WHEN r.changed THEN GREATEST(r.starts_on,LEAST(r.due_on,f.planned_on)) ELSE f.planned_on END,
               'starts_on',CASE WHEN r.changed THEN r.starts_on ELSE f.starts_on END,
               'due_on',CASE WHEN r.changed THEN r.due_on ELSE f.due_on END,
               'tags',f.tags,'parent_task_id',f.parent_task_id,'dependency_task_ids',f.dependencies,
               'version',(p.task->>'version')::bigint,'created_by',f.created_by,'created_at',f.created_at,
               'updated_by',f.updated_by,'updated_at',f.updated_at
           ) ORDER BY f.id) FILTER (WHERE f.id IS NOT NULL),'[]'::jsonb) AS tasks
    FROM trusted_seed s
    JOIN kshift.plan_state h ON h.project_id = s.project_id AND h.revision BETWEEN s.revision AND s.head
    LEFT JOIN facts f ON f.project_id = h.project_id
    LEFT JOIN LATERAL (SELECT value AS task FROM jsonb_array_elements(h.payload->'tasks')
                       WHERE value->>'id' = f.id::text) p ON true
    CROSS JOIN LATERAL (SELECT (p.task->>'starts_on')::date AS starts_on, (p.task->>'due_on')::date AS due_on,
        EXISTS (SELECT FROM jsonb_array_elements(COALESCE(h.payload->'reschedules','[]'::jsonb)) e
                WHERE e->>'task_id' = f.id::text) AS changed) r
    GROUP BY h.project_id,h.revision,h.payload
    HAVING count(p.task) = count(f.id) AND count(p.task) = jsonb_array_length(h.payload->'tasks')
       AND COALESCE(bool_and(CASE WHEN r.changed THEN r.starts_on <= r.due_on ELSE
           r.starts_on = COALESCE(f.starts_on,f.planned_on) AND r.due_on = COALESCE(f.due_on,f.planned_on) END),true)
)
UPDATE kshift.plan_state h SET shared_tasks = r.tasks
FROM restored r WHERE h.project_id = r.project_id AND h.revision = r.revision;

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
        RAISE EXCEPTION 'Divergent legacy R3 facts must be reconciled against kshift.task before migration 0005';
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

-- Old R3 revisions had no ordinary delta. Even an old client already at the
-- pre-cutover head may still cache the pre-cutover ordinary facts. Advance to
-- a reset-only boundary rather than fabricate historical outbox events.
UPDATE kshift.project pr SET
    current_revision = pr.current_revision + 1,
    legacy_watch_floor = pr.current_revision + 1,
    updated_at = now()
WHERE EXISTS (SELECT FROM kshift.legacy_plan_request r WHERE r.project_id = pr.id);
