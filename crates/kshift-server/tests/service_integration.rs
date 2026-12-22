use std::{
    collections::HashMap,
    io::Write,
    sync::{Arc, Mutex},
};

use chrono::{Duration, TimeZone, Utc};
use contract::{error_detail, v1, KshiftService};
use domain::SCHEMA_VERSION;
use futures_util::StreamExt;
use kshift_server::core_api::ExecutionContext;
use serde_json::json;
use tonic::Code;
use uuid::Uuid;

mod common;

use common::*;

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn project_isolation_and_member_access_are_enforced() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    let member_id = Uuid::new_v4();
    db.seed_user(admin_id, "Admin", true).await;
    db.seed_user(member_id, "Member", false).await;
    let tokens = HashMap::from([
        (admin_id, "admin-token".to_owned()),
        (member_id, "member-token".to_owned()),
    ]);
    let api = TestApi::create(db.pool.clone(), tokens);
    let project_id = Uuid::new_v4();

    api.api
        .execute_command(request(
            create_project(project_id, Uuid::new_v4(), "Private"),
            api.token(admin_id),
        ))
        .await
        .expect("admin should create project");

    let member_projects = api
        .api
        .list_projects(request(
            v1::ListProjectsRequest { workspace_id: None },
            api.token(member_id),
        ))
        .await
        .expect("project list should succeed")
        .into_inner();
    assert!(member_projects.projects.is_empty());

    let denied = api
        .api
        .get_project_snapshot(request(
            v1::GetProjectSnapshotRequest {
                project_id: project_id.to_string(),
            },
            api.token(member_id),
        ))
        .await
        .expect_err("non-member must not read the project");
    assert_eq!(denied.code(), Code::PermissionDenied);

    let denied_task = api
        .api
        .get_task(request(
            v1::GetTaskRequest {
                project_id: project_id.to_string(),
                task_id: Uuid::new_v4().to_string(),
            },
            api.token(member_id),
        ))
        .await
        .expect_err("non-member must not reach task lookup");
    assert_eq!(denied_task.code(), Code::PermissionDenied);

    api.api
        .execute_command(request(
            add_member(
                project_id,
                Uuid::new_v4(),
                member_id,
                v1::ProjectRole::Viewer,
                1,
            ),
            api.token(admin_id),
        ))
        .await
        .expect("admin should add member");

    let snapshot = api
        .api
        .get_project_snapshot(request(
            v1::GetProjectSnapshotRequest {
                project_id: project_id.to_string(),
            },
            api.token(member_id),
        ))
        .await
        .expect("member should read the project")
        .into_inner();
    assert_eq!(snapshot.revision, 2);
    assert_eq!(snapshot.members.len(), 2);
    assert_eq!(snapshot.users.len(), 2);
    assert_eq!(snapshot.project.as_ref().unwrap().revision, 2);

    let member_projects = api
        .api
        .list_projects(request(
            v1::ListProjectsRequest { workspace_id: None },
            api.token(member_id),
        ))
        .await
        .expect("project list should succeed")
        .into_inner();
    assert_eq!(member_projects.projects.len(), 1);
    assert_eq!(member_projects.projects[0].id, project_id.to_string());

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn compact_project_overview_matches_snapshot_and_preserves_authorization() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    let member_id = Uuid::new_v4();
    let outsider_id = Uuid::new_v4();
    db.seed_user(admin_id, "Overview Admin", true).await;
    db.seed_user(member_id, "Overview Member", false).await;
    db.seed_user(outsider_id, "Overview Outsider", false).await;
    let api = TestApi::create(
        db.pool.clone(),
        HashMap::from([
            (admin_id, "overview-admin-token".to_owned()),
            (member_id, "overview-member-token".to_owned()),
            (outsider_id, "overview-outsider-token".to_owned()),
        ]),
    );
    let project_id = Uuid::new_v4();

    api.api
        .execute_command(request(
            create_project(project_id, Uuid::new_v4(), "Overview Project"),
            api.token(admin_id),
        ))
        .await
        .expect("admin should create the project");
    api.api
        .execute_command(request(
            add_member(
                project_id,
                Uuid::new_v4(),
                member_id,
                v1::ProjectRole::Viewer,
                1,
            ),
            api.token(admin_id),
        ))
        .await
        .expect("admin should add the member");

    sqlx::query(
        r#"
        INSERT INTO kshift.task(
            id,project_id,title,description_markdown,status,priority,planned_on,
            version,created_by,updated_by,created_at,updated_at
        )
        SELECT
            md5('overview-test-' || value)::uuid,
            $1,
            'Overview task ' || value,
            repeat('x', 256),
            (ARRAY['todo','in_progress','blocked','done'])[value],
            value,
            DATE '2026-01-01' + value,
            1,
            $2,
            $2,
            TIMESTAMPTZ '2026-01-01 00:00:00+00',
            TIMESTAMPTZ '2026-01-01 00:00:00+00'
        FROM generate_series(1, 4) AS value
        "#,
    )
    .bind(project_id)
    .bind(admin_id)
    .execute(&db.pool)
    .await
    .expect("overview fixture tasks should insert");

    let snapshot = api
        .api
        .get_project_snapshot(request(
            v1::GetProjectSnapshotRequest {
                project_id: project_id.to_string(),
            },
            api.token(admin_id),
        ))
        .await
        .expect("snapshot should succeed")
        .into_inner();
    let overview = api
        .api
        .get_project_overview(request(
            v1::GetProjectOverviewRequest {
                project_id: project_id.to_string(),
            },
            api.token(member_id),
        ))
        .await
        .expect("member should read the compact overview")
        .into_inner();

    assert_eq!(overview.revision, snapshot.revision);
    assert_eq!(
        overview.project.as_ref().unwrap().id,
        project_id.to_string()
    );
    assert_eq!(overview.member_count, snapshot.members.len() as u64);
    assert_eq!(overview.task_count, snapshot.tasks.len() as u64);
    assert_eq!(overview.status_counts.get("todo"), Some(&1));
    assert_eq!(overview.status_counts.get("in_progress"), Some(&1));
    assert_eq!(overview.status_counts.get("blocked"), Some(&1));
    assert_eq!(overview.status_counts.get("done"), Some(&1));
    assert_eq!(overview.priority_counts.get("none"), Some(&1));
    assert_eq!(overview.priority_counts.get("low"), Some(&1));
    assert_eq!(overview.priority_counts.get("medium"), Some(&1));
    assert_eq!(overview.priority_counts.get("high"), Some(&1));

    let outsider = api
        .api
        .get_project_overview(request(
            v1::GetProjectOverviewRequest {
                project_id: project_id.to_string(),
            },
            api.token(outsider_id),
        ))
        .await
        .expect_err("outsider must not read the overview");
    assert_eq!(outsider.code(), Code::PermissionDenied);

    let missing = api
        .api
        .get_project_overview(request(
            v1::GetProjectOverviewRequest {
                project_id: Uuid::new_v4().to_string(),
            },
            api.token(admin_id),
        ))
        .await
        .expect_err("missing project must not reveal existence");
    assert_eq!(missing.code(), Code::PermissionDenied);

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn assignees_are_project_members_and_read_back_in_stable_order() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    let first_member = Uuid::new_v4();
    let second_member = Uuid::new_v4();
    let outsider = Uuid::new_v4();
    db.seed_user(admin_id, "Admin", true).await;
    db.seed_user(first_member, "First", false).await;
    db.seed_user(second_member, "Second", false).await;
    db.seed_user(outsider, "Outsider", false).await;
    let api = TestApi::create(
        db.pool.clone(),
        HashMap::from([(admin_id, "admin-token".to_owned())]),
    );
    let project_id = Uuid::new_v4();

    api.api
        .execute_command(request(
            create_project(project_id, Uuid::new_v4(), "Shared ownership"),
            api.token(admin_id),
        ))
        .await
        .unwrap();
    for (revision, member_id) in [(1, first_member), (2, second_member)] {
        api.api
            .execute_command(request(
                add_member(
                    project_id,
                    Uuid::new_v4(),
                    member_id,
                    v1::ProjectRole::Editor,
                    revision,
                ),
                api.token(admin_id),
            ))
            .await
            .unwrap();
    }

    let task = created_task(
        api.api
            .execute_command(request(
                create_task_with_assignees(
                    project_id,
                    Uuid::new_v4(),
                    "Two owners",
                    3,
                    vec![second_member, first_member],
                ),
                api.token(admin_id),
            ))
            .await
            .unwrap()
            .into_inner(),
    );
    let mut expected = vec![first_member.to_string(), second_member.to_string()];
    expected.sort();
    assert_eq!(task.assignee_ids, expected);

    let error = api
        .api
        .execute_command(request(
            create_task_with_assignees(
                project_id,
                Uuid::new_v4(),
                "Invalid owner",
                4,
                vec![first_member, outsider],
            ),
            api.token(admin_id),
        ))
        .await
        .expect_err("non-project members must not be assignees");
    assert_eq!(error.code(), Code::InvalidArgument);

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn concurrent_writes_do_not_silently_overwrite() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Admin", true).await;
    let api = TestApi::create(
        db.pool.clone(),
        HashMap::from([(admin_id, "admin-token".to_owned())]),
    );
    let project_id = Uuid::new_v4();

    api.api
        .execute_command(request(
            create_project(project_id, Uuid::new_v4(), "Concurrency"),
            api.token(admin_id),
        ))
        .await
        .expect("project should be created");
    let task = created_task(
        api.api
            .execute_command(request(
                create_task(project_id, Uuid::new_v4(), Uuid::new_v4(), "Initial", "", 1),
                api.token(admin_id),
            ))
            .await
            .expect("task should be created")
            .into_inner(),
    );
    assert_eq!(task.version, 1);
    let task_id = Uuid::parse_str(&task.id).unwrap();

    let first = api.api.execute_command(request(
        update_task_title(project_id, Uuid::new_v4(), task_id, "Writer A", 2, 1),
        api.token(admin_id),
    ));
    let second = api.api.execute_command(request(
        update_task_title(project_id, Uuid::new_v4(), task_id, "Writer B", 2, 1),
        api.token(admin_id),
    ));
    let (first, second) = tokio::join!(first, second);
    let success_count = usize::from(first.is_ok()) + usize::from(second.is_ok());
    assert_eq!(success_count, 1, "exactly one concurrent writer must win");

    let conflict = first
        .err()
        .or_else(|| second.err())
        .expect("one write must conflict");
    assert_eq!(conflict.code(), Code::Aborted);
    let detail = error_detail(&conflict).expect("conflict detail should decode");
    assert_eq!(detail.code, v1::ErrorCode::Conflict as i32);
    assert_eq!(detail.current_project_revision, Some(3));

    let snapshot = api
        .api
        .get_project_snapshot(request(
            v1::GetProjectSnapshotRequest {
                project_id: project_id.to_string(),
            },
            api.token(admin_id),
        ))
        .await
        .expect("snapshot should succeed")
        .into_inner();
    assert_eq!(snapshot.revision, 3);
    assert!(matches!(
        snapshot.tasks[0].title.as_str(),
        "Writer A" | "Writer B"
    ));

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn snapshot_maps_task_history_and_project_audit() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Audit User", true).await;
    let api = TestApi::create(
        db.pool.clone(),
        HashMap::from([(admin_id, "audit-token".to_owned())]),
    );
    let project_id = Uuid::new_v4();

    api.api
        .execute_command(request(
            create_project(project_id, Uuid::new_v4(), "Audit Project"),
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
                    "Initial audit task",
                    "",
                    1,
                ),
                api.token(admin_id),
            ))
            .await
            .expect("task should be created")
            .into_inner(),
    );
    let task_id = Uuid::parse_str(&task.id).expect("task id should be a UUID");

    api.api
        .execute_command(request(
            update_task_title(
                project_id,
                Uuid::new_v4(),
                task_id,
                "Updated audit task",
                2,
                1,
            ),
            api.token(admin_id),
        ))
        .await
        .expect("task should be updated");

    let snapshot = api
        .api
        .get_project_snapshot(request(
            v1::GetProjectSnapshotRequest {
                project_id: project_id.to_string(),
            },
            api.token(admin_id),
        ))
        .await
        .expect("snapshot should include audit data")
        .into_inner();

    assert_eq!(snapshot.revision, 3);
    assert_eq!(snapshot.audit.len(), 3);
    assert_eq!(snapshot.audit[0].action, "create_project");
    assert_eq!(snapshot.audit[0].summary, "创建项目 Audit Project");
    assert_eq!(snapshot.audit[0].revision, Some(1));
    assert_eq!(snapshot.audit[1].action, "create_task");
    assert_eq!(snapshot.audit[1].summary, "创建任务 Initial audit task");
    assert_eq!(snapshot.audit[1].revision, Some(2));
    assert_eq!(snapshot.audit[1].task_id.as_deref(), Some(task.id.as_str()));
    assert_eq!(snapshot.audit[2].action, "update_task");
    assert_eq!(snapshot.audit[2].summary, "更新任务 Updated audit task");
    assert_eq!(snapshot.audit[2].revision, Some(3));
    assert_eq!(snapshot.audit[2].actor_id, admin_id.to_string());

    let cached_task = api
        .api
        .get_task(request(
            v1::GetTaskRequest {
                project_id: project_id.to_string(),
                task_id: task_id.to_string(),
            },
            api.token(admin_id),
        ))
        .await
        .expect("task read should prime the revision-pinned cache")
        .into_inner();
    let cached_history = api
        .api
        .get_task_history(request(
            v1::GetTaskHistoryRequest {
                project_id: project_id.to_string(),
                task_id: task_id.to_string(),
            },
            api.token(admin_id),
        ))
        .await
        .expect("task history should prime the revision-pinned cache")
        .into_inner();
    assert_eq!(cached_task.revision, 3);
    assert_eq!(cached_history.revision, 3);
    assert_eq!(cached_history.entries.len(), 2);

    api.api
        .execute_command(request(
            update_task_title(
                project_id,
                Uuid::new_v4(),
                task_id,
                "Cache invalidated",
                3,
                2,
            ),
            api.token(admin_id),
        ))
        .await
        .expect("task update should advance the project revision");

    let refreshed_task = api
        .api
        .get_task(request(
            v1::GetTaskRequest {
                project_id: project_id.to_string(),
                task_id: task_id.to_string(),
            },
            api.token(admin_id),
        ))
        .await
        .expect("task cache should refresh after a write")
        .into_inner();
    let refreshed_task = refreshed_task.task.expect("task summary is required");
    assert_eq!(refreshed_task.title, "Cache invalidated");
    assert_eq!(refreshed_task.version, 3);
    let refreshed_history = api
        .api
        .get_task_history(request(
            v1::GetTaskHistoryRequest {
                project_id: project_id.to_string(),
                task_id: task_id.to_string(),
            },
            api.token(admin_id),
        ))
        .await
        .expect("history cache should refresh after a write")
        .into_inner();
    assert_eq!(refreshed_history.revision, 4);
    assert_eq!(refreshed_history.entries.len(), 3);
    assert_eq!(
        refreshed_history.entries.last().unwrap().summary,
        "更新任务 Cache invalidated"
    );

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn snapshot_audit_preserves_bounded_order_revision_and_label_fallback() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Audit Bounds User", true).await;
    let api = TestApi::create(
        db.pool.clone(),
        HashMap::from([(admin_id, "audit-bounds-token".to_owned())]),
    );
    let project_id = Uuid::new_v4();
    let task_id = Uuid::new_v4();
    let base = Utc.with_ymd_and_hms(2026, 1, 1, 0, 0, 0).unwrap();

    sqlx::query(
        r#"
        INSERT INTO kshift.project(
            id,workspace_id,name,time_zone,current_revision,created_by,created_at,updated_at
        ) VALUES($1,$2,'Audit Bounds','UTC',105,$3,$4,$4)
        "#,
    )
    .bind(project_id)
    .bind(test_workspace_id())
    .bind(admin_id)
    .bind(base)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        r#"
        INSERT INTO kshift.project_member(project_id,user_id,role,created_at,updated_at)
        VALUES($1,$2,'admin',$3,$3)
        "#,
    )
    .bind(project_id)
    .bind(admin_id)
    .bind(base)
    .execute(&db.pool)
    .await
    .unwrap();

    sqlx::query(
        r#"
        INSERT INTO kshift.task(
            id,project_id,title,description_markdown,status,priority,planned_on,
            version,created_by,updated_by,created_at,updated_at
        ) VALUES($1,$2,'Bounded audit task','','todo',3,DATE '2026-01-01',1,$3,$3,$4,$4)
        "#,
    )
    .bind(task_id)
    .bind(project_id)
    .bind(admin_id)
    .bind(base)
    .execute(&db.pool)
    .await
    .unwrap();

    for index in 0..105_i64 {
        let revision = index + 1;
        let occurred_at = base + Duration::seconds(index);
        let command_id = Uuid::new_v4();
        let before_data = if index % 3 == 2 {
            json!({
                "title": 1,
                "name": [],
                "display_name": format!("before-display-{index}"),
                "description_markdown": "b".repeat(8 * 1024),
            })
        } else {
            json!({
                "title": format!("before-title-{index}"),
                "display_name": format!("before-display-{index}"),
                "description_markdown": "b".repeat(8 * 1024),
            })
        };
        let after_data = match index % 3 {
            0 => json!({
                "title": format!("after-title-{index}"),
                "description_markdown": "a".repeat(8 * 1024),
            }),
            1 => json!({
                "title": 7,
                "name": format!("after-name-{index}"),
                "description_markdown": "a".repeat(8 * 1024),
            }),
            _ => json!({
                "title": false,
                "name": [],
                "display_name": null,
                "description_markdown": "a".repeat(8 * 1024),
            }),
        };

        sqlx::query(
            r#"
            INSERT INTO kshift.audit_log(
                id,project_id,actor_id,client_id,command_id,command_name,
                entity_type,entity_id,before_data,after_data,occurred_at,project_revision
            ) VALUES($1,$2,$3,$4,$5,'update_task','task',$6,$7,$8,$9,NULL)
            "#,
        )
        .bind(Uuid::new_v4())
        .bind(project_id)
        .bind(admin_id)
        .bind(Uuid::new_v4())
        .bind(command_id)
        .bind(task_id)
        .bind(before_data)
        .bind(after_data)
        .bind(occurred_at)
        .execute(&db.pool)
        .await
        .unwrap();
        sqlx::query(
            r#"
            INSERT INTO kshift.change_event(
                project_id,revision,schema_version,command_id,payload,created_at,expires_at
            ) VALUES($1,$2,$3,$4,$5,$6,$6)
            "#,
        )
        .bind(project_id)
        .bind(revision)
        .bind(SCHEMA_VERSION as i32)
        .bind(command_id)
        .bind(vec![0_u8])
        .bind(occurred_at)
        .execute(&db.pool)
        .await
        .unwrap();
    }

    let snapshot = api
        .api
        .get_project_snapshot(request(
            v1::GetProjectSnapshotRequest {
                project_id: project_id.to_string(),
            },
            api.token(admin_id),
        ))
        .await
        .expect("snapshot should include bounded audit data")
        .into_inner();

    assert_eq!(snapshot.audit.len(), 100);
    for (offset, entry) in snapshot.audit.iter().enumerate() {
        let index = offset as i64 + 5;
        let expected_label = match index % 3 {
            0 => format!("after-title-{index}"),
            1 => format!("after-name-{index}"),
            _ => format!("before-display-{index}"),
        };
        assert_eq!(entry.revision, Some((index + 1) as u64));
        assert_eq!(entry.summary, format!("更新任务 {expected_label}"));
    }
    assert_eq!(snapshot.audit[0].revision, Some(6));
    assert_eq!(snapshot.audit[99].revision, Some(105));

    let context = ExecutionContext::new(admin_id, true, Uuid::new_v4());
    let domain_snapshot =
        <kshift_server::service::KshiftApi as kshift_server::core_api::CoreApi>::project_snapshot(
            &api.api, &context, project_id,
        )
        .await
        .expect("core snapshot should preserve audit data");
    let history = kshift_core::task_history(&domain_snapshot, task_id)
        .expect("bounded task history should be available");
    assert_eq!(history.entries.len(), 100);
    assert_eq!(history.entries[0].revision, Some(6));
    assert_eq!(history.entries[99].revision, Some(105));

    let domain_task = domain_snapshot
        .tasks
        .iter()
        .find(|task| task.id == task_id)
        .expect("task should remain in the snapshot");
    let direct_task = api
        .api
        .get_task(request(
            v1::GetTaskRequest {
                project_id: project_id.to_string(),
                task_id: task_id.to_string(),
            },
            api.token(admin_id),
        ))
        .await
        .expect("compact task should succeed")
        .into_inner();
    assert_eq!(
        direct_task,
        contract::task_summary_response_to_proto(
            domain_snapshot.project.current_revision,
            &kshift_core::task_summary(domain_task),
        )
    );

    let direct_history = api
        .api
        .get_task_history(request(
            v1::GetTaskHistoryRequest {
                project_id: project_id.to_string(),
                task_id: task_id.to_string(),
            },
            api.token(admin_id),
        ))
        .await
        .expect("compact history should succeed")
        .into_inner();
    assert_eq!(
        direct_history,
        contract::task_history_response_to_proto(&history)
    );

    let missing = api
        .api
        .get_task(request(
            v1::GetTaskRequest {
                project_id: project_id.to_string(),
                task_id: Uuid::new_v4().to_string(),
            },
            api.token(admin_id),
        ))
        .await
        .expect_err("missing task must return not_found");
    assert_eq!(missing.code(), Code::NotFound);

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn task_history_rechecks_membership_after_warm_cache_at_same_revision() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    let viewer_id = Uuid::new_v4();
    db.seed_user(admin_id, "History Admin", true).await;
    db.seed_user(viewer_id, "History Viewer", false).await;
    let tokens = HashMap::from([
        (admin_id, "history-admin-token".to_owned()),
        (viewer_id, "history-viewer-token".to_owned()),
    ]);
    let api = TestApi::create(db.pool.clone(), tokens.clone());
    let project_id = Uuid::new_v4();

    api.api
        .execute_command(request(
            create_project(project_id, Uuid::new_v4(), "History Revocation"),
            api.token(admin_id),
        ))
        .await
        .expect("project should be created");
    api.api
        .execute_command(request(
            add_member(
                project_id,
                Uuid::new_v4(),
                viewer_id,
                v1::ProjectRole::Viewer,
                1,
            ),
            api.token(admin_id),
        ))
        .await
        .expect("viewer should be added");
    let task = created_task(
        api.api
            .execute_command(request(
                create_task(
                    project_id,
                    Uuid::new_v4(),
                    Uuid::new_v4(),
                    "Revocation history",
                    "",
                    2,
                ),
                api.token(admin_id),
            ))
            .await
            .expect("task should be created")
            .into_inner(),
    );
    let task_id = Uuid::parse_str(&task.id).unwrap();

    let warm = api
        .api
        .get_task_history(request(
            v1::GetTaskHistoryRequest {
                project_id: project_id.to_string(),
                task_id: task_id.to_string(),
            },
            api.token(viewer_id),
        ))
        .await
        .expect("viewer should read history")
        .into_inner();
    assert_eq!(warm.revision, 3);

    // Keep project revision unchanged so only the query-level membership check
    // can prevent the warm cache entry from being returned.
    sqlx::query("DELETE FROM kshift.project_member WHERE project_id = $1 AND user_id = $2")
        .bind(project_id)
        .bind(viewer_id)
        .execute(&db.pool)
        .await
        .expect("viewer membership should be revoked");

    let denied = api
        .api
        .get_task_history(request(
            v1::GetTaskHistoryRequest {
                project_id: project_id.to_string(),
                task_id: task_id.to_string(),
            },
            api.token(viewer_id),
        ))
        .await
        .expect_err("revoked viewer must not receive cached history");
    assert_eq!(denied.code(), Code::PermissionDenied);

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn task_history_cold_and_warm_match_after_outbox_retention() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Retention Admin", true).await;
    let tokens = HashMap::from([(admin_id, "retention-admin-token".to_owned())]);
    let api = TestApi::create(db.pool.clone(), tokens.clone());
    let project_id = Uuid::new_v4();

    api.api
        .execute_command(request(
            create_project(project_id, Uuid::new_v4(), "Retention History"),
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
                    "Retention task",
                    "",
                    1,
                ),
                api.token(admin_id),
            ))
            .await
            .expect("task should be created")
            .into_inner(),
    );
    let task_id = Uuid::parse_str(&task.id).unwrap();
    api.api
        .execute_command(request(
            update_task_title(
                project_id,
                Uuid::new_v4(),
                task_id,
                "Retained revision",
                2,
                1,
            ),
            api.token(admin_id),
        ))
        .await
        .expect("task should be updated");

    let (audit_id, command_id): (Uuid, Uuid) = sqlx::query_as(
        r#"
        SELECT id, command_id
        FROM kshift.audit_log
        WHERE project_id = $1 AND command_name = 'update_task'
        ORDER BY occurred_at DESC, id DESC
        LIMIT 1
        "#,
    )
    .bind(project_id)
    .fetch_one(&db.pool)
    .await
    .expect("update audit should exist");
    sqlx::query("UPDATE kshift.audit_log SET project_revision = NULL WHERE id = $1")
        .bind(audit_id)
        .execute(&db.pool)
        .await
        .unwrap();
    sqlx::query(
        "UPDATE kshift.change_event SET expires_at = now() - interval '1 second' WHERE project_id = $1 AND command_id = $2",
    )
    .bind(project_id)
    .bind(command_id)
    .execute(&db.pool)
    .await
    .unwrap();

    let warm = api
        .api
        .get_task_history(request(
            v1::GetTaskHistoryRequest {
                project_id: project_id.to_string(),
                task_id: task_id.to_string(),
            },
            api.token(admin_id),
        ))
        .await
        .expect("warm history should return")
        .into_inner();
    assert_eq!(warm.revision, 3);
    assert_eq!(warm.entries.last().unwrap().revision, Some(3));

    kshift_server::retention::cleanup(&db.pool)
        .await
        .expect("retention cleanup should succeed");
    let persisted_revision: Option<i64> =
        sqlx::query_scalar("SELECT project_revision FROM kshift.audit_log WHERE id = $1")
            .bind(audit_id)
            .fetch_one(&db.pool)
            .await
            .unwrap();
    assert_eq!(persisted_revision, Some(3));
    let event_exists: bool = sqlx::query_scalar(
        "SELECT EXISTS(SELECT 1 FROM kshift.change_event WHERE project_id = $1 AND command_id = $2)",
    )
    .bind(project_id)
    .bind(command_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert!(!event_exists, "expired outbox row should be deleted");

    let warm_after = api
        .api
        .get_task_history(request(
            v1::GetTaskHistoryRequest {
                project_id: project_id.to_string(),
                task_id: task_id.to_string(),
            },
            api.token(admin_id),
        ))
        .await
        .expect("warm history should remain valid")
        .into_inner();
    let cold_api = TestApi::create(db.pool.clone(), tokens);
    let cold_after = cold_api
        .api
        .get_task_history(request(
            v1::GetTaskHistoryRequest {
                project_id: project_id.to_string(),
                task_id: task_id.to_string(),
            },
            cold_api.token(admin_id),
        ))
        .await
        .expect("cold history should still read the persisted revision")
        .into_inner();
    assert_eq!(warm_after, cold_after);

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn batch_status_update_is_atomic() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Admin", true).await;
    let api = TestApi::create(
        db.pool.clone(),
        HashMap::from([(admin_id, "admin-token".to_owned())]),
    );
    let project_id = Uuid::new_v4();

    api.api
        .execute_command(request(
            create_project(project_id, Uuid::new_v4(), "Batch"),
            api.token(admin_id),
        ))
        .await
        .expect("project should be created");
    let first = created_task(
        api.api
            .execute_command(request(
                create_task(project_id, Uuid::new_v4(), Uuid::new_v4(), "First", "", 1),
                api.token(admin_id),
            ))
            .await
            .expect("first task should be created")
            .into_inner(),
    );
    let second = created_task(
        api.api
            .execute_command(request(
                create_task(project_id, Uuid::new_v4(), Uuid::new_v4(), "Second", "", 2),
                api.token(admin_id),
            ))
            .await
            .expect("second task should be created")
            .into_inner(),
    );
    let first_id = Uuid::parse_str(&first.id).unwrap();
    let second_id = Uuid::parse_str(&second.id).unwrap();

    let response = api
        .api
        .execute_command(request(
            batch_update_status(
                project_id,
                Uuid::new_v4(),
                vec![(first_id, 1), (second_id, 1)],
                v1::TaskStatus::Done,
                3,
            ),
            api.token(admin_id),
        ))
        .await
        .expect("batch should commit")
        .into_inner();
    assert_eq!(response_revision(&response), 4);
    let event = response
        .result
        .and_then(|result| result.event)
        .expect("batch event should be present");
    assert_eq!(event.changes.len(), 2);

    let conflict = api
        .api
        .execute_command(request(
            batch_update_status(
                project_id,
                Uuid::new_v4(),
                vec![(first_id, 2), (second_id, 1)],
                v1::TaskStatus::Todo,
                4,
            ),
            api.token(admin_id),
        ))
        .await
        .expect_err("a stale entity version must reject the batch");
    assert_eq!(conflict.code(), Code::Aborted);

    let snapshot = api
        .api
        .get_project_snapshot(request(
            v1::GetProjectSnapshotRequest {
                project_id: project_id.to_string(),
            },
            api.token(admin_id),
        ))
        .await
        .expect("snapshot should succeed")
        .into_inner();
    assert_eq!(snapshot.revision, 4);
    assert!(snapshot
        .tasks
        .iter()
        .all(|task| task.status == v1::TaskStatus::Done as i32));

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn idempotent_command_replays_without_second_write() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Admin", true).await;
    let api = TestApi::create(
        db.pool.clone(),
        HashMap::from([(admin_id, "admin-token".to_owned())]),
    );
    let project_id = Uuid::new_v4();
    let task_id = Uuid::new_v4();
    let command_id = Uuid::new_v4();

    api.api
        .execute_command(request(
            create_project(project_id, Uuid::new_v4(), "Idempotency"),
            api.token(admin_id),
        ))
        .await
        .expect("project should be created");
    let command = create_task(project_id, command_id, task_id, "Once", "body", 1);
    let first = api
        .api
        .execute_command(request(command.clone(), api.token(admin_id)))
        .await
        .expect("first command should succeed")
        .into_inner();
    let replay = api
        .api
        .execute_command(request(command, api.token(admin_id)))
        .await
        .expect("replay should succeed")
        .into_inner();
    assert_eq!(first, replay);

    let revision =
        sqlx::query_scalar::<_, i64>("SELECT current_revision FROM kshift.project WHERE id = $1")
            .bind(project_id)
            .fetch_one(&db.pool)
            .await
            .unwrap();
    let events = sqlx::query_scalar::<_, i64>(
        "SELECT count(*) FROM kshift.change_event WHERE command_id = $1",
    )
    .bind(command_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    let results = sqlx::query_scalar::<_, i64>(
        "SELECT count(*) FROM kshift.command_result WHERE command_id = $1",
    )
    .bind(command_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    let audits =
        sqlx::query_scalar::<_, i64>("SELECT count(*) FROM kshift.audit_log WHERE command_id = $1")
            .bind(command_id)
            .fetch_one(&db.pool)
            .await
            .unwrap();
    assert_eq!(revision, 2);
    assert_eq!(events, 1);
    assert_eq!(results, 1);
    assert_eq!(audits, 1);

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn task_planning_fields_and_relations_round_trip() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Admin", true).await;
    let api = TestApi::create(
        db.pool.clone(),
        HashMap::from([(admin_id, "admin-token".to_owned())]),
    );
    let project_id = Uuid::new_v4();
    api.api
        .execute_command(request(
            create_project(project_id, Uuid::new_v4(), "Planning"),
            api.token(admin_id),
        ))
        .await
        .unwrap();
    let dependency = created_task(
        api.api
            .execute_command(request(
                create_task(
                    project_id,
                    Uuid::new_v4(),
                    Uuid::new_v4(),
                    "Dependency",
                    "",
                    1,
                ),
                api.token(admin_id),
            ))
            .await
            .unwrap()
            .into_inner(),
    );
    let dependency_id = Uuid::parse_str(&dependency.id).unwrap();

    let linked = created_task(
        api.api
            .execute_command(request(
                v1::ExecuteCommandRequest {
                    command: Some(v1::CommandEnvelope {
                        client_id: Uuid::new_v4().to_string(),
                        command_id: Uuid::new_v4().to_string(),
                        project_id: project_id.to_string(),
                        expected_project_revision: Some(2),
                        command: Some(v1::command_envelope::Command::CreateTask(
                            v1::CreateTaskCommand {
                                task_id: None,
                                draft: Some(v1::TaskDraft {
                                    title: "Linked".to_owned(),
                                    description_markdown: "Planning body".to_owned(),
                                    status: v1::TaskStatus::InProgress as i32,
                                    priority: v1::TaskPriority::High as i32,
                                    assignee_ids: vec![admin_id.to_string()],
                                    planned_on: "2026-11-20".to_owned(),
                                    starts_on: Some("2026-11-18".to_owned()),
                                    due_on: Some("2026-11-22".to_owned()),
                                    tags: vec!["alpha".to_owned()],
                                    parent_task_id: Some(dependency_id.to_string()),
                                    dependency_task_ids: vec![dependency_id.to_string()],
                                    time_block: None,
                                    reminder_minutes_before: None,
                                    repeat_rule: None,
                                    travel_minutes_before: None,
                                }),
                            },
                        )),
                    }),
                },
                api.token(admin_id),
            ))
            .await
            .unwrap()
            .into_inner(),
    );
    assert_eq!(linked.assignee_ids, vec![admin_id.to_string()]);
    assert_eq!(linked.tags, vec!["alpha"]);
    assert_eq!(linked.parent_task_id, Some(dependency_id.to_string()));
    assert_eq!(linked.dependency_task_ids, vec![dependency_id.to_string()]);

    let linked_id = Uuid::parse_str(&linked.id).unwrap();
    let updated = created_task(
        api.api
            .execute_command(request(
                v1::ExecuteCommandRequest {
                    command: Some(v1::CommandEnvelope {
                        client_id: Uuid::new_v4().to_string(),
                        command_id: Uuid::new_v4().to_string(),
                        project_id: project_id.to_string(),
                        expected_project_revision: Some(3),
                        command: Some(v1::command_envelope::Command::UpdateTask(
                            v1::UpdateTaskCommand {
                                task_id: linked_id.to_string(),
                                expected_entity_version: 1,
                                patch: Some(v1::TaskPatch {
                                    title: None,
                                    description_markdown: None,
                                    status: None,
                                    priority: None,
                                    assignee_ids: Some(v1::StringList { values: Vec::new() }),
                                    planned_on: None,
                                    starts_on: None,
                                    due_on: Some(String::new()),
                                    tags: Some(v1::StringList { values: Vec::new() }),
                                    parent_task_id: Some(String::new()),
                                    dependency_task_ids: Some(v1::StringList {
                                        values: Vec::new(),
                                    }),
                                    time_block: None,
                                    reminder: None,
                                    repeat: None,
                                    travel_time: None,
                                }),
                            },
                        )),
                    }),
                },
                api.token(admin_id),
            ))
            .await
            .unwrap()
            .into_inner(),
    );
    assert!(updated.assignee_ids.is_empty());
    assert!(updated.tags.is_empty());
    assert!(updated.due_on.is_none());
    assert!(updated.parent_task_id.is_none());
    assert!(updated.dependency_task_ids.is_empty());
    assert_eq!(updated.version, 2);

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn failed_transaction_rolls_back_business_and_outbox() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Admin", true).await;
    let api = TestApi::create(
        db.pool.clone(),
        HashMap::from([(admin_id, "admin-token".to_owned())]),
    );
    let project_id = Uuid::new_v4();
    api.api
        .execute_command(request(
            create_project(project_id, Uuid::new_v4(), "Original"),
            api.token(admin_id),
        ))
        .await
        .expect("project should be created");

    let mut tx = db.pool.begin().await.unwrap();
    sqlx::query("UPDATE kshift.project SET name = 'Changed', current_revision = 2 WHERE id = $1")
        .bind(project_id)
        .execute(&mut *tx)
        .await
        .unwrap();
    let failure = sqlx::query(
        r#"
        INSERT INTO kshift.change_event (
            project_id, revision, schema_version, command_id, payload, created_at, expires_at
        )
        VALUES ($1, 2, $2, $3, NULL, now(), now() + interval '7 days')
        "#,
    )
    .bind(project_id)
    .bind(SCHEMA_VERSION as i32)
    .bind(Uuid::new_v4())
    .execute(&mut *tx)
    .await;
    assert!(failure.is_err(), "NULL payload should fail the transaction");
    drop(tx);

    let row = sqlx::query_as::<_, (String, i64)>(
        "SELECT name, current_revision FROM kshift.project WHERE id = $1",
    )
    .bind(project_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    let revision_two_events = sqlx::query_scalar::<_, i64>(
        "SELECT count(*) FROM kshift.change_event WHERE project_id = $1 AND revision = 2",
    )
    .bind(project_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(row, ("Original".to_owned(), 1));
    assert_eq!(revision_two_events, 0);

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn watch_replays_outbox_and_reports_retention_gap() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Admin", true).await;
    let api = TestApi::create(
        db.pool.clone(),
        HashMap::from([(admin_id, "admin-token".to_owned())]),
    );
    let project_id = Uuid::new_v4();
    api.api
        .execute_command(request(
            create_project(project_id, Uuid::new_v4(), "Events"),
            api.token(admin_id),
        ))
        .await
        .unwrap();
    let task = created_task(
        api.api
            .execute_command(request(
                create_task(project_id, Uuid::new_v4(), Uuid::new_v4(), "First", "", 1),
                api.token(admin_id),
            ))
            .await
            .unwrap()
            .into_inner(),
    );
    let task_id = Uuid::parse_str(&task.id).unwrap();

    let mut stream = api
        .api
        .watch_project_changes(request(
            v1::WatchProjectChangesRequest {
                project_id: project_id.to_string(),
                since_revision: 1,
            },
            api.token(admin_id),
        ))
        .await
        .expect("watch should open")
        .into_inner();
    let event = stream.next().await.unwrap().unwrap();
    match event.payload {
        Some(v1::watch_project_changes_response::Payload::Event(event)) => {
            assert_eq!(event.revision, 2);
            assert!(matches!(
                event
                    .changes
                    .first()
                    .and_then(|change| change.change.as_ref()),
                Some(v1::change::Change::TaskUpserted(_))
            ));
        }
        other => panic!("expected change event, got {other:?}"),
    }
    drop(stream);

    api.api
        .execute_command(request(
            update_task_title(project_id, Uuid::new_v4(), task_id, "Second", 2, 1),
            api.token(admin_id),
        ))
        .await
        .unwrap();
    sqlx::query("DELETE FROM kshift.change_event WHERE project_id = $1 AND revision < 3")
        .bind(project_id)
        .execute(&db.pool)
        .await
        .unwrap();

    let mut stream = api
        .api
        .watch_project_changes(request(
            v1::WatchProjectChangesRequest {
                project_id: project_id.to_string(),
                since_revision: 1,
            },
            api.token(admin_id),
        ))
        .await
        .expect("watch should open")
        .into_inner();
    let reset = stream.next().await.unwrap().unwrap();
    match reset.payload {
        Some(v1::watch_project_changes_response::Payload::ResetRequired(reset)) => {
            assert_eq!(reset.current_revision, 3);
            assert_eq!(reset.minimum_retained_revision, 3);
            assert_eq!(reset.reason, "retention_gap");
        }
        other => panic!("expected reset required, got {other:?}"),
    }

    db.cleanup().await;
}

#[derive(Clone, Default)]
struct SharedBuffer(Arc<Mutex<Vec<u8>>>);

impl Write for SharedBuffer {
    fn write(&mut self, buffer: &[u8]) -> std::io::Result<usize> {
        let mut output = self
            .0
            .lock()
            .expect("log buffer lock should not be poisoned");
        output.extend_from_slice(buffer);
        Ok(buffer.len())
    }

    fn flush(&mut self) -> std::io::Result<()> {
        Ok(())
    }
}

#[tokio::test(flavor = "current_thread")]
async fn logs_do_not_contain_token_or_command_body() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Admin", true).await;
    let token = "super-secret-test-token";
    let api = TestApi::create(
        db.pool.clone(),
        HashMap::from([(admin_id, token.to_owned())]),
    );
    let project_id = Uuid::new_v4();
    let body = "SENSITIVE-COMMAND-BODY-DO-NOT-LOG";
    let buffer = SharedBuffer::default();
    let subscriber = tracing_subscriber::fmt()
        .json()
        .with_max_level(tracing::Level::INFO)
        .with_writer({
            let buffer = buffer.clone();
            move || buffer.clone()
        })
        .finish();

    let guard = tracing::subscriber::set_default(subscriber);
    api.api
        .execute_command(request(
            create_project(project_id, Uuid::new_v4(), "Logs"),
            token,
        ))
        .await
        .unwrap();
    api.api
        .execute_command(request(
            create_task(
                project_id,
                Uuid::new_v4(),
                Uuid::new_v4(),
                "Secret title",
                body,
                1,
            ),
            token,
        ))
        .await
        .unwrap();
    drop(guard);

    let output = String::from_utf8(
        buffer
            .0
            .lock()
            .expect("log buffer lock should not be poisoned")
            .clone(),
    )
    .unwrap();
    assert!(!output.contains(token));
    assert!(!output.contains(body));
    assert!(!output.contains("postgres://"));

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn task_time_block_round_trip_validation_and_conflict() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Admin", true).await;
    let api = TestApi::create(
        db.pool.clone(),
        HashMap::from([(admin_id, "admin-token".to_owned())]),
    );
    let project_id = Uuid::new_v4();
    api.api
        .execute_command(request(
            create_project(project_id, Uuid::new_v4(), "Time blocks"),
            api.token(admin_id),
        ))
        .await
        .expect("project should be created");
    let task_id = Uuid::new_v4();

    let create = v1::ExecuteCommandRequest {
        command: Some(v1::CommandEnvelope {
            client_id: Uuid::new_v4().to_string(),
            command_id: Uuid::new_v4().to_string(),
            project_id: project_id.to_string(),
            expected_project_revision: Some(1),
            command: Some(v1::command_envelope::Command::CreateTask(
                v1::CreateTaskCommand {
                    task_id: Some(task_id.to_string()),
                    draft: Some(v1::TaskDraft {
                        title: "Timed task".to_owned(),
                        description_markdown: String::new(),
                        status: v1::TaskStatus::Todo as i32,
                        priority: v1::TaskPriority::Medium as i32,
                        assignee_ids: Vec::new(),
                        planned_on: "2026-12-19".to_owned(),
                        starts_on: None,
                        due_on: None,
                        tags: Vec::new(),
                        parent_task_id: None,
                        dependency_task_ids: Vec::new(),
                        time_block: Some(v1::TaskTimeBlock {
                            start_minute: 540,
                            duration_minutes: 90,
                        }),
                        reminder_minutes_before: None,
                        repeat_rule: None,
                        travel_minutes_before: None,
                    }),
                },
            )),
        }),
    };
    let created = created_task(
        api.api
            .execute_command(request(create, api.token(admin_id)))
            .await
            .expect("timed task should be created")
            .into_inner(),
    );
    assert_eq!(
        created.time_block,
        Some(v1::TaskTimeBlock {
            start_minute: 540,
            duration_minutes: 90,
        })
    );

    let update_block =
        |revision: u64, version: u64, action: Option<v1::task_time_block_patch::Action>| {
            v1::ExecuteCommandRequest {
                command: Some(v1::CommandEnvelope {
                    client_id: Uuid::new_v4().to_string(),
                    command_id: Uuid::new_v4().to_string(),
                    project_id: project_id.to_string(),
                    expected_project_revision: Some(revision),
                    command: Some(v1::command_envelope::Command::UpdateTask(
                        v1::UpdateTaskCommand {
                            task_id: task_id.to_string(),
                            expected_entity_version: version,
                            patch: Some(v1::TaskPatch {
                                title: None,
                                description_markdown: None,
                                status: None,
                                priority: None,
                                assignee_ids: None,
                                planned_on: None,
                                starts_on: None,
                                due_on: None,
                                tags: None,
                                parent_task_id: None,
                                dependency_task_ids: None,
                                time_block: action.map(|action| v1::TaskTimeBlockPatch {
                                    action: Some(action),
                                }),
                                reminder: None,
                                repeat: None,
                                travel_time: None,
                            }),
                        },
                    )),
                }),
            }
        };

    let updated = created_task(
        api.api
            .execute_command(request(
                update_block(
                    2,
                    1,
                    Some(v1::task_time_block_patch::Action::Value(
                        v1::TaskTimeBlock {
                            start_minute: 1380,
                            duration_minutes: 120,
                        },
                    )),
                ),
                api.token(admin_id),
            ))
            .await
            .expect("cross-midnight block should be accepted")
            .into_inner(),
    );
    assert_eq!(
        updated.time_block,
        Some(v1::TaskTimeBlock {
            start_minute: 1380,
            duration_minutes: 120,
        })
    );
    assert_eq!(updated.version, 2);

    let invalid = api
        .api
        .execute_command(request(
            update_block(
                3,
                2,
                Some(v1::task_time_block_patch::Action::Value(
                    v1::TaskTimeBlock {
                        start_minute: 545,
                        duration_minutes: 60,
                    },
                )),
            ),
            api.token(admin_id),
        ))
        .await
        .expect_err("misaligned block must be rejected");
    assert_eq!(invalid.code(), Code::InvalidArgument);

    let cleared = created_task(
        api.api
            .execute_command(request(
                update_block(3, 2, Some(v1::task_time_block_patch::Action::Clear(true))),
                api.token(admin_id),
            ))
            .await
            .expect("block clear should commit")
            .into_inner(),
    );
    assert_eq!(cleared.time_block, None);
    assert_eq!(cleared.version, 3);

    let conflict = api
        .api
        .execute_command(request(
            update_block(
                4,
                2,
                Some(v1::task_time_block_patch::Action::Value(
                    v1::TaskTimeBlock {
                        start_minute: 600,
                        duration_minutes: 60,
                    },
                )),
            ),
            api.token(admin_id),
        ))
        .await
        .expect_err("stale entity version must conflict");
    assert_eq!(conflict.code(), Code::Aborted);

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn task_reminder_round_trip_validation_and_conflict() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Admin", true).await;
    let api = TestApi::create(
        db.pool.clone(),
        HashMap::from([(admin_id, "admin-token".to_owned())]),
    );
    let project_id = Uuid::new_v4();
    api.api
        .execute_command(request(
            create_project(project_id, Uuid::new_v4(), "Task reminders"),
            api.token(admin_id),
        ))
        .await
        .expect("project should be created");
    let task_id = Uuid::new_v4();

    let create = v1::ExecuteCommandRequest {
        command: Some(v1::CommandEnvelope {
            client_id: Uuid::new_v4().to_string(),
            command_id: Uuid::new_v4().to_string(),
            project_id: project_id.to_string(),
            expected_project_revision: Some(1),
            command: Some(v1::command_envelope::Command::CreateTask(
                v1::CreateTaskCommand {
                    task_id: Some(task_id.to_string()),
                    draft: Some(v1::TaskDraft {
                        title: "Reminder task".to_owned(),
                        description_markdown: String::new(),
                        status: v1::TaskStatus::Todo as i32,
                        priority: v1::TaskPriority::Medium as i32,
                        assignee_ids: Vec::new(),
                        planned_on: "2026-12-24".to_owned(),
                        starts_on: None,
                        due_on: None,
                        tags: Vec::new(),
                        parent_task_id: None,
                        dependency_task_ids: Vec::new(),
                        time_block: Some(v1::TaskTimeBlock {
                            start_minute: 540,
                            duration_minutes: 60,
                        }),
                        reminder_minutes_before: Some(15),
                        repeat_rule: None,
                        travel_minutes_before: None,
                    }),
                },
            )),
        }),
    };
    let created = created_task(
        api.api
            .execute_command(request(create, api.token(admin_id)))
            .await
            .expect("reminder task should be created")
            .into_inner(),
    );
    assert_eq!(created.reminder_minutes_before, Some(15));

    let update_reminder =
        |revision: u64, version: u64, action: Option<v1::task_reminder_patch::Action>| {
            v1::ExecuteCommandRequest {
                command: Some(v1::CommandEnvelope {
                    client_id: Uuid::new_v4().to_string(),
                    command_id: Uuid::new_v4().to_string(),
                    project_id: project_id.to_string(),
                    expected_project_revision: Some(revision),
                    command: Some(v1::command_envelope::Command::UpdateTask(
                        v1::UpdateTaskCommand {
                            task_id: task_id.to_string(),
                            expected_entity_version: version,
                            patch: Some(v1::TaskPatch {
                                title: None,
                                description_markdown: None,
                                status: None,
                                priority: None,
                                assignee_ids: None,
                                planned_on: None,
                                starts_on: None,
                                due_on: None,
                                tags: None,
                                parent_task_id: None,
                                dependency_task_ids: None,
                                time_block: None,
                                reminder: action.map(|action| v1::TaskReminderPatch {
                                    action: Some(action),
                                }),
                                repeat: None,
                                travel_time: None,
                            }),
                        },
                    )),
                }),
            }
        };

    let updated = created_task(
        api.api
            .execute_command(request(
                update_reminder(
                    2,
                    1,
                    Some(v1::task_reminder_patch::Action::MinutesBefore(30)),
                ),
                api.token(admin_id),
            ))
            .await
            .expect("valid reminder should commit")
            .into_inner(),
    );
    assert_eq!(updated.reminder_minutes_before, Some(30));
    assert_eq!(updated.version, 2);

    let invalid = api
        .api
        .execute_command(request(
            update_reminder(
                3,
                2,
                Some(v1::task_reminder_patch::Action::MinutesBefore(6)),
            ),
            api.token(admin_id),
        ))
        .await
        .expect_err("misaligned reminder must be rejected");
    assert_eq!(invalid.code(), Code::InvalidArgument);

    let cleared = created_task(
        api.api
            .execute_command(request(
                update_reminder(3, 2, Some(v1::task_reminder_patch::Action::Clear(true))),
                api.token(admin_id),
            ))
            .await
            .expect("reminder clear should commit")
            .into_inner(),
    );
    assert_eq!(cleared.reminder_minutes_before, None);
    assert_eq!(cleared.version, 3);

    let conflict = api
        .api
        .execute_command(request(
            update_reminder(
                4,
                2,
                Some(v1::task_reminder_patch::Action::MinutesBefore(60)),
            ),
            api.token(admin_id),
        ))
        .await
        .expect_err("stale entity version must conflict");
    assert_eq!(conflict.code(), Code::Aborted);

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn task_repeat_travel_round_trip_validation_and_summary() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Admin", true).await;
    let api = TestApi::create(
        db.pool.clone(),
        HashMap::from([(admin_id, "admin-token".to_owned())]),
    );
    let project_id = Uuid::new_v4();
    api.api
        .execute_command(request(
            create_project(project_id, Uuid::new_v4(), "Repeat travel"),
            api.token(admin_id),
        ))
        .await
        .expect("project should be created");

    let task_id = Uuid::new_v4();
    let create = v1::ExecuteCommandRequest {
        command: Some(v1::CommandEnvelope {
            client_id: Uuid::new_v4().to_string(),
            command_id: Uuid::new_v4().to_string(),
            project_id: project_id.to_string(),
            expected_project_revision: Some(1),
            command: Some(v1::command_envelope::Command::CreateTask(
                v1::CreateTaskCommand {
                    task_id: Some(task_id.to_string()),
                    draft: Some(v1::TaskDraft {
                        title: "Recurring commute".to_owned(),
                        description_markdown: "Bring badge".to_owned(),
                        status: v1::TaskStatus::Todo as i32,
                        priority: v1::TaskPriority::High as i32,
                        assignee_ids: vec![admin_id.to_string()],
                        planned_on: "2026-12-24".to_owned(),
                        starts_on: None,
                        due_on: None,
                        tags: vec!["routine".to_owned()],
                        parent_task_id: None,
                        dependency_task_ids: Vec::new(),
                        time_block: Some(v1::TaskTimeBlock {
                            start_minute: 540,
                            duration_minutes: 60,
                        }),
                        reminder_minutes_before: Some(15),
                        repeat_rule: Some("every:2:week".to_owned()),
                        travel_minutes_before: Some(30),
                    }),
                },
            )),
        }),
    };
    let created = created_task(
        api.api
            .execute_command(request(create, api.token(admin_id)))
            .await
            .expect("repeat/travel task should be created")
            .into_inner(),
    );
    assert_eq!(created.repeat_rule.as_deref(), Some("every:2:week"));
    assert_eq!(created.travel_minutes_before, Some(30));

    let summary = api
        .api
        .get_task(request(
            v1::GetTaskRequest {
                project_id: project_id.to_string(),
                task_id: task_id.to_string(),
            },
            api.token(admin_id),
        ))
        .await
        .expect("task summary should succeed")
        .into_inner();
    let summary_task = summary.task.expect("summary task");
    assert_eq!(summary_task.repeat_rule.as_deref(), Some("every:2:week"));
    assert_eq!(summary_task.travel_minutes_before, Some(30));

    let update_schedule =
        |revision: u64,
         version: u64,
         repeat: Option<v1::task_repeat_rule_patch::Action>,
         travel: Option<v1::task_travel_time_patch::Action>| {
            v1::ExecuteCommandRequest {
                command: Some(v1::CommandEnvelope {
                    client_id: Uuid::new_v4().to_string(),
                    command_id: Uuid::new_v4().to_string(),
                    project_id: project_id.to_string(),
                    expected_project_revision: Some(revision),
                    command: Some(v1::command_envelope::Command::UpdateTask(
                        v1::UpdateTaskCommand {
                            task_id: task_id.to_string(),
                            expected_entity_version: version,
                            patch: Some(v1::TaskPatch {
                                title: None,
                                description_markdown: None,
                                status: None,
                                priority: None,
                                assignee_ids: None,
                                planned_on: None,
                                starts_on: None,
                                due_on: None,
                                tags: None,
                                parent_task_id: None,
                                dependency_task_ids: None,
                                time_block: None,
                                reminder: None,
                                repeat: repeat.map(|action| v1::TaskRepeatRulePatch {
                                    action: Some(action),
                                }),
                                travel_time: travel.map(|action| v1::TaskTravelTimePatch {
                                    action: Some(action),
                                }),
                            }),
                        },
                    )),
                }),
            }
        };

    let updated = created_task(
        api.api
            .execute_command(request(
                update_schedule(
                    2,
                    1,
                    Some(v1::task_repeat_rule_patch::Action::Rule(
                        "monthly".to_owned(),
                    )),
                    Some(v1::task_travel_time_patch::Action::MinutesBefore(60)),
                ),
                api.token(admin_id),
            ))
            .await
            .expect("repeat/travel update should commit")
            .into_inner(),
    );
    assert_eq!(updated.repeat_rule.as_deref(), Some("monthly"));
    assert_eq!(updated.travel_minutes_before, Some(60));

    let invalid_repeat = api
        .api
        .execute_command(request(
            update_schedule(
                3,
                2,
                Some(v1::task_repeat_rule_patch::Action::Rule(
                    "hourly".to_owned(),
                )),
                None,
            ),
            api.token(admin_id),
        ))
        .await
        .expect_err("unknown repeat rule must be rejected");
    assert_eq!(invalid_repeat.code(), Code::InvalidArgument);

    let invalid_travel = api
        .api
        .execute_command(request(
            update_schedule(
                3,
                2,
                None,
                Some(v1::task_travel_time_patch::Action::MinutesBefore(6)),
            ),
            api.token(admin_id),
        ))
        .await
        .expect_err("misaligned travel time must be rejected");
    assert_eq!(invalid_travel.code(), Code::InvalidArgument);

    let cleared = created_task(
        api.api
            .execute_command(request(
                update_schedule(
                    3,
                    2,
                    Some(v1::task_repeat_rule_patch::Action::Clear(true)),
                    Some(v1::task_travel_time_patch::Action::Clear(true)),
                ),
                api.token(admin_id),
            ))
            .await
            .expect("repeat/travel clear should commit")
            .into_inner(),
    );
    assert_eq!(cleared.repeat_rule, None);
    assert_eq!(cleared.travel_minutes_before, None);
    assert_eq!(cleared.version, 3);

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn completing_repeating_task_creates_one_next_occurrence() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Admin", true).await;
    let api = TestApi::create(
        db.pool.clone(),
        HashMap::from([(admin_id, "admin-token".to_owned())]),
    );
    let project_id = Uuid::new_v4();
    api.api
        .execute_command(request(
            create_project(project_id, Uuid::new_v4(), "Recurring completion"),
            api.token(admin_id),
        ))
        .await
        .expect("project should be created");
    let task_id = Uuid::new_v4();
    let create = v1::ExecuteCommandRequest {
        command: Some(v1::CommandEnvelope {
            client_id: Uuid::new_v4().to_string(),
            command_id: Uuid::new_v4().to_string(),
            project_id: project_id.to_string(),
            expected_project_revision: Some(1),
            command: Some(v1::command_envelope::Command::CreateTask(
                v1::CreateTaskCommand {
                    task_id: Some(task_id.to_string()),
                    draft: Some(v1::TaskDraft {
                        title: "Biweekly review".to_owned(),
                        description_markdown: "Review open work".to_owned(),
                        status: v1::TaskStatus::Todo as i32,
                        priority: v1::TaskPriority::High as i32,
                        assignee_ids: vec![admin_id.to_string()],
                        planned_on: "2026-12-24".to_owned(),
                        starts_on: Some("2026-12-23".to_owned()),
                        due_on: Some("2026-12-25".to_owned()),
                        tags: vec!["routine".to_owned()],
                        parent_task_id: None,
                        dependency_task_ids: Vec::new(),
                        time_block: Some(v1::TaskTimeBlock {
                            start_minute: 540,
                            duration_minutes: 60,
                        }),
                        reminder_minutes_before: Some(15),
                        repeat_rule: Some("every:2:week".to_owned()),
                        travel_minutes_before: Some(30),
                    }),
                },
            )),
        }),
    };
    created_task(
        api.api
            .execute_command(request(create, api.token(admin_id)))
            .await
            .expect("recurring task should be created")
            .into_inner(),
    );

    let complete = |revision: u64, version: u64| v1::ExecuteCommandRequest {
        command: Some(v1::CommandEnvelope {
            client_id: Uuid::new_v4().to_string(),
            command_id: Uuid::new_v4().to_string(),
            project_id: project_id.to_string(),
            expected_project_revision: Some(revision),
            command: Some(v1::command_envelope::Command::UpdateTask(
                v1::UpdateTaskCommand {
                    task_id: task_id.to_string(),
                    expected_entity_version: version,
                    patch: Some(v1::TaskPatch {
                        title: None,
                        description_markdown: None,
                        status: Some(v1::TaskStatus::Done as i32),
                        priority: None,
                        assignee_ids: None,
                        planned_on: None,
                        starts_on: None,
                        due_on: None,
                        tags: None,
                        parent_task_id: None,
                        dependency_task_ids: None,
                        time_block: None,
                        reminder: None,
                        repeat: None,
                        travel_time: None,
                    }),
                },
            )),
        }),
    };

    let response = api
        .api
        .execute_command(request(complete(2, 1), api.token(admin_id)))
        .await
        .expect("completion should commit")
        .into_inner();
    let changes = response
        .result
        .as_ref()
        .and_then(|result| result.event.as_ref())
        .expect("event")
        .changes
        .clone();
    assert_eq!(changes.len(), 2);
    assert!(matches!(
        changes[0].change.as_ref(),
        Some(v1::change::Change::TaskUpserted(change))
            if change.task.as_ref().is_some_and(|task| task.status == v1::TaskStatus::Done as i32)
    ));
    let next_from_event = match changes[1].change.as_ref() {
        Some(v1::change::Change::TaskUpserted(change)) => {
            change.task.as_ref().expect("next occurrence task")
        }
        other => panic!("expected created next occurrence, got {other:?}"),
    };
    assert_ne!(next_from_event.id, task_id.to_string());
    assert_eq!(next_from_event.status, v1::TaskStatus::Todo as i32);
    assert_eq!(next_from_event.planned_on, "2027-01-07");
    assert_eq!(next_from_event.starts_on.as_deref(), Some("2027-01-06"));
    assert_eq!(next_from_event.due_on.as_deref(), Some("2027-01-08"));
    assert_eq!(next_from_event.title, "Biweekly review");
    assert_eq!(next_from_event.description_markdown, "Review open work");
    assert_eq!(next_from_event.priority, v1::TaskPriority::High as i32);
    assert_eq!(next_from_event.assignee_ids, vec![admin_id.to_string()]);
    assert_eq!(next_from_event.tags, vec!["routine".to_owned()]);
    assert_eq!(next_from_event.repeat_rule.as_deref(), Some("every:2:week"));
    assert_eq!(next_from_event.travel_minutes_before, Some(30));
    assert_eq!(next_from_event.reminder_minutes_before, Some(15));
    assert_eq!(
        next_from_event
            .time_block
            .as_ref()
            .map(|block| block.start_minute),
        Some(540)
    );

    // Reopen and complete the original again. The deterministic next-occurrence
    // identity prevents a duplicate while the first next instance still exists.
    let reopened = created_task(
        api.api
            .execute_command(request(
                v1::ExecuteCommandRequest {
                    command: Some(v1::CommandEnvelope {
                        client_id: Uuid::new_v4().to_string(),
                        command_id: Uuid::new_v4().to_string(),
                        project_id: project_id.to_string(),
                        expected_project_revision: Some(3),
                        command: Some(v1::command_envelope::Command::UpdateTask(
                            v1::UpdateTaskCommand {
                                task_id: task_id.to_string(),
                                expected_entity_version: 2,
                                patch: Some(v1::TaskPatch {
                                    title: None,
                                    description_markdown: None,
                                    status: Some(v1::TaskStatus::Todo as i32),
                                    priority: None,
                                    assignee_ids: None,
                                    planned_on: None,
                                    starts_on: None,
                                    due_on: None,
                                    tags: None,
                                    parent_task_id: None,
                                    dependency_task_ids: None,
                                    time_block: None,
                                    reminder: None,
                                    repeat: None,
                                    travel_time: None,
                                }),
                            },
                        )),
                    }),
                },
                api.token(admin_id),
            ))
            .await
            .expect("reopen should commit")
            .into_inner(),
    );
    assert_eq!(reopened.version, 3);
    let second_completion = api
        .api
        .execute_command(request(complete(4, 3), api.token(admin_id)))
        .await
        .expect("second completion should commit")
        .into_inner();
    let second_changes = second_completion
        .result
        .and_then(|result| result.event)
        .expect("event")
        .changes;
    assert_eq!(second_changes.len(), 1);

    let snapshot = api
        .api
        .get_project_snapshot(request(
            v1::GetProjectSnapshotRequest {
                project_id: project_id.to_string(),
            },
            api.token(admin_id),
        ))
        .await
        .expect("snapshot should succeed")
        .into_inner();
    assert_eq!(snapshot.tasks.len(), 2);

    db.cleanup().await;
}
