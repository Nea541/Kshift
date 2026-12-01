//! Upgrade coverage uses the real 0001/0002 schema and old PlanSnapshotStore
//! writer, not hand-built post-cutover projections.
mod common;

use std::{borrow::Cow, collections::HashMap, time::Duration};

use chrono::{NaiveDate, Utc};
use common::{request, update_task_title, TestApi, TestDatabase};
use contract::{change_event_to_proto, v1, KshiftService};
use domain::{Change, ChangeEvent, Project, Task, TaskPriority, TaskStatus, SCHEMA_VERSION};
use futures_util::StreamExt;
use kshift_core::{PlanActorRole, PlanCommand, PlanCommandEnvelope, PlanDepthSnapshot};
use kshift_plan_store::PlanSnapshotStore;
use kshift_server::migration;
use prost::Message;
use tonic::Code;
use uuid::Uuid;

const AUTH: &str = "legacy-admin";
const EDITOR_AUTH: &str = "legacy-editor";
const VIEWER_AUTH: &str = "legacy-viewer";
const OLD_REASON: &str = "Captured before upgrade";

fn date(s: &str) -> NaiveDate {
    s.parse().unwrap()
}

struct LegacyFixture {
    db: TestDatabase,
    project: Uuid,
    task: Uuid,
    done: Uuid,
    admin: Uuid,
    editor: Uuid,
    viewer: Uuid,
    key: Uuid,
}

impl LegacyFixture {
    async fn before_upgrade() -> Option<Self> {
        let db = TestDatabase::create_unmigrated(6).await?;
        let old = sqlx::migrate::Migrator {
            migrations: Cow::Owned(migration::MIGRATOR.iter().take(2).cloned().collect()),
            ..sqlx::migrate::Migrator::DEFAULT
        };
        old.run(&db.pool).await.unwrap();
        let fixture = Self {
            db,
            project: Uuid::new_v4(),
            task: Uuid::new_v4(),
            done: Uuid::new_v4(),
            admin: Uuid::new_v4(),
            editor: Uuid::new_v4(),
            viewer: Uuid::new_v4(),
            key: Uuid::new_v4(),
        };
        let pool = &fixture.db.pool;
        let now = Utc::now() - chrono::Duration::seconds(2);
        fixture
            .db
            .seed_user(fixture.admin, "Legacy Admin", true)
            .await;
        fixture
            .db
            .seed_user(fixture.editor, "Legacy Editor", false)
            .await;
        fixture
            .db
            .seed_user(fixture.viewer, "Legacy Viewer", false)
            .await;
        sqlx::query("INSERT INTO kshift.project (id,name,time_zone,current_revision,created_by,created_at,updated_at) VALUES ($1,'Legacy Plan','UTC',2,$2,$3,$3)")
            .bind(fixture.project).bind(fixture.admin).bind(now).execute(pool).await.unwrap();
        for (id, role) in [
            (fixture.admin, "admin"),
            (fixture.editor, "editor"),
            (fixture.viewer, "viewer"),
        ] {
            sqlx::query("INSERT INTO kshift.project_member (project_id,user_id,role,created_at,updated_at) VALUES ($1,$2,$3,$4,$4)")
                .bind(fixture.project).bind(id).bind(role).bind(now).execute(pool).await.unwrap();
        }
        let mut ordinary = Vec::new();
        for (id, status, title) in [
            (fixture.task, TaskStatus::Todo, "Rescheduled task"),
            (fixture.done, TaskStatus::Done, "Done before cutover"),
        ] {
            let starts_on = (status == TaskStatus::Todo).then(|| date("2026-11-12"));
            let due_on = (status == TaskStatus::Todo).then(|| date("2026-11-14"));
            let planned_on = date("2026-11-13");
            let state = if status == TaskStatus::Todo {
                "todo"
            } else {
                "done"
            };
            sqlx::query("INSERT INTO kshift.task (id,project_id,title,status,priority,planned_on,starts_on,due_on,tags,created_by,updated_by,created_at,updated_at) VALUES ($1,$2,$3,$4,3,$5,$6,$7,ARRAY['ordinary-tag'],$8,$8,$9,$9)")
                .bind(id).bind(fixture.project).bind(title).bind(state).bind(planned_on).bind(starts_on).bind(due_on).bind(fixture.admin).bind(now).execute(pool).await.unwrap();
            ordinary.push(Task {
                id,
                project_id: fixture.project,
                title: title.into(),
                description_markdown: String::new(),
                status,
                priority: TaskPriority::Medium,
                assignee_ids: vec![],
                planned_on,
                starts_on,
                due_on,
                tags: vec!["ordinary-tag".into()],
                parent_task_id: None,
                dependency_task_ids: vec![],
                version: 1,
                created_by: fixture.admin,
                updated_by: fixture.admin,
                created_at: now,
                updated_at: now,
            });
        }
        let project = Project {
            id: fixture.project,
            name: "Legacy Plan".into(),
            time_zone: "UTC".into(),
            current_revision: 2,
            created_at: now,
            updated_at: now,
        };
        for (revision, changes) in [
            (1, vec![Change::ProjectUpserted { project }]),
            (
                2,
                ordinary
                    .iter()
                    .cloned()
                    .map(|task| Change::TaskCreated { task })
                    .collect(),
            ),
        ] {
            let event = ChangeEvent {
                project_id: fixture.project,
                revision,
                schema_version: SCHEMA_VERSION,
                command_id: Uuid::new_v4(),
                occurred_at: now,
                changes,
            };
            sqlx::query("INSERT INTO kshift.change_event(project_id,revision,schema_version,command_id,payload,created_at,expires_at) VALUES ($1,$2,$3,$4,$5,$6,$6+interval '7 days')")
                .bind(fixture.project).bind(revision as i64).bind(SCHEMA_VERSION as i32).bind(event.command_id).bind(change_event_to_proto(&event).encode_to_vec()).bind(now).execute(pool).await.unwrap();
        }
        let seeded = PlanDepthSnapshot {
            project: kshift_core::PlanProject {
                id: fixture.project.to_string(),
                name: "Legacy Plan".into(),
                revision: 2,
                schema_version: kshift_core::PLAN_SCHEMA_VERSION,
                time_zone: "UTC".into(),
            },
            people: vec![
                person(fixture.admin, "Legacy Admin"),
                person(fixture.editor, "Legacy Editor"),
                person(fixture.viewer, "Legacy Viewer"),
            ],
            tasks: ordinary
                .iter()
                .enumerate()
                .map(|(index, task)| kshift_core::PlanTask {
                    id: task.id.to_string(),
                    project_id: task.project_id.to_string(),
                    parent_id: None,
                    title: task.title.clone(),
                    description_markdown: task.description_markdown.clone(),
                    status: if task.status == TaskStatus::Done {
                        kshift_core::TaskStatus::Done
                    } else {
                        kshift_core::TaskStatus::Todo
                    },
                    priority: kshift_core::TaskPriority::Medium,
                    assignee_id: None,
                    starts_on: task.starts_on.unwrap_or(task.planned_on),
                    due_on: task.due_on.unwrap_or(task.planned_on),
                    estimate_minutes: 0,
                    position: index as i64,
                    version: task.version,
                    completed_at: (task.status == TaskStatus::Done).then(|| now.to_rfc3339()),
                    starts_on_is_fallback: false,
                    due_on_is_fallback: false,
                })
                .collect(),
            dependencies: vec![],
            reschedules: vec![],
            attachments: vec![],
            attachment_links: vec![],
            history: vec![],
        };
        let store = PlanSnapshotStore::new(pool.clone());
        store.initialize(&seeded, fixture.admin).await.unwrap();
        let committed = store
            .execute(PlanCommandEnvelope {
                request_id: fixture.key.to_string(),
                project_id: fixture.project,
                expected_revision: 2,
                actor_id: fixture.admin.to_string(),
                actor_role: PlanActorRole::Admin,
                command: PlanCommand::RescheduleTask {
                    task_id: fixture.task.to_string(),
                    expected_version: 1,
                    starts_on: date("2026-11-14"),
                    due_on: date("2026-11-16"),
                    reason: OLD_REASON.into(),
                },
            })
            .await
            .unwrap();
        assert!(committed.ok);
        assert_eq!(committed.snapshot.project.revision, 3);
        // The response is lost before upgrading. In the v2 lane only the
        // plan response is persisted; ordinary rows/outbox stop at r2.
        assert_eq!(fixture.head().await, 3);
        assert_eq!(
            sqlx::query_scalar::<_, i64>("SELECT max(revision) FROM kshift.change_event")
                .fetch_one(pool)
                .await
                .unwrap(),
            2
        );
        Some(fixture)
    }

    async fn head(&self) -> i64 {
        sqlx::query_scalar("SELECT current_revision FROM kshift.project WHERE id = $1")
            .bind(self.project)
            .fetch_one(&self.db.pool)
            .await
            .unwrap()
    }

    async fn upgrade(&self) -> TestApi {
        let result = migration::run(&self.db.pool).await.unwrap();
        assert_eq!(result.migration_count, 4);
        TestApi::create(
            self.db.pool.clone(),
            HashMap::from([
                (self.admin, AUTH.into()),
                (self.editor, EDITOR_AUTH.into()),
                (self.viewer, VIEWER_AUTH.into()),
            ]),
        )
    }

    fn reschedule(&self) -> v1::ExecutePlanDepthCommandRequest {
        v1::ExecutePlanDepthCommandRequest {
            request_id: self.key.to_string(),
            client_id: String::new(),
            project_id: self.project.to_string(),
            expected_revision: 2,
            command: Some(v1::PlanCommand {
                command: Some(v1::plan_command::Command::RescheduleTask(
                    v1::ReschedulePlanTaskCommand {
                        task_id: self.task.to_string(),
                        expected_version: 1,
                        starts_on: "2026-11-14".into(),
                        due_on: "2026-11-16".into(),
                        reason: OLD_REASON.into(),
                    },
                )),
            }),
        }
    }

    fn rollback(&self, revision: u64, target: u64) -> v1::ExecutePlanDepthCommandRequest {
        v1::ExecutePlanDepthCommandRequest {
            request_id: Uuid::new_v4().to_string(),
            client_id: Uuid::new_v4().to_string(),
            project_id: self.project.to_string(),
            expected_revision: revision,
            command: Some(v1::PlanCommand {
                command: Some(v1::plan_command::Command::Rollback(
                    v1::RollbackPlanCommand {
                        target_revision: target,
                        reason: "Verify legacy rollback".into(),
                    },
                )),
            }),
        }
    }

    async fn ordinary(&self, api: &TestApi) -> v1::GetProjectSnapshotResponse {
        api.api
            .get_project_snapshot(request(
                v1::GetProjectSnapshotRequest {
                    project_id: self.project.to_string(),
                },
                AUTH,
            ))
            .await
            .unwrap()
            .into_inner()
    }

    async fn counts(&self) -> (i64, i64, i64, i64) {
        sqlx::query_as("SELECT (SELECT count(*) FROM kshift.audit_log), (SELECT count(*) FROM kshift.change_event), (SELECT count(*) FROM kshift.command_result), (SELECT count(*) FROM kshift.plan_state)").fetch_one(&self.db.pool).await.unwrap()
    }
}

fn person(id: Uuid, name: &str) -> kshift_core::Person {
    kshift_core::Person {
        id: id.to_string(),
        name: name.into(),
        initials: "LR".into(),
        color_hex: "#123456".into(),
    }
}

#[tokio::test]
async fn legacy_lost_response_never_leaks_or_reexecutes_unverifiable_command() {
    let Some(f) = LegacyFixture::before_upgrade().await else {
        return;
    };
    let api = f.upgrade().await;
    let original = f.reschedule();
    let counts = f.counts().await;
    let status = api
        .api
        .execute_plan_depth_command(request(original.clone(), AUTH))
        .await
        .unwrap_err();
    assert_eq!(status.code(), Code::FailedPrecondition);
    assert!(status.message().contains("reload and reconcile"));
    let mut mismatch = original.clone();
    mismatch.client_id = Uuid::new_v4().to_string();
    mismatch.expected_revision = 4;
    let Some(v1::plan_command::Command::RescheduleTask(edit)) =
        mismatch.command.as_mut().unwrap().command.as_mut()
    else {
        unreachable!()
    };
    edit.reason = "Different command".into();
    edit.expected_version = 2;
    edit.starts_on = "2026-12-01".into();
    edit.due_on = "2026-12-03".into();
    assert_eq!(
        api.api
            .execute_plan_depth_command(request(mismatch, AUTH))
            .await
            .unwrap_err()
            .code(),
        Code::FailedPrecondition
    );
    assert_eq!(
        api.api
            .execute_plan_depth_command(request(original.clone(), EDITOR_AUTH))
            .await
            .unwrap_err()
            .code(),
        Code::FailedPrecondition
    );
    assert_eq!(
        api.api
            .execute_plan_depth_command(request(original, VIEWER_AUTH))
            .await
            .unwrap_err()
            .code(),
        Code::PermissionDenied
    );
    assert_eq!(f.head().await, 4);
    assert_eq!(f.counts().await, counts);
    assert_eq!(
        f.ordinary(&api)
            .await
            .tasks
            .iter()
            .find(|t| t.id == f.task.to_string())
            .unwrap()
            .due_on
            .as_deref(),
        Some("2026-11-16")
    );
    f.db.cleanup().await;
}

#[tokio::test]
async fn legacy_rollback_restores_seed_and_modified_checkpoint_without_inventing_facts() {
    let Some(f) = LegacyFixture::before_upgrade().await else {
        return;
    };
    let api = f.upgrade().await;
    for (head, target, due, expected_events) in [(4, 2, "2026-11-14", 0), (5, 3, "2026-11-16", 1)] {
        let committed = api
            .api
            .execute_plan_depth_command(request(f.rollback(head, target), AUTH))
            .await
            .unwrap()
            .into_inner()
            .snapshot
            .unwrap();
        assert_eq!(committed.project.unwrap().revision, head + 1);
        assert_eq!(committed.reschedules.len(), expected_events);
        assert_eq!(committed.history[0].restored_from_revision, Some(target));
        for t in f.ordinary(&api).await.tasks {
            assert_eq!(t.tags, vec!["ordinary-tag"]);
            if t.id == f.task.to_string() {
                assert_eq!(t.due_on.as_deref(), Some(due));
                assert!(t.version >= head - 1);
            } else {
                assert!(t.starts_on.is_none() && t.due_on.is_none());
                assert_eq!(
                    committed
                        .tasks
                        .iter()
                        .find(|x| x.id == t.id)
                        .unwrap()
                        .completed_at,
                    None
                );
            }
        }
    }
    f.db.cleanup().await;
}

#[tokio::test]
async fn legacy_rollback_does_not_guess_when_pre_cutover_baseline_cannot_be_proven() {
    let Some(f) = LegacyFixture::before_upgrade().await else {
        return;
    };
    sqlx::query("UPDATE kshift.task SET tags = ARRAY['not in legacy payload'], updated_at = now() WHERE id = $1")
        .bind(f.task).execute(&f.db.pool).await.unwrap();
    let api = f.upgrade().await;
    let counts = f.counts().await;
    let status = api
        .api
        .execute_plan_depth_command(request(f.rollback(4, 2), AUTH))
        .await
        .unwrap_err();
    assert_eq!(status.code(), Code::FailedPrecondition);
    assert!(status.message().contains("历史任务数据"));
    assert_eq!(f.head().await, 4);
    assert_eq!(f.counts().await, counts);
    f.db.cleanup().await;
}

#[tokio::test]
async fn legacy_watch_gap_forces_reset_even_for_old_head_then_continues_from_new_snapshot() {
    use v1::watch_project_changes_response::Payload;
    let Some(f) = LegacyFixture::before_upgrade().await else {
        return;
    };
    let api = f.upgrade().await;
    for since in [1, 2, 3] {
        let mut stream = api
            .api
            .watch_project_changes(request(
                v1::WatchProjectChangesRequest {
                    project_id: f.project.to_string(),
                    since_revision: since,
                },
                AUTH,
            ))
            .await
            .unwrap()
            .into_inner();
        let item = tokio::time::timeout(Duration::from_secs(2), stream.next())
            .await
            .unwrap()
            .unwrap()
            .unwrap();
        let Some(Payload::ResetRequired(reset)) = item.payload else {
            panic!("tail gap returned {item:?}")
        };
        assert_eq!(reset.current_revision, 4);
        assert_eq!(reset.minimum_retained_revision, 4);
        assert!(stream.next().await.is_none());
    }
    let snapshot = f.ordinary(&api).await;
    let rev = snapshot.project.unwrap().revision;
    assert_eq!(rev, 4);
    let task = snapshot
        .tasks
        .iter()
        .find(|t| t.id == f.task.to_string())
        .unwrap();
    assert_eq!(task.starts_on.as_deref(), Some("2026-11-14"));
    assert_eq!(task.version, 2);
    api.api
        .execute_command(request(
            update_task_title(f.project, Uuid::new_v4(), f.task, "After cutover", 4, 2),
            AUTH,
        ))
        .await
        .unwrap();
    let mut stream = api
        .api
        .watch_project_changes(request(
            v1::WatchProjectChangesRequest {
                project_id: f.project.to_string(),
                since_revision: rev,
            },
            AUTH,
        ))
        .await
        .unwrap()
        .into_inner();
    let item = tokio::time::timeout(Duration::from_secs(2), stream.next())
        .await
        .unwrap()
        .unwrap()
        .unwrap();
    let Some(Payload::Event(event)) = item.payload else {
        panic!("unexpected watch result: {item:?}")
    };
    assert_eq!(event.revision, 5);
    assert_eq!(event.changes.len(), 1);
    drop(stream);
    f.db.cleanup().await;
}

#[tokio::test]
async fn short_outbox_page_behind_project_head_is_a_reset_without_cutover_marker() {
    use v1::watch_project_changes_response::Payload;
    let Some(f) = LegacyFixture::before_upgrade().await else {
        return;
    };
    let api = f.upgrade().await;
    // Exercise the general missing-tail detector independently of the
    // migration's durable reset boundary.
    sqlx::query(
        "UPDATE kshift.project SET current_revision = 3, legacy_watch_floor = NULL WHERE id = $1",
    )
    .bind(f.project)
    .execute(&f.db.pool)
    .await
    .unwrap();
    let mut stream = api
        .api
        .watch_project_changes(request(
            v1::WatchProjectChangesRequest {
                project_id: f.project.to_string(),
                since_revision: 1,
            },
            AUTH,
        ))
        .await
        .unwrap()
        .into_inner();
    let item = tokio::time::timeout(Duration::from_secs(2), stream.next())
        .await
        .unwrap()
        .unwrap()
        .unwrap();
    let Some(Payload::ResetRequired(reset)) = item.payload else {
        panic!("missing tail returned {item:?}")
    };
    assert_eq!(reset.current_revision, 3);
    assert!(stream.next().await.is_none());
    f.db.cleanup().await;
}
