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

## R3 migration

`0002_plan_depth.sql` adds R3 snapshot, immutable history state and attachment
content tables. `0003_shared_plan_commit.sql` adds trusted completion, immutable
shared-task rollback checkpoints, and audit revision anchors. The additive
migration does not change the compatible event contract (schema version `3`);
the expected migration count is `3`.

Before applying 0003, take a backup. It carries forward the last committed R3
status and reschedule when no later ordinary revision authored a fork; existing
Done rows remain unknown unless a trusted completion was recorded after cutover.
A divergent legacy fork that cannot be safely carried forward fails migration:
review the retained R3 and ordinary history before deciding which facts to
restore. Legacy checkpoints without authoritative ordinary task facts are not
eligible rollback targets; new writes retain pinned rollback checkpoints.

`kshift.plan_snapshot` remains a legacy migration source only. The server reads
current task facts from `kshift.task` and keeps `kshift.plan_state` as revisioned
history plus R3-only metadata; it never treats historical task rows as a second
current authority.
