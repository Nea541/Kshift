-- Normalize the Plan-only metadata that used to live only in a checkpoint payload.
ALTER TABLE kshift.task
    ADD COLUMN plan_position bigint NOT NULL DEFAULT 0,
    ADD COLUMN estimate_minutes integer NOT NULL DEFAULT 0 CHECK (estimate_minutes >= 0);

ALTER TABLE kshift.command_result
    ADD COLUMN response_format text NOT NULL DEFAULT 'legacy_proto'
    CHECK (response_format IN ('legacy_proto', 'plan_json'));

CREATE TABLE kshift.plan_task_reschedule (
    id uuid PRIMARY KEY,
    project_id uuid NOT NULL REFERENCES kshift.project(id) ON DELETE CASCADE,
    task_id uuid NOT NULL REFERENCES kshift.task(id) ON DELETE CASCADE,
    revision bigint NOT NULL CHECK (revision > 0),
    previous_starts_on date NOT NULL,
    previous_due_on date NOT NULL,
    new_starts_on date NOT NULL,
    new_due_on date NOT NULL,
    delay_days bigint NOT NULL,
    was_overdue_at_change boolean NOT NULL,
    reason text NOT NULL,
    actor_id uuid NOT NULL REFERENCES kshift.app_user(id),
    occurred_at timestamptz NOT NULL,
    UNIQUE (task_id, revision)
);

CREATE INDEX plan_task_reschedule_project_revision_idx
    ON kshift.plan_task_reschedule (project_id, revision DESC);

CREATE TABLE kshift.plan_attachment_link (
    project_id uuid NOT NULL REFERENCES kshift.project(id) ON DELETE CASCADE,
    sha256 text NOT NULL,
    task_id uuid NOT NULL REFERENCES kshift.task(id) ON DELETE CASCADE,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (project_id, sha256, task_id),
    FOREIGN KEY (project_id, sha256)
        REFERENCES kshift.plan_attachment(project_id, sha256)
        ON DELETE CASCADE
);

-- Backfill normalized columns and metadata from the last trusted checkpoint.
WITH latest AS (
    SELECT DISTINCT ON (project_id)
        project_id,
        payload
    FROM kshift.plan_state
    ORDER BY project_id, revision DESC
)
UPDATE kshift.task t
SET plan_position = COALESCE((task.value->>'position')::bigint, 0),
    estimate_minutes = COALESCE((task.value->>'estimate_minutes')::integer, 0)
FROM latest
CROSS JOIN LATERAL jsonb_array_elements(COALESCE(latest.payload->'tasks', '[]'::jsonb)) task
WHERE task.value->>'id' = t.id::text
  AND latest.project_id = t.project_id;

WITH latest AS (
    SELECT DISTINCT ON (project_id)
        project_id,
        payload
    FROM kshift.plan_state
    ORDER BY project_id, revision DESC
)
INSERT INTO kshift.plan_task_reschedule (
    id, project_id, task_id, revision, previous_starts_on, previous_due_on,
    new_starts_on, new_due_on, delay_days, was_overdue_at_change, reason,
    actor_id, occurred_at
)
SELECT
    (event.value->>'id')::uuid,
    latest.project_id,
    (event.value->>'task_id')::uuid,
    (event.value->>'revision')::bigint,
    (event.value->>'previous_starts_on')::date,
    (event.value->>'previous_due_on')::date,
    (event.value->>'new_starts_on')::date,
    (event.value->>'new_due_on')::date,
    (event.value->>'delay_days')::bigint,
    (event.value->>'was_overdue_at_change')::boolean,
    event.value->>'reason',
    (event.value->>'actor_id')::uuid,
    (event.value->>'occurred_at')::timestamptz
FROM latest
CROSS JOIN LATERAL jsonb_array_elements(COALESCE(latest.payload->'reschedules', '[]'::jsonb)) event
ON CONFLICT DO NOTHING;

WITH latest AS (
    SELECT DISTINCT ON (project_id)
        project_id,
        payload
    FROM kshift.plan_state
    ORDER BY project_id, revision DESC
),
attachment_ids AS (
    SELECT
        latest.project_id,
        attachment.value->>'id' AS attachment_id,
        attachment.value->>'sha256' AS sha256
    FROM latest
    CROSS JOIN LATERAL jsonb_array_elements(COALESCE(latest.payload->'attachments', '[]'::jsonb)) attachment
)
INSERT INTO kshift.plan_attachment_link (project_id, sha256, task_id)
SELECT
    links.project_id,
    attachment_ids.sha256,
    (link.value->>'task_id')::uuid
FROM latest links
CROSS JOIN LATERAL jsonb_array_elements(COALESCE(links.payload->'attachment_links', '[]'::jsonb)) link
JOIN attachment_ids
  ON attachment_ids.project_id = links.project_id
 AND attachment_ids.attachment_id = link.value->>'attachment_id'
JOIN kshift.plan_attachment a
  ON a.project_id = attachment_ids.project_id
 AND a.sha256 = attachment_ids.sha256
ON CONFLICT DO NOTHING;
