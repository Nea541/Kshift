use std::{collections::HashMap, net::TcpListener, path::PathBuf, time::Duration};

use contract::{v1, v1::command_envelope::Command as ProtoCommand, KshiftService};
use kshift_cli::{execute, CliOutcome};
use kshift_ffi::host::HostClient;
use kshift_server::{
    auth::TokenAuthenticator,
    config::{ApiLimits, ApiTimeouts, DatabaseConfig, ServerConfig, TlsConfig},
    core_api::{CoreApi, CoreCommandRequest, ExecutionContext},
    notifications::NotificationHub,
    server,
};
use serde_json::{json, Value};
use tokio_util::sync::CancellationToken;
use uuid::Uuid;

mod common;

use common::*;

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn cli_task_update_matches_core_grpc_ffi_on_postgresql() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    let viewer_id = Uuid::new_v4();
    db.seed_user(admin_id, "CLI Admin", true).await;
    db.seed_user(viewer_id, "CLI Viewer", false).await;
    let admin_token = format!("admin-token-{}", Uuid::new_v4());
    let viewer_token = format!("viewer-token-{}", Uuid::new_v4());
    let api = TestApi::create(
        db.pool.clone(),
        HashMap::from([
            (admin_id, admin_token.clone()),
            (viewer_id, viewer_token.clone()),
        ]),
    );

    let project_id = Uuid::new_v4();
    KshiftService::execute_command(
        &api.api,
        request(
            create_project(project_id, Uuid::new_v4(), "CLI write"),
            api.token(admin_id),
        ),
    )
    .await
    .expect("project should be created");
    KshiftService::execute_command(
        &api.api,
        request(
            add_member(
                project_id,
                Uuid::new_v4(),
                viewer_id,
                v1::ProjectRole::Viewer,
                1,
            ),
            api.token(admin_id),
        ),
    )
    .await
    .expect("viewer should be added");

    let mut revision = 2;
    let mut task_ids = Vec::new();
    for index in 0..9 {
        revision += 1;
        let response = KshiftService::execute_command(
            &api.api,
            request(
                create_task(
                    project_id,
                    Uuid::new_v4(),
                    Uuid::new_v4(),
                    &format!("Task {index}"),
                    "",
                    revision - 1,
                ),
                api.token(admin_id),
            ),
        )
        .await
        .expect("task should be created")
        .into_inner();
        let task = created_task(response);
        task_ids.push(Uuid::parse_str(&task.id).expect("task UUID"));
    }
    assert_eq!(revision, 11);

    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../..")
        .canonicalize()
        .expect("repository root");
    let port = TcpListener::bind("127.0.0.1:0")
        .expect("ephemeral listener")
        .local_addr()
        .expect("listener address")
        .port();
    let address = format!("127.0.0.1:{port}");
    let shutdown = CancellationToken::new();
    let server_task = tokio::spawn(server::serve(
        ServerConfig {
            bind_address: address,
            database: DatabaseConfig {
                url: "postgres://redacted@127.0.0.1/unused".to_owned(),
                min_connections: 1,
                max_connections: 8,
                acquire_timeout: Duration::from_secs(5),
                statement_timeout: Duration::from_secs(15),
                lock_timeout: Duration::from_secs(5),
                idle_in_transaction_timeout: Duration::from_secs(30),
            },
            auth_file: PathBuf::from("/unused"),
            workflow_automation_enabled: false,
            workflow_automation_auth_file: None,
            workflow_automation_bot_write_enabled: false,
            github: Default::default(),
            tls: Some(TlsConfig {
                certificate_path: root.join("fixtures/tls/server.pem"),
                private_key_path: root.join("fixtures/tls/server-key.pem"),
            }),
            allow_insecure: false,
            limits: ApiLimits {
                unary_rpc: 100,
                write_transactions: 8,
                event_streams: 32,
                streams_per_user: 1,
            },
            timeouts: ApiTimeouts {
                unary_request: Duration::from_secs(15),
                write_transaction: Duration::from_secs(10),
            },
            heartbeat_interval: Duration::from_secs(15),
            event_batch_size: 128,
            event_channel_capacity: 64,
            notification_channel_capacity: 256,
            retention_days: 7,
            log_filter: "kshift_server=error".to_owned(),
        },
        db.pool.clone(),
        TokenAuthenticator::from_entries([
            (admin_token.clone(), admin_id),
            (viewer_token.clone(), viewer_id),
        ])
        .expect("authenticator"),
        None,
        NotificationHub::new(256),
        shutdown.clone(),
    ));
    wait_for_server(port).await;

    let endpoint = format!("https://localhost:{port}");
    configure_cli(&endpoint, &root, &admin_token);

    let current_revision = snapshot(&api, project_id, api.token(admin_id))
        .await
        .revision;
    let core_command_id = Uuid::new_v4();
    let core_request = update_task_title(
        project_id,
        core_command_id,
        task_ids[0],
        "Cross-adapter update",
        current_revision,
        1,
    );
    let parsed = contract::parse_execute_command(&core_request).expect("core command");
    let core_outcome = CoreApi::execute_command(
        &api.api,
        &ExecutionContext::new(admin_id, true, Uuid::new_v4()),
        CoreCommandRequest {
            envelope: parsed.envelope,
            request_digest: parsed.request_digest,
        },
    )
    .await
    .expect("Core API update should succeed");
    let core_task = core_outcome
        .event
        .changes
        .iter()
        .find_map(|change| match change {
            domain::Change::TaskUpdated { task } => Some(task),
            _ => None,
        })
        .expect("Core update event task");
    assert_eq!(core_task.version, 2);
    assert_eq!(core_task.title, "Cross-adapter update");

    let current_revision = snapshot(&api, project_id, api.token(admin_id))
        .await
        .revision;
    let grpc_command_id = Uuid::new_v4();
    let grpc_response = KshiftService::execute_command(
        &api.api,
        request(
            update_task_title(
                project_id,
                grpc_command_id,
                task_ids[1],
                "Cross-adapter update",
                current_revision,
                1,
            ),
            api.token(admin_id),
        ),
    )
    .await
    .expect("gRPC update should succeed")
    .into_inner();
    let grpc_task = first_task_change(&grpc_response);
    assert_eq!(grpc_task.version, 2);
    assert_eq!(grpc_task.title, "Cross-adapter update");

    let current_revision = snapshot(&api, project_id, api.token(admin_id))
        .await
        .revision;
    let ffi_command_id = Uuid::new_v4();
    let ffi_input = ffi_update_input(
        ffi_command_id,
        project_id,
        task_ids[2],
        current_revision,
        1,
        "Cross-adapter update",
    );
    let ffi_endpoint = endpoint.clone();
    let ffi_root = root.clone();
    let ffi_token = admin_token.clone();
    let ffi_payload = serde_json::to_string(&ffi_input).unwrap();
    let ffi_text = tokio::task::spawn_blocking(move || {
        let ffi_client = HostClient::connect(
            &ffi_endpoint,
            std::fs::read(ffi_root.join("fixtures/tls/ca.pem")).expect("CA"),
            Some("localhost".to_owned()),
            Some(Duration::from_secs(5)),
        )
        .expect("FFI host client");
        ffi_client.set_token(&ffi_token).expect("FFI token");
        ffi_client
            .execute_command_json(&ffi_payload)
            .expect("FFI update should succeed")
    })
    .await
    .expect("FFI blocking task");
    let ffi_result: Value = serde_json::from_str(&ffi_text).expect("FFI result JSON");
    assert_eq!(ffi_result["revision"], current_revision + 1);
    assert_eq!(ffi_result["entity_version"], 2);

    let current_revision = snapshot(&api, project_id, api.token(admin_id))
        .await
        .revision;
    let cli_command_id = Uuid::new_v4();
    let cli_input = cli_update_input(
        cli_command_id,
        project_id,
        task_ids[3],
        current_revision,
        1,
        "Cross-adapter update",
    );
    let cli_outcome = run_cli_update(&cli_input, None).await;
    let cli_result = success_result(&cli_outcome);
    assert_eq!(cli_result["revision"], current_revision + 1);
    assert_eq!(cli_result["entity_version"], 2);
    assert_eq!(cli_result["event"]["changes"][0]["type"], "task_updated");
    assert_eq!(
        cli_result["event"]["changes"][0]["value"]["task"]["title"],
        "Cross-adapter update"
    );
    assert!(!cli_outcome.stdout.contains(&admin_token));
    assert!(!cli_outcome.stderr.contains(&admin_token));
    assert!(!ffi_text.contains(&admin_token));

    let after_cross_adapter = snapshot(&api, project_id, api.token(admin_id)).await;
    for task_id in &task_ids[..4] {
        let task = after_cross_adapter
            .tasks
            .iter()
            .find(|task| task.id == task_id.to_string())
            .expect("updated task");
        assert_eq!(task.title, "Cross-adapter update");
        assert_eq!(task.version, 2);
    }

    let presence_task_id = task_ids[8];
    let seeded = KshiftService::execute_command(
        &api.api,
        request(
            update_task_patch_request(
                project_id,
                Uuid::new_v4(),
                presence_task_id,
                after_cross_adapter.revision,
                1,
                v1::TaskPatch {
                    title: Some("Presence target".to_owned()),
                    description_markdown: Some("preserve me".to_owned()),
                    status: Some(v1::TaskStatus::InProgress as i32),
                    priority: Some(v1::TaskPriority::High as i32),
                    assignee_ids: Some(v1::StringList {
                        values: vec![admin_id.to_string()],
                    }),
                    planned_on: None,
                    starts_on: Some("2026-11-13".to_owned()),
                    due_on: Some("2026-11-20".to_owned()),
                    tags: Some(v1::StringList {
                        values: vec!["keep".to_owned(), "remove".to_owned()],
                    }),
                    parent_task_id: Some(task_ids[4].to_string()),
                    dependency_task_ids: Some(v1::StringList {
                        values: vec![task_ids[5].to_string()],
                    }),
                    time_block: None,
                    reminder: None,
                    repeat: None,
                    travel_time: None,
                },
            ),
            api.token(admin_id),
        ),
    )
    .await
    .expect("presence seed update should succeed")
    .into_inner();
    assert_eq!(first_task_change(&seeded).version, 2);

    let seeded_snapshot = snapshot(&api, project_id, api.token(admin_id)).await;
    let seeded_task = seeded_snapshot
        .tasks
        .iter()
        .find(|task| task.id == presence_task_id.to_string())
        .expect("seeded task");
    assert_eq!(seeded_task.starts_on.as_deref(), Some("2026-11-13"));
    assert_eq!(seeded_task.due_on.as_deref(), Some("2026-11-20"));
    assert_eq!(
        seeded_task.parent_task_id.as_deref(),
        Some(task_ids[4].to_string().as_str())
    );
    assert_eq!(seeded_task.assignee_ids, vec![admin_id.to_string()]);
    assert_eq!(seeded_task.tags, vec!["keep", "remove"]);
    assert_eq!(
        seeded_task.dependency_task_ids,
        vec![task_ids[5].to_string()]
    );

    let presence_input = cli_patch_input(
        Uuid::new_v4(),
        project_id,
        presence_task_id,
        seeded_snapshot.revision,
        2,
        json!({
            "starts_on": null,
            "due_on": null,
            "parent_task_id": null,
            "assignee_ids": [],
            "tags": [],
            "dependency_task_ids": []
        }),
    );
    let presence_outcome = run_cli_update(&presence_input, None).await;
    let presence_result = success_result(&presence_outcome);
    assert_eq!(presence_result["entity_version"], 3);

    let presence_snapshot = snapshot(&api, project_id, api.token(admin_id)).await;
    let present_task = presence_snapshot
        .tasks
        .iter()
        .find(|task| task.id == presence_task_id.to_string())
        .expect("presence-updated task");
    assert_eq!(present_task.version, 3);
    assert_eq!(present_task.title, "Presence target");
    assert_eq!(present_task.description_markdown, "preserve me");
    assert_eq!(present_task.status, v1::TaskStatus::InProgress as i32);
    assert_eq!(present_task.priority, v1::TaskPriority::High as i32);
    assert_eq!(present_task.planned_on, "2026-11-13");
    assert_eq!(present_task.starts_on, None);
    assert_eq!(present_task.due_on, None);
    assert_eq!(present_task.parent_task_id, None);
    assert!(present_task.assignee_ids.is_empty());
    assert!(present_task.tags.is_empty());
    assert!(present_task.dependency_task_ids.is_empty());

    let before_replay_revision = presence_snapshot.revision;
    let replay = run_cli_update(&cli_input, None).await;
    let replay_result = success_result(&replay);
    assert_eq!(replay_result, cli_result);
    assert_eq!(
        snapshot(&api, project_id, api.token(admin_id))
            .await
            .revision,
        before_replay_revision
    );
    let replay_events = sqlx::query_scalar::<_, i64>(
        "SELECT count(*) FROM kshift.change_event WHERE command_id = $1",
    )
    .bind(cli_command_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    let replay_results = sqlx::query_scalar::<_, i64>(
        "SELECT count(*) FROM kshift.command_result WHERE command_id = $1",
    )
    .bind(cli_command_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(replay_events, 1);
    assert_eq!(replay_results, 1);

    let current_revision = snapshot(&api, project_id, api.token(admin_id))
        .await
        .revision;
    let project_conflict = run_cli_update(
        &cli_update_input(
            Uuid::new_v4(),
            project_id,
            task_ids[4],
            current_revision - 1,
            1,
            "Stale project",
        ),
        Some(6),
    )
    .await;
    let project_error = error_payload(&project_conflict);
    assert_eq!(project_error["error"]["code"], "conflict");
    assert_eq!(project_error["error"]["current_revision"], current_revision);

    let entity_conflict = run_cli_update(
        &cli_update_input(
            Uuid::new_v4(),
            project_id,
            task_ids[3],
            current_revision,
            1,
            "Stale entity",
        ),
        Some(6),
    )
    .await;
    let entity_error = error_payload(&entity_conflict);
    assert_eq!(entity_error["error"]["code"], "conflict");
    assert_eq!(entity_error["error"]["entity_id"], task_ids[3].to_string());
    assert_eq!(entity_error["error"]["entity_version"], 2);

    std::env::set_var("KSHIFT_TOKEN", &viewer_token);
    let denied = run_cli_update(
        &cli_update_input(
            Uuid::new_v4(),
            project_id,
            task_ids[5],
            current_revision,
            1,
            "Denied",
        ),
        Some(4),
    )
    .await;
    assert_eq!(error_payload(&denied)["error"]["code"], "permission_denied");
    std::env::set_var("KSHIFT_TOKEN", &admin_token);

    let mut lock = db.pool.begin().await.expect("deadline lock transaction");
    sqlx::query("SELECT id FROM kshift.task WHERE id = $1 FOR UPDATE")
        .bind(task_ids[6])
        .execute(&mut *lock)
        .await
        .expect("lock deadline task");
    let deadline = run_cli_update(
        &cli_update_input(
            Uuid::new_v4(),
            project_id,
            task_ids[6],
            current_revision,
            1,
            "Deadline",
        ),
        Some(7),
    )
    .await;
    drop(lock);
    assert_eq!(
        error_payload(&deadline)["error"]["code"],
        "deadline_exceeded"
    );

    let mut lock = db.pool.begin().await.expect("cancel lock transaction");
    sqlx::query("SELECT id FROM kshift.task WHERE id = $1 FOR UPDATE")
        .bind(task_ids[7])
        .execute(&mut *lock)
        .await
        .expect("lock cancel task");
    let cancellation = CancellationToken::new();
    let cancel_for_call = cancellation.clone();
    let cancel_input = cli_update_input(
        Uuid::new_v4(),
        project_id,
        task_ids[7],
        current_revision,
        1,
        "Cancelled",
    );
    let cancel_task = tokio::spawn(async move {
        let args = cli_args(&cancel_input, Some(5_000));
        execute(args, &cancel_for_call).await
    });
    tokio::time::sleep(Duration::from_millis(200)).await;
    cancellation.cancel();
    let cancelled = tokio::time::timeout(Duration::from_secs(5), cancel_task)
        .await
        .expect("cancelled CLI should stop")
        .expect("CLI task join");
    drop(lock);
    assert_eq!(cancelled.exit_code, 130);
    assert_eq!(error_payload(&cancelled)["error"]["code"], "cancelled");

    let final_snapshot = snapshot(&api, project_id, api.token(admin_id)).await;
    for index in [4usize, 5, 6, 7] {
        let task = final_snapshot
            .tasks
            .iter()
            .find(|task| task.id == task_ids[index].to_string())
            .expect("unchanged task");
        assert_eq!(task.version, 1);
        assert!(task.title.starts_with("Task "));
    }

    let migrated_project_id = Uuid::new_v4();
    let project_create = json!({
        "client_id": Uuid::new_v4(),
        "command_id": Uuid::new_v4(),
        "project_id": migrated_project_id,
        "workspace_id": test_workspace_id(),
        "name": "CLI project capability",
        "time_zone": "Asia/Shanghai"
    });
    let created = run_cli_capability("project.create", &project_create, None).await;
    let created = success_result_for("project.create", &created);
    assert_eq!(created["revision"], 1);
    assert_eq!(created["event"]["changes"][0]["type"], "project_upserted");

    let member_add = json!({
        "client_id": Uuid::new_v4(),
        "command_id": Uuid::new_v4(),
        "project_id": migrated_project_id,
        "expected_project_revision": 1,
        "user_id": viewer_id,
        "role": "viewer"
    });
    let member_added = run_cli_capability("project.member.add", &member_add, None).await;
    let member_added = success_result_for("project.member.add", &member_added);
    assert_eq!(member_added["revision"], 2);
    assert_eq!(
        member_added["event"]["changes"][0]["value"]["member"]["user_id"],
        viewer_id.to_string()
    );

    let first_task_command_id = Uuid::new_v4();
    let task_create = json!({
        "client_id": Uuid::new_v4(),
        "command_id": first_task_command_id,
        "project_id": migrated_project_id,
        "expected_project_revision": 2,
        "draft": {
            "title": "CLI capability task",
            "description_markdown": "created through a flat CLI command",
            "status": "todo",
            "priority": "high",
            "assignee_ids": [viewer_id],
            "planned_on": "2026-12-02"
        }
    });
    let task_created = run_cli_capability("task.create", &task_create, None).await;
    let task_created = success_result_for("task.create", &task_created);
    assert_eq!(task_created["revision"], 3);
    assert_eq!(task_created["entity_version"], 1);
    let first_task = &task_created["event"]["changes"][0]["value"]["task"];
    let first_task_id =
        Uuid::parse_str(first_task["id"].as_str().expect("created task id")).expect("task UUID");
    assert_eq!(first_task["title"], "CLI capability task");
    assert_eq!(first_task["assignee_ids"][0], viewer_id.to_string());

    let batch_update = json!({
        "client_id": Uuid::new_v4(),
        "command_id": Uuid::new_v4(),
        "project_id": migrated_project_id,
        "expected_project_revision": 3,
        "mutations": [{
            "type": "update_task",
            "value": {
                "task_id": first_task_id,
                "expected_entity_version": 1,
                "status": "done"
            }
        }]
    });
    let batch_updated = run_cli_capability("task.batch_update", &batch_update, None).await;
    let batch_updated = success_result_for("task.batch_update", &batch_updated);
    assert_eq!(batch_updated["revision"], 4);
    assert_eq!(
        batch_updated["event"]["changes"][0]["value"]["task"]["status"],
        "done"
    );

    let delete_task_command_id = Uuid::new_v4();
    let delete_task_create = json!({
        "client_id": Uuid::new_v4(),
        "command_id": delete_task_command_id,
        "project_id": migrated_project_id,
        "expected_project_revision": 4,
        "draft": {
            "title": "CLI delete task",
            "status": "todo",
            "priority": "medium",
            "assignee_ids": [],
            "planned_on": "2026-12-02"
        }
    });
    let delete_task_created = run_cli_capability("task.create", &delete_task_create, None).await;
    let delete_task_created = success_result_for("task.create", &delete_task_created);
    assert_eq!(delete_task_created["revision"], 5);
    let delete_task = &delete_task_created["event"]["changes"][0]["value"]["task"];
    let delete_task_id = Uuid::parse_str(delete_task["id"].as_str().expect("delete task id"))
        .expect("delete task UUID");
    assert_eq!(delete_task["version"], 1);

    let project_audit = run_cli_capability(
        "project.audit",
        &json!({"project_id": migrated_project_id}),
        None,
    )
    .await;
    let project_audit = success_result_for("project.audit", &project_audit);
    assert_eq!(project_audit["project_id"], migrated_project_id.to_string());
    assert_eq!(project_audit["revision"], 5);
    assert_eq!(project_audit["entries"].as_array().unwrap().len(), 5);

    let project_overview = run_cli_capability(
        "project.overview",
        &json!({"project_id": migrated_project_id}),
        None,
    )
    .await;
    let project_overview = success_result_for("project.overview", &project_overview);
    assert_eq!(project_overview["revision"], 5);
    assert_eq!(project_overview["task_count"], 2);
    assert_eq!(project_overview["status_counts"]["todo"], 1);
    assert_eq!(project_overview["status_counts"]["done"], 1);

    let task_history = run_cli_capability(
        "task.history",
        &json!({"project_id": migrated_project_id, "task_id": first_task_id}),
        None,
    )
    .await;
    let task_history = success_result_for("task.history", &task_history);
    assert_eq!(task_history["task_id"], first_task_id.to_string());
    assert_eq!(task_history["revision"], 5);
    assert!(!task_history["entries"].as_array().unwrap().is_empty());

    let task_delete = json!({
        "client_id": Uuid::new_v4(),
        "command_id": Uuid::new_v4(),
        "project_id": migrated_project_id,
        "expected_project_revision": 5,
        "task_id": delete_task_id,
        "expected_entity_version": 1
    });
    let task_deleted = run_cli_capability("task.delete", &task_delete, None).await;
    let task_deleted = success_result_for("task.delete", &task_deleted);
    assert_eq!(task_deleted["revision"], 6);
    assert_eq!(
        task_deleted["event"]["changes"][0]["value"]["task_id"],
        delete_task_id.to_string()
    );

    let deleted_snapshot = snapshot(&api, migrated_project_id, api.token(admin_id)).await;
    assert_eq!(deleted_snapshot.revision, 6);
    assert!(deleted_snapshot
        .tasks
        .iter()
        .all(|task| task.id != delete_task_id.to_string()));

    shutdown.cancel();
    tokio::time::timeout(Duration::from_secs(5), server_task)
        .await
        .expect("server shutdown timeout")
        .expect("server task join")
        .expect("server shutdown");
    db.cleanup().await;
}

fn configure_cli(endpoint: &str, root: &std::path::Path, token: &str) {
    std::env::set_var("KSHIFT_ENDPOINT", endpoint);
    std::env::set_var("KSHIFT_CA_PATH", root.join("fixtures/tls/ca.pem"));
    std::env::set_var("KSHIFT_TLS_DOMAIN", "localhost");
    std::env::set_var("KSHIFT_TOKEN", token);
    std::env::remove_var("KSHIFT_CLI_DEADLINE_MS");
}

async fn wait_for_server(port: u16) {
    for _ in 0..100 {
        if tokio::net::TcpStream::connect(("127.0.0.1", port))
            .await
            .is_ok()
        {
            return;
        }
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
    panic!("server did not become ready");
}

async fn snapshot(api: &TestApi, project_id: Uuid, token: &str) -> v1::GetProjectSnapshotResponse {
    KshiftService::get_project_snapshot(
        &api.api,
        request(
            v1::GetProjectSnapshotRequest {
                project_id: project_id.to_string(),
            },
            token,
        ),
    )
    .await
    .expect("snapshot should succeed")
    .into_inner()
}

fn first_task_change(response: &v1::ExecuteCommandResponse) -> &v1::Task {
    let event = response
        .result
        .as_ref()
        .and_then(|result| result.event.as_ref())
        .expect("command event");
    let change = event
        .changes
        .first()
        .and_then(|change| change.change.as_ref())
        .expect("task change");
    match change {
        v1::change::Change::TaskUpserted(change) => change.task.as_ref().expect("task"),
        other => panic!("expected task upsert, got {other:?}"),
    }
}

fn update_task_patch_request(
    project_id: Uuid,
    command_id: Uuid,
    task_id: Uuid,
    expected_revision: u64,
    expected_entity_version: u64,
    patch: v1::TaskPatch,
) -> v1::ExecuteCommandRequest {
    v1::ExecuteCommandRequest {
        command: Some(v1::CommandEnvelope {
            client_id: Uuid::new_v4().to_string(),
            command_id: command_id.to_string(),
            project_id: project_id.to_string(),
            expected_project_revision: Some(expected_revision),
            command: Some(ProtoCommand::UpdateTask(v1::UpdateTaskCommand {
                task_id: task_id.to_string(),
                expected_entity_version,
                patch: Some(patch),
            })),
        }),
    }
}

fn cli_patch_input(
    command_id: Uuid,
    project_id: Uuid,
    task_id: Uuid,
    expected_revision: u64,
    expected_entity_version: u64,
    patch: Value,
) -> Value {
    json!({
        "client_id": Uuid::new_v4(),
        "command_id": command_id,
        "project_id": project_id,
        "expected_project_revision": expected_revision,
        "task_id": task_id,
        "expected_entity_version": expected_entity_version,
        "patch": patch
    })
}

fn cli_update_input(
    command_id: Uuid,
    project_id: Uuid,
    task_id: Uuid,
    expected_revision: u64,
    expected_entity_version: u64,
    title: &str,
) -> Value {
    cli_patch_input(
        command_id,
        project_id,
        task_id,
        expected_revision,
        expected_entity_version,
        json!({"title": title}),
    )
}

fn ffi_update_input(
    command_id: Uuid,
    project_id: Uuid,
    task_id: Uuid,
    expected_revision: u64,
    expected_entity_version: u64,
    title: &str,
) -> Value {
    json!({
        "client_id": Uuid::new_v4(),
        "command_id": command_id,
        "project_id": project_id,
        "expected_project_revision": expected_revision,
        "command": {
            "type": "update_task",
            "value": {
                "task_id": task_id,
                "expected_entity_version": expected_entity_version,
                "title": title
            }
        }
    })
}

fn cli_args(input: &Value, deadline_ms: Option<u64>) -> Vec<String> {
    cli_args_for("task.update", input, deadline_ms, true)
}

fn cli_args_for(
    capability: &str,
    input: &Value,
    deadline_ms: Option<u64>,
    confirm: bool,
) -> Vec<String> {
    let mut args = vec![
        "call".to_owned(),
        capability.to_owned(),
        "--input".to_owned(),
        input.to_string(),
    ];
    if confirm {
        args.push("--confirm".to_owned());
    }
    if let Some(deadline_ms) = deadline_ms {
        args.push("--deadline-ms".to_owned());
        args.push(deadline_ms.to_string());
    }
    args
}

async fn run_cli_update(input: &Value, expected_exit: Option<u8>) -> CliOutcome {
    run_cli_capability("task.update", input, expected_exit).await
}

async fn run_cli_capability(
    capability: &str,
    input: &Value,
    expected_exit: Option<u8>,
) -> CliOutcome {
    let confirm = capability_is_write(capability);
    let outcome = execute(
        cli_args_for(capability, input, Some(5_000), confirm),
        &CancellationToken::new(),
    )
    .await;
    assert_eq!(
        outcome.exit_code,
        expected_exit.unwrap_or(0),
        "{capability} stdout={} stderr={}",
        outcome.stdout,
        outcome.stderr
    );
    if outcome.exit_code == 0 {
        assert!(outcome.stderr.is_empty());
        assert_eq!(outcome.stdout.lines().count(), 1);
    } else {
        assert!(outcome.stdout.is_empty());
        assert_eq!(outcome.stderr.lines().count(), 1);
    }
    outcome
}

fn capability_is_write(capability: &str) -> bool {
    matches!(
        capability,
        "project.create"
            | "project.member.add"
            | "task.create"
            | "task.update"
            | "task.delete"
            | "task.batch_update"
    )
}

fn success_result(outcome: &CliOutcome) -> Value {
    success_result_for("task.update", outcome)
}

fn success_result_for(capability: &str, outcome: &CliOutcome) -> Value {
    let value: Value = serde_json::from_str(outcome.stdout.trim()).expect("success JSON");
    assert_eq!(value["ok"], true);
    assert_eq!(value["capability"], capability);
    value["result"].clone()
}

fn error_payload(outcome: &CliOutcome) -> Value {
    serde_json::from_str(outcome.stderr.trim()).expect("error JSON")
}
