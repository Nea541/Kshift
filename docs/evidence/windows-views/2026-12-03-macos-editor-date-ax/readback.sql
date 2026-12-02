BEGIN READ ONLY;
SELECT jsonb_build_object(
    'captured_at_utc', to_char(transaction_timestamp() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
    'postgres_version', current_setting('server_version'),
    'session_timezone', current_setting('TimeZone'),
    'transaction_read_only', current_setting('transaction_read_only'),
    'project_id',p.id,'project_name',p.name,'project_timezone',p.time_zone,'project_revision',p.current_revision,
    'task_id',t.id,'task_version',t.version,'title',t.title,'description_markdown',t.description_markdown,
    'status',t.status,'priority',t.priority,'planned_on',t.planned_on,'starts_on',t.starts_on,'due_on',t.due_on,
    'column_types',jsonb_build_object('planned_on', pg_typeof(t.planned_on)::text, 'starts_on', pg_typeof(t.starts_on)::text, 'due_on', pg_typeof(t.due_on)::text),
    'assignee_ids',coalesce((SELECT jsonb_agg(a.user_id ORDER BY a.user_id) FROM kshift.task_assignee a WHERE a.task_id=t.id),'[]'::jsonb)
) FROM kshift.task t JOIN kshift.project p ON p.id=t.project_id
WHERE p.id='11111111-2222-4333-8444-555555555555' AND t.id='5cc3823f-f6d9-4154-aa08-412f254d3ed3';
ROLLBACK;
