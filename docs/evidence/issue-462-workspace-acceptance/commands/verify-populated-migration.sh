#!/bin/zsh
set -euo pipefail
repo="/Users/wyz/repo/_worktrees/Kshift/issue-462-workspace-acceptance"
out="$repo/docs/evidence/issue-462-workspace-acceptance"
suffix="$$"
db_ok="kshift_acc462_ok_${suffix}"
db_fail="kshift_acc462_fail_${suffix}"
before_json="/tmp/kshift_acc462_before_${suffix}.json"
after_json="/tmp/kshift_acc462_after_${suffix}.json"
fail_log="/tmp/kshift_acc462_fail_${suffix}.log"
cleanup() {
  dropdb --if-exists "$db_ok" >/dev/null 2>&1 || true
  dropdb --if-exists "$db_fail" >/dev/null 2>&1 || true
  rm -f "$before_json" "$after_json" "$fail_log"
}
trap cleanup EXIT
cd "$repo"

apply_through_0019() {
  local db="$1"
  for file in migrations/00{01..19}_*.sql; do
    psql -X -1 -v ON_ERROR_STOP=1 -q -d "$db" -f "$file" >/dev/null
  done
}

createdb "$db_ok"
apply_through_0019 "$db_ok"

psql -X -v ON_ERROR_STOP=1 -q -d "$db_ok" <<'SQL'
INSERT INTO kshift.app_user(id, display_name, is_admin, is_active, created_at) VALUES
 ('11111111-1111-4111-8111-111111111111','Migration Admin',true,true,'2026-12-01T00:00:00Z'),
 ('22222222-2222-4222-8222-222222222222','Migration Editor',false,true,'2026-12-01T00:00:01Z'),
 ('33333333-3333-4333-8333-333333333333','Migration Viewer',false,true,'2026-12-01T00:00:02Z'),
 ('44444444-4444-4444-8444-444444444444','Migration Unassigned',false,true,'2026-12-01T00:00:03Z'),
 ('55555555-5555-4555-8555-555555555555','Migration Inactive',false,false,'2026-12-01T00:00:04Z');

INSERT INTO kshift.project(id,name,time_zone,current_revision,created_by,created_at,updated_at) VALUES
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','Migration A','UTC',4,'11111111-1111-4111-8111-111111111111','2026-12-01T00:00:00Z','2026-12-01T00:00:00Z'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','Migration B','UTC',7,'11111111-1111-4111-8111-111111111111','2026-12-01T00:00:00Z','2026-12-01T00:00:00Z');

INSERT INTO kshift.project_member(project_id,user_id,role,created_at,updated_at) VALUES
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111','admin','2026-12-01T00:00:00Z','2026-12-01T00:00:00Z'),
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','22222222-2222-4222-8222-222222222222','editor','2026-12-01T00:00:00Z','2026-12-01T00:00:00Z'),
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','33333333-3333-4333-8333-333333333333','viewer','2026-12-01T00:00:00Z','2026-12-01T00:00:00Z'),
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','55555555-5555-4555-8555-555555555555','editor','2026-12-01T00:00:00Z','2026-12-01T00:00:00Z'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','22222222-2222-4222-8222-222222222222','admin','2026-12-01T00:00:00Z','2026-12-01T00:00:00Z');

INSERT INTO kshift.task(id,project_id,title,description_markdown,status,priority,planned_on,version,created_by,updated_by,created_at,updated_at) VALUES
 ('cccccccc-cccc-4ccc-8ccc-cccccccccccc','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','Migration Task A','','todo',3,'2026-12-01',1,'11111111-1111-4111-8111-111111111111','11111111-1111-4111-8111-111111111111','2026-12-01T00:00:00Z','2026-12-01T00:00:00Z'),
 ('dddddddd-dddd-4ddd-8ddd-dddddddddddd','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','Migration Task B','','todo',3,'2026-12-01',1,'11111111-1111-4111-8111-111111111111','11111111-1111-4111-8111-111111111111','2026-12-01T00:00:00Z','2026-12-01T00:00:00Z');

INSERT INTO kshift.audit_log(id,project_id,actor_id,client_id,command_id,command_name,entity_type,entity_id,before_data,after_data,occurred_at) VALUES
 ('eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111','51111111-1111-4111-8111-111111111111','61111111-1111-4111-8111-111111111111','create_task','task','cccccccc-cccc-4ccc-8ccc-cccccccccccc',NULL,'{"title":"Migration audit A"}','2026-12-01T00:00:00Z'),
 ('ffffffff-ffff-4fff-8fff-ffffffffffff','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','11111111-1111-4111-8111-111111111111','52222222-2222-4222-8222-222222222222','62222222-2222-4222-8222-222222222222','create_task','task','dddddddd-dddd-4ddd-8ddd-dddddddddddd',NULL,'{"title":"Migration audit B"}','2026-12-01T00:00:00Z');

INSERT INTO kshift.plan_attachment(project_id,sha256,media_type,byte_size,filename,content,created_at)
VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',repeat('a',64),'text/plain',3,'a.txt','abc','2026-12-01T00:00:00Z');

INSERT INTO kshift.github_connection(id,host,web_base,rest_base,graphql_url,provider_version,capability_profile,app_id,client_id,installation_id,app_private_key_ref,client_secret_ref,state,created_by,created_at,updated_at)
VALUES ('10000000-0000-4000-8000-000000000001','github.com','https://github.com','https://api.github.com','https://api.github.com/graphql','v1','test',1,'migration-client',9001,'file:/tmp/app.pem','file:/tmp/client-secret','active','11111111-1111-4111-8111-111111111111','2026-12-01T00:00:00Z','2026-12-01T00:00:00Z');
INSERT INTO kshift.github_repository(id,connection_id,repository_id,full_name,visibility,default_branch,archived,allowlisted,source_url,created_at,updated_at)
VALUES ('20000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001',42,'wyz541/migration','private','main',false,true,'https://github.com/wyz541/migration','2026-12-01T00:00:00Z','2026-12-01T00:00:00Z');
INSERT INTO kshift.github_project_binding(id,project_id,connection_id,repository_uuid,role,is_primary,state,freshness,projection_revision,version,created_by,created_at,updated_at)
VALUES ('30000000-0000-4000-8000-000000000003','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000002','read',true,'enabled','fresh',2,1,'11111111-1111-4111-8111-111111111111','2026-12-01T00:00:00Z','2026-12-01T00:00:00Z');
INSERT INTO kshift.workflow_instance(id,project_id,binding_id,discussion_external_id,revision,snapshot)
VALUES ('40000000-0000-4000-8000-000000000004','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','30000000-0000-4000-8000-000000000003','D_migration',1,decode('010203','hex'));
SQL

psql -X -qAt -d "$db_ok" > "$before_json" <<'SQL'
SELECT jsonb_pretty(jsonb_build_object(
  'counts', jsonb_build_object(
    'users', (SELECT count(*) FROM kshift.app_user),
    'active_users', (SELECT count(*) FROM kshift.app_user WHERE is_active),
    'projects', (SELECT count(*) FROM kshift.project),
    'project_members', (SELECT count(*) FROM kshift.project_member),
    'tasks', (SELECT count(*) FROM kshift.task),
    'audit_logs', (SELECT count(*) FROM kshift.audit_log),
    'plan_attachments', (SELECT count(*) FROM kshift.plan_attachment),
    'github_bindings', (SELECT count(*) FROM kshift.github_project_binding),
    'workflow_instances', (SELECT count(*) FROM kshift.workflow_instance)
  ),
  'projects', (SELECT jsonb_agg(jsonb_build_object('id',id,'revision',current_revision,'name',name) ORDER BY id) FROM kshift.project),
  'tasks', (SELECT jsonb_agg(id ORDER BY id) FROM kshift.task),
  'audits', (SELECT jsonb_agg(id ORDER BY id) FROM kshift.audit_log),
  'attachments', (SELECT jsonb_agg(jsonb_build_object('project_id',project_id,'sha256',sha256) ORDER BY project_id,sha256) FROM kshift.plan_attachment),
  'github_bindings', (SELECT jsonb_agg(jsonb_build_object('id',id,'project_id',project_id,'repository_uuid',repository_uuid) ORDER BY id) FROM kshift.github_project_binding),
  'workflows', (SELECT jsonb_agg(id ORDER BY id) FROM kshift.workflow_instance)
));
SQL

psql -X -1 -v ON_ERROR_STOP=1 -q -d "$db_ok" -f migrations/0020_workspace_boundary.sql

psql -X -qAt -d "$db_ok" > "$after_json" <<'SQL'
SELECT jsonb_pretty(jsonb_build_object(
  'counts', jsonb_build_object(
    'users', (SELECT count(*) FROM kshift.app_user),
    'active_users', (SELECT count(*) FROM kshift.app_user WHERE is_active),
    'projects', (SELECT count(*) FROM kshift.project),
    'project_members', (SELECT count(*) FROM kshift.project_member),
    'tasks', (SELECT count(*) FROM kshift.task),
    'audit_logs', (SELECT count(*) FROM kshift.audit_log),
    'plan_attachments', (SELECT count(*) FROM kshift.plan_attachment),
    'github_bindings', (SELECT count(*) FROM kshift.github_project_binding),
    'workflow_instances', (SELECT count(*) FROM kshift.workflow_instance)
  ),
  'projects', (SELECT jsonb_agg(jsonb_build_object('id',id,'revision',current_revision,'name',name) ORDER BY id) FROM kshift.project),
  'tasks', (SELECT jsonb_agg(id ORDER BY id) FROM kshift.task),
  'audits', (SELECT jsonb_agg(id ORDER BY id) FROM kshift.audit_log),
  'attachments', (SELECT jsonb_agg(jsonb_build_object('project_id',project_id,'sha256',sha256) ORDER BY project_id,sha256) FROM kshift.plan_attachment),
  'github_bindings', (SELECT jsonb_agg(jsonb_build_object('id',id,'project_id',project_id,'repository_uuid',repository_uuid) ORDER BY id) FROM kshift.github_project_binding),
  'workflows', (SELECT jsonb_agg(id ORDER BY id) FROM kshift.workflow_instance),
  'workspace_invariants', jsonb_build_object(
    'personal_workspaces', (SELECT count(*) FROM kshift.workspace WHERE kind='personal'),
    'active_users_with_exactly_one_personal_workspace', (SELECT count(*) FROM kshift.app_user u WHERE u.is_active AND (SELECT count(*) FROM kshift.workspace w WHERE w.personal_owner_id=u.id)=1),
    'personal_owners_with_owner_membership', (SELECT count(*) FROM kshift.workspace w JOIN kshift.workspace_member wm ON wm.workspace_id=w.id AND wm.user_id=w.personal_owner_id AND wm.role='owner' WHERE w.kind='personal'),
    'migration_team_workspaces', (SELECT count(*) FROM kshift.workspace WHERE kind='team' AND name='默认工作区'),
    'migration_team_id', (SELECT id FROM kshift.workspace WHERE kind='team' LIMIT 1),
    'migration_team_name', (SELECT name FROM kshift.workspace WHERE kind='team' LIMIT 1),
    'migration_team_color', (SELECT color_hex FROM kshift.workspace WHERE kind='team' LIMIT 1),
    'projects_in_one_migration_team', (SELECT count(*) FROM kshift.project p JOIN kshift.workspace w ON w.id=p.workspace_id WHERE w.kind='team' AND w.name='默认工作区'),
    'projects_with_null_workspace', (SELECT count(*) FROM kshift.project WHERE workspace_id IS NULL),
    'orphan_project_members', (SELECT count(*) FROM kshift.project_member pm JOIN kshift.project p ON p.id=pm.project_id LEFT JOIN kshift.workspace_member wm ON wm.workspace_id=p.workspace_id AND wm.user_id=pm.user_id WHERE wm.workspace_id IS NULL),
    'team_member_roles', (SELECT jsonb_agg(jsonb_build_object('user_id',wm.user_id,'role',wm.role) ORDER BY wm.user_id) FROM kshift.workspace_member wm JOIN kshift.workspace w ON w.id=wm.workspace_id WHERE w.kind='team'),
    'github_binding_workspace_ids', (SELECT jsonb_agg(jsonb_build_object('binding_id',b.id,'project_workspace_id',p.workspace_id) ORDER BY b.id) FROM kshift.github_project_binding b JOIN kshift.project p ON p.id=b.project_id)
  )
));
SQL

python3 - "$before_json" "$after_json" "$out/migration-row-counts.json" <<'PY'
import json, sys
before=json.load(open(sys.argv[1])); after=json.load(open(sys.argv[2]))
inv=after['workspace_invariants']
checks={
  'row_counts_unchanged': before['counts']==after['counts'],
  'project_ids_revisions_names_unchanged': before['projects']==after['projects'],
  'task_ids_unchanged': before['tasks']==after['tasks'],
  'audit_ids_unchanged': before['audits']==after['audits'],
  'attachment_projection_unchanged': before['attachments']==after['attachments'],
  'github_binding_ids_targets_unchanged': before['github_bindings']==after['github_bindings'],
  'workflow_ids_unchanged': before['workflows']==after['workflows'],
  'every_active_user_has_one_personal_workspace': inv['personal_workspaces']==inv['active_users_with_exactly_one_personal_workspace'],
  'every_personal_owner_has_owner_membership': inv['personal_owners_with_owner_membership']==inv['personal_workspaces'],
  'single_migration_team_workspace_created': inv['migration_team_workspaces']==1 and inv['migration_team_name']=='默认工作区' and inv['migration_team_color']=='#5E5CE6',
  'all_projects_moved_to_team_workspace': inv['projects_in_one_migration_team']==before['counts']['projects'] and inv['projects_with_null_workspace']==0,
  'no_orphan_project_members': inv['orphan_project_members']==0,
  'team_member_roles_match_contract': {m['user_id']:m['role'] for m in inv['team_member_roles']} == {
      '11111111-1111-4111-8111-111111111111':'owner',
      '22222222-2222-4222-8222-222222222222':'member',
      '33333333-3333-4333-8333-333333333333':'guest',
      '55555555-5555-4555-8555-555555555555':'member',
  },
  'github_bindings_inherit_team_workspace': len(inv['github_binding_workspace_ids'])==before['counts']['github_bindings'] and all(x['project_workspace_id']==inv['migration_team_id'] for x in inv['github_binding_workspace_ids']),
}
# Verify all binding project workspaces are the created team by cross-checking joined query output with project ids.
team_ids={p['id'] for p in after['projects']}
# Query output only records IDs; the workspace equality is checked by SQL count below in result object.
checks['all_checks_passed']=all(checks.values())
out={'issue':462,'command':'independent populated-DB apply of migrations 0001-0019 -> seed -> migration 0020 in one transaction','before':before,'after':after,'checks':checks}
json.dump(out, open(sys.argv[3],'w'), ensure_ascii=False, indent=2, sort_keys=True)
if not checks['all_checks_passed']:
  raise SystemExit('migration checks failed')
PY

# Independent fail-closed test: projects without any active user must abort and roll back.
createdb "$db_fail"
apply_through_0019 "$db_fail"
psql -X -v ON_ERROR_STOP=1 -q -d "$db_fail" <<'SQL'
INSERT INTO kshift.app_user(id,display_name,is_admin,is_active) VALUES ('66666666-6666-4666-8666-666666666666','Only Inactive',false,false);
INSERT INTO kshift.project(id,name,time_zone,current_revision,created_by,created_at,updated_at) VALUES ('77777777-7777-4777-8777-777777777777','Orphan Project','UTC',1,'66666666-6666-4666-8666-666666666666',now(),now());
SQL
set +e
psql -X -1 -v ON_ERROR_STOP=1 -q -d "$db_fail" -f migrations/0020_workspace_boundary.sql > "$fail_log" 2>&1
fail_status=$?
set -e
after_fail_table="$(psql -X -qAt -d "$db_fail" -c "SELECT coalesce(to_regclass('kshift.workspace')::text,'NULL');")"
after_fail_projects="$(psql -X -qAt -d "$db_fail" -c 'SELECT count(*) FROM kshift.project;')"
after_fail_users="$(psql -X -qAt -d "$db_fail" -c 'SELECT count(*) FROM kshift.app_user;')"
if [ "$fail_status" = "0" ] || [ "$after_fail_table" != "NULL" ]; then
  echo "fail-closed verification failed: status=$fail_status workspace_table=$after_fail_table"
  cat "$fail_log"
  exit 1
fi
python3 - "$out/migration-fail-closed.json" "$fail_status" "$after_fail_table" "$after_fail_projects" "$after_fail_users" "$fail_log" <<'PY'
import json,sys
out,status,table,projects,users,log=sys.argv[1:]
json.dump({'issue':462,'scenario':'projects exist with no active app_user','exit_code':int(status),'expected_nonzero_exit':int(status)!=0,'workspace_table_after_failure':table,'project_count_after_rollback':int(projects),'user_count_after_rollback':int(users),'error':open(log).read().strip(),'passed':int(status)!=0 and table=='NULL' and int(projects)==1 and int(users)==1},open(out,'w'),ensure_ascii=False,indent=2,sort_keys=True)
assert int(status)!=0 and table=='NULL' and int(projects)==1 and int(users)==1
PY
echo 'MIGRATION_ACCEPTANCE_OK'
