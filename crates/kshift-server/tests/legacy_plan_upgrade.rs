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
        for (id, status, title, priority, priority_db) in [
            (
                fixture.task,
                TaskStatus::Todo,
                "Rescheduled task",
                TaskPriority::Medium,
                3_i16,
            ),
            (
                fixture.done,
                TaskStatus::Done,
                "Done before cutover",
                TaskPriority::None,
                1_i16,
            ),
        ] {
            let starts_on = (status == TaskStatus::Todo).then(|| date("2026-11-12"));
            let due_on = (status == TaskStatus::Todo).then(|| date("2026-11-14"));
            let planned_on = date("2026-11-13");
            let state = if status == TaskStatus::Todo {
                "todo"
            } else {
                "done"
            };
            sqlx::query("INSERT INTO kshift.task (id,project_id,title,status,priority,planned_on,starts_on,due_on,tags,created_by,updated_by,created_at,updated_at) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,ARRAY['ordinary-tag'],$9,$9,$10,$10)")
                .bind(id).bind(fixture.project).bind(title).bind(state).bind(priority_db).bind(planned_on).bind(starts_on).bind(due_on).bind(fixture.admin).bind(now).execute(pool).await.unwrap();
            ordinary.push(Task {
                id,
                project_id: fixture.project,
                title: title.into(),
                description_markdown: String::new(),
                status,
                priority,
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
                time_block: None,
                reminder_minutes_before: None,
                repeat_rule: None,
                travel_minutes_before: None,
            });
        }
        let project = Project {
            id: fixture.project,
            name: "Legacy Plan".into(),
            time_zone: "UTC".into(),
            current_revision: 2,
            workspace_id: None,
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
        let baseline_audit = Uuid::new_v4();
        sqlx::query("INSERT INTO kshift.audit_log (id,project_id,actor_id,client_id,command_id,command_name,entity_type,entity_id,occurred_at) SELECT $1,$2,$3,$4,command_id,'create_task','task',$5,$6 FROM kshift.change_event WHERE project_id = $2 AND revision = 2")
            .bind(baseline_audit).bind(fixture.project).bind(fixture.admin).bind(Uuid::new_v4()).bind(fixture.task).bind(now).execute(pool).await.unwrap();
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
                    priority: if task.priority == TaskPriority::None {
                        kshift_core::TaskPriority::Low
                    } else {
                        kshift_core::TaskPriority::Medium
                    },
                    assignee_id: None,
                    assignee_ids: Vec::new(),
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
            history: vec![kshift_core::PlanHistoryEntry {
                id: baseline_audit.to_string(),
                revision: 2,
                actor_id: fixture.admin.to_string(),
                action: "create_task".into(),
                summary: "Baseline task audit seen by the initializer".into(),
                occurred_at: now.to_rfc3339(),
                restored_from_revision: None,
                content_sha256: "0".repeat(64),
            }],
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
        assert_eq!(
            result.migration_count,
            migration::MIGRATOR.iter().count() as i64
        );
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
                assert_eq!(t.priority, v1::TaskPriority::None as i32);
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
    // Use the actual Rust TLS client and its watch loop for reset, rebuild,
    // and application of the next event; a wire-only assertion can miss a
    // stale cache or dropped fields.
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let server_stop = tokio_util::sync::CancellationToken::new();
    let serve_until = server_stop.clone();
    let identity = tonic::transport::Identity::from_pem(
        include_bytes!("../../../fixtures/tls/server.pem"),
        include_bytes!("../../../fixtures/tls/server-key.pem"),
    );
    let service = contract::KshiftServiceServer::new(api.api.clone());
    let server = tokio::spawn(async move {
        tonic::transport::Server::builder()
            .tls_config(tonic::transport::ServerTlsConfig::new().identity(identity))
            .unwrap()
            .add_service(service)
            .serve_with_incoming_shutdown(
                tokio_stream::wrappers::TcpListenerStream::new(listener),
                serve_until.cancelled(),
            )
            .await
            .unwrap();
    });
    let client = std::sync::Arc::new(
        kshift_client::KshiftClient::new(
            kshift_client::ClientConfig::new(
                format!("https://localhost:{}", addr.port()),
                include_bytes!("../../../fixtures/tls/ca.pem").to_vec(),
                Some("localhost".into()),
                Duration::from_secs(5),
                kshift_client::MAX_RESPONSE_BYTES,
            )
            .unwrap(),
        )
        .unwrap(),
    );
    client
        .set_token(kshift_client::AuthToken::new(AUTH).unwrap())
        .await;
    let (tx, mut rx) = tokio::sync::mpsc::channel(8);
    let cancel = tokio_util::sync::CancellationToken::new();
    let watcher = tokio::spawn({
        let client = client.clone();
        let project = f.project;
        let cancel = cancel.clone();
        async move { client.watch_project(project, Some(1), cancel, tx).await }
    });
    let reset = next_client_event(&mut rx).await;
    assert!(
        matches!(reset, kshift_client::ClientEvent::ResetRequired(notice) if notice.current_revision == 4)
    );
    let kshift_client::ClientEvent::Snapshot(snapshot) = next_client_event(&mut rx).await else {
        panic!("expected fresh snapshot")
    };
    assert_eq!(snapshot.project.current_revision, 4);
    let task = snapshot.tasks.iter().find(|t| t.id == f.task).unwrap();
    assert_eq!(task.starts_on, Some(date("2026-11-14")));
    assert_eq!(task.version, 2);
    api.api
        .execute_command(request(
            update_task_title(f.project, Uuid::new_v4(), f.task, "After cutover", 4, 2),
            AUTH,
        ))
        .await
        .unwrap();
    let kshift_client::ClientEvent::Change(event) = next_client_event(&mut rx).await else {
        panic!("expected r5 change")
    };
    assert_eq!(event.revision, 5);
    let cached = client.cached_snapshot(f.project).unwrap();
    let fresh = client.get_snapshot(f.project, None, &cancel).await.unwrap();
    // Audit is snapshot-only and generated_at is a read timestamp. Every
    // shared task and membership field, and the project revision, must match.
    assert_eq!(cached.tasks, fresh.tasks);
    assert_eq!(cached.members, fresh.members);
    assert_eq!(cached.project, fresh.project);
    cancel.cancel();
    watcher.await.unwrap();
    server_stop.cancel();
    server.await.unwrap();
    f.db.cleanup().await;
}

async fn next_client_event(
    rx: &mut tokio::sync::mpsc::Receiver<kshift_client::ClientEvent>,
) -> kshift_client::ClientEvent {
    tokio::time::timeout(Duration::from_secs(5), rx.recv())
        .await
        .unwrap()
        .unwrap()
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

#[tokio::test]
async fn legacy_same_revision_ordinary_commit_blocks_migration_before_overwriting_status() {
    // First exercise the durable ordinary outbox; then reproduce an expired
    // outbox with only the ordinary audit evidence remaining.
    for (retain_outbox, backdate_audit) in [(true, false), (false, false), (false, true)] {
        let Some(f) = LegacyFixture::before_upgrade().await else {
            return;
        };
        let pool = &f.db.pool;
        let ordinary_key = Uuid::new_v4();
        let occurred_at = if backdate_audit {
            // Sampled by the writer before the R3 seed read, but committed
            // after it. The expired ordinary outbox can't provide revision.
            sqlx::query_scalar::<_, chrono::DateTime<Utc>>("SELECT created_at - interval '1 second' FROM kshift.plan_state WHERE project_id = $1 AND revision = 2")
                .bind(f.project).fetch_one(pool).await.unwrap()
        } else {
            Utc::now()
        };
        let mut tx = pool.begin().await.unwrap();
        sqlx::query(
            "UPDATE kshift.task SET status = 'blocked', due_on = DATE '2026-11-15', version = 2, updated_at = $2 WHERE id = $1",
        )
        .bind(f.task)
        .bind(occurred_at)
        .execute(&mut *tx)
        .await
        .unwrap();
        if retain_outbox {
            let event = ChangeEvent {
                project_id: f.project,
                revision: 3,
                schema_version: SCHEMA_VERSION,
                command_id: ordinary_key,
                occurred_at,
                changes: vec![],
            };
            sqlx::query("INSERT INTO kshift.change_event(project_id,revision,schema_version,command_id,payload,created_at,expires_at) VALUES ($1,3,$2,$3,$4,$5,$5+interval '7 days')")
                .bind(f.project).bind(SCHEMA_VERSION as i32).bind(ordinary_key).bind(change_event_to_proto(&event).encode_to_vec()).bind(occurred_at).execute(&mut *tx).await.unwrap();
        } else {
            sqlx::query("INSERT INTO kshift.audit_log (id,project_id,actor_id,client_id,command_id,command_name,entity_type,entity_id,before_data,after_data,occurred_at) VALUES ($1,$2,$3,$4,$5,'update_task','task',$6,'{\"status\":\"todo\"}','{\"status\":\"blocked\"}',$7)")
                .bind(Uuid::new_v4()).bind(f.project).bind(f.admin).bind(Uuid::new_v4()).bind(ordinary_key).bind(f.task).bind(occurred_at).execute(&mut *tx).await.unwrap();
        }
        // The R3 r3 payload also exists but says Todo because it only moved
        // the dates and never observed the ordinary write.
        tx.commit().await.unwrap();
        let failure = migration::run(pool).await.unwrap_err();
        assert!(
            format!("{failure:#}").contains("Ordinary and legacy R3 writes overlap"),
            "{failure:#}"
        );
        assert_eq!(f.head().await, 3);
        let (status, version, due): (String, i64, NaiveDate) =
            sqlx::query_as("SELECT status,version,due_on FROM kshift.task WHERE id = $1")
                .bind(f.task)
                .fetch_one(pool)
                .await
                .unwrap();
        assert_eq!(
            (status.as_str(), version, due),
            ("blocked", 2, date("2026-11-15"))
        );
        let applied = sqlx::query_scalar::<_, bool>(
            "SELECT EXISTS(SELECT FROM _sqlx_migrations WHERE version=5 AND success)",
        )
        .fetch_one(pool)
        .await
        .unwrap();
        assert!(!applied);
        f.db.cleanup().await;
    }
}

#[tokio::test]
async fn upgrade_from_0009_installs_inactive_s3_without_rewriting_legacy_projects() {
    let Some(db) = TestDatabase::create_unmigrated(4).await else {
        return;
    };
    let through_0009 = sqlx::migrate::Migrator {
        migrations: Cow::Owned(
            migration::MIGRATOR
                .iter()
                .filter(|m| m.version <= 9)
                .cloned()
                .collect(),
        ),
        ..sqlx::migrate::Migrator::DEFAULT
    };
    through_0009.run(&db.pool).await.unwrap();
    let version = || async {
        sqlx::query_scalar::<_, i64>("SELECT max(version) FROM _sqlx_migrations WHERE success")
            .fetch_one(&db.pool)
            .await
            .unwrap()
    };
    assert_eq!(version().await, 9);
    assert!(!sqlx::query_scalar::<_, bool>(
        "SELECT to_regclass('kshift.workflow_s3_policy') IS NOT NULL"
    )
    .fetch_one(&db.pool)
    .await
    .unwrap());
    let actor = Uuid::new_v4();
    let project = Uuid::new_v4();
    db.seed_user(actor, "Legacy administrator", true).await;
    sqlx::query("INSERT INTO kshift.project(id,name,time_zone,current_revision,created_by,created_at,updated_at) VALUES($1,'Before S3','UTC',5,$2,now(),now())")
        .bind(project).bind(actor).execute(&db.pool).await.unwrap();
    let read = || async {
        sqlx::query_scalar::<_, serde_json::Value>(
            "SELECT to_jsonb(p) FROM kshift.project p WHERE id=$1",
        )
        .bind(project)
        .fetch_one(&db.pool)
        .await
        .unwrap()
    };
    let before = read().await;
    migration::run(&db.pool).await.unwrap();
    let after = read().await;
    assert!(after
        .get("workspace_id")
        .and_then(serde_json::Value::as_str)
        .is_some());
    let mut after_without_workspace = after;
    after_without_workspace
        .as_object_mut()
        .expect("project json is an object")
        .remove("workspace_id");
    assert_eq!(after_without_workspace, before);
    assert!(version().await >= 11);
    assert!(sqlx::query_scalar::<_, bool>(
        "SELECT EXISTS(SELECT 1 FROM _sqlx_migrations WHERE version=10 AND success)"
    )
    .fetch_one(&db.pool)
    .await
    .unwrap());
    let after = read().await;
    assert!(after
        .get("workspace_id")
        .and_then(serde_json::Value::as_str)
        .is_some());
    let mut after_without_workspace = after;
    after_without_workspace
        .as_object_mut()
        .expect("project json is an object")
        .remove("workspace_id");
    assert_eq!(after_without_workspace, before);
    let counts: (i64,i64,i64,i64) = sqlx::query_as("SELECT (SELECT count(*) FROM kshift.workflow_s3_policy),(SELECT count(*) FROM kshift.workflow_s3_credential),(SELECT count(*) FROM kshift.workflow_s3_challenge),(SELECT count(*) FROM kshift.workflow_s3_ticket_key WHERE octet_length(key_bytes)=32)")
        .fetch_one(&db.pool).await.unwrap();
    assert_eq!(counts, (0, 0, 0, 1));
    assert!(sqlx::query_scalar::<_, bool>(
        "SELECT to_regclass('kshift.workflow_automation_policy') IS NOT NULL",
    )
    .fetch_one(&db.pool)
    .await
    .unwrap());
    assert_eq!(
        sqlx::query_scalar::<_, i64>("SELECT count(*) FROM kshift.workflow_automation_policy",)
            .fetch_one(&db.pool)
            .await
            .unwrap(),
        0
    );
    db.cleanup().await;
}
