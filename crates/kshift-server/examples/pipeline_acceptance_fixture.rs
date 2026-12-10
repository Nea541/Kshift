//! Acceptance-only helper for Issue #334 live GitHub sandbox setup.
//!
//! This example exercises the production GitHub App configuration, user-token
//! registration, repository import, sync, Source Reader, reconcile and
//! read-only pipeline RPCs. It is not shipped as a product binary.

use std::{
    collections::HashSet,
    env, fs,
    io::Write,
    path::PathBuf,
    process::{Command, Stdio},
    time::Duration,
};

use chrono::{DateTime, Duration as ChronoDuration, Utc};
use contract::v1;
use kshift_client::{AuthToken, ClientConfig, KshiftClient, MAX_RESPONSE_BYTES};
use kshift_server::github::secret::EnvelopeFileSecretResolver;
use prost::Message;
use prost_types::Timestamp;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use tokio_util::sync::CancellationToken;
use uuid::Uuid;

#[derive(sqlx::FromRow)]
struct AcceptanceAttestationRow {
    stage: i32,
    attempt: i64,
    gate_key: String,
    platform_key: String,
    id: Uuid,
    input: Vec<u8>,
    recorded_at: DateTime<Utc>,
}

fn required(name: &str) -> Result<String, Box<dyn std::error::Error>> {
    env::var(name).map_err(|_| format!("{name} is required").into())
}

fn path(name: &str) -> Result<PathBuf, Box<dyn std::error::Error>> {
    Ok(PathBuf::from(required(name)?))
}

fn file_ref(path: &std::path::Path) -> Result<String, Box<dyn std::error::Error>> {
    let canonical = fs::canonicalize(path)?;
    Ok(format!("file:{}", canonical.display()))
}

fn timestamp_now_plus(hours: i64) -> Timestamp {
    let value = Utc::now() + ChronoDuration::hours(hours);
    Timestamp {
        seconds: value.timestamp(),
        nanos: value.timestamp_subsec_nanos() as i32,
    }
}

async fn client() -> Result<KshiftClient, Box<dyn std::error::Error>> {
    let config = ClientConfig::new(
        required("KSHIFT_ENDPOINT")?,
        fs::read(path("KSHIFT_CA_PATH")?)?,
        Some("localhost".to_owned()),
        Duration::from_secs(30),
        MAX_RESPONSE_BYTES,
    )?;
    let client = KshiftClient::new(config)?;
    client
        .set_token(AuthToken::new(required("KSHIFT_TOKEN")?)?)
        .await;
    Ok(client)
}

async fn fetch_all_objects(
    client: &KshiftClient,
    project_id: &str,
    binding_id: &str,
) -> Result<Vec<v1::GitHubObject>, Box<dyn std::error::Error>> {
    let mut result = Vec::new();
    let mut page_token = None;
    loop {
        let response = client
            .list_github_objects(
                v1::ListGitHubObjectsRequest {
                    project_id: project_id.to_owned(),
                    binding_id: Some(binding_id.to_owned()),
                    kinds: Vec::new(),
                    page_size: 100,
                    page_token: page_token.clone(),
                    include_tombstoned: false,
                },
                None,
            )
            .await?;
        result.extend(response.objects);
        match response.next_page_token {
            Some(token) if !token.is_empty() => page_token = Some(token),
            _ => break,
        }
    }
    Ok(result)
}

async fn wait_for_sync(
    client: &KshiftClient,
    project_id: &str,
    binding_id: &str,
) -> Result<v1::GetGitHubSyncStatusResponse, Box<dyn std::error::Error>> {
    let deadline = tokio::time::Instant::now() + Duration::from_secs(300);
    loop {
        let status = client
            .get_github_sync_status(
                v1::GetGitHubSyncStatusRequest {
                    project_id: project_id.to_owned(),
                    binding_id: binding_id.to_owned(),
                },
                None,
            )
            .await?;
        let binding_fresh = status
            .binding
            .as_ref()
            .is_some_and(|binding| binding.freshness == v1::GitHubFreshness::Fresh as i32);
        if status.backfill_complete && binding_fresh && status.pending_streams == 0 {
            return Ok(status);
        }
        if tokio::time::Instant::now() >= deadline {
            return Err(format!("GitHub sync did not become fresh: {status:?}").into());
        }
        tokio::time::sleep(Duration::from_secs(2)).await;
    }
}

async fn refreshed_user_refs(
    resolver: &EnvelopeFileSecretResolver,
    refresh_ref: &str,
    client_id: &str,
    client_secret_path: &std::path::Path,
    scratch: &std::path::Path,
) -> Result<(String, String, Timestamp, Timestamp), Box<dyn std::error::Error>> {
    use kshift_server::github::secret::SecretResolver;
    let _ = rustls::crypto::ring::default_provider().install_default();
    let refresh_token = resolver.resolve(refresh_ref).await?;
    let client_secret = fs::read_to_string(client_secret_path)?;
    let body = format!(
        "client_id={}&client_secret={}&grant_type=refresh_token&refresh_token={}",
        urlencoding::encode(client_id),
        urlencoding::encode(client_secret.trim()),
        urlencoding::encode(refresh_token.trim())
    );
    let mut child = Command::new("curl")
        .args([
            "-fsS",
            "-H",
            "Accept: application/json",
            "-H",
            "Content-Type: application/x-www-form-urlencoded",
            "--data-binary",
            "@-",
            "https://github.com/login/oauth/access_token",
        ])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()?;
    child
        .stdin
        .as_mut()
        .ok_or("curl stdin unavailable")?
        .write_all(body.as_bytes())?;
    let output = child.wait_with_output()?;
    if !output.status.success() {
        return Err(format!(
            "GitHub OAuth token refresh failed: {}",
            String::from_utf8_lossy(&output.stderr)
        )
        .into());
    }
    let value: Value = serde_json::from_slice(&output.stdout)?;
    if value.get("error").is_some() {
        return Err(format!("GitHub OAuth token refresh failed: {value}").into());
    }
    let access = value
        .get("access_token")
        .and_then(Value::as_str)
        .ok_or("OAuth response omitted access_token")?;
    let refreshed = value
        .get("refresh_token")
        .and_then(Value::as_str)
        .unwrap_or(refresh_token.as_str());
    let access_ref = format!("envelope:{}", scratch.join("user-access.enc").display());
    let refresh_ref = format!("envelope:{}", scratch.join("user-refresh.enc").display());
    resolver.replace(&access_ref, access).await?;
    resolver.replace(&refresh_ref, refreshed).await?;
    let access_hours = value
        .get("expires_in")
        .and_then(Value::as_i64)
        .map(|seconds| seconds / 3600)
        .unwrap_or(8)
        .max(1);
    let refresh_hours = value
        .get("refresh_token_expires_in")
        .and_then(Value::as_i64)
        .map(|seconds| seconds / 3600)
        .unwrap_or(24 * 30)
        .max(1);
    Ok((
        access_ref,
        refresh_ref,
        timestamp_now_plus(access_hours),
        timestamp_now_plus(refresh_hours),
    ))
}

async fn bootstrap() -> Result<Value, Box<dyn std::error::Error>> {
    let client = client().await?;
    let cancel = CancellationToken::new();
    let _ = &cancel;
    let actor_id = required("KSHIFT_ACTOR_ID")?;
    let github_user_id = required("KSHIFT_GITHUB_USER_ID")?.parse::<i64>()?;
    let login = required("KSHIFT_GITHUB_LOGIN")?;
    let project_id = Uuid::parse_str(&required("KSHIFT_ACCEPTANCE_PROJECT_ID")?)?;
    let repository_id = required("KSHIFT_ACCEPTANCE_REPOSITORY_ID")?.parse::<i64>()?;
    let retry_connection_id = env::var("KSHIFT_ACCEPTANCE_CONNECTION_ID").ok();
    let retry_client_id = env::var("KSHIFT_ACCEPTANCE_CLIENT_ID")
        .ok()
        .map(|value| Uuid::parse_str(&value))
        .transpose()?
        .unwrap_or_else(Uuid::new_v4)
        .to_string();
    let retry_command_id = env::var("KSHIFT_ACCEPTANCE_COMMAND_ID")
        .ok()
        .map(|value| Uuid::parse_str(&value))
        .transpose()?
        .unwrap_or_else(Uuid::new_v4)
        .to_string();
    let scratch = path("KSHIFT_ACCEPTANCE_SCRATCH")?;
    fs::create_dir_all(&scratch)?;

    let connection = client
        .configure_github_connection(
            v1::ConfigureGitHubConnectionRequest {
                connection_id: retry_connection_id,
                host: "github.com".to_owned(),
                web_base: "https://github.com".to_owned(),
                rest_base: "https://api.github.com".to_owned(),
                graphql_url: "https://api.github.com/graphql".to_owned(),
                app_id: required("KSHIFT_GITHUB_APP_ID")?.parse::<i64>()?,
                installation_id: required("KSHIFT_GITHUB_INSTALLATION_ID")?.parse::<i64>()?,
                app_private_key_ref: file_ref(&path("KSHIFT_GITHUB_PRIVATE_KEY_PATH")?)?,
                client_secret_ref: file_ref(&path("KSHIFT_GITHUB_CLIENT_SECRET_PATH")?)?,
                webhook_secret_ref: Some(file_ref(&path("KSHIFT_WEBHOOK_SECRET_PATH")?)?),
                provider_version: "2022-11-28".to_owned(),
                capability_profile: "app-installation-read".to_owned(),
                client_id: required("KSHIFT_GITHUB_CLIENT_ID")?,
            },
            None,
        )
        .await?;
    let connection = connection
        .connection
        .ok_or("configure connection response omitted connection")?;

    use kshift_server::github::secret::SecretResolver;
    let resolver =
        EnvelopeFileSecretResolver::from_key_file(&path("KSHIFT_GITHUB_SECRET_KEK_FILE")?)?;
    let (access_ref, refresh_ref, access_expires_at, refresh_expires_at) =
        if let Ok(access_token) = env::var("KSHIFT_GITHUB_USER_ACCESS_TOKEN") {
            let access_ref = format!("envelope:{}", scratch.join("user-access.enc").display());
            let refresh_ref = format!("envelope:{}", scratch.join("user-refresh.enc").display());
            resolver.replace(&access_ref, access_token.trim()).await?;
            resolver.replace(&refresh_ref, access_token.trim()).await?;
            (
                access_ref,
                refresh_ref,
                timestamp_now_plus(8),
                timestamp_now_plus(24 * 30),
            )
        } else {
            let access_path = fs::canonicalize(path("KSHIFT_GITHUB_USER_ACCESS_TOKEN_PATH")?)?;
            let refresh_path = fs::canonicalize(path("KSHIFT_GITHUB_USER_REFRESH_TOKEN_PATH")?)?;
            let access_bytes = fs::read(&access_path)?;
            let refresh_bytes = fs::read(&refresh_path)?;
            let source_refresh_ref = if refresh_bytes.starts_with(b"KSHIFT1") {
                format!("envelope:{}", refresh_path.display())
            } else {
                let reference = format!(
                    "envelope:{}",
                    scratch.join("source-user-refresh.enc").display()
                );
                resolver
                    .replace(&reference, String::from_utf8(refresh_bytes)?.trim())
                    .await?;
                reference
            };
            if !access_bytes.starts_with(b"KSHIFT1") {
                let reference = format!(
                    "envelope:{}",
                    scratch.join("source-user-access.enc").display()
                );
                resolver
                    .replace(&reference, String::from_utf8(access_bytes)?.trim())
                    .await?;
            }
            refreshed_user_refs(
                &resolver,
                &source_refresh_ref,
                &connection.client_id,
                &path("KSHIFT_GITHUB_CLIENT_SECRET_PATH")?,
                &scratch,
            )
            .await?
        };
    client
        .register_github_user_authorization(
            v1::RegisterGitHubUserAuthorizationRequest {
                connection_id: connection.connection_id.clone(),
                github_user_id,
                login: login.clone(),
                access_secret_ref: access_ref,
                refresh_secret_ref: refresh_ref,
                access_expires_at: Some(access_expires_at),
                refresh_expires_at: Some(refresh_expires_at),
                granted_permissions_json: json!({
                    "contents": "read",
                    "issues": "read",
                    "discussions": "read",
                    "pull_requests": "read",
                    "checks": "read"
                })
                .to_string(),
            },
            None,
        )
        .await?;

    let imported = client
        .import_github_repository(
            v1::ImportGitHubRepositoryRequest {
                connection_id: connection.connection_id.clone(),
                repository_id,
                project_id: project_id.to_string(),
                project_name: required("KSHIFT_ACCEPTANCE_PROJECT_NAME")?,
                time_zone: "Asia/Shanghai".to_owned(),
                client_id: retry_client_id,
                command_id: retry_command_id,
            },
            None,
        )
        .await?;
    let project = imported.project.ok_or("import response omitted project")?;
    let binding = imported.binding.ok_or("import response omitted binding")?;
    let sync = wait_for_sync(&client, &project.id, &binding.binding_id).await?;
    let objects = fetch_all_objects(&client, &project.id, &binding.binding_id).await?;

    let mut source_documents = Vec::new();
    for object in &objects {
        if matches!(
            object.kind(),
            v1::GitHubObjectKind::Discussion
                | v1::GitHubObjectKind::Issue
                | v1::GitHubObjectKind::PullRequest
        ) {
            let source = client
                .get_github_source_document(
                    v1::GetGitHubSourceDocumentRequest {
                        project_id: project.id.clone(),
                        object_id: object.object_id.clone(),
                        comment_page_size: 100,
                        comment_page_token: None,
                    },
                    None,
                )
                .await?;
            source_documents.push(json!({
                "object_id": object.object_id,
                "kind": object.kind,
                "external_object_id": object.external_object_id,
                "body_is_truncated": source.body_is_truncated,
                "comments_are_truncated": source.comments_are_truncated,
                "comment_count": source.comments.len()
            }));
        }
    }

    Ok(json!({
        "actor_id": actor_id,
        "github_login": login,
        "connection": {
            "connection_id": connection.connection_id,
            "state": connection.state,
            "app_id": connection.app_id,
            "installation_id": connection.installation_id
        },
        "project": {
            "id": project.id,
            "name": project.name,
            "revision": project.revision
        },
        "binding": {
            "binding_id": binding.binding_id,
            "freshness": binding.freshness,
            "projection_revision": binding.projection_revision,
            "repository": binding.repository.as_ref().map(|repository| json!({
                "repository_id": repository.repository_id,
                "full_name": repository.full_name,
                "visibility": repository.visibility,
                "default_branch": repository.default_branch,
                "archived": repository.archived,
                "source_url": repository.source_url
            })),
            "backfill_complete": sync.backfill_complete,
            "completed_streams": sync.completed_streams,
            "total_streams": sync.total_streams
        },
        "objects": objects.iter().map(|object| json!({
            "object_id": object.object_id,
            "kind": object.kind,
            "external_object_id": object.external_object_id,
            "title": object.title,
            "workflow_state": object.workflow_state,
            "source_url": object.source_url,
            "freshness": object.freshness,
            "visibility": object.visibility,
            "is_truncated": object.is_truncated,
            "source_version": object.source_version
        })).collect::<Vec<_>>(),
        "source_documents": source_documents
    }))
}

async fn pipeline() -> Result<Value, Box<dyn std::error::Error>> {
    let client = client().await?;
    let request = v1::GetDeliveryPipelineRequest {
        project_id: required("KSHIFT_ACCEPTANCE_PROJECT_ID")?,
        anchor_object_id: required("KSHIFT_ACCEPTANCE_ANCHOR_ID")?,
        ruleset_version: env::var("KSHIFT_ACCEPTANCE_RULESET_VERSION").ok(),
    };
    let response = client.get_delivery_pipeline(request, None).await?;
    Ok(serde_json::to_value(response.snapshot)?)
}

async fn reconcile() -> Result<Value, Box<dyn std::error::Error>> {
    let client = client().await?;
    let response = client
        .trigger_github_reconcile(
            v1::TriggerGitHubReconcileRequest {
                project_id: required("KSHIFT_ACCEPTANCE_PROJECT_ID")?,
                binding_id: required("KSHIFT_ACCEPTANCE_BINDING_ID")?,
                request_id: Uuid::new_v4().to_string(),
            },
            None,
        )
        .await?;
    Ok(json!({
        "binding_id": response.binding_id,
        "scan_generation": response.scan_generation,
        "already_running": response.already_running
    }))
}

async fn write_disabled_probe() -> Result<Value, Box<dyn std::error::Error>> {
    let client = client().await?;
    let request = v1::SubmitGitHubMutationRequest {
        client_id: Uuid::new_v4().to_string(),
        command_id: Uuid::new_v4().to_string(),
        project_id: required("KSHIFT_ACCEPTANCE_PROJECT_ID")?,
        binding_id: required("KSHIFT_ACCEPTANCE_BINDING_ID")?,
        expected_projection_revision: None,
        mutation: Some(v1::GitHubMutation {
            mutation: Some(v1::git_hub_mutation::Mutation::CreateIssue(
                v1::GitHubCreateIssueMutation {
                    title: "Kshift #334 disabled-write probe".to_owned(),
                    body_markdown: "This request must be rejected before provider I/O.".to_owned(),
                    labels: Vec::new(),
                    assignee_logins: Vec::new(),
                    milestone_number: None,
                },
            )),
        }),
    };
    match client.submit_github_mutation(request, None).await {
        Ok(response) => Ok(json!({
            "rejected": false,
            "operation": response.operation.map(|operation| operation.operation_id),
        })),
        Err(error) => Ok(json!({
            "rejected": true,
            "code": error.code(),
            "message": error.view().message,
        })),
    }
}

async fn source_docs() -> Result<Value, Box<dyn std::error::Error>> {
    let client = client().await?;
    let project_id = required("KSHIFT_ACCEPTANCE_PROJECT_ID")?;
    let binding_id = required("KSHIFT_ACCEPTANCE_BINDING_ID")?;
    let objects = fetch_all_objects(&client, &project_id, &binding_id).await?;
    let accepted_object_ids = [
        required("KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID")?,
        required("KSHIFT_ACCEPTANCE_MAIN_ISSUE_OBJECT_ID")?,
        required("KSHIFT_ACCEPTANCE_CHILD_ISSUE_OBJECT_ID")?,
        required("KSHIFT_ACCEPTANCE_PR_OBJECT_ID")?,
    ];
    let comment_page_size = env::var("KSHIFT_ACCEPTANCE_COMMENT_PAGE_SIZE")
        .ok()
        .and_then(|value| value.parse::<u32>().ok())
        .unwrap_or(100)
        .clamp(1, 100);
    let mut sources = Vec::new();
    for object in objects
        .iter()
        .filter(|object| accepted_object_ids.iter().any(|id| id == &object.object_id))
    {
        if matches!(
            object.kind(),
            v1::GitHubObjectKind::Discussion
                | v1::GitHubObjectKind::Issue
                | v1::GitHubObjectKind::PullRequest
        ) {
            let mut page_token = None;
            let mut page_count = 0_u32;
            let mut comment_count = 0_usize;
            let mut comments_are_truncated = false;
            let mut body_is_truncated = false;
            let mut body_bytes = 0_usize;
            let mut body_markdowns = Vec::new();
            let mut comment_external_ids = Vec::new();
            let mut seen_comment_ids = HashSet::new();
            loop {
                let source = client
                    .get_github_source_document(
                        v1::GetGitHubSourceDocumentRequest {
                            project_id: project_id.clone(),
                            object_id: object.object_id.clone(),
                            comment_page_size,
                            comment_page_token: page_token.clone(),
                        },
                        None,
                    )
                    .await?;
                page_count += 1;
                comment_count += source.comments.len();
                for comment in &source.comments {
                    if !seen_comment_ids.insert(comment.external_comment_id.clone()) {
                        return Err(
                            "Source Reader returned a duplicate comment identity across pages"
                                .into(),
                        );
                    }
                    comment_external_ids.push(comment.external_comment_id.clone());
                }
                comments_are_truncated |= source.comments_are_truncated;
                body_is_truncated |= source.body_is_truncated;
                body_bytes = body_bytes.max(source.body_markdown.len());
                body_markdowns.push(source.body_markdown.clone());
                let next = source.next_comment_page_token;
                if next.is_none() || page_count >= 100 {
                    break;
                }
                page_token = next;
            }
            sources.push(json!({
                "object_id": object.object_id,
                "kind": object.kind,
                "external_object_id": object.external_object_id,
                "body_bytes": body_bytes,
                "body_sha256": format!(
                    "{:x}",
                    Sha256::digest(body_markdowns.last().map(String::as_bytes).unwrap_or_default())
                ),
                "body_is_truncated": body_is_truncated,
                "comments_are_truncated": comments_are_truncated,
                "comment_count": comment_count,
                "comment_external_ids": comment_external_ids,
                "page_count": page_count,
            }));
        }
    }
    Ok(json!({"objects": objects.len(), "sources": sources}))
}

async fn workflow_consistency() -> Result<Value, Box<dyn std::error::Error>> {
    let database_url = required("KSHIFT_DATABASE_URL")?;
    let pool = sqlx::PgPool::connect(&database_url).await?;
    let project_id = Uuid::parse_str(&required("KSHIFT_ACCEPTANCE_PROJECT_ID")?)?;
    let binding_id = Uuid::parse_str(&required("KSHIFT_ACCEPTANCE_BINDING_ID")?)?;
    let discussion_external_id = required("KSHIFT_ACCEPTANCE_DISCUSSION_EXTERNAL_ID")?;
    let (workflow_id, revision, snapshot): (Uuid, i64, Vec<u8>) = sqlx::query_as(
        "SELECT id,revision,snapshot FROM kshift.workflow_instance WHERE project_id=$1 AND binding_id=$2 AND discussion_external_id=$3 ORDER BY revision DESC,id LIMIT 1",
    )
    .bind(project_id)
    .bind(binding_id)
    .bind(&discussion_external_id)
    .fetch_one(&pool)
    .await?;
    let state = v1::WorkflowState::decode(snapshot.as_slice())?;
    let baseline = state.baseline.as_ref();
    let locked = baseline.and_then(|value| value.locked_versions.last());
    let content = locked.and_then(|value| value.content.as_ref());
    let mut active_evidence = state
        .active_attempts
        .iter()
        .flat_map(|attempt| attempt.matrix_items.iter())
        .flat_map(|item| item.evidence.iter())
        .map(|reference| {
            json!({
                "evidence_id": reference.evidence_id,
                "kind": reference.kind,
                "source_version": reference.source_version,
            })
        })
        .collect::<Vec<_>>();
    active_evidence.sort_by(|left, right| {
        left["evidence_id"]
            .as_str()
            .cmp(&right["evidence_id"].as_str())
    });
    active_evidence.dedup_by(|left, right| left["evidence_id"] == right["evidence_id"]);
    let mut baseline_evidence = baseline
        .into_iter()
        .flat_map(|value| value.locked_versions.iter())
        .flat_map(|version| version.evidence.iter())
        .map(|reference| {
            json!({
                "evidence_id": reference.evidence_id,
                "kind": reference.kind,
                "source_version": reference.source_version,
            })
        })
        .collect::<Vec<_>>();
    baseline_evidence.sort_by(|left, right| {
        left["evidence_id"]
            .as_str()
            .cmp(&right["evidence_id"].as_str())
    });
    baseline_evidence.dedup_by(|left, right| left["evidence_id"] == right["evidence_id"]);
    let attestations: Vec<AcceptanceAttestationRow> = sqlx::query_as(
        "SELECT stage,attempt,gate_key,platform_key,id,input,recorded_at FROM kshift.workflow_attestation WHERE workflow_id=$1 ORDER BY stage,attempt,gate_key,platform_key",
    )
    .bind(workflow_id)
    .fetch_all(&pool)
    .await?;
    let attestations = attestations
        .into_iter()
        .map(|row| {
            let decoded = v1::RecordWorkflowEvidenceRequest::decode(row.input.as_slice()).ok();
            json!({
                "stage": row.stage,
                "attempt": row.attempt,
                "gate_key": row.gate_key,
                "platform_key": row.platform_key,
                "id": row.id,
                "recorded_at": row.recorded_at.to_rfc3339(),
                "conclusion": decoded.as_ref().map(|value| value.conclusion.clone()).unwrap_or_default(),
                "artifact_refs": decoded.as_ref().map(|value| value.artifact_refs.clone()).unwrap_or_default(),
                "source_facts": decoded.map(|value| value.source_facts.into_iter().map(|fact| json!({
                    "binding_id": fact.binding_id,
                    "kind": fact.kind,
                    "external_object_id": fact.external_object_id,
                    "source_version": fact.source_version,
                })).collect::<Vec<_>>()).unwrap_or_default(),
            })
        })
        .collect::<Vec<_>>();
    let objects: Vec<(Uuid, String, String)> = sqlx::query_as(
        "SELECT id,kind::text,external_object_id FROM kshift.github_external_object WHERE binding_id=$1",
    )
    .bind(binding_id)
    .fetch_all(&pool)
    .await?;
    let objects = objects
        .into_iter()
        .map(|(object_id, kind, external_object_id)| {
            let kind = match kind.as_str() {
                "issue" => 2,
                "discussion" => 3,
                "pull_request" => 4,
                "repository" => 1,
                "commit" => 5,
                "review" => 6,
                "check_run" => 7,
                _ => 0,
            };
            (
                format!("{kind}:{external_object_id}"),
                object_id.to_string(),
            )
        })
        .collect::<std::collections::BTreeMap<_, _>>();
    let workflow_event_count: i64 =
        sqlx::query_scalar("SELECT count(*) FROM kshift.workflow_event WHERE workflow_id=$1")
            .bind(workflow_id)
            .fetch_one(&pool)
            .await?;
    pool.close().await;
    Ok(json!({
        "schema": "kshift.acceptance-334.workflow-consistency.v1",
        "workflow_id": workflow_id,
        "binding_id": binding_id,
        "revision": revision,
        "discussion_external_id": discussion_external_id,
        "baseline": {
            "status": baseline.map(|value| value.status).unwrap_or_default(),
            "version": locked.map(|value| value.version).unwrap_or_default(),
            "content": {
                "target_metrics": content.map(|value| value.target_metrics.clone()).unwrap_or_default(),
                "experience_boundaries": content.map(|value| value.experience_boundaries.clone()).unwrap_or_default(),
                "acceptance_criteria": content.map(|value| value.acceptance_criteria.clone()).unwrap_or_default(),
            },
            "evidence_ids": locked.map(|value| value.evidence.iter().map(|item| item.evidence_id.clone()).collect::<Vec<_>>()).unwrap_or_default(),
        },
        "active_attempt_evidence": active_evidence,
        "baseline_evidence": baseline_evidence,
        "attestations": attestations,
        "workflow_event_count": workflow_event_count,
        "objects": objects,
    }))
}

async fn seed_local() -> Result<Value, Box<dyn std::error::Error>> {
    let database_url = required("KSHIFT_DATABASE_URL")?;
    let pool = sqlx::PgPool::connect(&database_url).await?;
    let project_id = Uuid::parse_str(&required("KSHIFT_ACCEPTANCE_PROJECT_ID")?)?;
    let binding_id = Uuid::parse_str(&required("KSHIFT_ACCEPTANCE_BINDING_ID")?)?;
    let owner_id = Uuid::parse_str(&required("KSHIFT_ACCEPTANCE_OWNER_ID")?)?;
    let approver_id = Uuid::parse_str(&required("KSHIFT_ACCEPTANCE_APPROVER_ID")?)?;
    let discussion_object_id =
        Uuid::parse_str(&required("KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID")?)?;
    let discussion_external_id = required("KSHIFT_ACCEPTANCE_DISCUSSION_EXTERNAL_ID")?;
    let main_issue_object_id =
        Uuid::parse_str(&required("KSHIFT_ACCEPTANCE_MAIN_ISSUE_OBJECT_ID")?)?;
    let main_issue_external_id = required("KSHIFT_ACCEPTANCE_MAIN_ISSUE_EXTERNAL_ID")?;
    let child_issue_object_id =
        Uuid::parse_str(&required("KSHIFT_ACCEPTANCE_CHILD_ISSUE_OBJECT_ID")?)?;
    let child_issue_external_id = required("KSHIFT_ACCEPTANCE_CHILD_ISSUE_EXTERNAL_ID")?;
    let pull_request_object_id = Uuid::parse_str(&required("KSHIFT_ACCEPTANCE_PR_OBJECT_ID")?)?;
    let workflow_id = Uuid::new_v4();
    let main_issue_source_version: String =
        sqlx::query_scalar("SELECT source_version FROM kshift.github_external_object WHERE id=$1")
            .bind(main_issue_object_id)
            .fetch_one(&pool)
            .await?;

    sqlx::query("INSERT INTO kshift.project_member(project_id,user_id,role,created_at,updated_at) VALUES($1,$2,'viewer',now(),now()) ON CONFLICT DO NOTHING")
        .bind(project_id).bind(approver_id).execute(&pool).await?;
    for (role, actor, human) in [(1_i32, owner_id, true), (6_i32, approver_id, true)] {
        sqlx::query("INSERT INTO kshift.workflow_principal(project_id,role,actor_id,human) VALUES($1,$2,$3,$4) ON CONFLICT (project_id,role) DO UPDATE SET actor_id=EXCLUDED.actor_id,human=EXCLUDED.human")
            .bind(project_id).bind(role).bind(actor).bind(human).execute(&pool).await?;
    }

    for (source, target, target_external, kind) in [
        (
            discussion_object_id,
            Some(main_issue_object_id),
            main_issue_external_id.as_str(),
            "linked_issue",
        ),
        (
            pull_request_object_id,
            Some(child_issue_object_id),
            child_issue_external_id.as_str(),
            "linked_issue",
        ),
    ] {
        sqlx::query("INSERT INTO kshift.github_object_relation(id,binding_id,source_object_id,target_external_object_id,target_object_id,relation_kind,authority,created_at) VALUES($1,$2,$3,$4,$5,$6,'kshift_local',now()) ON CONFLICT (binding_id,source_object_id,relation_kind,target_external_object_id) DO UPDATE SET target_object_id=EXCLUDED.target_object_id")
            .bind(Uuid::new_v4()).bind(binding_id).bind(source).bind(target_external).bind(target).bind(kind).execute(&pool).await?;
    }

    let state = v1::WorkflowState {
        workflow_id: workflow_id.to_string(),
        discussion: Some(v1::WorkflowDiscussionRef {
            binding_id: binding_id.to_string(),
            external_object_id: discussion_external_id.clone(),
        }),
        revision: 1,
        template: None,
        active_attempts: vec![v1::WorkflowNodeAttempt {
            attempt: Some(v1::WorkflowAttemptRef {
                stage: v1::WorkflowStage::RequirementsIntake as i32,
                attempt: 1,
            }),
            status: v1::WorkflowNodeStatus::InProgress as i32,
            matrix_items: vec![v1::WorkflowMatrixItem {
                gate_key: "acceptance-334".to_owned(),
                status: v1::WorkflowMatrixStatus::Locked as i32,
                evidence: vec![v1::WorkflowEvidenceRef {
                    evidence_id: "ux:acceptance-334".to_owned(),
                    kind: v1::WorkflowEvidenceKind::Artifact as i32,
                    source_version: Some("v1".to_owned()),
                }],
                ..Default::default()
            }],
            ..Default::default()
        }],
        baseline: Some(v1::WorkflowBaseline {
            status: v1::WorkflowBaselineStatus::Locked as i32,
            locked_versions: vec![v1::WorkflowBaselineVersion {
                version: 1,
                content: Some(v1::WorkflowBaselineContent {
                    target_metrics: "docs/evidence/acceptance-334/expected-effect.json".to_owned(),
                    experience_boundaries: "macOS normal and narrow windows".to_owned(),
                    acceptance_criteria: "UI and MCP normalized snapshots share facts/template/ruleset/result identities".to_owned(),
                }),
                evidence: vec![
                    v1::WorkflowEvidenceRef {
                        evidence_id: "ux:acceptance-334".to_owned(),
                        kind: v1::WorkflowEvidenceKind::Artifact as i32,
                        source_version: Some("v1".to_owned()),
                    },
                    v1::WorkflowEvidenceRef {
                        evidence_id: "baseline:acceptance-334".to_owned(),
                        kind: v1::WorkflowEvidenceKind::Artifact as i32,
                        source_version: Some("v1".to_owned()),
                    },
                ],
                ..Default::default()
            }],
            ..Default::default()
        }),
        ..Default::default()
    };
    sqlx::query("INSERT INTO kshift.workflow_instance(id,project_id,binding_id,discussion_external_id,revision,snapshot) VALUES($1,$2,$3,$4,1,$5) ON CONFLICT (binding_id,discussion_external_id) DO UPDATE SET revision=EXCLUDED.revision,snapshot=EXCLUDED.snapshot")
        .bind(workflow_id).bind(project_id).bind(binding_id).bind(&discussion_external_id).bind(prost::Message::encode_to_vec(&state)).execute(&pool).await?;
    let attestation_input = v1::RecordWorkflowEvidenceRequest {
        gate_key: "acceptance-334".to_owned(),
        conclusion: "Expected Effect Baseline is linked to the provider activity chain".to_owned(),
        artifact_refs: vec![
            "baseline:acceptance-334".to_owned(),
            "ux:acceptance-334".to_owned(),
        ],
        source_facts: vec![v1::WorkflowSourceFactRef {
            binding_id: binding_id.to_string(),
            kind: v1::GitHubObjectKind::Issue as i32,
            external_object_id: main_issue_external_id.clone(),
            source_version: main_issue_source_version.clone(),
        }],
        ..Default::default()
    };
    sqlx::query("INSERT INTO kshift.workflow_attestation(workflow_id,stage,attempt,gate_key,platform_key,id,actor_id,input,recorded_at) VALUES($1,$2,1,'acceptance-334','macos',$3,$4,$5,now()) ON CONFLICT (workflow_id,stage,attempt,gate_key,platform_key) DO UPDATE SET recorded_at=EXCLUDED.recorded_at")
        .bind(workflow_id).bind(v1::WorkflowStage::RequirementsIntake as i32).bind(Uuid::new_v4()).bind(owner_id).bind(prost::Message::encode_to_vec(&attestation_input)).execute(&pool).await?;
    pool.close().await;
    Ok(json!({
        "workflow_id": workflow_id,
        "discussion_external_id": discussion_external_id,
        "binding_id": binding_id,
        "main_issue_object_id": main_issue_object_id,
        "main_issue_source_version": main_issue_source_version,
        "relations": ["discussion->main issue", "pull request->child issue"],
        "owner_id": owner_id,
        "approver_id": approver_id
    }))
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let command = env::args().nth(1).unwrap_or_default();
    let value = match command.as_str() {
        "bootstrap" => bootstrap().await?,
        "pipeline" => pipeline().await?,
        "workflow-consistency" => workflow_consistency().await?,
        "reconcile" => reconcile().await?,
        "write-disabled-probe" => write_disabled_probe().await?,
        "seed-local" => seed_local().await?,
        "source-docs" => source_docs().await?,
        _ => {
            return Err(
                "usage: pipeline_acceptance_fixture <bootstrap|pipeline|workflow-consistency|reconcile|write-disabled-probe|seed-local|source-docs>"
                    .into(),
            )
        }
    };
    println!("{}", serde_json::to_string_pretty(&value)?);
    Ok(())
}
