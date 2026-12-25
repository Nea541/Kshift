use std::collections::HashMap;

use contract::{error_detail, v1, KshiftService};
use kshift_server::github::repository;
use tonic::Code;
use uuid::Uuid;

mod common;
use common::*;

fn create_workspace_command(
    client_id: Uuid,
    command_id: Uuid,
    workspace_id: Uuid,
    expected_workspace_version: Option<u64>,
    name: &str,
    color_hex: &str,
) -> v1::ExecuteWorkspaceCommandRequest {
    v1::ExecuteWorkspaceCommandRequest {
        command: Some(v1::WorkspaceCommandEnvelope {
            client_id: client_id.to_string(),
            command_id: command_id.to_string(),
            workspace_id: workspace_id.to_string(),
            expected_workspace_version,
            command: Some(v1::workspace_command_envelope::Command::CreateWorkspace(
                v1::CreateWorkspaceCommand {
                    name: name.to_owned(),
                    color_hex: color_hex.to_owned(),
                },
            )),
        }),
    }
}

fn update_workspace_command(
    client_id: Uuid,
    command_id: Uuid,
    workspace_id: Uuid,
    expected_workspace_version: u64,
    name: Option<&str>,
    color_hex: Option<&str>,
) -> v1::ExecuteWorkspaceCommandRequest {
    v1::ExecuteWorkspaceCommandRequest {
        command: Some(v1::WorkspaceCommandEnvelope {
            client_id: client_id.to_string(),
            command_id: command_id.to_string(),
            workspace_id: workspace_id.to_string(),
            expected_workspace_version: Some(expected_workspace_version),
            command: Some(v1::workspace_command_envelope::Command::UpdateWorkspace(
                v1::UpdateWorkspaceCommand {
                    name: name.map(str::to_owned),
                    color_hex: color_hex.map(str::to_owned),
                },
            )),
        }),
    }
}

fn upsert_member_command(
    client_id: Uuid,
    command_id: Uuid,
    workspace_id: Uuid,
    expected_workspace_version: u64,
    user_id: Uuid,
    role: v1::WorkspaceRole,
) -> v1::ExecuteWorkspaceCommandRequest {
    v1::ExecuteWorkspaceCommandRequest {
        command: Some(v1::WorkspaceCommandEnvelope {
            client_id: client_id.to_string(),
            command_id: command_id.to_string(),
            workspace_id: workspace_id.to_string(),
            expected_workspace_version: Some(expected_workspace_version),
            command: Some(
                v1::workspace_command_envelope::Command::UpsertWorkspaceMember(
                    v1::UpsertWorkspaceMemberCommand {
                        user_id: user_id.to_string(),
                        role: role as i32,
                    },
                ),
            ),
        }),
    }
}

fn remove_member_command(
    client_id: Uuid,
    command_id: Uuid,
    workspace_id: Uuid,
    expected_workspace_version: u64,
    user_id: Uuid,
) -> v1::ExecuteWorkspaceCommandRequest {
    v1::ExecuteWorkspaceCommandRequest {
        command: Some(v1::WorkspaceCommandEnvelope {
            client_id: client_id.to_string(),
            command_id: command_id.to_string(),
            workspace_id: workspace_id.to_string(),
            expected_workspace_version: Some(expected_workspace_version),
            command: Some(
                v1::workspace_command_envelope::Command::RemoveWorkspaceMember(
                    v1::RemoveWorkspaceMemberCommand {
                        user_id: user_id.to_string(),
                    },
                ),
            ),
        }),
    }
}

fn create_project_command(
    project_id: Uuid,
    workspace_id: Option<Uuid>,
    command_id: Uuid,
    name: &str,
) -> v1::ExecuteCommandRequest {
    v1::ExecuteCommandRequest {
        command: Some(v1::CommandEnvelope {
            client_id: Uuid::new_v4().to_string(),
            command_id: command_id.to_string(),
            project_id: project_id.to_string(),
            expected_project_revision: None,
            command: Some(v1::command_envelope::Command::CreateProject(
                v1::CreateProjectCommand {
                    name: name.to_owned(),
                    time_zone: "UTC".to_owned(),
                    workspace_id: workspace_id.map(|value| value.to_string()),
                },
            )),
        }),
    }
}

fn workspace_result(response: v1::ExecuteWorkspaceCommandResponse) -> v1::WorkspaceCommandResult {
    response.result.expect("workspace command result")
}

fn created_project(response: v1::ExecuteCommandResponse) -> v1::Project {
    let result = response.result.expect("command result");
    let event = result.event.expect("command event");
    let change = event
        .changes
        .into_iter()
        .next()
        .and_then(|change| change.change)
        .expect("event change");
    match change {
        v1::change::Change::ProjectUpserted(change) => change
            .project
            .expect("project upsert should contain a project"),
        other => panic!("expected project upsert, got {other:?}"),
    }
}

#[allow(clippy::result_large_err)]
async fn execute_workspace(
    api: &TestApi,
    token: &str,
    command: v1::ExecuteWorkspaceCommandRequest,
) -> Result<v1::ExecuteWorkspaceCommandResponse, tonic::Status> {
    KshiftService::execute_workspace_command(&api.api, request(command, token))
        .await
        .map(|response| response.into_inner())
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn personal_workspace_is_created_idempotently_and_listed_first() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let user_id = Uuid::new_v4();
    sqlx::query(
        "INSERT INTO kshift.app_user(id, display_name, is_admin, is_active) VALUES ($1, 'Lazy User', false, true)",
    )
    .bind(user_id)
    .execute(&db.pool)
    .await
    .unwrap();
    let api = TestApi::create(
        db.pool.clone(),
        HashMap::from([(user_id, "lazy-token".to_owned())]),
    );

    let first = KshiftService::list_workspaces(
        &api.api,
        request(v1::ListWorkspacesRequest {}, api.token(user_id)),
    )
    .await
    .expect("workspace list should create the personal workspace")
    .into_inner();
    assert_eq!(first.workspaces.len(), 1);
    assert_eq!(first.access.len(), 1);
    let workspace = &first.workspaces[0];
    assert_eq!(workspace.name, "个人空间");
    assert_eq!(workspace.kind, v1::WorkspaceKind::Personal as i32);
    assert_eq!(workspace.color_hex, "#0A84FF");
    assert_eq!(workspace.version, 1);
    assert_eq!(first.access[0].workspace_id, workspace.id);
    assert_eq!(first.access[0].role, v1::WorkspaceRole::Owner as i32);

    let second = KshiftService::list_workspaces(
        &api.api,
        request(v1::ListWorkspacesRequest {}, api.token(user_id)),
    )
    .await
    .expect("personal workspace list should be idempotent")
    .into_inner();
    assert_eq!(second.workspaces, first.workspaces);
    assert_eq!(second.access, first.access);

    let counts: (i64, i64) = sqlx::query_as(
        r#"
        SELECT
            (SELECT COUNT(*) FROM kshift.workspace WHERE personal_owner_id = $1),
            (SELECT COUNT(*) FROM kshift.workspace_member wm
             JOIN kshift.workspace w ON w.id = wm.workspace_id
             WHERE w.personal_owner_id = $1 AND wm.user_id = $1 AND wm.role = 'owner')
        "#,
    )
    .bind(user_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(counts, (1, 1));

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn personal_workspace_only_allows_owner_in_service_snapshots_and_database() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let owner = Uuid::new_v4();
    let outsider = Uuid::new_v4();
    db.seed_user(owner, "Personal Owner", false).await;
    db.seed_user(outsider, "Outside User", false).await;
    let api = TestApi::create(
        db.pool.clone(),
        HashMap::from([
            (owner, "personal-owner-token".to_owned()),
            (outsider, "outside-token".to_owned()),
        ]),
    );

    let personal_workspace_id: Uuid =
        sqlx::query_scalar("SELECT id FROM kshift.workspace WHERE personal_owner_id = $1")
            .bind(owner)
            .fetch_one(&db.pool)
            .await
            .unwrap();

    let workspace_members: Vec<(Uuid, String)> = sqlx::query_as(
        "SELECT user_id, role FROM kshift.workspace_member WHERE workspace_id = $1 ORDER BY user_id",
    )
    .bind(personal_workspace_id)
    .fetch_all(&db.pool)
    .await
    .unwrap();
    assert_eq!(
        workspace_members,
        vec![(owner, "owner".to_owned())],
        "personal workspace must persist exactly one owner membership"
    );

    let project_id = Uuid::new_v4();
    let project = created_project(
        KshiftService::execute_command(
            &api.api,
            request(
                create_project_command(project_id, None, Uuid::new_v4(), "Personal Project"),
                api.token(owner),
            ),
        )
        .await
        .expect("personal owner should create a project")
        .into_inner(),
    );
    assert_eq!(project.workspace_id, personal_workspace_id.to_string());

    let rejected_project_member = KshiftService::execute_command(
        &api.api,
        request(
            add_member(
                project_id,
                Uuid::new_v4(),
                outsider,
                v1::ProjectRole::Viewer,
                1,
            ),
            api.token(owner),
        ),
    )
    .await
    .expect_err("non-workspace member must not become a personal project member");
    assert_eq!(rejected_project_member.code(), Code::FailedPrecondition);

    let rejected_workspace_member = execute_workspace(
        &api,
        api.token(owner),
        upsert_member_command(
            Uuid::new_v4(),
            Uuid::new_v4(),
            personal_workspace_id,
            1,
            outsider,
            v1::WorkspaceRole::Member,
        ),
    )
    .await
    .expect_err("personal workspace command must reject other members");
    assert_eq!(rejected_workspace_member.code(), Code::FailedPrecondition);

    let db_workspace_error = sqlx::query(
        r#"
        INSERT INTO kshift.workspace_member (
            workspace_id, user_id, role, created_at, updated_at
        )
        VALUES ($1, $2, 'member', now(), now())
        "#,
    )
    .bind(personal_workspace_id)
    .bind(outsider)
    .execute(&db.pool)
    .await
    .expect_err("database trigger must reject non-owner personal membership");
    assert!(
        db_workspace_error
            .to_string()
            .contains("personal workspace only permits its owner"),
        "unexpected database error: {db_workspace_error}"
    );

    let db_project_error = sqlx::query(
        r#"
        INSERT INTO kshift.project_member (
            project_id, user_id, role, created_at, updated_at
        )
        VALUES ($1, $2, 'editor', now(), now())
        "#,
    )
    .bind(project_id)
    .bind(outsider)
    .execute(&db.pool)
    .await
    .expect_err("database trigger must reject project member outside workspace");
    assert!(
        db_project_error
            .to_string()
            .contains("project member must belong to the project workspace"),
        "unexpected database error: {db_project_error}"
    );

    let workspace_snapshot = KshiftService::get_workspace_snapshot(
        &api.api,
        request(
            v1::GetWorkspaceSnapshotRequest {
                workspace_id: personal_workspace_id.to_string(),
            },
            api.token(owner),
        ),
    )
    .await
    .expect("personal owner should read workspace snapshot")
    .into_inner();
    assert_eq!(workspace_snapshot.members.len(), 1);
    assert_eq!(workspace_snapshot.members[0].user_id, owner.to_string());
    assert_eq!(workspace_snapshot.users.len(), 1);
    assert_eq!(workspace_snapshot.users[0].id, owner.to_string());

    let project_snapshot = KshiftService::get_project_snapshot(
        &api.api,
        request(
            v1::GetProjectSnapshotRequest {
                project_id: project_id.to_string(),
            },
            api.token(owner),
        ),
    )
    .await
    .expect("personal owner should read project snapshot")
    .into_inner();
    assert_eq!(project_snapshot.members.len(), 1);
    assert_eq!(project_snapshot.members[0].user_id, owner.to_string());
    assert_eq!(project_snapshot.users.len(), 1);
    assert_eq!(project_snapshot.users[0].id, owner.to_string());

    let persisted_counts: (i64, i64) = sqlx::query_as(
        r#"
        SELECT
            (SELECT COUNT(*) FROM kshift.workspace_member
             WHERE workspace_id = $1 AND user_id = $2),
            (SELECT COUNT(*) FROM kshift.project_member
             WHERE project_id = $3 AND user_id = $2)
        "#,
    )
    .bind(personal_workspace_id)
    .bind(outsider)
    .bind(project_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(persisted_counts, (0, 0));

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn workspace_commands_roles_candidates_and_idempotency_are_enforced() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let owner = Uuid::new_v4();
    let admin = Uuid::new_v4();
    let member = Uuid::new_v4();
    let guest = Uuid::new_v4();
    let outsider = Uuid::new_v4();
    let candidate = Uuid::new_v4();
    let new_member = Uuid::new_v4();
    db.seed_user(owner, "Owner", false).await;
    db.seed_user(admin, "Admin", false).await;
    db.seed_user(member, "Member", false).await;
    db.seed_user(guest, "Guest", false).await;
    db.seed_user(outsider, "Outsider", false).await;
    db.seed_user(candidate, "Élodie", false).await;
    db.seed_user(new_member, "New Member", false).await;
    let api = TestApi::create(
        db.pool.clone(),
        HashMap::from([
            (owner, "owner-token".to_owned()),
            (admin, "admin-token".to_owned()),
            (member, "member-token".to_owned()),
            (guest, "guest-token".to_owned()),
            (outsider, "outsider-token".to_owned()),
            (candidate, "candidate-token".to_owned()),
        ]),
    );

    let workspace_id = Uuid::new_v4();
    let created = workspace_result(
        execute_workspace(
            &api,
            api.token(owner),
            create_workspace_command(
                Uuid::new_v4(),
                Uuid::new_v4(),
                workspace_id,
                None,
                "  Launch Team  ",
                "#abcdef",
            ),
        )
        .await
        .expect("create workspace should succeed"),
    );
    assert_eq!(created.workspace_version, 1);
    assert_eq!(created.workspace.as_ref().unwrap().name, "Launch Team");
    assert_eq!(created.workspace.as_ref().unwrap().color_hex, "#ABCDEF");
    assert_eq!(
        created.workspace.as_ref().unwrap().kind,
        v1::WorkspaceKind::Team as i32
    );
    assert!(created.member.is_none());
    assert!(created.removed_user_id.is_none());

    let audit_count: i64 = sqlx::query_scalar(
        "SELECT COUNT(*) FROM kshift.workspace_audit_log WHERE workspace_id = $1 AND command_name = 'workspace_created'",
    )
    .bind(workspace_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(audit_count, 1);

    let mut version = 1_u64;
    for (user, role) in [
        (admin, v1::WorkspaceRole::Admin),
        (member, v1::WorkspaceRole::Member),
        (guest, v1::WorkspaceRole::Guest),
    ] {
        let result = workspace_result(
            execute_workspace(
                &api,
                api.token(owner),
                upsert_member_command(
                    Uuid::new_v4(),
                    Uuid::new_v4(),
                    workspace_id,
                    version,
                    user,
                    role,
                ),
            )
            .await
            .expect("owner should upsert team members"),
        );
        version += 1;
        assert_eq!(result.workspace_version, version);
        assert_eq!(result.member.as_ref().unwrap().user_id, user.to_string());
        assert_eq!(result.member.as_ref().unwrap().role, role as i32);
    }

    let updated_by_admin = workspace_result(
        execute_workspace(
            &api,
            api.token(admin),
            update_workspace_command(
                Uuid::new_v4(),
                Uuid::new_v4(),
                workspace_id,
                version,
                Some("Admin Rename"),
                Some("#00aaff"),
            ),
        )
        .await
        .expect("workspace admin should update configuration"),
    );
    version += 1;
    assert_eq!(updated_by_admin.workspace_version, version);
    assert_eq!(
        updated_by_admin.workspace.as_ref().unwrap().name,
        "Admin Rename"
    );
    assert_eq!(
        updated_by_admin.workspace.as_ref().unwrap().color_hex,
        "#00AAFF"
    );

    let empty_update = execute_workspace(
        &api,
        api.token(admin),
        update_workspace_command(
            Uuid::new_v4(),
            Uuid::new_v4(),
            workspace_id,
            version,
            None,
            None,
        ),
    )
    .await
    .expect_err("empty workspace update must be invalid");
    assert_eq!(empty_update.code(), Code::InvalidArgument);

    // Re-run the denied role checks with valid request shapes to verify the
    // authorization boundary and not merely validation.
    for denied in [
        upsert_member_command(
            Uuid::new_v4(),
            Uuid::new_v4(),
            workspace_id,
            version,
            outsider,
            v1::WorkspaceRole::Owner,
        ),
        upsert_member_command(
            Uuid::new_v4(),
            Uuid::new_v4(),
            workspace_id,
            version,
            member,
            v1::WorkspaceRole::Admin,
        ),
        upsert_member_command(
            Uuid::new_v4(),
            Uuid::new_v4(),
            workspace_id,
            version,
            admin,
            v1::WorkspaceRole::Member,
        ),
    ] {
        let status = execute_workspace(&api, api.token(admin), denied)
            .await
            .expect_err("admin must not modify owners/admins");
        assert_eq!(status.code(), Code::PermissionDenied);
    }

    // Admin can add a new member/guest and can read the full member directory.
    let admin_added = workspace_result(
        execute_workspace(
            &api,
            api.token(admin),
            upsert_member_command(
                Uuid::new_v4(),
                Uuid::new_v4(),
                workspace_id,
                version,
                new_member,
                v1::WorkspaceRole::Member,
            ),
        )
        .await
        .expect("admin should add a member"),
    );
    assert_eq!(
        admin_added.member.as_ref().unwrap().user_id,
        new_member.to_string()
    );
    version += 1;

    let owner_snapshot = KshiftService::get_workspace_snapshot(
        &api.api,
        request(
            v1::GetWorkspaceSnapshotRequest {
                workspace_id: workspace_id.to_string(),
            },
            api.token(owner),
        ),
    )
    .await
    .expect("owner should read full snapshot")
    .into_inner();
    assert_eq!(owner_snapshot.schema_version, "1");
    assert_eq!(owner_snapshot.actor_role, v1::WorkspaceRole::Owner as i32);
    assert!(owner_snapshot.users.len() >= 4);
    assert_eq!(owner_snapshot.users.len(), owner_snapshot.members.len());

    let member_snapshot = KshiftService::get_workspace_snapshot(
        &api.api,
        request(
            v1::GetWorkspaceSnapshotRequest {
                workspace_id: workspace_id.to_string(),
            },
            api.token(member),
        ),
    )
    .await
    .expect("member should read own role")
    .into_inner();
    assert_eq!(member_snapshot.actor_role, v1::WorkspaceRole::Member as i32);
    assert!(member_snapshot.users.is_empty());
    assert!(member_snapshot.members.is_empty());

    let guest_snapshot = KshiftService::get_workspace_snapshot(
        &api.api,
        request(
            v1::GetWorkspaceSnapshotRequest {
                workspace_id: workspace_id.to_string(),
            },
            api.token(guest),
        ),
    )
    .await
    .expect("guest should read own role")
    .into_inner();
    assert_eq!(guest_snapshot.actor_role, v1::WorkspaceRole::Guest as i32);
    assert!(guest_snapshot.users.is_empty());
    assert!(guest_snapshot.members.is_empty());

    let denied_snapshot = KshiftService::get_workspace_snapshot(
        &api.api,
        request(
            v1::GetWorkspaceSnapshotRequest {
                workspace_id: workspace_id.to_string(),
            },
            api.token(outsider),
        ),
    )
    .await
    .expect_err("non-member must not distinguish workspace existence");
    assert_eq!(denied_snapshot.code(), Code::PermissionDenied);

    // NFC + case-folded candidate search excludes existing members.
    let candidates = KshiftService::search_workspace_member_candidates(
        &api.api,
        request(
            v1::SearchWorkspaceMemberCandidatesRequest {
                workspace_id: workspace_id.to_string(),
                query: "e\u{0301}LODIE".to_owned(),
                limit: 20,
            },
            api.token(owner),
        ),
    )
    .await
    .expect("owner should search candidates")
    .into_inner();
    assert_eq!(candidates.candidates.len(), 1);
    assert_eq!(candidates.candidates[0].id, candidate.to_string());

    let candidate_added = workspace_result(
        execute_workspace(
            &api,
            api.token(owner),
            upsert_member_command(
                Uuid::new_v4(),
                Uuid::new_v4(),
                workspace_id,
                version,
                candidate,
                v1::WorkspaceRole::Member,
            ),
        )
        .await
        .expect("owner should add the searched candidate"),
    );
    assert_eq!(
        candidate_added.member.as_ref().unwrap().user_id,
        candidate.to_string()
    );
    let persisted_role: Option<String> = sqlx::query_scalar(
        "SELECT role FROM kshift.workspace_member WHERE workspace_id = $1 AND user_id = $2",
    )
    .bind(workspace_id)
    .bind(candidate)
    .fetch_optional(&db.pool)
    .await
    .unwrap();
    assert_eq!(persisted_role.as_deref(), Some("member"));
    let persisted_audit: i64 = sqlx::query_scalar(
        r#"
        SELECT COUNT(*)
        FROM kshift.workspace_audit_log
        WHERE workspace_id = $1
          AND command_name = 'workspace_member_upserted'
          AND target_user_id = $2
        "#,
    )
    .bind(workspace_id)
    .bind(candidate)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(persisted_audit, 1);
    version += 1;

    // The candidate is now a member and therefore disappears from candidates.
    let candidates = KshiftService::search_workspace_member_candidates(
        &api.api,
        request(
            v1::SearchWorkspaceMemberCandidatesRequest {
                workspace_id: workspace_id.to_string(),
                query: "ÉLODIE".to_owned(),
                limit: 20,
            },
            api.token(owner),
        ),
    )
    .await
    .expect("owner should search candidates")
    .into_inner();
    assert!(candidates.candidates.is_empty());

    let invalid_limit = KshiftService::search_workspace_member_candidates(
        &api.api,
        request(
            v1::SearchWorkspaceMemberCandidatesRequest {
                workspace_id: workspace_id.to_string(),
                query: String::new(),
                limit: 51,
            },
            api.token(owner),
        ),
    )
    .await
    .expect_err("limit above 50 must be invalid");
    assert_eq!(invalid_limit.code(), Code::InvalidArgument);

    let personal_id: Uuid =
        sqlx::query_scalar("SELECT id FROM kshift.workspace WHERE personal_owner_id = $1")
            .bind(owner)
            .fetch_one(&db.pool)
            .await
            .unwrap();
    let personal_candidates = KshiftService::search_workspace_member_candidates(
        &api.api,
        request(
            v1::SearchWorkspaceMemberCandidatesRequest {
                workspace_id: personal_id.to_string(),
                query: String::new(),
                limit: 0,
            },
            api.token(owner),
        ),
    )
    .await
    .expect_err("personal workspace cannot add members");
    assert_eq!(personal_candidates.code(), Code::FailedPrecondition);

    let personal_upsert = execute_workspace(
        &api,
        api.token(owner),
        upsert_member_command(
            Uuid::new_v4(),
            Uuid::new_v4(),
            personal_id,
            1,
            outsider,
            v1::WorkspaceRole::Member,
        ),
    )
    .await
    .expect_err("personal workspace rejects member writes");
    assert_eq!(personal_upsert.code(), Code::FailedPrecondition);

    let personal_updated = workspace_result(
        execute_workspace(
            &api,
            api.token(owner),
            update_workspace_command(
                Uuid::new_v4(),
                Uuid::new_v4(),
                personal_id,
                1,
                Some("My Private Space"),
                Some("#112233"),
            ),
        )
        .await
        .expect("personal owner can rename their workspace"),
    );
    assert_eq!(personal_updated.workspace_version, 2);
    assert_eq!(
        personal_updated.workspace.as_ref().unwrap().name,
        "My Private Space"
    );

    let stale = execute_workspace(
        &api,
        api.token(owner),
        update_workspace_command(
            Uuid::new_v4(),
            Uuid::new_v4(),
            workspace_id,
            1,
            Some("Stale"),
            None,
        ),
    )
    .await
    .expect_err("stale workspace version must conflict");
    assert_eq!(stale.code(), Code::Aborted);
    let detail = error_detail(&stale).expect("workspace conflict detail");
    assert_eq!(
        detail.workspace_id.as_deref(),
        Some(workspace_id.to_string().as_str())
    );
    assert_eq!(detail.current_workspace_version, Some(version));

    // Idempotent create replay and canonical digest conflict.
    let idem_workspace = Uuid::new_v4();
    let client_id = Uuid::new_v4();
    let command_id = Uuid::new_v4();
    let idem_request = create_workspace_command(
        client_id,
        command_id,
        idem_workspace,
        Some(0),
        "Idempotent Team",
        "#123456",
    );
    let first = workspace_result(
        execute_workspace(&api, api.token(owner), idem_request.clone())
            .await
            .expect("first create should succeed"),
    );
    let replay = workspace_result(
        execute_workspace(&api, api.token(owner), idem_request.clone())
            .await
            .expect("identical replay should succeed"),
    );
    assert_eq!(first, replay);
    let idem_audits: i64 = sqlx::query_scalar(
        "SELECT COUNT(*) FROM kshift.workspace_audit_log WHERE workspace_id = $1",
    )
    .bind(idem_workspace)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(idem_audits, 1);

    let changed = create_workspace_command(
        client_id,
        command_id,
        idem_workspace,
        Some(0),
        "Changed Team",
        "#123456",
    );
    let conflict = execute_workspace(&api, api.token(owner), changed)
        .await
        .expect_err("same key with a different request must conflict");
    assert_eq!(conflict.code(), Code::AlreadyExists);

    let different_actor = execute_workspace(&api, api.token(outsider), idem_request)
        .await
        .expect_err("same key from a different actor must conflict");
    assert_eq!(different_actor.code(), Code::AlreadyExists);

    let nonzero_create = execute_workspace(
        &api,
        api.token(owner),
        create_workspace_command(
            Uuid::new_v4(),
            Uuid::new_v4(),
            Uuid::new_v4(),
            Some(1),
            "Invalid Version",
            "#123456",
        ),
    )
    .await
    .expect_err("create expected version must be absent or zero");
    assert_eq!(nonzero_create.code(), Code::InvalidArgument);

    let reused_id = execute_workspace(
        &api,
        api.token(owner),
        create_workspace_command(
            Uuid::new_v4(),
            Uuid::new_v4(),
            idem_workspace,
            None,
            "Reused ID",
            "#123456",
        ),
    )
    .await
    .expect_err("reusing a workspace id must conflict");
    assert_eq!(reused_id.code(), Code::AlreadyExists);

    let listed = KshiftService::list_workspaces(
        &api.api,
        request(v1::ListWorkspacesRequest {}, api.token(owner)),
    )
    .await
    .expect("workspace list should succeed")
    .into_inner();
    assert_eq!(listed.workspaces.len(), listed.access.len());
    assert_eq!(
        listed.workspaces[0].kind,
        v1::WorkspaceKind::Personal as i32
    );
    let mut seen = std::collections::HashSet::new();
    for workspace in &listed.workspaces {
        assert!(seen.insert(workspace.id.clone()), "duplicate workspace");
    }
    let team_names = listed
        .workspaces
        .iter()
        .filter(|workspace| workspace.kind == v1::WorkspaceKind::Team as i32)
        .map(|workspace| workspace.name.clone())
        .collect::<Vec<_>>();
    let mut sorted_team_names = team_names.clone();
    sorted_team_names.sort();
    assert_eq!(team_names, sorted_team_names);

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn project_visibility_and_dual_authorization_are_enforced() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let owner = Uuid::new_v4();
    let admin = Uuid::new_v4();
    let member = Uuid::new_v4();
    let guest = Uuid::new_v4();
    let outsider = Uuid::new_v4();
    let owner2 = Uuid::new_v4();
    let project_admin = Uuid::new_v4();
    db.seed_user(owner, "Workspace Owner", false).await;
    db.seed_user(admin, "Workspace Admin", false).await;
    db.seed_user(member, "Workspace Member", false).await;
    db.seed_user(guest, "Workspace Guest", false).await;
    db.seed_user(outsider, "Outsider", false).await;
    db.seed_user(owner2, "Second Owner", false).await;
    db.seed_user(project_admin, "Project Admin", false).await;
    let api = TestApi::create(
        db.pool.clone(),
        HashMap::from([
            (owner, "owner-token".to_owned()),
            (admin, "admin-token".to_owned()),
            (member, "member-token".to_owned()),
            (guest, "guest-token".to_owned()),
            (outsider, "outsider-token".to_owned()),
            (owner2, "owner2-token".to_owned()),
            (project_admin, "project-admin-token".to_owned()),
        ]),
    );

    let ws1 = Uuid::new_v4();
    workspace_result(
        execute_workspace(
            &api,
            api.token(owner),
            create_workspace_command(
                Uuid::new_v4(),
                Uuid::new_v4(),
                ws1,
                None,
                "Workspace One",
                "#111111",
            ),
        )
        .await
        .expect("ws1 should be created"),
    );
    let ws2 = Uuid::new_v4();
    workspace_result(
        execute_workspace(
            &api,
            api.token(owner2),
            create_workspace_command(
                Uuid::new_v4(),
                Uuid::new_v4(),
                ws2,
                None,
                "Workspace Two",
                "#222222",
            ),
        )
        .await
        .expect("ws2 should be created"),
    );

    for (workspace_id, version, user, role) in [
        (ws1, 1, admin, v1::WorkspaceRole::Admin),
        (ws1, 2, member, v1::WorkspaceRole::Member),
        (ws1, 3, guest, v1::WorkspaceRole::Guest),
    ] {
        workspace_result(
            execute_workspace(
                &api,
                api.token(owner),
                upsert_member_command(
                    Uuid::new_v4(),
                    Uuid::new_v4(),
                    workspace_id,
                    version,
                    user,
                    role,
                ),
            )
            .await
            .expect("workspace membership should be seeded"),
        );
    }

    let p1 = Uuid::new_v4();
    let p1_response = KshiftService::execute_command(
        &api.api,
        request(
            create_project_command(p1, Some(ws1), Uuid::new_v4(), "Workspace Project"),
            api.token(owner),
        ),
    )
    .await
    .expect("workspace owner should create a project")
    .into_inner();
    let p1_proto = created_project(p1_response);
    assert_eq!(p1_proto.workspace_id, ws1.to_string());

    let p2 = Uuid::new_v4();
    let p2_proto = created_project(
        KshiftService::execute_command(
            &api.api,
            request(
                create_project_command(p2, Some(ws2), Uuid::new_v4(), "Other Project"),
                api.token(owner2),
            ),
        )
        .await
        .expect("second owner should create in own workspace")
        .into_inner(),
    );
    assert_eq!(p2_proto.workspace_id, ws2.to_string());

    let personal_project = Uuid::new_v4();
    let personal_proto = created_project(
        KshiftService::execute_command(
            &api.api,
            request(
                create_project_command(personal_project, None, Uuid::new_v4(), "Personal"),
                api.token(owner),
            ),
        )
        .await
        .expect("legacy create should land in personal workspace")
        .into_inner(),
    );
    let personal_workspace: Uuid =
        sqlx::query_scalar("SELECT id FROM kshift.workspace WHERE personal_owner_id = $1")
            .bind(owner)
            .fetch_one(&db.pool)
            .await
            .unwrap();
    assert_eq!(personal_proto.workspace_id, personal_workspace.to_string());

    for (actor, workspace_id) in [(owner2, ws1), (member, ws1), (guest, ws1)] {
        let status = KshiftService::execute_command(
            &api.api,
            request(
                create_project_command(
                    Uuid::new_v4(),
                    Some(workspace_id),
                    Uuid::new_v4(),
                    "Denied",
                ),
                api.token(actor),
            ),
        )
        .await
        .expect_err("non-owner/admin cannot create in another workspace or as member/guest");
        assert_eq!(status.code(), Code::PermissionDenied);
    }

    let admin_list = KshiftService::list_projects(
        &api.api,
        request(
            v1::ListProjectsRequest {
                workspace_id: Some(ws1.to_string()),
            },
            api.token(admin),
        ),
    )
    .await
    .expect("workspace admin can see project metadata")
    .into_inner();
    assert_eq!(admin_list.projects.len(), 1);
    assert_eq!(admin_list.projects[0].id, p1.to_string());
    assert_eq!(
        admin_list.access[0].role,
        v1::ProjectRole::Unspecified as i32
    );

    let denied_member_list = KshiftService::list_projects(
        &api.api,
        request(
            v1::ListProjectsRequest {
                workspace_id: Some(ws1.to_string()),
            },
            api.token(member),
        ),
    )
    .await
    .expect("member explicit list succeeds with no joined projects")
    .into_inner();
    assert!(denied_member_list.projects.is_empty());
    assert!(denied_member_list.access.is_empty());

    let cross_workspace_list = KshiftService::list_projects(
        &api.api,
        request(
            v1::ListProjectsRequest {
                workspace_id: Some(ws1.to_string()),
            },
            api.token(owner2),
        ),
    )
    .await
    .expect_err("cross workspace list must not reveal workspace existence");
    assert_eq!(cross_workspace_list.code(), Code::PermissionDenied);

    let admin_legacy_list = KshiftService::list_projects(
        &api.api,
        request(
            v1::ListProjectsRequest { workspace_id: None },
            api.token(admin),
        ),
    )
    .await
    .expect("omitted workspace list succeeds")
    .into_inner();
    assert!(admin_legacy_list.projects.is_empty());

    let owner_legacy_list = KshiftService::list_projects(
        &api.api,
        request(
            v1::ListProjectsRequest { workspace_id: None },
            api.token(owner),
        ),
    )
    .await
    .expect("owner legacy list succeeds")
    .into_inner();
    assert!(owner_legacy_list
        .projects
        .iter()
        .any(|p| p.id == p1.to_string()));
    assert!(owner_legacy_list
        .projects
        .iter()
        .any(|p| p.id == personal_project.to_string()));
    assert!(!owner_legacy_list
        .projects
        .iter()
        .any(|p| p.id == p2.to_string()));

    // Workspace admin can configure project members without being a ProjectMember.
    let added_member = KshiftService::execute_command(
        &api.api,
        request(
            add_member(p1, Uuid::new_v4(), member, v1::ProjectRole::Editor, 1),
            api.token(admin),
        ),
    )
    .await
    .expect("workspace admin can add an active workspace member")
    .into_inner();
    assert_eq!(response_revision(&added_member), 2);

    let non_member_target = KshiftService::execute_command(
        &api.api,
        request(
            add_member(p1, Uuid::new_v4(), outsider, v1::ProjectRole::Viewer, 2),
            api.token(admin),
        ),
    )
    .await
    .expect_err("target must be a workspace member");
    assert_eq!(non_member_target.code(), Code::FailedPrecondition);

    let guest_admin = KshiftService::execute_command(
        &api.api,
        request(
            add_member(p1, Uuid::new_v4(), guest, v1::ProjectRole::Admin, 2),
            api.token(admin),
        ),
    )
    .await
    .expect_err("guest cannot become project admin");
    assert_eq!(guest_admin.code(), Code::PermissionDenied);

    let guest_editor = KshiftService::execute_command(
        &api.api,
        request(
            add_member(p1, Uuid::new_v4(), guest, v1::ProjectRole::Editor, 2),
            api.token(admin),
        ),
    )
    .await
    .expect("guest may be a project editor")
    .into_inner();
    assert_eq!(response_revision(&guest_editor), 3);

    let member_cannot_manage = KshiftService::execute_command(
        &api.api,
        request(
            add_member(
                p1,
                Uuid::new_v4(),
                project_admin,
                v1::ProjectRole::Viewer,
                3,
            ),
            api.token(member),
        ),
    )
    .await
    .expect_err("a project editor cannot manage project members");
    assert_eq!(member_cannot_manage.code(), Code::PermissionDenied);

    workspace_result(
        execute_workspace(
            &api,
            api.token(owner),
            upsert_member_command(
                Uuid::new_v4(),
                Uuid::new_v4(),
                ws1,
                4,
                project_admin,
                v1::WorkspaceRole::Member,
            ),
        )
        .await
        .expect("owner should add project admin as workspace member"),
    );
    let project_admin_added = KshiftService::execute_command(
        &api.api,
        request(
            add_member(p1, Uuid::new_v4(), project_admin, v1::ProjectRole::Admin, 3),
            api.token(owner),
        ),
    )
    .await
    .expect("workspace owner can grant project admin")
    .into_inner();
    assert_eq!(response_revision(&project_admin_added), 4);

    let project_admin_manages = KshiftService::execute_command(
        &api.api,
        request(
            add_member(p1, Uuid::new_v4(), guest, v1::ProjectRole::Viewer, 4),
            api.token(project_admin),
        ),
    )
    .await
    .expect("project admin can manage a workspace member project role")
    .into_inner();
    assert_eq!(response_revision(&project_admin_manages), 5);

    let task = created_task(
        KshiftService::execute_command(
            &api.api,
            request(
                create_task_with_assignees(
                    p1,
                    Uuid::new_v4(),
                    "Dual boundary task",
                    5,
                    vec![member],
                ),
                api.token(owner),
            ),
        )
        .await
        .expect("owner project admin should create a task")
        .into_inner(),
    );
    let task_id = Uuid::parse_str(&task.id).unwrap();

    let admin_snapshot = KshiftService::get_project_snapshot(
        &api.api,
        request(
            v1::GetProjectSnapshotRequest {
                project_id: p1.to_string(),
            },
            api.token(admin),
        ),
    )
    .await
    .expect_err("workspace admin without ProjectMember cannot read tasks");
    assert_eq!(admin_snapshot.code(), Code::PermissionDenied);

    let admin_task = KshiftService::get_task(
        &api.api,
        request(
            v1::GetTaskRequest {
                project_id: p1.to_string(),
                task_id: task_id.to_string(),
            },
            api.token(admin),
        ),
    )
    .await
    .expect_err("workspace admin without ProjectMember cannot read task summary");
    assert_eq!(admin_task.code(), Code::PermissionDenied);

    let admin_history = KshiftService::get_task_history(
        &api.api,
        request(
            v1::GetTaskHistoryRequest {
                project_id: p1.to_string(),
                task_id: task_id.to_string(),
            },
            api.token(admin),
        ),
    )
    .await
    .expect_err("workspace admin without ProjectMember cannot read audit");
    assert_eq!(admin_history.code(), Code::PermissionDenied);

    let admin_plan = KshiftService::get_plan_depth_snapshot(
        &api.api,
        request(
            v1::GetPlanDepthSnapshotRequest {
                project_id: p1.to_string(),
            },
            api.token(admin),
        ),
    )
    .await
    .expect_err("workspace admin without ProjectMember cannot read plan depth");
    assert_eq!(admin_plan.code(), Code::PermissionDenied);

    let member_snapshot = KshiftService::get_project_snapshot(
        &api.api,
        request(
            v1::GetProjectSnapshotRequest {
                project_id: p1.to_string(),
            },
            api.token(member),
        ),
    )
    .await
    .expect("workspace member with ProjectMember can read")
    .into_inner();
    assert_eq!(
        member_snapshot.project.as_ref().unwrap().workspace_id,
        ws1.to_string()
    );

    let guest_snapshot = KshiftService::get_project_snapshot(
        &api.api,
        request(
            v1::GetProjectSnapshotRequest {
                project_id: p1.to_string(),
            },
            api.token(guest),
        ),
    )
    .await
    .expect("guest with explicit project role can read")
    .into_inner();
    assert_eq!(guest_snapshot.project.as_ref().unwrap().id, p1.to_string());

    let outside_read = KshiftService::get_project_snapshot(
        &api.api,
        request(
            v1::GetProjectSnapshotRequest {
                project_id: p1.to_string(),
            },
            api.token(owner2),
        ),
    )
    .await
    .expect_err("cross workspace project read must be denied");
    assert_eq!(outside_read.code(), Code::PermissionDenied);

    assert_eq!(
        repository::project_role(&db.pool, admin, p1)
            .await
            .expect_err("workspace admin has no GitHub project role")
            .to_status()
            .code(),
        Code::PermissionDenied
    );
    assert_eq!(
        repository::project_role(&db.pool, member, p1)
            .await
            .expect("member project role should resolve"),
        domain::ProjectRole::Editor
    );

    let owner_explicit = KshiftService::list_projects(
        &api.api,
        request(
            v1::ListProjectsRequest {
                workspace_id: Some(ws1.to_string()),
            },
            api.token(owner),
        ),
    )
    .await
    .expect("owner explicit list")
    .into_inner();
    assert_eq!(owner_explicit.projects.len(), 1);
    assert_eq!(owner_explicit.access[0].role, v1::ProjectRole::Admin as i32);

    let member_explicit = KshiftService::list_projects(
        &api.api,
        request(
            v1::ListProjectsRequest {
                workspace_id: Some(ws1.to_string()),
            },
            api.token(member),
        ),
    )
    .await
    .expect("member explicit list")
    .into_inner();
    assert_eq!(member_explicit.projects[0].id, p1.to_string());
    assert_eq!(
        member_explicit.access[0].role,
        v1::ProjectRole::Editor as i32
    );

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn last_owner_and_member_removal_cleanup_are_transactional() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let owner = Uuid::new_v4();
    let admin = Uuid::new_v4();
    let member = Uuid::new_v4();
    let guest = Uuid::new_v4();
    let outsider = Uuid::new_v4();
    db.seed_user(owner, "Owner", false).await;
    db.seed_user(admin, "Admin", false).await;
    db.seed_user(member, "Member", false).await;
    db.seed_user(guest, "Guest", false).await;
    db.seed_user(outsider, "Outsider", false).await;
    let api = TestApi::create(
        db.pool.clone(),
        HashMap::from([
            (owner, "owner-token".to_owned()),
            (admin, "admin-token".to_owned()),
            (member, "member-token".to_owned()),
            (guest, "guest-token".to_owned()),
            (outsider, "outsider-token".to_owned()),
        ]),
    );

    let workspace_id = Uuid::new_v4();
    workspace_result(
        execute_workspace(
            &api,
            api.token(owner),
            create_workspace_command(
                Uuid::new_v4(),
                Uuid::new_v4(),
                workspace_id,
                None,
                "Removal Team",
                "#333333",
            ),
        )
        .await
        .expect("workspace should be created"),
    );
    for (version, user, role) in [
        (1, admin, v1::WorkspaceRole::Admin),
        (2, member, v1::WorkspaceRole::Member),
        (3, guest, v1::WorkspaceRole::Guest),
    ] {
        workspace_result(
            execute_workspace(
                &api,
                api.token(owner),
                upsert_member_command(
                    Uuid::new_v4(),
                    Uuid::new_v4(),
                    workspace_id,
                    version,
                    user,
                    role,
                ),
            )
            .await
            .expect("member should be added"),
        );
    }
    let current_workspace_version = 4_u64;

    let project_id = Uuid::new_v4();
    created_project(
        KshiftService::execute_command(
            &api.api,
            request(
                create_project_command(
                    project_id,
                    Some(workspace_id),
                    Uuid::new_v4(),
                    "Removal Project",
                ),
                api.token(owner),
            ),
        )
        .await
        .expect("project should be created")
        .into_inner(),
    );
    let added = KshiftService::execute_command(
        &api.api,
        request(
            add_member(
                project_id,
                Uuid::new_v4(),
                member,
                v1::ProjectRole::Editor,
                1,
            ),
            api.token(owner),
        ),
    )
    .await
    .expect("member should join project")
    .into_inner();
    assert_eq!(response_revision(&added), 2);

    let task = created_task(
        KshiftService::execute_command(
            &api.api,
            request(
                create_task_with_assignees(
                    project_id,
                    Uuid::new_v4(),
                    "Assigned before removal",
                    2,
                    vec![member],
                ),
                api.token(owner),
            ),
        )
        .await
        .expect("task should be assigned to member")
        .into_inner(),
    );
    let task_id = Uuid::parse_str(&task.id).unwrap();

    // Fake GitHub permission cache and binding under the workspace project.
    let connection = Uuid::new_v4();
    let repository_id = Uuid::new_v4();
    let binding = Uuid::new_v4();
    let identity = Uuid::new_v4();
    sqlx::query(
        r#"
        INSERT INTO kshift.github_connection(
            id, host, web_base, rest_base, graphql_url, provider_version,
            capability_profile, app_id, client_id, installation_id,
            app_private_key_ref, client_secret_ref, state, created_by,
            created_at, updated_at
        ) VALUES (
            $1, 'github.com', 'https://github.com', 'https://api.github.com',
            'https://api.github.com/graphql', 'v1', 'test', 1, 'removal-client',
            7001, 'file:/tmp/app.pem', 'file:/tmp/client-secret', 'active', $2, now(), now()
        )
        "#,
    )
    .bind(connection)
    .bind(owner)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        r#"
        INSERT INTO kshift.github_repository(
            id, connection_id, repository_id, full_name, visibility,
            default_branch, archived, allowlisted, source_url, created_at, updated_at
        ) VALUES (
            $1, $2, 42, 'wyz541/removal', 'private', 'main', false, true,
            'https://github.com/wyz541/removal', now(), now()
        )
        "#,
    )
    .bind(repository_id)
    .bind(connection)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        r#"
        INSERT INTO kshift.github_project_binding(
            id, project_id, connection_id, repository_uuid, role, is_primary,
            state, freshness, projection_revision, version, created_by,
            created_at, updated_at
        ) VALUES ($1, $2, $3, $4, 'read', true, 'enabled', 'fresh', 1, 1, $5, now(), now())
        "#,
    )
    .bind(binding)
    .bind(project_id)
    .bind(connection)
    .bind(repository_id)
    .bind(owner)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        r#"
        INSERT INTO kshift.github_user_identity(
            id, user_id, connection_id, host, github_user_id, login, state,
            access_secret_ref, refresh_secret_ref, access_expires_at,
            refresh_expires_at, granted_permissions, refresh_generation,
            last_verified_at, created_at, updated_at
        ) VALUES (
            $1, $2, $3, 'github.com', 1001, 'member-login', 'active',
            'envelope:access', 'envelope:refresh', now() + interval '1 hour',
            now() + interval '30 days', '{}'::jsonb, 0, now(), now(), now()
        )
        "#,
    )
    .bind(identity)
    .bind(member)
    .bind(connection)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        r#"
        INSERT INTO kshift.github_repository_access(
            user_identity_id, repository_uuid, effective_access,
            permission_sha256, checked_at
        ) VALUES ($1, $2, 'admin', decode(repeat('00', 32), 'hex'), now())
        "#,
    )
    .bind(identity)
    .bind(repository_id)
    .execute(&db.pool)
    .await
    .unwrap();

    let owner_downgrade = execute_workspace(
        &api,
        api.token(owner),
        upsert_member_command(
            Uuid::new_v4(),
            Uuid::new_v4(),
            workspace_id,
            current_workspace_version,
            owner,
            v1::WorkspaceRole::Member,
        ),
    )
    .await
    .expect_err("last owner cannot be downgraded");
    assert_eq!(owner_downgrade.code(), Code::FailedPrecondition);

    let owner_remove = execute_workspace(
        &api,
        api.token(owner),
        remove_member_command(
            Uuid::new_v4(),
            Uuid::new_v4(),
            workspace_id,
            current_workspace_version,
            owner,
        ),
    )
    .await
    .expect_err("last owner cannot be removed");
    assert_eq!(owner_remove.code(), Code::FailedPrecondition);

    let admin_remove_owner = execute_workspace(
        &api,
        api.token(admin),
        remove_member_command(
            Uuid::new_v4(),
            Uuid::new_v4(),
            workspace_id,
            current_workspace_version,
            owner,
        ),
    )
    .await
    .expect_err("admin cannot remove an owner");
    assert_eq!(admin_remove_owner.code(), Code::PermissionDenied);

    let admin_remove_self = execute_workspace(
        &api,
        api.token(admin),
        remove_member_command(
            Uuid::new_v4(),
            Uuid::new_v4(),
            workspace_id,
            current_workspace_version,
            admin,
        ),
    )
    .await
    .expect_err("admin must not remove an admin role");
    assert_eq!(admin_remove_self.code(), Code::PermissionDenied);

    let active_remove = execute_workspace(
        &api,
        api.token(owner),
        remove_member_command(
            Uuid::new_v4(),
            Uuid::new_v4(),
            workspace_id,
            current_workspace_version,
            member,
        ),
    )
    .await
    .expect_err("active task assignment must block member removal");
    assert_eq!(active_remove.code(), Code::FailedPrecondition);

    let still_member: (i64, i64, i64, i64) = sqlx::query_as(
        r#"
        SELECT
            (SELECT COUNT(*) FROM kshift.workspace_member WHERE workspace_id = $1 AND user_id = $2),
            (SELECT COUNT(*) FROM kshift.project_member WHERE project_id = $3 AND user_id = $2),
            (SELECT COUNT(*) FROM kshift.task_assignee WHERE task_id = $4 AND user_id = $2),
            (SELECT COUNT(*) FROM kshift.github_repository_access WHERE user_identity_id = $5)
        "#,
    )
    .bind(workspace_id)
    .bind(member)
    .bind(project_id)
    .bind(task_id)
    .bind(identity)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(still_member, (1, 1, 1, 1));

    KshiftService::execute_command(
        &api.api,
        request(
            batch_update_status(
                project_id,
                Uuid::new_v4(),
                vec![(task_id, 1)],
                v1::TaskStatus::Done,
                3,
            ),
            api.token(owner),
        ),
    )
    .await
    .expect("task should complete");

    let pipeline_before_remove: i64 = sqlx::query_scalar(
        "SELECT revision FROM kshift.pipeline_cache_revision WHERE project_id = $1",
    )
    .bind(project_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();

    let removed = workspace_result(
        execute_workspace(
            &api,
            api.token(owner),
            remove_member_command(
                Uuid::new_v4(),
                Uuid::new_v4(),
                workspace_id,
                current_workspace_version,
                member,
            ),
        )
        .await
        .expect("member with no active assignments should be removed"),
    );
    assert_eq!(removed.workspace_version, current_workspace_version + 1);
    assert_eq!(
        removed.removed_user_id.as_deref(),
        Some(member.to_string().as_str())
    );

    let after_remove: (i64, i64, i64, i64) = sqlx::query_as(
        r#"
        SELECT
            (SELECT COUNT(*) FROM kshift.workspace_member WHERE workspace_id = $1 AND user_id = $2),
            (SELECT COUNT(*) FROM kshift.project_member WHERE project_id = $3 AND user_id = $2),
            (SELECT COUNT(*) FROM kshift.task_assignee WHERE task_id = $4 AND user_id = $2),
            (SELECT COUNT(*) FROM kshift.github_repository_access WHERE user_identity_id = $5)
        "#,
    )
    .bind(workspace_id)
    .bind(member)
    .bind(project_id)
    .bind(task_id)
    .bind(identity)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(after_remove, (0, 0, 1, 0));

    // Historical assignees on completed tasks remain readable and do not make
    // unrelated edits fail after the member leaves the Workspace.
    let edited = KshiftService::execute_command(
        &api.api,
        request(
            update_task_title(
                project_id,
                Uuid::new_v4(),
                task_id,
                "Completed task edited after removal",
                4,
                2,
            ),
            api.token(owner),
        ),
    )
    .await
    .expect("completed task with a historical assignee should remain editable")
    .into_inner();
    assert_eq!(response_revision(&edited), 5);

    // A removed member is still invalid as a new or reopened active assignee.
    let reassign_removed = KshiftService::execute_command(
        &api.api,
        request(
            update_task_assignees(project_id, Uuid::new_v4(), task_id, vec![member], 5, 3),
            api.token(owner),
        ),
    )
    .await
    .expect_err("removed member must not be accepted as a new assignee");
    assert_eq!(reassign_removed.code(), Code::InvalidArgument);

    let pipeline_after_remove: i64 = sqlx::query_scalar(
        "SELECT revision FROM kshift.pipeline_cache_revision WHERE project_id = $1",
    )
    .bind(project_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert!(pipeline_after_remove > pipeline_before_remove);

    let removed_audit: i64 = sqlx::query_scalar(
        r#"
        SELECT COUNT(*)
        FROM kshift.workspace_audit_log
        WHERE workspace_id = $1
          AND command_name = 'workspace_member_removed'
          AND target_user_id = $2
        "#,
    )
    .bind(workspace_id)
    .bind(member)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(removed_audit, 1);

    let missing_member = execute_workspace(
        &api,
        api.token(owner),
        remove_member_command(
            Uuid::new_v4(),
            Uuid::new_v4(),
            workspace_id,
            current_workspace_version + 1,
            outsider,
        ),
    )
    .await
    .expect_err("target must currently belong to the workspace");
    assert_eq!(missing_member.code(), Code::FailedPrecondition);

    let guest_removed = workspace_result(
        execute_workspace(
            &api,
            api.token(owner),
            remove_member_command(
                Uuid::new_v4(),
                Uuid::new_v4(),
                workspace_id,
                current_workspace_version + 1,
                guest,
            ),
        )
        .await
        .expect("owner can remove a guest"),
    );
    assert_eq!(
        guest_removed.removed_user_id.as_deref(),
        Some(guest.to_string().as_str())
    );

    let admin_removed = workspace_result(
        execute_workspace(
            &api,
            api.token(owner),
            remove_member_command(
                Uuid::new_v4(),
                Uuid::new_v4(),
                workspace_id,
                current_workspace_version + 2,
                admin,
            ),
        )
        .await
        .expect("owner can remove another admin"),
    );
    assert_eq!(
        admin_removed.removed_user_id.as_deref(),
        Some(admin.to_string().as_str())
    );

    db.cleanup().await;
}
