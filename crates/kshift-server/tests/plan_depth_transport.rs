mod common;

use std::collections::HashMap;

use common::{create_project, create_task, created_task, request, TestApi, TestDatabase};
use contract::{v1, KshiftService};
use uuid::Uuid;

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn plan_depth_transport_reads_writes_and_reports_the_same_revision() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Plan Admin", true).await;
    let api = TestApi::create(
        db.pool.clone(),
        HashMap::from([(admin_id, "plan-admin-token".to_owned())]),
    );
    let project_id = Uuid::new_v4();

    api.api
        .execute_command(request(
            create_project(project_id, Uuid::new_v4(), "Plan Project"),
            api.token(admin_id),
        ))
        .await
        .expect("project should be created");
    let task = created_task(
        api.api
            .execute_command(request(
                create_task(
                    project_id,
                    Uuid::new_v4(),
                    Uuid::new_v4(),
                    "Plan Task",
                    "R3 transport",
                    1,
                ),
                api.token(admin_id),
            ))
            .await
            .expect("task should be created")
            .into_inner(),
    );
    let task_id = Uuid::parse_str(&task.id).expect("task id should be a UUID");

    let snapshot = api
        .api
        .get_plan_depth_snapshot(request(
            v1::GetPlanDepthSnapshotRequest {
                project_id: project_id.to_string(),
            },
            api.token(admin_id),
        ))
        .await
        .expect("plan depth snapshot should load")
        .into_inner();
    assert_eq!(snapshot.actor_role, v1::PlanActorRole::Admin as i32);
    let snapshot = snapshot.snapshot.expect("snapshot should be present");
    assert_eq!(snapshot.project.as_ref().expect("project").revision, 2);
    assert_eq!(snapshot.tasks.len(), 1);

    let rescheduled = api
        .api
        .execute_plan_depth_command(request(
            v1::ExecutePlanDepthCommandRequest {
                client_id: String::new(),
                request_id: Uuid::new_v4().to_string(),
                project_id: project_id.to_string(),
                expected_revision: 2,
                command: Some(v1::PlanCommand {
                    command: Some(v1::plan_command::Command::RescheduleTask(
                        v1::ReschedulePlanTaskCommand {
                            task_id: task_id.to_string(),
                            expected_version: 1,
                            starts_on: "2026-11-13".to_owned(),
                            due_on: "2026-11-15".to_owned(),
                            reason: "等待依赖任务".to_owned(),
                        },
                    )),
                }),
            },
            api.token(admin_id),
        ))
        .await
        .expect("plan depth reschedule should commit")
        .into_inner()
        .snapshot
        .expect("rescheduled snapshot should be present");
    assert_eq!(rescheduled.project.as_ref().expect("project").revision, 3);
    assert_eq!(rescheduled.tasks[0].version, 2);
    assert_eq!(rescheduled.reschedules.len(), 1);
    assert_eq!(rescheduled.reschedules[0].delay_days, 2);
    assert_eq!(rescheduled.reschedules[0].reason, "等待依赖任务");

    let command = v1::ExecutePlanDepthCommandRequest {
        client_id: String::new(),
        request_id: Uuid::new_v4().to_string(),
        project_id: project_id.to_string(),
        expected_revision: 3,
        command: Some(v1::PlanCommand {
            command: Some(v1::plan_command::Command::SetTaskStatus(
                v1::SetPlanTaskStatusCommand {
                    task_id: task_id.to_string(),
                    status: v1::TaskStatus::Done as i32,
                    expected_version: 2,
                },
            )),
        }),
    };
    let updated = api
        .api
        .execute_plan_depth_command(request(command.clone(), api.token(admin_id)))
        .await
        .expect("plan depth command should commit")
        .into_inner();
    let updated = updated
        .snapshot
        .expect("updated snapshot should be present");
    assert_eq!(updated.project.as_ref().expect("project").revision, 4);
    assert_eq!(updated.tasks[0].status, v1::TaskStatus::Done as i32);
    assert_eq!(updated.tasks[0].version, 3);

    let retried = api
        .api
        .execute_plan_depth_command(request(command, api.token(admin_id)))
        .await
        .expect("plan depth retry should replay")
        .into_inner();
    let retried = retried
        .snapshot
        .expect("retried snapshot should be present");
    assert_eq!(retried.project.as_ref().expect("project").revision, 4);
    assert_eq!(retried.tasks[0].version, 3);

    let report = api
        .api
        .get_plan_depth_report(request(
            v1::GetPlanDepthReportRequest {
                project_id: project_id.to_string(),
                starts_on: "2026-11-01".to_owned(),
                ends_on: "2026-11-30".to_owned(),
                today: "2026-11-14".to_owned(),
            },
            api.token(admin_id),
        ))
        .await
        .expect("R3 report should load")
        .into_inner()
        .report
        .expect("report should be present");
    assert_eq!(report.source_revision, 4);
    assert_eq!(report.tasks.len(), 1);
    assert_eq!(report.tasks[0].status, v1::TaskStatus::Done as i32);

    db.cleanup().await;
}

use common::{add_member, update_task_title};
use futures_util::StreamExt;
use tonic::Code;

struct LinkedFixture {
    db: TestDatabase,
    api: TestApi,
    admin: Uuid,
    editor: Uuid,
    project: Uuid,
    root: Uuid,
    child: Uuid,
}

impl LinkedFixture {
    async fn create() -> Option<Self> {
        let db = TestDatabase::create().await?;
        let admin = Uuid::new_v4();
        let editor = Uuid::new_v4();
        db.seed_user(admin, "Plan Admin", true).await;
        db.seed_user(editor, "Plan Editor", false).await;
        let api = TestApi::create(
            db.pool.clone(),
            HashMap::from([
                (admin, "plan-admin-token".into()),
                (editor, "plan-editor-token".into()),
            ]),
        );
        let project = Uuid::new_v4();
        api.api
            .execute_command(request(
                create_project(project, Uuid::new_v4(), "Linked project"),
                api.token(admin),
            ))
            .await
            .unwrap();
        api.api
            .execute_command(request(
                add_member(project, Uuid::new_v4(), editor, v1::ProjectRole::Editor, 1),
                api.token(admin),
            ))
            .await
            .unwrap();
        let mut fixture = Self {
            db,
            api,
            admin,
            editor,
            project,
            root: Uuid::nil(),
            child: Uuid::nil(),
        };
        fixture.root = fixture.create_task(2, None, None, "Root", true).await;
        fixture.child = fixture
            .create_task(3, Some(fixture.root), Some(fixture.root), "Child", true)
            .await;
        Some(fixture)
    }

    async fn create_task(
        &self,
        revision: u64,
        parent: Option<Uuid>,
        predecessor: Option<Uuid>,
        title: &str,
        explicit: bool,
    ) -> Uuid {
        let mut wire = create_task(
            self.project,
            Uuid::new_v4(),
            Uuid::new_v4(),
            title,
            "",
            revision,
        );
        let Some(v1::command_envelope::Command::CreateTask(command)) =
            wire.command.as_mut().unwrap().command.as_mut()
        else {
            unreachable!()
        };
        let draft = command.draft.as_mut().unwrap();
        draft.parent_task_id = parent.map(|id| id.to_string());
        draft.dependency_task_ids = predecessor.into_iter().map(|id| id.to_string()).collect();
        if explicit {
            draft.starts_on = Some("2026-11-12".into());
            draft.due_on = Some("2026-11-14".into());
        }
        let result = self
            .api
            .api
            .execute_command(request(wire, self.api.token(self.admin)))
            .await
            .unwrap()
            .into_inner();
        created_task(result).id.parse().unwrap()
    }

    async fn preview_as(&self, actor: Uuid, revision: u64) -> v1::LinkedReschedulePreview {
        self.api
            .api
            .preview_linked_reschedule(request(
                v1::PreviewLinkedRescheduleRequest {
                    project_id: self.project.to_string(),
                    root_task_id: self.root.to_string(),
                    expected_revision: revision,
                    starts_on: "2026-11-14".into(),
                    due_on: "2026-11-16".into(),
                },
                self.api.token(actor),
            ))
            .await
            .unwrap()
            .into_inner()
            .preview
            .unwrap()
    }

    fn linked(
        &self,
        preview: v1::LinkedReschedulePreview,
        id: Uuid,
    ) -> v1::ExecuteLinkedRescheduleRequest {
        v1::ExecuteLinkedRescheduleRequest {
            client_id: Uuid::new_v4().to_string(),
            command_id: id.to_string(),
            preview: Some(preview),
            reason: "Linked integration test".into(),
        }
    }

    async fn commit(
        &self,
        actor: Uuid,
        command: v1::ExecuteLinkedRescheduleRequest,
    ) -> Result<v1::ExecuteLinkedRescheduleResponse, Box<tonic::Status>> {
        self.api
            .api
            .execute_linked_reschedule(request(command, self.api.token(actor)))
            .await
            .map(tonic::Response::into_inner)
            .map_err(Box::new)
    }

    async fn parity(&self, revision: u64) -> v1::PlanDepthSnapshot {
        let plain = self
            .api
            .api
            .get_project_snapshot(request(
                v1::GetProjectSnapshotRequest {
                    project_id: self.project.to_string(),
                },
                self.api.token(self.admin),
            ))
            .await
            .unwrap()
            .into_inner();
        let plan = self
            .api
            .api
            .get_plan_depth_snapshot(request(
                v1::GetPlanDepthSnapshotRequest {
                    project_id: self.project.to_string(),
                },
                self.api.token(self.admin),
            ))
            .await
            .unwrap()
            .into_inner()
            .snapshot
            .unwrap();
        assert_eq!(plain.project.unwrap().revision, revision);
        assert_eq!(plan.project.as_ref().unwrap().revision, revision);
        assert_eq!(plain.tasks.len(), plan.tasks.len());
        for task in plain.tasks {
            let projected = plan
                .tasks
                .iter()
                .find(|projected| projected.id == task.id)
                .unwrap();
            assert_eq!(projected.version, task.version);
            assert_eq!(projected.status, task.status);
            assert_eq!(projected.starts_on_is_fallback, task.starts_on.is_none());
            assert_eq!(projected.due_on_is_fallback, task.due_on.is_none());
            assert_eq!(
                projected.starts_on,
                task.starts_on.unwrap_or_else(|| task.planned_on.clone())
            );
            assert_eq!(projected.due_on, task.due_on.unwrap_or(task.planned_on));
            assert_eq!(projected.title, task.title);
        }
        plan
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn linked_replay_after_lost_response_restart_and_new_revision_reauthenticates() {
    let Some(f) = LinkedFixture::create().await else {
        return;
    };
    let preview = f.preview_as(f.editor, 4).await;
    assert_eq!(preview.changes.len(), 2);
    assert!(f.parity(4).await.reschedules.is_empty());
    let key = Uuid::new_v4();
    let command = f.linked(preview, key);
    let no_preview_process = TestApi::create(
        f.db.pool.clone(),
        HashMap::from([(f.editor, "plan-editor-token".into())]),
    );
    assert_eq!(
        no_preview_process
            .api
            .execute_linked_reschedule(request(command.clone(), no_preview_process.token(f.editor)))
            .await
            .unwrap_err()
            .code(),
        Code::Aborted
    );
    assert!(f.parity(4).await.reschedules.is_empty());
    let first = f.commit(f.editor, command.clone()).await.unwrap();
    // Drop the response before a caller can consume it; only the database is carried across restart.
    drop(first);
    let ordinary = update_task_title(
        f.project,
        Uuid::new_v4(),
        f.root,
        "Ordinary title after linked",
        5,
        2,
    );
    f.api
        .api
        .execute_command(request(ordinary, f.api.token(f.admin)))
        .await
        .unwrap();
    let restarted = TestApi::create(
        f.db.pool.clone(),
        HashMap::from([
            (f.admin, "plan-admin-token".into()),
            (f.editor, "plan-editor-token".into()),
        ]),
    );
    let replay = restarted
        .api
        .execute_linked_reschedule(request(command.clone(), restarted.token(f.editor)))
        .await
        .unwrap()
        .into_inner();
    assert_eq!(replay.committed_revision, 5);
    assert_eq!(replay.changes, command.preview.as_ref().unwrap().changes);
    let plan = f.parity(6).await;
    assert_eq!(plan.reschedules.len(), 2);
    assert!(plan
        .reschedules
        .iter()
        .all(|event| event.revision == 5 && event.actor_id == f.editor.to_string()));
    let same_preview_new_key = f.linked(command.preview.clone().unwrap(), Uuid::new_v4());
    assert_eq!(
        f.commit(f.editor, same_preview_new_key)
            .await
            .unwrap_err()
            .code(),
        Code::Aborted
    );
    let counts = sqlx::query_as::<_, (i64, i64, i64)>("SELECT (SELECT count(*) FROM kshift.audit_log WHERE command_id = $1), (SELECT count(*) FROM kshift.change_event WHERE command_id = $1), (SELECT count(*) FROM kshift.command_result WHERE command_id = $1)").bind(key).fetch_one(&f.db.pool).await.unwrap();
    assert_eq!(counts, (2, 1, 1));
    let mut wrong = command.clone();
    wrong.reason.push('!');
    assert_eq!(
        f.commit(f.editor, wrong).await.unwrap_err().code(),
        Code::AlreadyExists
    );
    assert_eq!(
        f.commit(f.admin, command.clone()).await.unwrap_err().code(),
        Code::AlreadyExists
    );
    let other_project = Uuid::new_v4();
    f.api
        .api
        .execute_command(request(
            create_project(other_project, Uuid::new_v4(), "Other"),
            f.api.token(f.admin),
        ))
        .await
        .unwrap();
    f.api
        .api
        .execute_command(request(
            add_member(
                other_project,
                Uuid::new_v4(),
                f.editor,
                v1::ProjectRole::Editor,
                1,
            ),
            f.api.token(f.admin),
        ))
        .await
        .unwrap();
    let mut wrong = command.clone();
    wrong.preview.as_mut().unwrap().project_id = other_project.to_string();
    assert_eq!(
        f.commit(f.editor, wrong).await.unwrap_err().code(),
        Code::AlreadyExists
    );
    f.api
        .api
        .execute_command(request(
            add_member(
                f.project,
                Uuid::new_v4(),
                f.editor,
                v1::ProjectRole::Viewer,
                6,
            ),
            f.api.token(f.admin),
        ))
        .await
        .unwrap();
    assert_eq!(
        f.commit(f.editor, command).await.unwrap_err().code(),
        Code::PermissionDenied
    );
    let mut watch = f
        .api
        .api
        .watch_project_changes(request(
            v1::WatchProjectChangesRequest {
                project_id: f.project.to_string(),
                since_revision: 4,
            },
            f.api.token(f.admin),
        ))
        .await
        .unwrap()
        .into_inner();
    for expected in [5, 6, 7] {
        let item = tokio::time::timeout(std::time::Duration::from_secs(3), watch.next())
            .await
            .unwrap()
            .unwrap()
            .unwrap();
        let Some(v1::watch_project_changes_response::Payload::Event(event)) = item.payload else {
            panic!("unexpected watch item: {item:?}")
        };
        assert_eq!(event.revision, expected);
    }
    drop(watch);
    f.db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn linked_outbox_failed_commit_and_concurrent_ordinary_write_never_split_state() {
    let Some(f) = LinkedFixture::create().await else {
        return;
    };
    let preview = f.preview_as(f.admin, 4).await;
    let key = Uuid::new_v4();
    let command = f.linked(preview, key);
    // Fail the last SQL insertion, after writing both tasks, the outbox, audit and retained state.
    sqlx::query(&format!("ALTER TABLE kshift.command_result ADD CONSTRAINT reject_fixture_result CHECK (command_id <> '{key}')")).execute(&f.db.pool).await.unwrap();
    assert_eq!(
        f.commit(f.admin, command.clone()).await.unwrap_err().code(),
        Code::Internal
    );
    let plan = f.parity(4).await;
    assert!(plan.reschedules.is_empty());
    assert!(plan.tasks.iter().all(|task| task.version == 1));
    let counts = sqlx::query_as::<_, (i64, i64, i64, i64)>("SELECT (SELECT count(*) FROM kshift.audit_log WHERE command_id = $1), (SELECT count(*) FROM kshift.change_event WHERE command_id = $1), (SELECT count(*) FROM kshift.command_result WHERE command_id = $1), (SELECT count(*) FROM kshift.plan_state WHERE project_id = $2 AND revision = 5)").bind(key).bind(f.project).fetch_one(&f.db.pool).await.unwrap();
    assert_eq!(counts, (0, 0, 0, 0));
    sqlx::query("ALTER TABLE kshift.command_result DROP CONSTRAINT reject_fixture_result")
        .execute(&f.db.pool)
        .await
        .unwrap();
    let mut tampered = command.clone();
    tampered.preview.as_mut().unwrap().changes[0].expected_version += 10;
    assert_eq!(
        f.commit(f.admin, tampered).await.unwrap_err().code(),
        Code::Aborted
    );
    let ordinary = update_task_title(f.project, Uuid::new_v4(), f.root, "Concurrent title", 4, 1);
    let (linked, ordinary) = tokio::join!(
        f.commit(f.admin, command),
        f.api
            .api
            .execute_command(request(ordinary, f.api.token(f.admin)))
    );
    assert_ne!(linked.is_ok(), ordinary.is_ok());
    let plan = f.parity(5).await;
    if let Ok(committed) = linked {
        assert_eq!(committed.committed_revision, 5);
        assert_eq!(ordinary.unwrap_err().code(), Code::Aborted);
        assert_eq!(plan.reschedules.len(), 2);
        assert!(plan.tasks.iter().all(|task| task.version == 2));
    } else {
        assert_eq!(linked.unwrap_err().code(), Code::Aborted);
        assert!(plan.reschedules.is_empty());
        assert_eq!(
            plan.tasks
                .iter()
                .find(|task| task.id == f.child.to_string())
                .unwrap()
                .version,
            1
        );
    }
    f.db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn predictions_use_trusted_completion_and_never_write() {
    use v1::{plan_prediction::Outcome, unknown_plan_prediction::Reason};
    let Some(f) = LinkedFixture::create().await else {
        return;
    };
    let fallback = f
        .create_task(4, None, None, "Fallback-only task", false)
        .await;
    // Reproduce a pre-migration Done row (updated_at is not completion evidence).
    sqlx::query("UPDATE kshift.task SET status = 'done' WHERE id = $1")
        .bind(f.root)
        .execute(&f.db.pool)
        .await
        .unwrap();
    let predictions = |revision| {
        f.api.api.get_plan_predictions(request(
            v1::GetPlanPredictionsRequest {
                project_id: f.project.to_string(),
                expected_revision: revision,
                task_ids: vec![
                    f.root.to_string(),
                    f.child.to_string(),
                    fallback.to_string(),
                ],
            },
            f.api.token(f.editor),
        ))
    };
    let first = predictions(5).await.unwrap().into_inner();
    assert!(matches!(
        first.predictions[0].outcome,
        Some(Outcome::NotApplicable(_))
    ));
    assert!(
        matches!(&first.predictions[1].outcome, Some(Outcome::Unknown(value)) if value.reason == Reason::MissingCompletion as i32)
    );
    assert!(
        matches!(&first.predictions[2].outcome, Some(Outcome::Unknown(value)) if value.reason == Reason::InvalidPlanDates as i32)
    );
    assert_eq!(first, predictions(5).await.unwrap().into_inner());
    let status = |from_revision, from_version, status| v1::ExecutePlanDepthCommandRequest {
        client_id: Uuid::new_v4().to_string(),
        request_id: Uuid::new_v4().to_string(),
        project_id: f.project.to_string(),
        expected_revision: from_revision,
        command: Some(v1::PlanCommand {
            command: Some(v1::plan_command::Command::SetTaskStatus(
                v1::SetPlanTaskStatusCommand {
                    task_id: f.root.to_string(),
                    status: status as i32,
                    expected_version: from_version,
                },
            )),
        }),
    };
    for command in [
        status(5, 1, v1::TaskStatus::Todo),
        status(6, 2, v1::TaskStatus::Done),
    ] {
        f.api
            .api
            .execute_plan_depth_command(request(command, f.api.token(f.editor)))
            .await
            .unwrap();
    }
    let done_before = f
        .parity(7)
        .await
        .tasks
        .into_iter()
        .find(|task| task.id == f.root.to_string())
        .unwrap()
        .completed_at
        .unwrap();
    let ordinary = update_task_title(
        f.project,
        Uuid::new_v4(),
        f.root,
        "Changed after done",
        7,
        3,
    );
    f.api
        .api
        .execute_command(request(ordinary, f.api.token(f.admin)))
        .await
        .unwrap();
    let done_after = f
        .parity(8)
        .await
        .tasks
        .into_iter()
        .find(|task| task.id == f.root.to_string())
        .unwrap()
        .completed_at
        .unwrap();
    assert_eq!(done_before, done_after);
    let count = || {
        sqlx::query_as::<_, (i64, i64, i64)>("SELECT (SELECT count(*) FROM kshift.audit_log), (SELECT count(*) FROM kshift.change_event), (SELECT count(*) FROM kshift.command_result)").fetch_one(&f.db.pool)
    };
    let before = count().await.unwrap();
    let read = predictions(8).await.unwrap().into_inner();
    assert_eq!(read.source_revision, 8);
    assert!(
        matches!(&read.predictions[1].outcome, Some(Outcome::Calculated(value)) if value.predicted_delay_days > 0)
    );
    assert_eq!(count().await.unwrap(), before);
    f.parity(8).await;
    f.db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn rollback_restores_shared_facts_and_retains_the_committed_reschedule_checkpoint() {
    let Some(f) = LinkedFixture::create().await else {
        return;
    };
    let command = f.linked(f.preview_as(f.admin, 4).await, Uuid::new_v4());
    f.commit(f.admin, command).await.unwrap();
    let rolled_back = f
        .api
        .api
        .execute_plan_depth_command(request(
            v1::ExecutePlanDepthCommandRequest {
                request_id: Uuid::new_v4().to_string(),
                client_id: Uuid::new_v4().to_string(),
                project_id: f.project.to_string(),
                expected_revision: 5,
                command: Some(v1::PlanCommand {
                    command: Some(v1::plan_command::Command::Rollback(
                        v1::RollbackPlanCommand {
                            target_revision: 4,
                            reason: "Restore original dates".into(),
                        },
                    )),
                }),
            },
            f.api.token(f.admin),
        ))
        .await
        .unwrap()
        .into_inner()
        .snapshot
        .unwrap();
    assert_eq!(f.parity(6).await, rolled_back);
    assert!(rolled_back.reschedules.is_empty());
    assert!(rolled_back
        .tasks
        .iter()
        .all(|task| task.starts_on == "2026-11-12" && task.version == 3));
    assert_eq!(rolled_back.history[0].restored_from_revision, Some(4));
    let retained = sqlx::query_scalar::<_, i32>("SELECT jsonb_array_length(payload->'reschedules') FROM kshift.plan_state WHERE project_id = $1 AND revision = 5").bind(f.project).fetch_one(&f.db.pool).await.unwrap();
    assert_eq!(retained, 2);
    f.db.cleanup().await;
}
