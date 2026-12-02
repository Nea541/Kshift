mod common;

use std::collections::HashMap;

use chrono::NaiveDate;
use common::{create_project, create_task, created_task, request, TestApi, TestDatabase};
use kshift_core::TaskStatus;
use kshift_server::core_api::{
    CoreApi, ExecutionContext, PlanLinkedExecuteRequest, PlanLinkedPreviewRequest,
    PlanPredictionsRequest, PlanReportRequest, PlanRollbackRequest, PlanTaskRescheduleRequest,
    PlanTaskStatusRequest,
};
use uuid::Uuid;

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn shell_neutral_core_exposes_the_complete_plan_authority() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Core Plan Admin", true).await;
    let api = TestApi::create(
        db.pool.clone(),
        HashMap::from([(admin_id, "core-plan-token".to_owned())]),
    );
    let project_id = Uuid::new_v4();
    contract::KshiftService::execute_command(
        &api.api,
        request(
            create_project(project_id, Uuid::new_v4(), "Core Plan"),
            api.token(admin_id),
        ),
    )
    .await
    .expect("project");
    let mut create = create_task(
        project_id,
        Uuid::new_v4(),
        Uuid::new_v4(),
        "Core Plan Task",
        "Shell-neutral plan authority",
        1,
    );
    let Some(contract::v1::command_envelope::Command::CreateTask(command)) = create
        .command
        .as_mut()
        .and_then(|value| value.command.as_mut())
    else {
        panic!("expected create task")
    };
    let draft = command.draft.as_mut().expect("draft");
    draft.priority = contract::v1::TaskPriority::None as i32;
    draft.assignee_ids = vec![admin_id.to_string()];
    let task = created_task(
        contract::KshiftService::execute_command(&api.api, request(create, api.token(admin_id)))
            .await
            .expect("task")
            .into_inner(),
    );
    let task_id = Uuid::parse_str(&task.id).expect("task UUID");
    let context = ExecutionContext::new(admin_id, true, Uuid::new_v4());

    let snapshot = CoreApi::plan_snapshot(&api.api, &context, project_id)
        .await
        .expect("core snapshot");
    assert_eq!(snapshot.snapshot.project.revision, 2);
    assert_eq!(
        snapshot.snapshot.tasks[0].assignee_ids,
        vec![admin_id.to_string()]
    );
    assert_eq!(
        snapshot.snapshot.tasks[0].priority,
        kshift_core::TaskPriority::None
    );

    let report = CoreApi::plan_report(
        &api.api,
        &context,
        PlanReportRequest {
            project_id,
            range: kshift_core::ReportRange {
                starts_on: NaiveDate::from_ymd_opt(2026, 11, 1).unwrap(),
                ends_on: NaiveDate::from_ymd_opt(2026, 11, 30).unwrap(),
            },
            today: NaiveDate::from_ymd_opt(2026, 11, 14).unwrap(),
        },
    )
    .await
    .expect("core report");
    assert_eq!(report.source_revision, 2);
    assert_eq!(report.tasks.len(), 1);

    let rescheduled = CoreApi::plan_task_reschedule(
        &api.api,
        &context,
        PlanTaskRescheduleRequest {
            client_id: Uuid::new_v4(),
            request_id: Uuid::new_v4(),
            project_id,
            expected_revision: 2,
            task_id,
            expected_version: 1,
            starts_on: NaiveDate::from_ymd_opt(2026, 11, 13).unwrap(),
            due_on: NaiveDate::from_ymd_opt(2026, 11, 15).unwrap(),
            reason: "core reschedule".to_owned(),
        },
    )
    .await
    .expect("core reschedule");
    assert_eq!(rescheduled.snapshot.project.revision, 3);
    assert_eq!(rescheduled.snapshot.tasks[0].version, 2);
    assert_eq!(rescheduled.snapshot.reschedules.len(), 1);

    let status = CoreApi::plan_task_set_status(
        &api.api,
        &context,
        PlanTaskStatusRequest {
            client_id: Uuid::new_v4(),
            request_id: Uuid::new_v4(),
            project_id,
            expected_revision: 3,
            task_id,
            expected_version: 2,
            status: TaskStatus::Done,
        },
    )
    .await
    .expect("core status");
    assert_eq!(status.snapshot.project.revision, 4);
    assert_eq!(status.snapshot.tasks[0].status, TaskStatus::Done);

    let rolled_back = CoreApi::plan_rollback(
        &api.api,
        &context,
        PlanRollbackRequest {
            client_id: Uuid::new_v4(),
            request_id: Uuid::new_v4(),
            project_id,
            expected_revision: 4,
            target_revision: 3,
            reason: "core rollback".to_owned(),
        },
    )
    .await
    .expect("core rollback");
    assert_eq!(rolled_back.snapshot.project.revision, 5);
    assert_eq!(rolled_back.snapshot.tasks[0].status, TaskStatus::Todo);

    let preview = CoreApi::plan_preview_linked_reschedule(
        &api.api,
        &context,
        PlanLinkedPreviewRequest {
            project_id,
            root_task_id: task_id,
            expected_revision: 5,
            starts_on: NaiveDate::from_ymd_opt(2026, 11, 14).unwrap(),
            due_on: NaiveDate::from_ymd_opt(2026, 11, 16).unwrap(),
        },
    )
    .await
    .expect("core linked preview");
    assert_eq!(preview.changes.len(), 1);
    assert_eq!(preview.confirmation_token.len(), 64);

    let linked = CoreApi::plan_execute_linked_reschedule(
        &api.api,
        &context,
        PlanLinkedExecuteRequest {
            client_id: Uuid::new_v4(),
            command_id: Uuid::new_v4(),
            preview,
            reason: "core linked execute".to_owned(),
        },
    )
    .await
    .expect("core linked execute");
    assert_eq!(linked.committed_revision, 6);
    assert_eq!(linked.changes[0].new_starts_on.to_string(), "2026-11-14");

    let predictions = CoreApi::plan_predictions(
        &api.api,
        &context,
        PlanPredictionsRequest {
            project_id,
            expected_revision: 6,
            task_ids: vec![task_id],
        },
    )
    .await
    .expect("core predictions");
    assert_eq!(predictions.source_revision, 6);
    assert_eq!(predictions.predictions.len(), 1);

    db.cleanup().await;
}
