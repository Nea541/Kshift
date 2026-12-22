# Kshift migrations

SQLx applies these migrations in filename order.

Rules:

1. Do not edit an applied migration.
2. Add a new migration for every schema change.
3. Update `SCHEMA_VERSION` when the wire or persistence schema changes.
4. Run a backup before a production migration.
5. Run `kshift-server migrate` and keep the migration digest output.
6. Run `kshift-server check` after the migration.

The server refuses to start unless PostgreSQL major version 18 and the
database migration digest match the embedded migrations.

## Runtime read projections

`0017_project_overview_covering_index.sql` adds the active-task overview index.
`0019_audit_summary_label.sql` is numbered after #407's reserved `0018`. It
materializes the existing bounded audit label fallback so snapshot and
task-history reads no longer detoast before/after JSON for every returned audit
row, and backfills recoverable audit revisions before retention can delete their
outbox rows. Both migrations are additive and do not rewrite the wire schema.

## R3 migration

`0002_plan_depth.sql` adds R3 snapshot, immutable history state and attachment
content tables. `0005_shared_plan_commit.sql` adds trusted completion, immutable
shared-task rollback checkpoints, and audit revision anchors. The additive
migration does not change the compatible event contract (schema version `3`);
the expected migration count is `6` (including the two GitHub migrations and 0006 plan authority normalization).

Before applying 0005, stop old writers and take a backup. Migration carries
forward the last committed R3 status and reschedule when no later ordinary
revision authored a fork. A divergent legacy fork that cannot be safely carried
forward fails migration; compare retained R3 and ordinary history before
choosing a repair. An ordinary outbox row at the same revision, or evidence
of an ordinary audit entry absent from the seeded R3 snapshot blocks cutover
even when both heads report the same revision. The exact retained audit ID,
actor and command name establish that the seed saw a write; timestamps do
not establish commit order. Legacy audit outside that bounded snapshot that
cannot be proven present requires manual reconciliation. Existing Done rows keep unknown completion rather than
using `updated_at`.

- **Pending legacy commands:** Before stopping the old version, let outstanding
  requests settle where possible. The old success snapshot did not keep the
  original normalized request, so it cannot establish a safe replay. After
  cutover, a project-scoped old R3 request ID remains reserved; an authorized
  retry returns `FAILED_PRECONDITION`, never the old response and never a new
  write. Reload the project, compare current state and retained history with the
  intended edit, and submit a *new, explicitly confirmed* command only if it is
  still needed. New commands use the normal seven-day verified replay contract.
- **Retained rollback targets:** 0005 backfills targets when the undiverged
  ordinary task rows match the R3 baseline and the supported R3 history is
  contiguous. Nullable dates, assignees, tags, and other ordinary-only facts
  come from that verified baseline, while status/dates/history come from the
  target R3 checkpoint. A legacy display value of Low matches either None
  or Low; preserve the exact priority from the ordinary row. Raw retained
  payloads and checksums are not rewritten.
  An unprovable target returns `FAILED_PRECONDITION` with no mutation; use a
  recoverable checkpoint or a backup, not reconstructed guesses.
- **Watch cutover:** Projects with old R3 commits advance one revision to a
  durable reset boundary. All pre-cutover cursors, including the old head, get
  `ResetRequired`. Fetch a new snapshot at or after that boundary and resume
  watch from its revision. No old delta is fabricated.

`kshift.plan_snapshot` remains a legacy migration source only. The server reads
current task facts from `kshift.task`; position and estimate live on the task,
reschedule facts live in `kshift.plan_task_reschedule`, and attachment links live
in `kshift.plan_attachment_link`. `kshift.plan_state` is retained only as a
rollback checkpoint and legacy migration source; it is never treated as a second
current authority.

## Workflow repository binding

`0008_workflow_repo_binding.sql` adds append-only receipts and deployment-managed
macOS binding sessions without changing the snapshot/event schema version.
Apply the normal migration and runtime-role grant checks before using the new
RPCs. See [operational setup and revocation](../docs/contracts/workflow-v1.md#71-provisioning-and-recovery).

`0009_workflow_binding_reconcile.sql` adds an append-only ledger for terminal
non-commit outcomes and a database-scoped signing key for exact confirmations.
Keep the key and audit tables in database backups. The key is not application
configuration, a GUI session credential, or part of an audit response.

- `0010_workflow_s3.sql` adds the default-off S3 policy, administrator-pinned public keys, and expiring challenge/receipt audit linkage. No legacy Workflow, repository binding, or provider data is rewritten. Use the [S3 operator guide](../docs/runbooks/workflow-s3.md) for opt-in and sticky suspension.

- `0011_workflow_automation.sql` adds default-off automation principals, append-only policy history/epochs, intents, recovery observations, receipts, terminal tombstones, bot identity/binding grants and automation attribution on workflow events/outbox. No project is opted in and existing human events remain `HUMAN`.
- `0012_workflow_automation_bot_writeback.sql` adds bot outbox leases and requester attribution to the GitHub operation queue. The bot worker remains default-off; no project is opted in.

- `0013_github_webhook_facts.sql` adds signed webhook receipt fields, provider event idempotency, reconcile reason/timestamp and the derived `kshift.github_webhook_audit` view. It reuses `github_external_object` and `github_projection_event`; no raw webhook body or second fact store is added.

- `0014_source_reader_comments.sql` adds Source Reader comment completeness/truncation state, opaque multi-page sync identity/cursor continuity, provider source URLs and soft tombstones for comments absent from an authoritative complete thread snapshot. Existing source documents default to incomplete so comments are not mistaken for known-empty until a successful refresh.

- `0015_source_reader_page_response.sql` persists the last page's comment identities for restart-safe complete-thread reconciliation.
- `0016_audit_performance_indexes.sql` indexes legacy audit revision recovery by `change_event(project_id, command_id)` and extends the bounded audit ordering index with its deterministic `id` tiebreaker. It does not change stored audit data or the 100-entry snapshot window.
- `0017_project_overview_covering_index.sql` adds an active-task `(project_id, status, priority)` index so compact overview counts can use one index-only scan without changing task data or read semantics.
- `0018_pipeline_cache_revision.sql` adds a project-scoped invalidation token maintained by statement-level transition-table triggers for project, source and workflow tables. Each changed SQL statement advances the project token once, covering direct source writes without per-row write amplification. The cache remains bounded by provider freshness and contains no second fact store.

## Workspace boundary (#459)

`0020_workspace_boundary.sql` is the next explicit migration after `0019`; it creates
`kshift.workspace`, `workspace_member`, `workspace_audit_log`,
`workspace_command_result`, and the non-null `project.workspace_id` foreign key.
SQLx applies the migration in one transaction. It fails closed if existing projects
have no active user to own the migration team workspace and rolls back all schema
and backfill work.

The migration creates one personal workspace for every active `app_user`, creates
one team workspace named `默认工作区` (`#5E5CE6`) when projects exist, backfills every
project, maps active administrators to `owner`, editor/admin project members to
`member`, viewer-only project members to `guest`, promotes the earliest active user
when no owner exists, and preserves a workspace member row for every legacy
`project_member` (including inactive users). Existing project IDs, revisions, tasks,
audit rows, attachments, workflow instances, and GitHub bindings are not rewritten.

Workspace is an additive `kshift.v1` extension: `domain::SCHEMA_VERSION` remains `3`
so existing strict snapshot/event clients continue to parse version 3 and ignore
the added `Project.workspace_id` field. `GetWorkspaceSnapshot` has its own
`Workspace` snapshot schema version (`1`).

## Task time block

`0021_task_time_block.sql` adds the nullable `time_block_start_minute` /
`time_block_duration_minutes` pair and its validation constraints for Research
#474 Option A. Existing rows remain all-day/untimed, and the additive contract
keeps the compatible snapshot/event schema version unchanged.


## Task reminder

`0022_task_reminder.sql` adds the nullable `reminder_minutes_before` smallint and
its `0...10080` / 5-minute step constraint for Feature #536 / Task #538. Existing
rows remain without a reminder, and the additive contract keeps snapshot/event
schema version `3` unchanged.


## Task repeat and travel time

`0023_task_repeat_travel.sql` adds nullable `repeat_rule text` and
`travel_minutes_before smallint` columns with their enum and `5...1440` / 5-minute
step constraints for Feature #536 / Task #545. Existing rows remain non-repeating
with no travel buffer, and the additive contract keeps snapshot/event schema
version `3` unchanged.


## Custom repeat rule

`0024_task_repeat_rule_custom.sql` replaces `task_repeat_rule_check` so
`repeat_rule` accepts the original `daily/weekly/monthly/yearly` plus canonical
custom values `every:N:(day|week|month|year)` for N 2–99. N=1 is normalized by
Domain before persistence. Existing rows and schema version remain unchanged.
