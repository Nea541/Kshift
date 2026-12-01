use std::{env, fs, path::PathBuf, time::Duration};

use chrono::NaiveDate;
use contract::v1;
use domain::{
    Change, Command, CommandEnvelope, Maybe, ProjectRole, TaskPatch, TaskPriority, TaskStatus,
};
use kshift_client::{AuthToken, ClientConfig, ClientEvent, KshiftClient, MAX_RESPONSE_BYTES};
use serde_json::json;
use tokio_util::sync::CancellationToken;
use uuid::Uuid;

const ALPHA_PROJECT_ID: u128 = 0x11111111_2222_4333_8444_555555555555;
const R3_PROJECT_ID: u128 = 0x55555555_6666_4777_8888_999999999999;
const BETA_PROJECT_ID: u128 = 0x44444444_5555_4666_8777_888888888888;

fn required_env(name: &str) -> Result<String, Box<dyn std::error::Error>> {
    env::var(name).map_err(|_| format!("{name} is required").into())
}

fn argument(args: &[String], name: &str) -> Option<PathBuf> {
    args.iter()
        .position(|value| value == name)
        .and_then(|position| args.get(position + 1))
        .map(PathBuf::from)
}

fn envelope(project_id: Uuid, revision: Option<u64>, command: Command) -> CommandEnvelope {
    CommandEnvelope {
        client_id: Uuid::new_v4(),
        command_id: Uuid::new_v4(),
        project_id,
        expected_revision: revision,
        command,
    }
}

fn parse_date(name: &str) -> Result<NaiveDate, Box<dyn std::error::Error>> {
    Ok(NaiveDate::parse_from_str(&required_env(name)?, "%Y-%m-%d")?)
}

#[allow(clippy::too_many_arguments)]
async fn create_task(
    client: &KshiftClient,
    cancel: &CancellationToken,
    project_id: Uuid,
    revision: u64,
    title: &str,
    description: &str,
    status: TaskStatus,
    priority: TaskPriority,
    assignee_ids: Vec<Uuid>,
    date: NaiveDate,
) -> Result<u64, Box<dyn std::error::Error>> {
    let outcome = client
        .execute_command(
            &envelope(
                project_id,
                Some(revision),
                Command::CreateTask {
                    task_id: Uuid::new_v4(),
                    title: title.to_owned(),
                    description_markdown: description.to_owned(),
                    status,
                    priority,
                    assignee_ids,
                    planned_on: date,
                    starts_on: None,
                    due_on: Some(date),
                    tags: vec!["p0-e2e".to_owned()],
                    parent_task_id: None,
                    dependency_task_ids: Vec::new(),
                },
            ),
            None,
            cancel,
        )
        .await?;
    Ok(outcome.revision)
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let args: Vec<String> = env::args().collect();
    let endpoint = required_env("KSHIFT_ENDPOINT")?;
    let ca_path = required_env("KSHIFT_CA_PATH")?;
    let token = required_env("KSHIFT_TOKEN")?;
    let config = ClientConfig::new(
        endpoint,
        fs::read(ca_path)?,
        Some("localhost".to_owned()),
        Duration::from_secs(10),
        MAX_RESPONSE_BYTES,
    )?;
    let client = KshiftClient::new(config)?;
    client.set_token(AuthToken::new(token)?).await;
    let cancel = CancellationToken::new();

    if args.iter().any(|arg| arg == "--watch") {
        let id = env::var("KSHIFT_E2E_WATCH_PROJECT")
            .ok()
            .map(|id| id.parse())
            .transpose()?;
        return watch(
            &client,
            id.unwrap_or_else(|| Uuid::from_u128(ALPHA_PROJECT_ID)),
        )
        .await;
    }
    if let Some(path) = argument(&args, "--r3-seed") {
        return seed_r3(&client, &cancel, path).await;
    }
    if let Some(path) = argument(&args, "--r3-probe") {
        return probe_r3(&client, &cancel, path, &required_env("KSHIFT_R3_STAGE")?).await;
    }

    let actor_id = Uuid::parse_str(&required_env("KSHIFT_ACTOR_ID")?)?;
    let second_user_id = Uuid::parse_str(&required_env("KSHIFT_E2E_SECOND_USER_ID")?)?;
    let alpha_date = parse_date("KSHIFT_E2E_PRIMARY_DATE")?;
    let beta_date = parse_date("KSHIFT_E2E_SECONDARY_DATE")?;

    let alpha_project_id = Uuid::from_u128(ALPHA_PROJECT_ID);
    let beta_project_id = Uuid::from_u128(BETA_PROJECT_ID);

    let alpha_project = client
        .execute_command(
            &envelope(
                alpha_project_id,
                None,
                Command::CreateProject {
                    name: "Alpha Project".to_owned(),
                    time_zone: "Pacific/Kiritimati".to_owned(),
                },
            ),
            None,
            &cancel,
        )
        .await?;
    let alpha_member = client
        .execute_command(
            &envelope(
                alpha_project_id,
                Some(alpha_project.revision),
                Command::AddProjectMember {
                    user_id: second_user_id,
                    role: ProjectRole::Editor,
                },
            ),
            None,
            &cancel,
        )
        .await?;
    let mut alpha_revision = create_task(
        &client,
        &cancel,
        alpha_project_id,
        alpha_member.revision,
        "Shared roadmap task",
        "Shared by both project members.",
        TaskStatus::Todo,
        TaskPriority::High,
        vec![actor_id, second_user_id],
        alpha_date,
    )
    .await?;
    alpha_revision = create_task(
        &client,
        &cancel,
        alpha_project_id,
        alpha_revision,
        "Alpha review task",
        "Blocked work owned by the second member.",
        TaskStatus::Blocked,
        TaskPriority::Medium,
        vec![second_user_id],
        alpha_date,
    )
    .await?;
    alpha_revision = create_task(
        &client,
        &cancel,
        alpha_project_id,
        alpha_revision,
        "Alpha done task",
        "Completed work owned by the actor.",
        TaskStatus::Done,
        TaskPriority::Low,
        vec![actor_id],
        alpha_date,
    )
    .await?;

    let beta_project = client
        .execute_command(
            &envelope(
                beta_project_id,
                None,
                Command::CreateProject {
                    name: "Beta Project".to_owned(),
                    time_zone: "America/Los_Angeles".to_owned(),
                },
            ),
            None,
            &cancel,
        )
        .await?;
    let beta_member = client
        .execute_command(
            &envelope(
                beta_project_id,
                Some(beta_project.revision),
                Command::AddProjectMember {
                    user_id: second_user_id,
                    role: ProjectRole::Editor,
                },
            ),
            None,
            &cancel,
        )
        .await?;
    let beta_revision = create_task(
        &client,
        &cancel,
        beta_project_id,
        beta_member.revision,
        "Beta roadmap task",
        "Task isolated in the secondary project.",
        TaskStatus::Todo,
        TaskPriority::Medium,
        vec![actor_id],
        beta_date,
    )
    .await?;

    let beta_revision = match env::var("KSHIFT_E2E_OUTSIDER_ID") {
        Ok(id) => {
            client
                .execute_command(
                    &envelope(
                        beta_project_id,
                        Some(beta_revision),
                        Command::AddProjectMember {
                            user_id: Uuid::parse_str(&id)?,
                            role: ProjectRole::Viewer,
                        },
                    ),
                    None,
                    &cancel,
                )
                .await?
                .revision
        }
        Err(env::VarError::NotPresent) => beta_revision,
        Err(error) => return Err(error.into()),
    };

    let alpha_snapshot = client.get_snapshot(alpha_project_id, None, &cancel).await?;
    let beta_snapshot = client.get_snapshot(beta_project_id, None, &cancel).await?;
    let summary = json!({
        "actor_id": actor_id,
        "second_user_id": second_user_id,
        "alpha_project_id": alpha_project_id,
        "alpha_project_name": "Alpha Project",
        "alpha_time_zone": "Pacific/Kiritimati",
        "alpha_date": alpha_date,
        "alpha_revision": alpha_revision,
        "alpha_audit_entries": alpha_snapshot.audit.len(),
        "beta_project_id": beta_project_id,
        "beta_project_name": "Beta Project",
        "beta_time_zone": "America/Los_Angeles",
        "beta_date": beta_date,
        "beta_revision": beta_revision,
        "beta_audit_entries": beta_snapshot.audit.len()
    });
    if let Some(path) = argument(&args, "--summary-file") {
        fs::write(path, serde_json::to_vec_pretty(&summary)?)?;
    }
    println!("{summary}");
    Ok(())
}

async fn seed_r3(
    client: &KshiftClient,
    cancel: &CancellationToken,
    path: PathBuf,
) -> Result<(), Box<dyn std::error::Error>> {
    let project = Uuid::from_u128(R3_PROJECT_ID);
    let actor = Uuid::parse_str(&required_env("KSHIFT_ACTOR_ID")?)?;
    let today = chrono::Utc::now().date_naive();
    let first = today - chrono::Days::new(5);
    let last = today - chrono::Days::new(3);
    let mut revision = client
        .execute_command(
            &envelope(
                project,
                None,
                Command::CreateProject {
                    name: "R3 Linkage Fixture".to_owned(),
                    time_zone: "UTC".to_owned(),
                },
            ),
            None,
            cancel,
        )
        .await?
        .revision;
    let mut tasks = Vec::new();
    for (title, has_parent, explicit) in [
        ("A Root", false, true),
        ("B Child", true, true),
        ("C Missing dates", false, false),
    ] {
        let parent = if has_parent {
            tasks.first().copied()
        } else {
            None
        };
        let outcome = client
            .execute_command(
                &envelope(
                    project,
                    Some(revision),
                    Command::CreateTask {
                        task_id: Uuid::new_v4(),
                        title: title.to_owned(),
                        description_markdown: String::new(),
                        status: TaskStatus::Todo,
                        priority: TaskPriority::Medium,
                        assignee_ids: vec![actor],
                        planned_on: first,
                        starts_on: explicit.then_some(first),
                        due_on: explicit.then_some(last),
                        tags: Vec::new(),
                        parent_task_id: parent,
                        dependency_task_ids: Vec::new(),
                    },
                ),
                None,
                cancel,
            )
            .await?;
        revision = outcome.revision;
        let id = outcome
            .event
            .changes
            .iter()
            .find_map(|change| match change {
                Change::TaskCreated { task } | Change::TaskUpdated { task } => Some(task.id),
                _ => None,
            })
            .ok_or("seed create returned no task ID")?;
        tasks.push(id);
    }
    let [root, child, unknown] = tasks[..] else {
        return Err("invalid number of fixture tasks".into());
    };
    let summary = json!({"project_id": project, "revision": revision, "actor_id": actor,
        "root": root, "child": child, "unknown": unknown, "starts_on": first, "due_on": last});
    fs::write(path, serde_json::to_vec_pretty(&summary)?)?;
    println!("{summary}");
    Ok(())
}

async fn probe_r3(
    client: &KshiftClient,
    cancel: &CancellationToken,
    path: PathBuf,
    stage: &str,
) -> Result<(), Box<dyn std::error::Error>> {
    let fixture: serde_json::Value = serde_json::from_slice(&fs::read(path)?)?;
    let field = |name: &str| {
        fixture[name]
            .as_str()
            .ok_or_else(|| format!("missing fixture field {name}"))
    };
    let project: Uuid = field("project_id")?.parse()?;
    let root: Uuid = field("root")?.parse()?;
    let child: Uuid = field("child")?.parse()?;
    let before = client.get_snapshot(project, None, cancel).await?;
    let revision = before.project.current_revision;
    let root_task = before
        .tasks
        .iter()
        .find(|task| task.id == root)
        .ok_or("missing root")?;
    let child_task = before
        .tasks
        .iter()
        .find(|task| task.id == child)
        .ok_or("missing child")?;
    let mut stale = None;
    let mut ordinary = None;
    if stage == "between" || stage == "after" {
        let preview = if stage == "between" {
            let first = root_task.starts_on.ok_or("missing root start")? + chrono::Days::new(1);
            let last = root_task.due_on.ok_or("missing root end")? + chrono::Days::new(1);
            Some(
                client
                    .preview_linked_reschedule(
                        &v1::PreviewLinkedRescheduleRequest {
                            project_id: project.to_string(),
                            root_task_id: root.to_string(),
                            expected_revision: revision,
                            starts_on: first.to_string(),
                            due_on: last.to_string(),
                        },
                        None,
                        cancel,
                    )
                    .await?,
            )
        } else {
            None
        };
        let status = if stage == "between" {
            TaskStatus::Blocked
        } else {
            TaskStatus::InProgress
        };
        let outcome = client
            .execute_command(
                &envelope(
                    project,
                    Some(revision),
                    Command::UpdateTask {
                        task_id: child,
                        expected_entity_version: child_task.version,
                        patch: TaskPatch {
                            status: Maybe::Value(status),
                            ..Default::default()
                        },
                    },
                ),
                None,
                cancel,
            )
            .await?;
        assert_eq!(outcome.revision, revision + 1);
        ordinary = Some(json!({"revision": outcome.revision, "command_id": outcome.command_id}));
        if let Some(preview) = preview {
            let prior = client.get_snapshot(project, None, cancel).await?;
            let prior_plan = client
                .get_plan_depth_snapshot(project, None, cancel)
                .await?;
            let failed_id = Uuid::new_v4();
            let error = client
                .execute_linked_reschedule(
                    &v1::ExecuteLinkedRescheduleRequest {
                        client_id: Uuid::new_v4().to_string(),
                        command_id: failed_id.to_string(),
                        preview: Some(preview),
                        reason: "Stale live fixture preview".to_owned(),
                    },
                    None,
                    cancel,
                )
                .await
                .expect_err("stale preview must reject");
            assert!(
                matches!(error, kshift_client::ClientError::Conflict(_)),
                "{error}"
            );
            let mut rejected = vec![
                json!({"case": "linked_stale_preview", "command_id": failed_id, "code": error.code()}),
            ];
            for (case, earliest_revision, expected_version) in [
                ("ordinary_stale_revision", revision, child_task.version + 1),
                (
                    "ordinary_stale_entity",
                    outcome.revision,
                    child_task.version,
                ),
            ] {
                let request = envelope(
                    project,
                    Some(earliest_revision),
                    Command::UpdateTask {
                        task_id: child,
                        expected_entity_version: expected_version,
                        patch: TaskPatch {
                            status: Maybe::Value(TaskStatus::Done),
                            ..Default::default()
                        },
                    },
                );
                let failure = client
                    .execute_command(&request, None, cancel)
                    .await
                    .expect_err("stale ordinary update must reject");
                assert!(
                    matches!(failure, kshift_client::ClientError::Conflict(_)),
                    "{failure}"
                );
                rejected.push(
                    json!({"case": case, "command_id": request.command_id, "code": failure.code()}),
                );
            }
            let after = client.get_snapshot(project, None, cancel).await?;
            assert_eq!(prior.project, after.project);
            assert_eq!(prior.tasks, after.tasks);
            assert_eq!(prior.audit, after.audit);
            assert_eq!(
                prior_plan,
                client
                    .get_plan_depth_snapshot(project, None, cancel)
                    .await?
            );
            stale = Some(json!({"rejected": rejected, "revision": after.project.current_revision}));
        }
    }
    let plain = client.get_snapshot(project, None, cancel).await?;
    let plan = client
        .get_plan_depth_snapshot(project, None, cancel)
        .await?
        .snapshot;
    let prediction = client
        .get_plan_predictions(
            &v1::GetPlanPredictionsRequest {
                project_id: project.to_string(),
                expected_revision: plain.project.current_revision,
                task_ids: vec![
                    root.to_string(),
                    child.to_string(),
                    field("unknown")?.to_owned(),
                ],
            },
            None,
            cancel,
        )
        .await?;
    println!(
        "{}",
        json!({"stage": stage, "project_id": project, "revision": plain.project.current_revision,
        "plain": plain.tasks, "plan": plan, "ordinary": ordinary, "stale": stale, "prediction": prediction})
    );
    Ok(())
}

// The shell interrupts the real server, waits for Reconnecting, then holds this
// probe while the GUI commits. Resuming it must replay the missed outbox row.
async fn watch(client: &KshiftClient, project_id: Uuid) -> Result<(), Box<dyn std::error::Error>> {
    let cancel = CancellationToken::new();
    let (tx, mut rx) = tokio::sync::mpsc::channel(8);
    let scenario = async {
        while let Some(event) = rx.recv().await {
            match event {
                ClientEvent::Snapshot(snapshot) => println!(
                    "{}",
                    json!({
                        "event": "initial_snapshot", "project_id": snapshot.project.id,
                        "revision": snapshot.project.current_revision,
                    })
                ),
                ClientEvent::Reconnecting(notice) => println!(
                    "{}",
                    json!({
                        "event": "reconnecting", "notice": notice,
                    })
                ),
                ClientEvent::Change(event) => {
                    let ids = event
                        .changes
                        .iter()
                        .filter_map(|change| match change {
                            Change::TaskCreated { task } | Change::TaskUpdated { task } => {
                                Some(task.id)
                            }
                            _ => None,
                        })
                        .collect::<Vec<_>>();
                    println!(
                        "{}",
                        json!({
                            "event": "change", "project_id": event.project_id,
                            "revision": event.revision, "command_id": event.command_id,
                            "upserted_task_ids": ids,
                        })
                    );
                    return Ok::<(), Box<dyn std::error::Error>>(());
                }
                ClientEvent::ResetRequired(notice) => {
                    return Err(format!("Expected replay, got reset: {notice:?}").into())
                }
                ClientEvent::Error(error) => return Err(format!("Watch failed: {error:?}").into()),
            }
        }
        Err("watch ended without replaying a change".into())
    };
    let (exit, observed) = tokio::join!(
        client.watch_project(project_id, None, cancel.clone(), tx),
        async {
            let result = tokio::time::timeout(Duration::from_secs(900), scenario).await;
            cancel.cancel();
            result
        },
    );
    let _ = exit;
    observed?
}
