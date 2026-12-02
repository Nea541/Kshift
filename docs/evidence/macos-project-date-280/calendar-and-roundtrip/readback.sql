BEGIN READ ONLY;
SELECT jsonb_build_object(
  'postgres',current_setting('server_version'),'read_only',current_setting('transaction_read_only'),
  'project_id',p.id,'project_timezone',p.time_zone,'revision',p.current_revision,
  'task_id',t.id,'version',t.version,'title',t.title,'planned_on',t.planned_on,'starts_on',t.starts_on,'due_on',t.due_on,
  'date_types',jsonb_build_array(pg_typeof(t.planned_on)::text,pg_typeof(t.starts_on)::text,pg_typeof(t.due_on)::text),
  'update_task_audit_count',(SELECT count(*) FROM kshift.audit_log a WHERE a.project_id=p.id AND a.entity_id=t.id AND a.command_name='update_task')
)
FROM kshift.task t JOIN kshift.project p ON p.id=t.project_id
WHERE t.id=:'task_id'::uuid;
ROLLBACK;
