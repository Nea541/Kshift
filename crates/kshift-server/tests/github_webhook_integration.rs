mod common;

use std::{
    path::PathBuf,
    sync::{Arc, Mutex},
    time::Duration,
};

use async_trait::async_trait;
use chrono::Utc;
use common::{test_workspace_id, TestDatabase};
use domain::integration::{GitHubFreshness, GitHubObjectKind};
use hmac::{Hmac, Mac};
use kshift_server::{
    config::GitHubIntegrationConfig,
    github::{
        model::{
            GitHubCredentials, GitHubFetchError, GitHubFetchRequest, GitHubFetchResponse,
            GitHubObjectData, GitHubObjectPage, GitHubRepositoryData, GitHubSource,
        },
        repository::{self, GitHubRepositoryPageData},
        secret::{InMemorySecretResolver, SecretResolver, SecretValue},
        sync_worker::{GitHubSyncWorker, InstallationTokenSource},
        webhook,
    },
};
use reqwest::{Client, StatusCode};
use sha2::{Digest, Sha256};
use sqlx::PgPool;
use uuid::Uuid;

const APP_ID: i64 = 123;
const INSTALLATION_ID: i64 = 456;
const REPOSITORY_ID: i64 = 42;
const WEBHOOK_SECRET: &str = "webhook-test-secret";
const WEBHOOK_SECRET_REF: &str = "test:webhook";

#[derive(Default)]
struct FixtureSource;

#[async_trait]
impl GitHubSource for FixtureSource {
    async fn fetch(
        &self,
        _config: &kshift_server::github::model::GitHubRemoteConfig,
        _credentials: &GitHubCredentials,
        request: GitHubFetchRequest,
    ) -> Result<GitHubFetchResponse, GitHubFetchError> {
        match request {
            GitHubFetchRequest::Repository { .. } => {
                Ok(GitHubFetchResponse::Repository(repository_data()))
            }
            GitHubFetchRequest::Issues { .. } => {
                let mut metadata = serde_json::Map::new();
                metadata.insert("number".to_owned(), serde_json::json!(7));
                metadata.insert("body".to_owned(), serde_json::json!("reconciled body"));
                metadata.insert("body_is_truncated".to_owned(), serde_json::json!(false));
                Ok(GitHubFetchResponse::Objects(GitHubObjectPage {
                    objects: vec![GitHubObjectData {
                        kind: GitHubObjectKind::Issue,
                        external_object_id: "7".to_owned(),
                        parent_external_object_id: None,
                        source_version: "2026-12-08T10:00:00Z".to_owned(),
                        title: Some("Reconciled title".to_owned()),
                        workflow_state: Some("open".to_owned()),
                        author_login: Some("octocat".to_owned()),
                        source_url: "https://github.com/wyz541/Kshift/issues/7".to_owned(),
                        external_updated_at: Some(
                            chrono::DateTime::parse_from_rfc3339("2026-12-08T10:00:00Z")
                                .unwrap()
                                .with_timezone(&Utc),
                        ),
                        metadata: serde_json::Value::Object(metadata),
                        is_truncated: false,
                    }],
                    exhausted: true,
                    ..GitHubObjectPage::default()
                }))
            }
            GitHubFetchRequest::Discussions { .. }
            | GitHubFetchRequest::PullRequests { .. }
            | GitHubFetchRequest::Commits { .. }
            | GitHubFetchRequest::SubIssues { .. }
            | GitHubFetchRequest::BlockedBy { .. } => {
                Ok(GitHubFetchResponse::Objects(GitHubObjectPage {
                    exhausted: true,
                    ..GitHubObjectPage::default()
                }))
            }
            _ => Ok(GitHubFetchResponse::Objects(GitHubObjectPage {
                exhausted: true,
                ..GitHubObjectPage::default()
            })),
        }
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum FreshnessFixtureMode {
    Complete,
    Partial,
    Fail,
}

#[derive(Debug)]
struct FreshnessFixtureState {
    latest: bool,
    mode: FreshnessFixtureMode,
}

struct FreshnessFixtureSource {
    state: Mutex<FreshnessFixtureState>,
}

impl FreshnessFixtureSource {
    fn new() -> Self {
        Self {
            state: Mutex::new(FreshnessFixtureState {
                latest: false,
                mode: FreshnessFixtureMode::Complete,
            }),
        }
    }

    fn publish_webhook_versions(&self) {
        self.state.lock().unwrap().latest = true;
    }

    fn set_mode(&self, mode: FreshnessFixtureMode) {
        self.state.lock().unwrap().mode = mode;
    }
}

#[async_trait]
impl GitHubSource for FreshnessFixtureSource {
    async fn fetch(
        &self,
        _config: &kshift_server::github::model::GitHubRemoteConfig,
        _credentials: &GitHubCredentials,
        request: GitHubFetchRequest,
    ) -> Result<GitHubFetchResponse, GitHubFetchError> {
        let (latest, mode) = {
            let state = self.state.lock().unwrap();
            (state.latest, state.mode)
        };
        if mode == FreshnessFixtureMode::Fail
            && matches!(request, GitHubFetchRequest::Repository { .. })
        {
            return Err(GitHubFetchError {
                class: domain::integration::GitHubSyncErrorClass::InvalidResponse,
                status: None,
                retry_after_seconds: None,
                rate_limit_reset_at: None,
                rate_limit_remaining: None,
                request_id: None,
                message: "freshness fixture failure".to_owned(),
            });
        }

        match request {
            GitHubFetchRequest::Repository { .. } => {
                Ok(GitHubFetchResponse::Repository(freshness_repository_data()))
            }
            GitHubFetchRequest::Issues { cursor: None, .. } => {
                let updated_at = if latest {
                    "2026-12-09T10:00:00Z"
                } else {
                    "2026-12-08T09:00:00Z"
                };
                Ok(GitHubFetchResponse::Objects(GitHubObjectPage {
                    objects: vec![canonical_issue_data("Webhook issue", updated_at)],
                    next_cursor: (mode == FreshnessFixtureMode::Partial)
                        .then(|| "partial-issue-page".to_owned()),
                    exhausted: mode != FreshnessFixtureMode::Partial,
                    ..GitHubObjectPage::default()
                }))
            }
            GitHubFetchRequest::Issues { .. } => {
                Ok(GitHubFetchResponse::Objects(GitHubObjectPage {
                    exhausted: true,
                    ..GitHubObjectPage::default()
                }))
            }
            GitHubFetchRequest::Discussions { .. } => {
                let payload = discussion_webhook_fixture();
                let mut discussion = canonical_discussion_data(&payload);
                if !latest {
                    discussion.source_version = "2026-12-08T18:00:00Z".to_owned();
                    discussion.external_updated_at = Some(
                        chrono::DateTime::parse_from_rfc3339("2026-12-08T18:00:00Z")
                            .unwrap()
                            .with_timezone(&Utc),
                    );
                }
                Ok(GitHubFetchResponse::Objects(GitHubObjectPage {
                    objects: vec![discussion],
                    exhausted: true,
                    ..GitHubObjectPage::default()
                }))
            }
            GitHubFetchRequest::PullRequests { .. } => {
                let updated_at = if latest {
                    "2026-12-09T10:02:00Z"
                } else {
                    "2026-12-08T09:02:00Z"
                };
                Ok(GitHubFetchResponse::Objects(GitHubObjectPage {
                    objects: vec![freshness_pull_request_data("Webhook PR", updated_at)],
                    exhausted: true,
                    ..GitHubObjectPage::default()
                }))
            }
            _ => Ok(GitHubFetchResponse::Objects(GitHubObjectPage {
                exhausted: true,
                ..GitHubObjectPage::default()
            })),
        }
    }
}

struct FixtureTokenSource;

#[async_trait]
impl InstallationTokenSource for FixtureTokenSource {
    async fn installation_token(
        &self,
        _config: &kshift_server::github::model::GitHubRemoteConfig,
        _secrets: Arc<dyn SecretResolver>,
    ) -> Result<SecretValue, GitHubFetchError> {
        Ok(zeroize::Zeroizing::new("installation-token".to_owned()))
    }
}

fn repository_data() -> GitHubRepositoryData {
    GitHubRepositoryData {
        repository_id: REPOSITORY_ID,
        full_name: "wyz541/Kshift".to_owned(),
        visibility: "private".to_owned(),
        default_branch: "main".to_owned(),
        archived: false,
        source_url: "https://github.com/wyz541/Kshift".to_owned(),
        external_updated_at: Some(Utc::now()),
        source_version: "repo-v1".to_owned(),
    }
}

fn freshness_repository_data() -> GitHubRepositoryData {
    let mut repository = repository_data();
    repository.external_updated_at = Some(
        chrono::DateTime::parse_from_rfc3339("2026-12-08T08:00:00Z")
            .unwrap()
            .with_timezone(&Utc),
    );
    repository
}

async fn setup_binding(db: &TestDatabase, admin_id: Uuid) -> (Uuid, Uuid, Uuid) {
    let project_id = Uuid::new_v4();
    let now = Utc::now();
    sqlx::query(
        "INSERT INTO kshift.project (id,workspace_id,name,time_zone,current_revision,created_by,created_at,updated_at) VALUES ($1,$2,'Webhook',$3,1,$4,$5,$5)",
    )
    .bind(project_id)
    .bind(test_workspace_id())
    .bind("Asia/Shanghai")
    .bind(admin_id)
    .bind(now)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO kshift.project_member (project_id,user_id,role,created_at,updated_at) VALUES ($1,$2,'admin',$3,$3)",
    )
    .bind(project_id)
    .bind(admin_id)
    .bind(now)
    .execute(&db.pool)
    .await
    .unwrap();
    let connection = repository::configure_connection(
        &db.pool,
        admin_id,
        None,
        "github.com",
        "https://github.com",
        "https://api.github.com",
        "https://api.github.com/graphql",
        APP_ID,
        "client-id",
        INSTALLATION_ID,
        "file:/tmp/app-private-key.pem",
        "file:/tmp/client-secret",
        Some(WEBHOOK_SECRET_REF),
        "3.18",
        "github.com-v1",
    )
    .await
    .unwrap();
    repository::activate_connection(&db.pool, connection.id)
        .await
        .unwrap();
    let repository = repository_data();
    let metadata = serde_json::to_value(&repository).unwrap();
    let binding = repository::bind_repository(
        &db.pool,
        admin_id,
        project_id,
        connection.id,
        &GitHubRepositoryPageData {
            repository_id: repository.repository_id,
            full_name: repository.full_name,
            visibility: repository.visibility,
            default_branch: repository.default_branch,
            archived: repository.archived,
            source_url: repository.source_url,
            external_updated_at: repository.external_updated_at,
            metadata,
        },
    )
    .await
    .unwrap();
    (project_id, connection.id, binding.id)
}

fn signature(secret: &str, body: &[u8]) -> String {
    let mut mac = Hmac::<Sha256>::new_from_slice(secret.as_bytes()).unwrap();
    mac.update(body);
    format!("sha256={}", hex::encode(mac.finalize().into_bytes()))
}

fn issue_payload(updated_at: &str, title: &str) -> Vec<u8> {
    issue_payload_action("edited", updated_at, title)
}

fn issue_payload_action(action: &str, updated_at: &str, title: &str) -> Vec<u8> {
    issue_payload_for(7, action, updated_at, title)
}

fn issue_payload_for(number: u64, action: &str, updated_at: &str, title: &str) -> Vec<u8> {
    serde_json::to_vec(&serde_json::json!({
        "action": action,
        "installation": {"id": INSTALLATION_ID},
        "repository": {"id": REPOSITORY_ID, "full_name": "wyz541/Kshift"},
        "issue": {
            "id": 9000 + number,
            "number": number,
            "title": title,
            "body": "issue body",
            "state": "open",
            "html_url": format!("https://github.com/wyz541/Kshift/issues/{number}"),
            "updated_at": updated_at,
            "created_at": "2026-12-08T08:00:00Z",
            "closed_at": null,
            "comments": 0,
            "user": {"login": "octocat"},
            "labels": [{"name": "type:task"}],
            "assignees": []
        }
    }))
    .unwrap()
}

fn rest_issue_payload(number: u64, updated_at: &str, title: &str) -> serde_json::Value {
    serde_json::json!({
        "id": 9000 + number,
        "number": number,
        "title": title,
        "body": "issue body",
        "state": "open",
        "html_url": format!("https://github.com/wyz541/Kshift/issues/{number}"),
        "updated_at": updated_at,
        "created_at": "2026-12-08T08:00:00Z",
        "closed_at": null,
        "comments": 0,
        "user": {"login": "octocat"},
        "labels": [{"name": "type:task"}],
        "assignees": []
    })
}

fn early_comment_payload() -> Vec<u8> {
    serde_json::to_vec(&serde_json::json!({
        "action": "created",
        "installation": {"id": INSTALLATION_ID},
        "repository": {"id": REPOSITORY_ID, "full_name": "wyz541/Kshift"},
        "issue": {"number": 7},
        "comment": {
            "id": 998,
            "body": "early evidence",
            "updated_at": "2026-12-08T09:05:00Z",
            "html_url": "https://github.com/wyz541/Kshift/issues/7#issuecomment-998",
            "user": {"login": "octocat"}
        }
    }))
    .unwrap()
}

fn comment_payload() -> Vec<u8> {
    serde_json::to_vec(&serde_json::json!({
        "action": "created",
        "installation": {"id": INSTALLATION_ID},
        "repository": {"id": REPOSITORY_ID, "full_name": "wyz541/Kshift"},
        "issue": {"number": 7},
        "comment": {
            "id": 999,
            "body": "new evidence",
            "updated_at": "2026-12-08T10:01:00Z",
            "html_url": "https://github.com/wyz541/Kshift/issues/7#issuecomment-999",
            "user": {"login": "octocat"}
        }
    }))
    .unwrap()
}

async fn send(
    client: &Client,
    base: &str,
    connection_id: Uuid,
    delivery_id: &str,
    event_name: &str,
    body: &[u8],
    secret: &str,
) -> reqwest::Response {
    client
        .post(format!("{base}/webhooks/github/{connection_id}"))
        .header("content-type", "application/json")
        .header("x-github-delivery", delivery_id)
        .header("x-github-event", event_name)
        .header("x-hub-signature-256", signature(secret, body))
        .header("x-github-hook-installation-target-type", "integration")
        .header("x-github-hook-installation-target-id", APP_ID.to_string())
        .body(body.to_vec())
        .send()
        .await
        .unwrap()
}

async fn send_repository_webhook(
    client: &Client,
    base: &str,
    connection_id: Uuid,
    delivery_id: &str,
    event_name: &str,
    body: &[u8],
    secret: &str,
) -> reqwest::Response {
    client
        .post(format!("{base}/webhooks/github/{connection_id}"))
        .header("content-type", "application/json")
        .header("x-github-delivery", delivery_id)
        .header("x-github-event", event_name)
        .header("x-hub-signature-256", signature(secret, body))
        .header("x-github-hook-installation-target-type", "repository")
        .header(
            "x-github-hook-installation-target-id",
            REPOSITORY_ID.to_string(),
        )
        .body(body.to_vec())
        .send()
        .await
        .unwrap()
}

fn discussion_webhook_fixture() -> serde_json::Value {
    let mut payload: serde_json::Value = serde_json::from_str(include_str!(
        "../../../fixtures/github/discussion-edited-repository-webhook.json"
    ))
    .unwrap();
    payload["installation"] = serde_json::json!({"id": INSTALLATION_ID});
    payload["repository"]["id"] = serde_json::json!(REPOSITORY_ID);
    payload["repository"]["full_name"] = serde_json::json!("wyz541/Kshift");
    payload
}

fn canonical_discussion_data(payload: &serde_json::Value) -> GitHubObjectData {
    let discussion = payload.get("discussion").unwrap();
    let updated_at = discussion
        .get("updated_at")
        .and_then(|value| value.as_str())
        .unwrap();
    GitHubObjectData {
        kind: GitHubObjectKind::Discussion,
        external_object_id: "D_kwDOWK5mHc4Ar5RW".to_owned(),
        parent_external_object_id: None,
        source_version: updated_at.to_owned(),
        title: discussion
            .get("title")
            .and_then(|value| value.as_str())
            .map(str::to_owned),
        workflow_state: discussion
            .get("state")
            .and_then(|value| value.as_str())
            .map(str::to_owned),
        author_login: discussion
            .pointer("/user/login")
            .and_then(|value| value.as_str())
            .map(str::to_owned),
        source_url: discussion
            .get("html_url")
            .and_then(|value| value.as_str())
            .unwrap()
            .to_owned(),
        external_updated_at: Some(
            chrono::DateTime::parse_from_rfc3339(updated_at)
                .unwrap()
                .with_timezone(&Utc),
        ),
        metadata: serde_json::json!({
            "number": discussion.get("number").and_then(|value| value.as_u64()),
            "body": discussion.get("body").and_then(|value| value.as_str()).unwrap_or_default(),
            "body_is_truncated": false,
            "category": discussion.pointer("/category/name").and_then(|value| value.as_str()),
            "created_at": discussion.get("created_at"),
            "closed_at": serde_json::Value::Null,
            "is_answered": false,
            "answer_chosen_at": discussion.get("answer_chosen_at"),
            "answer_url": discussion.get("answer_html_url"),
        }),
        is_truncated: false,
    }
}

struct RunningWebhook {
    base: String,
    handle: axum_server::Handle<std::net::SocketAddr>,
    task: tokio::task::JoinHandle<Result<(), std::io::Error>>,
}

impl RunningWebhook {
    async fn stop(self) {
        self.handle.shutdown();
        self.task.await.unwrap().unwrap();
    }
}

async fn start_webhook(pool: PgPool, secrets: Arc<InMemorySecretResolver>) -> RunningWebhook {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let secrets: Arc<dyn SecretResolver> = secrets;
    let app = webhook::router(pool, secrets, 1024 * 1024);
    let tls = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/tls");
    let rustls = axum_server::tls_rustls::RustlsConfig::from_pem_file(
        tls.join("server.pem"),
        tls.join("server-key.pem"),
    )
    .await
    .unwrap();
    let handle: axum_server::Handle<std::net::SocketAddr> = axum_server::Handle::new();
    let task = tokio::spawn(
        axum_server::bind_rustls("127.0.0.1:0".parse().unwrap(), rustls)
            .handle(handle.clone())
            .serve(app.into_make_service()),
    );
    let address = handle.listening().await.unwrap();
    RunningWebhook {
        base: format!("https://{address}"),
        handle,
        task,
    }
}

fn test_client() -> Client {
    Client::builder()
        .danger_accept_invalid_certs(true)
        .no_proxy()
        .timeout(Duration::from_secs(10))
        .build()
        .unwrap()
}

fn canonical_issue_data(title: &str, updated_at: &str) -> GitHubObjectData {
    canonical_issue_data_for(7, title, updated_at)
}

fn canonical_issue_data_for(number: u64, title: &str, updated_at: &str) -> GitHubObjectData {
    GitHubObjectData {
        kind: GitHubObjectKind::Issue,
        external_object_id: number.to_string(),
        parent_external_object_id: None,
        source_version: updated_at.to_owned(),
        title: Some(title.to_owned()),
        workflow_state: Some("open".to_owned()),
        author_login: Some("octocat".to_owned()),
        source_url: format!("https://github.com/wyz541/Kshift/issues/{number}"),
        external_updated_at: Some(
            chrono::DateTime::parse_from_rfc3339(updated_at)
                .unwrap()
                .with_timezone(&Utc),
        ),
        metadata: serde_json::json!({
            "number": number,
            "body": "issue body",
            "body_is_truncated": false,
            "labels": ["type:task"],
            "assignees": [],
            "milestone": null,
            "comments": 0,
            "issue_type": null,
            "state_reason": null,
            "created_at": "2026-12-08T08:00:00Z",
            "closed_at": null,
            "sub_issue_count": null,
            "blocked_by_count": null,
        }),
        is_truncated: false,
    }
}

fn freshness_pull_request_data(title: &str, updated_at: &str) -> GitHubObjectData {
    GitHubObjectData {
        kind: GitHubObjectKind::PullRequest,
        external_object_id: "8".to_owned(),
        parent_external_object_id: None,
        source_version: updated_at.to_owned(),
        title: Some(title.to_owned()),
        workflow_state: Some("open".to_owned()),
        author_login: Some("octocat".to_owned()),
        source_url: "https://github.com/wyz541/Kshift/pull/8".to_owned(),
        external_updated_at: Some(
            chrono::DateTime::parse_from_rfc3339(updated_at)
                .unwrap()
                .with_timezone(&Utc),
        ),
        metadata: serde_json::json!({
            "number": 8,
            "body": "pull request body",
            "body_is_truncated": false,
            "draft": false,
            "merged": false,
            "merged_at": null,
            "merge_commit_sha": null,
            "created_at": "2026-12-08T08:00:00Z",
            "closed_at": null,
            "head_ref": "feature/freshness",
            "head_sha": "abc123",
            "base_ref": "main",
            "labels": [],
            "assignees": []
        }),
        is_truncated: false,
    }
}

fn freshness_pull_request_payload() -> Vec<u8> {
    serde_json::to_vec(&serde_json::json!({
        "action": "edited",
        "installation": {"id": INSTALLATION_ID},
        "repository": {"id": REPOSITORY_ID, "full_name": "wyz541/Kshift"},
        "pull_request": {
            "id": 8000,
            "number": 8,
            "title": "Webhook PR",
            "body": "pull request body",
            "state": "open",
            "updated_at": "2026-12-09T10:02:00Z",
            "created_at": "2026-12-08T08:00:00Z",
            "closed_at": null,
            "merged_at": null,
            "html_url": "https://github.com/wyz541/Kshift/pull/8",
            "user": {"login": "octocat"},
            "draft": false,
            "head": {"ref": "feature/freshness", "sha": "abc123"},
            "base": {"ref": "main"},
            "labels": [],
            "assignees": []
        }
    }))
    .unwrap()
}

fn object_digest(object: &GitHubObjectData) -> Vec<u8> {
    Sha256::digest(serde_json::to_vec(object).unwrap()).to_vec()
}

async fn apply_poll_issue(db: &TestDatabase, binding_id: Uuid, object: GitHubObjectData) {
    let scan_generation: i64 = sqlx::query_scalar(
        "SELECT scan_generation FROM kshift.github_sync_state WHERE binding_id=$1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    repository::apply_page(
        &db.pool,
        repository::ApplyPage {
            binding_id,
            run_id: Uuid::new_v4(),
            stream_kind: GitHubObjectKind::Issue,
            scope_key: "same-second-poll",
            query_fingerprint: "issues:same-second-poll",
            scan_generation: u64::try_from(scan_generation).unwrap(),
            page: &GitHubObjectPage {
                objects: vec![object],
                exhausted: true,
                ..GitHubObjectPage::default()
            },
            freshness: GitHubFreshness::Fresh,
            retention_days: 7,
        },
    )
    .await
    .unwrap();
}

async fn apply_explicit_tombstone(db: &TestDatabase, binding_id: Uuid, external_object_id: &str) {
    let scan_generation: i64 = sqlx::query_scalar(
        "SELECT scan_generation FROM kshift.github_sync_state WHERE binding_id=$1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    repository::apply_page(
        &db.pool,
        repository::ApplyPage {
            binding_id,
            run_id: Uuid::new_v4(),
            stream_kind: GitHubObjectKind::Issue,
            scope_key: "same-second-explicit-tombstone",
            query_fingerprint: "issues:same-second-explicit-tombstone",
            scan_generation: u64::try_from(scan_generation).unwrap(),
            page: &GitHubObjectPage {
                tombstone_external_object_ids: vec![external_object_id.to_owned()],
                exhausted: true,
                ..GitHubObjectPage::default()
            },
            freshness: GitHubFreshness::Fresh,
            retention_days: 7,
        },
    )
    .await
    .unwrap();
}

async fn apply_authoritative_reconcile_absence(db: &TestDatabase, binding_id: Uuid) {
    let observed_reconcile_requested_at: Option<chrono::DateTime<Utc>> = sqlx::query_scalar(
        "SELECT reconcile_requested_at FROM kshift.github_sync_state WHERE binding_id=$1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    let next_generation = repository::prepare_scan_generation(&db.pool, binding_id, "reconcile")
        .await
        .unwrap();
    let run_id = repository::begin_sync_run(
        &db.pool,
        binding_id,
        "reconcile",
        next_generation,
        "webhook_same_provider_conflict",
    )
    .await
    .unwrap();
    sqlx::query(
        r#"
        INSERT INTO kshift.github_sync_cursor(
            binding_id,stream_kind,scope_key,query_fingerprint,scan_generation,
            stream_completed,pages_processed,last_run_id,updated_at
        )
        VALUES($1,'issue','all','issue:reconcile-absence',$2,true,1,$3,now())
        ON CONFLICT(binding_id,stream_kind,scope_key) DO UPDATE SET
            query_fingerprint=EXCLUDED.query_fingerprint,
            scan_generation=EXCLUDED.scan_generation,
            stream_completed=true,
            pages_processed=EXCLUDED.pages_processed,
            last_run_id=EXCLUDED.last_run_id,
            updated_at=EXCLUDED.updated_at
        "#,
    )
    .bind(binding_id)
    .bind(i64::try_from(next_generation).unwrap())
    .bind(run_id)
    .execute(&db.pool)
    .await
    .unwrap();
    repository::finalize_stream_run(
        &db.pool,
        binding_id,
        run_id,
        next_generation,
        "reconcile",
        &[("issue", "all")],
        7,
        observed_reconcile_requested_at,
        300,
    )
    .await
    .unwrap();
}

fn check_run_payload(
    status: &str,
    started_at: Option<&str>,
    completed_at: Option<&str>,
) -> Vec<u8> {
    serde_json::to_vec(&serde_json::json!({
        "action": if completed_at.is_some() { "completed" } else if started_at.is_some() { "in_progress" } else { "created" },
        "installation": {"id": INSTALLATION_ID},
        "repository": {"id": REPOSITORY_ID, "full_name": "wyz541/Kshift"},
        "check_run": {
            "id": 99,
            "name": "ci",
            "status": status,
            "conclusion": if completed_at.is_some() { Some("success") } else { None },
            "started_at": started_at,
            "completed_at": completed_at,
            "head_sha": "abc",
            "html_url": "https://github.com/wyz541/Kshift/runs/99"
        }
    }))
    .unwrap()
}

async fn revision(pool: &PgPool, binding_id: Uuid) -> i64 {
    sqlx::query_scalar("SELECT projection_revision FROM kshift.github_project_binding WHERE id=$1")
        .bind(binding_id)
        .fetch_one(pool)
        .await
        .unwrap()
}

#[tokio::test]
async fn discussion_repository_webhook_projects_node_identity_without_poll_churn() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Discussion webhook administrator", true)
        .await;
    let (_, connection_id, binding_id) = setup_binding(&db, admin_id).await;
    let secrets = Arc::new(
        InMemorySecretResolver::new([(WEBHOOK_SECRET_REF.to_owned(), WEBHOOK_SECRET.to_owned())])
            .await,
    );
    let running = start_webhook(db.pool.clone(), secrets).await;
    let client = test_client();
    let payload = discussion_webhook_fixture();
    let body = serde_json::to_vec(&payload).unwrap();
    let canonical = canonical_discussion_data(&payload);
    let expected_digest = object_digest(&canonical);
    let revision_before = revision(&db.pool, binding_id).await;

    let response = send_repository_webhook(
        &client,
        &running.base,
        connection_id,
        "delivery-discussion-node-identity",
        "discussion",
        &body,
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(response.status(), StatusCode::ACCEPTED);
    let result: serde_json::Value = response.json().await.unwrap();
    assert_eq!(result["disposition"], "applied");
    assert_eq!(result["reconcile_requested"], false);
    let revision_after_webhook = revision(&db.pool, binding_id).await;
    assert_eq!(revision_after_webhook, revision_before + 1);
    assert_eq!(result["projection_revision"], revision_after_webhook);

    let stored: (String, String, Vec<u8>, String) = sqlx::query_as(
        "SELECT external_object_id, source_url, payload_digest, fact_source FROM kshift.github_external_object WHERE binding_id=$1 AND kind='discussion'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(stored.0, "D_kwDOWK5mHc4Ar5RW");
    assert_eq!(
        stored.1,
        "https://github.com/wyz541/Kshift-288-sandbox/discussions/30"
    );
    assert_eq!(stored.2, expected_digest);
    assert_eq!(stored.3, "webhook");
    let object_count: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM kshift.github_external_object WHERE binding_id=$1 AND kind='discussion'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(object_count, 1);

    let scan_generation: i64 = sqlx::query_scalar(
        "SELECT scan_generation FROM kshift.github_sync_state WHERE binding_id=$1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    repository::apply_page(
        &db.pool,
        repository::ApplyPage {
            binding_id,
            run_id: Uuid::new_v4(),
            stream_kind: GitHubObjectKind::Discussion,
            scope_key: "discussion-node-identity",
            query_fingerprint: "discussions:node-identity",
            scan_generation: u64::try_from(scan_generation).unwrap(),
            page: &GitHubObjectPage {
                objects: vec![canonical],
                exhausted: true,
                ..GitHubObjectPage::default()
            },
            freshness: GitHubFreshness::Fresh,
            retention_days: 7,
        },
    )
    .await
    .unwrap();

    assert_eq!(revision(&db.pool, binding_id).await, revision_after_webhook);
    let after_poll: (String, Vec<u8>, String) = sqlx::query_as(
        "SELECT external_object_id, payload_digest, fact_source FROM kshift.github_external_object WHERE binding_id=$1 AND kind='discussion'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(after_poll.0, "D_kwDOWK5mHc4Ar5RW");
    assert_eq!(after_poll.1, expected_digest);
    assert_eq!(after_poll.2, "webhook");
    let object_count: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM kshift.github_external_object WHERE binding_id=$1 AND kind='discussion'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(object_count, 1);

    running.stop().await;
    db.cleanup().await;
}

#[tokio::test]
async fn webhook_edits_reconcile_freshness_only_after_complete_worker_success() {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Freshness administrator", true)
        .await;
    let (_, connection_id, binding_id) = setup_binding(&db, admin_id).await;
    let source = Arc::new(FreshnessFixtureSource::new());
    let secrets = Arc::new(
        InMemorySecretResolver::new([(WEBHOOK_SECRET_REF.to_owned(), WEBHOOK_SECRET.to_owned())])
            .await,
    );
    let worker = GitHubSyncWorker::new(
        db.pool.clone(),
        source.clone(),
        secrets.clone(),
        Arc::new(FixtureTokenSource),
        GitHubIntegrationConfig {
            enabled: true,
            poll_interval: Duration::from_secs(300),
            reconcile_interval: Duration::from_secs(86_400),
            max_pages_per_run: 1,
            retry_max_attempts: 1,
            ..GitHubIntegrationConfig::default()
        },
        tokio_util::sync::CancellationToken::new(),
    );

    assert!(worker.run_once().await.unwrap());
    let bootstrap: Vec<(String, String)> = sqlx::query_as(
        "SELECT kind,freshness FROM kshift.github_external_object WHERE binding_id=$1 AND kind IN ('issue','discussion','pull_request') ORDER BY kind",
    )
    .bind(binding_id)
    .fetch_all(&db.pool)
    .await
    .unwrap();
    assert_eq!(
        bootstrap,
        vec![
            ("discussion".to_owned(), "fresh".to_owned()),
            ("issue".to_owned(), "fresh".to_owned()),
            ("pull_request".to_owned(), "fresh".to_owned()),
        ]
    );

    let running = start_webhook(db.pool.clone(), secrets).await;
    let client = test_client();
    let discussion_payload = discussion_webhook_fixture();
    let webhook_bodies = [
        (
            "freshness-issue",
            "issues",
            issue_payload("2026-12-09T10:00:00Z", "Webhook issue"),
        ),
        (
            "freshness-discussion",
            "discussion",
            serde_json::to_vec(&discussion_payload).unwrap(),
        ),
        (
            "freshness-pull-request",
            "pull_request",
            freshness_pull_request_payload(),
        ),
    ];
    for (delivery_id, event_name, body) in &webhook_bodies {
        let response = send_repository_webhook(
            &client,
            &running.base,
            connection_id,
            delivery_id,
            event_name,
            body,
            WEBHOOK_SECRET,
        )
        .await;
        assert_eq!(response.status(), StatusCode::ACCEPTED);
        let result: serde_json::Value = response.json().await.unwrap();
        assert_eq!(result["disposition"], "applied");
    }

    source.publish_webhook_versions();
    repository::queue_reconcile(&db.pool, binding_id)
        .await
        .unwrap();
    let revision_before_reconcile = revision(&db.pool, binding_id).await;
    assert!(worker.run_once().await.unwrap());

    let reconciled: Vec<(String, String, String, Vec<u8>)> = sqlx::query_as(
        "SELECT kind,freshness,source_version,payload_digest FROM kshift.github_external_object WHERE binding_id=$1 AND kind IN ('issue','discussion','pull_request') ORDER BY kind",
    )
    .bind(binding_id)
    .fetch_all(&db.pool)
    .await
    .unwrap();
    assert_eq!(reconciled.len(), 3);
    assert_eq!(reconciled[0].0, "discussion");
    assert_eq!(reconciled[0].1, "fresh");
    assert_eq!(reconciled[0].2, "2026-12-08T19:03:46Z");
    assert_eq!(reconciled[1].0, "issue");
    assert_eq!(reconciled[1].1, "fresh");
    assert_eq!(reconciled[1].2, "2026-12-09T10:00:00Z");
    assert_eq!(reconciled[2].0, "pull_request");
    assert_eq!(reconciled[2].1, "fresh");
    assert_eq!(reconciled[2].2, "2026-12-09T10:02:00Z");
    assert!(revision(&db.pool, binding_id).await > revision_before_reconcile);

    sqlx::query(
        "UPDATE kshift.github_external_object SET freshness='backfilling' WHERE binding_id=$1 AND kind IN ('issue','discussion','pull_request')",
    )
    .bind(binding_id)
    .execute(&db.pool)
    .await
    .unwrap();
    source.set_mode(FreshnessFixtureMode::Partial);
    repository::queue_reconcile(&db.pool, binding_id)
        .await
        .unwrap();
    assert!(worker.run_once().await.unwrap());
    let after_partial: Vec<String> = sqlx::query_scalar(
        "SELECT freshness FROM kshift.github_external_object WHERE binding_id=$1 AND kind IN ('issue','discussion','pull_request') ORDER BY kind",
    )
    .bind(binding_id)
    .fetch_all(&db.pool)
    .await
    .unwrap();
    assert_eq!(after_partial, vec!["backfilling"; 3]);
    let partial_state: String = sqlx::query_scalar(
        "SELECT state FROM kshift.github_sync_run WHERE binding_id=$1 ORDER BY started_at DESC LIMIT 1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(partial_state, "partial");

    source.set_mode(FreshnessFixtureMode::Fail);
    repository::queue_reconcile(&db.pool, binding_id)
        .await
        .unwrap();
    assert!(worker.run_once().await.unwrap());
    let after_failure: Vec<String> = sqlx::query_scalar(
        "SELECT freshness FROM kshift.github_external_object WHERE binding_id=$1 AND kind IN ('issue','discussion','pull_request') ORDER BY kind",
    )
    .bind(binding_id)
    .fetch_all(&db.pool)
    .await
    .unwrap();
    assert_eq!(after_failure, vec!["backfilling"; 3]);
    let failed_state: String = sqlx::query_scalar(
        "SELECT state FROM kshift.github_sync_run WHERE binding_id=$1 ORDER BY started_at DESC LIMIT 1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(failed_state, "failed");

    running.stop().await;
    db.cleanup().await;
}

#[tokio::test]
async fn webhook_tls_postgres_idempotency_order_replay_and_reconcile() {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Webhook administrator", true).await;
    let (project_id, connection_id, binding_id) = setup_binding(&db, admin_id).await;
    let secrets = Arc::new(
        InMemorySecretResolver::new([(WEBHOOK_SECRET_REF.to_owned(), WEBHOOK_SECRET.to_owned())])
            .await,
    );
    let app = webhook::router(db.pool.clone(), secrets.clone(), 1024);
    let tls = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/tls");
    let rustls = axum_server::tls_rustls::RustlsConfig::from_pem_file(
        tls.join("server.pem"),
        tls.join("server-key.pem"),
    )
    .await
    .unwrap();
    let handle: axum_server::Handle<std::net::SocketAddr> = axum_server::Handle::new();
    let server = tokio::spawn(
        axum_server::bind_rustls("127.0.0.1:0".parse().unwrap(), rustls)
            .handle(handle.clone())
            .serve(app.into_make_service()),
    );
    let address = handle.listening().await.unwrap();
    let base = format!("https://{address}");
    let client = Client::builder()
        .danger_accept_invalid_certs(true)
        .no_proxy()
        .timeout(Duration::from_secs(10))
        .build()
        .unwrap();

    // A missing secret and a bad signature are rejected before a delivery row is created.
    sqlx::query("UPDATE kshift.github_connection SET webhook_secret_ref=NULL WHERE id=$1")
        .bind(connection_id)
        .execute(&db.pool)
        .await
        .unwrap();
    let no_secret = send(
        &client,
        &base,
        connection_id,
        "delivery-no-secret",
        "issues",
        &issue_payload("2026-12-08T09:00:00Z", "No secret"),
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(no_secret.status(), StatusCode::SERVICE_UNAVAILABLE);
    sqlx::query("UPDATE kshift.github_connection SET webhook_secret_ref=$2 WHERE id=$1")
        .bind(connection_id)
        .bind(WEBHOOK_SECRET_REF)
        .execute(&db.pool)
        .await
        .unwrap();

    let bad_signature = client
        .post(format!("{base}/webhooks/github/{connection_id}"))
        .header("content-type", "application/json")
        .header("x-github-delivery", "delivery-bad-signature")
        .header("x-github-event", "issues")
        .header("x-hub-signature-256", "sha256=00")
        .header("x-github-hook-installation-target-type", "integration")
        .header("x-github-hook-installation-target-id", APP_ID.to_string())
        .body(issue_payload("2026-12-08T09:00:00Z", "Bad signature"))
        .send()
        .await
        .unwrap();
    assert_eq!(bad_signature.status(), StatusCode::UNAUTHORIZED);
    let wrong_installation = serde_json::to_vec(&serde_json::json!({
        "action": "edited",
        "installation": {"id": 999},
        "repository": {"id": REPOSITORY_ID, "full_name": "wyz541/Kshift"},
        "issue": {
            "id": 9001, "number": 7, "title": "Wrong installation", "body": "body",
            "state": "open", "html_url": "https://github.com/wyz541/Kshift/issues/7",
            "updated_at": "2026-12-08T09:00:00Z"
        }
    }))
    .unwrap();
    let wrong_installation = send(
        &client,
        &base,
        connection_id,
        "delivery-wrong-installation",
        "issues",
        &wrong_installation,
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(wrong_installation.status(), StatusCode::BAD_REQUEST);
    let wrong_target_body = issue_payload("2026-12-08T09:00:00Z", "Wrong target");
    let wrong_target = client
        .post(format!("{base}/webhooks/github/{connection_id}"))
        .header("content-type", "application/json")
        .header("x-github-delivery", "delivery-wrong-target")
        .header("x-github-event", "issues")
        .header(
            "x-hub-signature-256",
            signature(WEBHOOK_SECRET, &wrong_target_body),
        )
        .header("x-github-hook-installation-target-type", "integration")
        .header("x-github-hook-installation-target-id", "999")
        .body(wrong_target_body)
        .send()
        .await
        .unwrap();
    assert_eq!(wrong_target.status(), StatusCode::BAD_REQUEST);
    let delivery_count: i64 =
        sqlx::query_scalar("SELECT count(*) FROM kshift.github_delivery WHERE connection_id=$1")
            .bind(connection_id)
            .fetch_one(&db.pool)
            .await
            .unwrap();
    assert_eq!(delivery_count, 0);

    // A comment can arrive before the referenced object is imported. The
    // invalidation must survive until the object appears instead of being lost.
    let early_comment = send(
        &client,
        &base,
        connection_id,
        "delivery-comment-before-object",
        "issue_comment",
        &early_comment_payload(),
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(
        early_comment.json::<serde_json::Value>().await.unwrap()["disposition"],
        "reconcile_required"
    );
    let pending: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM kshift.github_fact_invalidation WHERE binding_id=$1 AND kind='issue' AND external_object_id='7'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(pending, 1);

    let before = revision(&db.pool, binding_id).await;
    let first_body = issue_payload("2026-12-08T09:10:00Z", "First title");
    let first = send(
        &client,
        &base,
        connection_id,
        "delivery-issue-v1",
        "issues",
        &first_body,
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(first.status(), StatusCode::ACCEPTED);
    let first_json: serde_json::Value = first.json().await.unwrap();
    assert_eq!(first_json["disposition"], "applied");
    let after_first = revision(&db.pool, binding_id).await;
    assert_eq!(after_first, before + 1);
    let (freshness, dirty, generation): (String, bool, i64) = sqlx::query_as(
        "SELECT freshness, source_document_dirty, source_document_generation FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='7'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(freshness, "stale");
    assert!(dirty);
    assert_eq!(generation, 1);
    let pending: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM kshift.github_fact_invalidation WHERE binding_id=$1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(pending, 0);

    let duplicate = send(
        &client,
        &base,
        connection_id,
        "delivery-issue-v1",
        "issues",
        &first_body,
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(duplicate.status(), StatusCode::ACCEPTED);
    assert_eq!(
        duplicate.json::<serde_json::Value>().await.unwrap()["disposition"],
        "duplicate"
    );
    assert_eq!(revision(&db.pool, binding_id).await, after_first);

    let replay_conflict = send(
        &client,
        &base,
        connection_id,
        "delivery-issue-v1",
        "issues",
        &issue_payload("2026-12-08T09:11:00Z", "Replayed different body"),
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(replay_conflict.status(), StatusCode::CONFLICT);

    let same_event_new_delivery = send(
        &client,
        &base,
        connection_id,
        "delivery-issue-v1-redelivery",
        "issues",
        &first_body,
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(
        same_event_new_delivery
            .json::<serde_json::Value>()
            .await
            .unwrap()["disposition"],
        "duplicate"
    );
    assert_eq!(revision(&db.pool, binding_id).await, after_first);

    let semantically_same_body = serde_json::to_vec_pretty(
        &serde_json::from_slice::<serde_json::Value>(&first_body).unwrap(),
    )
    .unwrap();
    let semantically_same = send(
        &client,
        &base,
        connection_id,
        "delivery-issue-v1-semantic-duplicate",
        "issues",
        &semantically_same_body,
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(
        semantically_same.json::<serde_json::Value>().await.unwrap()["disposition"],
        "duplicate"
    );
    assert_eq!(revision(&db.pool, binding_id).await, after_first);

    let newest_body = issue_payload("2026-12-08T09:30:00Z", "Newest title");
    let newest = send(
        &client,
        &base,
        connection_id,
        "delivery-issue-v3",
        "issues",
        &newest_body,
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(newest.status(), StatusCode::ACCEPTED);
    let after_newest = revision(&db.pool, binding_id).await;
    assert_eq!(after_newest, after_first + 1);
    let source_generation: i64 = sqlx::query_scalar(
        "SELECT source_document_generation FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='7'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert!(source_generation >= 2);

    let scan_generation: i64 = sqlx::query_scalar(
        "SELECT scan_generation FROM kshift.github_sync_state WHERE binding_id=$1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    let older_poll = GitHubObjectData {
        kind: GitHubObjectKind::Issue,
        external_object_id: "7".to_owned(),
        parent_external_object_id: None,
        source_version: "2026-12-08T09:25:00Z".to_owned(),
        title: Some("Older poll response".to_owned()),
        workflow_state: Some("open".to_owned()),
        author_login: Some("octocat".to_owned()),
        source_url: "https://github.com/wyz541/Kshift/issues/7".to_owned(),
        external_updated_at: Some(
            chrono::DateTime::parse_from_rfc3339("2026-12-08T09:25:00Z")
                .unwrap()
                .with_timezone(&Utc),
        ),
        metadata: serde_json::json!({
            "number": 7,
            "body": "older body",
            "body_is_truncated": false,
            "labels": [],
            "assignees": [],
            "milestone": null,
            "comments": 0,
            "issue_type": null,
            "state_reason": null,
            "created_at": "2026-12-08T08:00:00Z",
            "closed_at": null,
            "sub_issue_count": null,
            "blocked_by_count": null,
        }),
        is_truncated: false,
    };
    repository::apply_page(
        &db.pool,
        repository::ApplyPage {
            binding_id,
            run_id: Uuid::new_v4(),
            stream_kind: GitHubObjectKind::Issue,
            scope_key: "stale-poll-fixture",
            query_fingerprint: "issues:stale-poll-fixture",
            scan_generation: u64::try_from(scan_generation).unwrap(),
            page: &GitHubObjectPage {
                objects: vec![older_poll],
                exhausted: true,
                ..GitHubObjectPage::default()
            },
            freshness: GitHubFreshness::Fresh,
            retention_days: 7,
        },
    )
    .await
    .unwrap();
    let (title, source): (String, String) = sqlx::query_as(
        "SELECT title, fact_source FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='7'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(title, "Newest title");
    assert_eq!(source, "webhook");
    assert_eq!(revision(&db.pool, binding_id).await, after_newest);

    let stale = send(
        &client,
        &base,
        connection_id,
        "delivery-issue-v2",
        "issues",
        &issue_payload("2026-12-08T09:20:00Z", "Older title"),
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(stale.status(), StatusCode::ACCEPTED);
    assert_eq!(
        stale.json::<serde_json::Value>().await.unwrap()["disposition"],
        "stale"
    );
    assert_eq!(revision(&db.pool, binding_id).await, after_newest);
    let title: String = sqlx::query_scalar(
        "SELECT title FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='7'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(title, "Newest title");

    let before_comment = revision(&db.pool, binding_id).await;
    let comment = send(
        &client,
        &base,
        connection_id,
        "delivery-comment",
        "issue_comment",
        &comment_payload(),
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(
        comment.json::<serde_json::Value>().await.unwrap()["disposition"],
        "reconcile_required"
    );
    let (requested, reason): (bool, Option<String>) = sqlx::query_as(
        "SELECT reconcile_requested, reconcile_reason FROM kshift.github_sync_state WHERE binding_id=$1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert!(requested);
    assert_eq!(reason.as_deref(), Some("issue_comment_reconcile"));
    assert!(revision(&db.pool, binding_id).await > before_comment);
    let (freshness, dirty): (String, bool) = sqlx::query_as(
        "SELECT freshness, source_document_dirty FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='7'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(freshness, "stale");
    assert!(dirty);

    let source = Arc::new(FixtureSource);
    let worker = GitHubSyncWorker::new(
        db.pool.clone(),
        source.clone(),
        secrets.clone(),
        Arc::new(FixtureTokenSource),
        GitHubIntegrationConfig {
            enabled: true,
            poll_interval: Duration::from_secs(300),
            reconcile_interval: Duration::from_secs(86_400),
            ..GitHubIntegrationConfig::default()
        },
        tokio_util::sync::CancellationToken::new(),
    );
    assert!(worker.run_once().await.unwrap());
    assert!(revision(&db.pool, binding_id).await > after_newest);
    let (title, body): (String, serde_json::Value) = sqlx::query_as(
        "SELECT title, metadata->'body' FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='7'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(title, "Reconciled title");
    assert_eq!(body, serde_json::json!("reconciled body"));
    let (freshness, dirty): (String, bool) = sqlx::query_as(
        "SELECT freshness, source_document_dirty FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='7'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(freshness, "stale");
    assert!(dirty);
    let object_id: Uuid = sqlx::query_scalar(
        "SELECT id FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='7'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    let object = repository::load_object(&db.pool, project_id, object_id)
        .await
        .unwrap();
    let before_source_refresh = revision(&db.pool, binding_id).await;
    let expected_source_generation = repository::source_document_generation(&db.pool, object_id)
        .await
        .unwrap();
    let source_fresh = repository::store_source_document(
        &db.pool,
        project_id,
        &object,
        "reconciled body",
        false,
        false,
        true,
        Uuid::new_v4(),
        "test-source-v1",
        100,
        Some(0),
        None,
        None,
        &[],
        expected_source_generation,
        &[],
        7,
    )
    .await
    .unwrap();
    assert!(source_fresh);
    assert!(revision(&db.pool, binding_id).await > before_source_refresh);
    let (freshness, dirty): (String, bool) = sqlx::query_as(
        "SELECT freshness, source_document_dirty FROM kshift.github_external_object WHERE id=$1",
    )
    .bind(object_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(freshness, "fresh");
    assert!(!dirty);
    let before_same_version = revision(&db.pool, binding_id).await;
    let same_version = send(
        &client,
        &base,
        connection_id,
        "delivery-webhook-after-poll-same-version",
        "issues",
        &issue_payload("2026-12-08T10:00:00Z", "Webhook same-version override"),
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(
        same_version.json::<serde_json::Value>().await.unwrap()["disposition"],
        "reconcile_required"
    );
    assert!(revision(&db.pool, binding_id).await > before_same_version);
    let (title, source): (String, String) = sqlx::query_as(
        "SELECT title, fact_source FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='7'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(title, "Reconciled title");
    assert_eq!(source, "poll");
    let (requested, reason): (bool, Option<String>) = sqlx::query_as(
        "SELECT reconcile_requested, reconcile_reason FROM kshift.github_sync_state WHERE binding_id=$1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert!(requested);
    assert_eq!(reason.as_deref(), Some("webhook_same_provider_conflict"));
    let before_delete = revision(&db.pool, binding_id).await;
    let deleted = send(
        &client,
        &base,
        connection_id,
        "delivery-issue-deleted",
        "issues",
        &issue_payload_action("deleted", "2026-12-08T11:00:00Z", "Deleted title"),
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(deleted.status(), StatusCode::ACCEPTED);
    assert_eq!(
        deleted.json::<serde_json::Value>().await.unwrap()["disposition"],
        "applied"
    );
    assert!(revision(&db.pool, binding_id).await > before_delete);
    let visibility: String = sqlx::query_scalar(
        "SELECT visibility FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='7'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(visibility, "deleted");

    let (mode, trigger): (String, String) = sqlx::query_as(
        "SELECT mode, trigger FROM kshift.github_sync_run WHERE binding_id=$1 ORDER BY started_at DESC LIMIT 1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(mode, "reconcile");
    assert_eq!(trigger, "issue_comment_reconcile");

    let audit: (i64, i64, i64, i64, i64, i64) = sqlx::query_as(
        "SELECT COALESCE(sum(deliveries),0)::bigint, COALESCE(sum(applied),0)::bigint, COALESCE(sum(duplicates),0)::bigint, COALESCE(sum(stale),0)::bigint, COALESCE(sum(reconcile_required),0)::bigint, COALESCE(sum(failed),0)::bigint FROM kshift.github_webhook_audit WHERE connection_id=$1",
    )
    .bind(connection_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(audit, (9, 3, 4, 1, 3, 1));

    // The audit ledger may expire, but the compact replay guard must continue
    // to reject both the same delivery and a digest-conflicting replay.
    let replay_revision = revision(&db.pool, binding_id).await;
    sqlx::query(
        "DELETE FROM kshift.github_delivery WHERE connection_id=$1 AND delivery_id='delivery-issue-v3'",
    )
    .bind(connection_id)
    .execute(&db.pool)
    .await
    .unwrap();
    let retained_duplicate = send(
        &client,
        &base,
        connection_id,
        "delivery-issue-v3",
        "issues",
        &newest_body,
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(
        retained_duplicate
            .json::<serde_json::Value>()
            .await
            .unwrap()["disposition"],
        "duplicate"
    );
    assert_eq!(revision(&db.pool, binding_id).await, replay_revision);
    let retained_conflict = send(
        &client,
        &base,
        connection_id,
        "delivery-issue-v3",
        "issues",
        &issue_payload("2026-12-08T09:31:00Z", "Conflicting replay"),
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(retained_conflict.status(), StatusCode::CONFLICT);
    let replay_audit: (i64, i64) = sqlx::query_as(
        "SELECT replay_attempts, conflict_attempts FROM kshift.github_webhook_replay_audit WHERE connection_id=$1",
    )
    .bind(connection_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert!(replay_audit.0 >= 1);
    assert!(replay_audit.1 >= 1);

    let oversized = vec![b'x'; 2048];
    let response = client
        .post(format!("{base}/webhooks/github/{connection_id}"))
        .header("content-type", "application/json")
        .header("x-github-delivery", "delivery-oversized")
        .header("x-github-event", "issues")
        .header("x-hub-signature-256", signature(WEBHOOK_SECRET, &oversized))
        .header("x-github-hook-installation-target-type", "integration")
        .header("x-github-hook-installation-target-id", APP_ID.to_string())
        .body(oversized)
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), StatusCode::PAYLOAD_TOO_LARGE);

    handle.shutdown();
    server.await.unwrap().unwrap();
    db.cleanup().await;
}

#[tokio::test]
async fn reconcile_requested_during_incremental_run_is_preserved() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Reconcile administrator", true)
        .await;
    let (_project_id, _connection_id, binding_id) = setup_binding(&db, admin_id).await;
    let run_id = Uuid::new_v4();
    sqlx::query(
        "INSERT INTO kshift.github_sync_run(id,binding_id,trigger,mode,state,scan_generation,started_at) VALUES($1,$2,'poll','incremental','running',1,now()-interval '1 second')",
    )
    .bind(run_id)
    .bind(binding_id)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        "UPDATE kshift.github_sync_state SET lease_owner=$2, lease_expires_at=now()+interval '1 minute' WHERE binding_id=$1",
    )
    .bind(binding_id)
    .bind(Uuid::new_v4())
    .execute(&db.pool)
    .await
    .unwrap();
    repository::queue_reconcile(&db.pool, binding_id)
        .await
        .unwrap();
    sqlx::query(
        "UPDATE kshift.github_sync_state SET reconcile_reason='issue_comment_reconcile' WHERE binding_id=$1",
    )
    .bind(binding_id)
    .execute(&db.pool)
    .await
    .unwrap();

    repository::finalize_stream_run(
        &db.pool,
        binding_id,
        run_id,
        1,
        "incremental",
        &[],
        7,
        None,
        300,
    )
    .await
    .unwrap();

    let (requested, reason, due): (bool, Option<String>, bool) = sqlx::query_as(
        "SELECT reconcile_requested, reconcile_reason, next_poll_at <= now() FROM kshift.github_sync_state WHERE binding_id=$1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert!(requested);
    assert_eq!(reason.as_deref(), Some("issue_comment_reconcile"));
    assert!(due);
    let freshness: String =
        sqlx::query_scalar("SELECT freshness FROM kshift.github_project_binding WHERE id=$1")
            .bind(binding_id)
            .fetch_one(&db.pool)
            .await
            .unwrap();
    assert_eq!(freshness, "stale");
    db.cleanup().await;
}

#[tokio::test]
async fn stale_source_reader_response_does_not_clear_newer_invalidation() {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Source generation administrator", true)
        .await;
    let (project_id, connection_id, binding_id) = setup_binding(&db, admin_id).await;
    let object_id = Uuid::new_v4();
    sqlx::query(
        r#"
        INSERT INTO kshift.github_external_object(
            id,binding_id,kind,external_object_id,source_version,payload_digest,
            source_url,last_synced_at,freshness,metadata,visibility,
            source_document_dirty,source_document_generation,created_at,updated_at
        )
        VALUES($1,$2,'issue','7','v1',decode(repeat('00',32),'hex'),
            'https://github.com/wyz541/Kshift/issues/7',now(),'fresh','{}','visible',false,0,now(),now())
        "#,
    )
    .bind(object_id)
    .bind(binding_id)
    .execute(&db.pool)
    .await
    .unwrap();
    let object = repository::load_object(&db.pool, project_id, object_id)
        .await
        .unwrap();

    // Capture the Source Reader CAS token, then let a real webhook transaction
    // advance the generation before the fetched document is stored.
    let expected_generation = repository::source_document_generation(&db.pool, object_id)
        .await
        .unwrap();
    assert_eq!(expected_generation, 0);
    let secrets = Arc::new(
        InMemorySecretResolver::new([(WEBHOOK_SECRET_REF.to_owned(), WEBHOOK_SECRET.to_owned())])
            .await,
    );
    let server = start_webhook(db.pool.clone(), secrets).await;
    let client = test_client();
    let comment = send(
        &client,
        &server.base,
        connection_id,
        "source-reader-cas-comment",
        "issue_comment",
        &early_comment_payload(),
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(comment.status(), StatusCode::ACCEPTED);
    let current_generation = repository::source_document_generation(&db.pool, object_id)
        .await
        .unwrap();
    assert!(current_generation > expected_generation);
    let stale_source_fresh = repository::store_source_document(
        &db.pool,
        project_id,
        &object,
        "stale fetch",
        false,
        false,
        true,
        Uuid::new_v4(),
        "test-source-v1",
        100,
        Some(0),
        None,
        None,
        &[],
        expected_generation,
        &[],
        7,
    )
    .await
    .unwrap();
    assert!(!stale_source_fresh);
    let (freshness, dirty): (String, bool) = sqlx::query_as(
        "SELECT freshness, source_document_dirty FROM kshift.github_external_object WHERE id=$1",
    )
    .bind(object_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(freshness, "stale");
    assert!(dirty);

    let fresh_source = repository::store_source_document(
        &db.pool,
        project_id,
        &object,
        "fresh fetch",
        false,
        false,
        true,
        Uuid::new_v4(),
        "test-source-v1",
        100,
        Some(0),
        None,
        None,
        &[],
        current_generation,
        &[],
        7,
    )
    .await
    .unwrap();
    assert!(fresh_source);
    let (freshness, dirty): (String, bool) = sqlx::query_as(
        "SELECT freshness, source_document_dirty FROM kshift.github_external_object WHERE id=$1",
    )
    .bind(object_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(freshness, "fresh");
    assert!(!dirty);
    server.stop().await;
    db.cleanup().await;
}

#[tokio::test]
async fn same_second_different_poll_payload_requires_authoritative_resolution() {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Same second administrator", true)
        .await;
    let (_project_id, connection_id, binding_id) = setup_binding(&db, admin_id).await;
    let secrets = Arc::new(
        InMemorySecretResolver::new([(WEBHOOK_SECRET_REF.to_owned(), WEBHOOK_SECRET.to_owned())])
            .await,
    );
    let server = start_webhook(db.pool.clone(), secrets).await;
    let client = test_client();
    let timestamp = "2026-12-08T09:10:00Z";

    let seed_body = issue_payload(timestamp, "seed");
    let seeded = send(
        &client,
        &server.base,
        connection_id,
        "same-second-seed",
        "issues",
        &seed_body,
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(seeded.status(), StatusCode::ACCEPTED);
    let seeded_digest: Vec<u8> = sqlx::query_scalar(
        "SELECT payload_digest FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='7'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    // This fixture is the raw REST issue shape, not the webhook envelope. The
    // webhook fact above and the independently parsed REST fixture must meet at
    // the same canonical DB digest.
    let rest_fixture = rest_issue_payload(7, timestamp, "seed");
    let rest_poll_object = kshift_server::github::client::issue_from_json(&rest_fixture).unwrap();
    assert_eq!(seeded_digest, object_digest(&rest_poll_object));

    let baseline = (
        revision(&db.pool, binding_id).await,
        seeded_digest.clone(),
        "webhook".to_owned(),
        "seed".to_owned(),
    );
    let baseline_last_synced: chrono::DateTime<Utc> = sqlx::query_scalar(
        "SELECT last_synced_at FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='7'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    let poll_candidate = |label: &str, select_lower: bool| {
        (0..10_000)
            .find_map(|index| {
                let object = canonical_issue_data(&format!("{label}-poll-{index}"), timestamp);
                let digest = object_digest(&object);
                let matches = if select_lower {
                    digest < seeded_digest
                } else {
                    digest > seeded_digest
                };
                matches.then_some(object)
            })
            .expect("same-second poll candidate exists")
    };
    let lower = poll_candidate("lower", true);
    let higher = poll_candidate("higher", false);
    let higher_title = higher.title.clone().unwrap();
    let higher_digest = object_digest(&higher);
    apply_poll_issue(&db, binding_id, lower).await;

    let after_conflict: (i64, Vec<u8>, String, String) = sqlx::query_as(
        "SELECT (SELECT projection_revision FROM kshift.github_project_binding WHERE id=$1), payload_digest, fact_source, title FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='7'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(after_conflict, baseline);
    let (freshness, pending, last_synced): (String, bool, chrono::DateTime<Utc>) = sqlx::query_as(
        "SELECT freshness,source_conflict_pending,last_synced_at FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='7'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(freshness, "stale");
    assert!(pending);
    assert_eq!(last_synced, baseline_last_synced);

    apply_poll_issue(&db, binding_id, higher).await;
    let resolved: (i64, Vec<u8>, String, String, bool) = sqlx::query_as(
        "SELECT (SELECT projection_revision FROM kshift.github_project_binding WHERE id=$1), payload_digest, fact_source, title, source_conflict_pending FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='7'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert!(resolved.0 > baseline.0);
    assert_eq!(resolved.1, higher_digest);
    assert_eq!(resolved.2, "poll");
    assert_eq!(resolved.3, higher_title);
    assert!(!resolved.4);

    server.stop().await;
    db.cleanup().await;
}

#[tokio::test]
async fn check_run_queued_in_progress_completed_is_monotonic() {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Check run administrator", true)
        .await;
    let (_project_id, connection_id, binding_id) = setup_binding(&db, admin_id).await;
    let secrets = Arc::new(
        InMemorySecretResolver::new([(WEBHOOK_SECRET_REF.to_owned(), WEBHOOK_SECRET.to_owned())])
            .await,
    );
    let server = start_webhook(db.pool.clone(), secrets).await;
    let client = test_client();

    let queued = send(
        &client,
        &server.base,
        connection_id,
        "check-run-queued",
        "check_run",
        &check_run_payload("queued", None, None),
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(queued.status(), StatusCode::ACCEPTED);
    let in_progress = send(
        &client,
        &server.base,
        connection_id,
        "check-run-in-progress",
        "check_run",
        &check_run_payload("in_progress", Some("2026-12-08T09:20:00Z"), None),
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(
        in_progress.json::<serde_json::Value>().await.unwrap()["disposition"],
        "applied"
    );
    let completed = send(
        &client,
        &server.base,
        connection_id,
        "check-run-completed",
        "check_run",
        &check_run_payload(
            "completed",
            Some("2026-12-08T09:20:00Z"),
            Some("2026-12-08T09:20:00Z"),
        ),
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(
        completed.json::<serde_json::Value>().await.unwrap()["disposition"],
        "applied"
    );
    let (source_version, workflow_state): (String, String) = sqlx::query_as(
        "SELECT source_version, workflow_state FROM kshift.github_external_object WHERE binding_id=$1 AND kind='check_run' AND external_object_id='99'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(source_version, "2:completed:2026-12-08T09:20:00Z");
    assert_eq!(workflow_state, "success");

    let before_replay = revision(&db.pool, binding_id).await;
    let mut stale_queued_payload: serde_json::Value =
        serde_json::from_slice(&check_run_payload("queued", None, None)).unwrap();
    stale_queued_payload["check_run"]["name"] = serde_json::json!("ci-late-queued");
    let stale_queued = send(
        &client,
        &server.base,
        connection_id,
        "check-run-queued-late",
        "check_run",
        &serde_json::to_vec(&stale_queued_payload).unwrap(),
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(
        stale_queued.json::<serde_json::Value>().await.unwrap()["disposition"],
        "stale"
    );
    assert_eq!(revision(&db.pool, binding_id).await, before_replay);
    let state: String = sqlx::query_scalar(
        "SELECT workflow_state FROM kshift.github_external_object WHERE binding_id=$1 AND kind='check_run' AND external_object_id='99'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(state, "success");

    server.stop().await;
    db.cleanup().await;
}

#[tokio::test]
async fn webhook_and_sync_finalize_serialize_on_the_same_projection_locks() {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Projection lock administrator", true)
        .await;
    let (_project_id, connection_id, binding_id) = setup_binding(&db, admin_id).await;
    let secrets = Arc::new(
        InMemorySecretResolver::new([(WEBHOOK_SECRET_REF.to_owned(), WEBHOOK_SECRET.to_owned())])
            .await,
    );
    let server = start_webhook(db.pool.clone(), secrets).await;
    let client = test_client();

    let run_id = Uuid::new_v4();
    sqlx::query(
        "INSERT INTO kshift.github_sync_run(id,binding_id,trigger,mode,state,scan_generation,started_at) VALUES($1,$2,'poll','incremental','running',1,now()-interval '1 second')",
    )
    .bind(run_id)
    .bind(binding_id)
    .execute(&db.pool)
    .await
    .unwrap();

    // Hold the canonical sync_state -> binding lock order in a first transaction.
    let mut blocker = db.pool.begin().await.unwrap();
    sqlx::query_scalar::<_, Uuid>(
        "SELECT binding_id FROM kshift.github_sync_state WHERE binding_id=$1 FOR UPDATE",
    )
    .bind(binding_id)
    .fetch_one(&mut *blocker)
    .await
    .unwrap();
    sqlx::query_scalar::<_, Uuid>(
        "SELECT id FROM kshift.github_project_binding WHERE id=$1 FOR NO KEY UPDATE",
    )
    .bind(binding_id)
    .fetch_one(&mut *blocker)
    .await
    .unwrap();

    let finalize_pool = db.pool.clone();
    let finalize = tokio::spawn(async move {
        repository::finalize_stream_run(
            &finalize_pool,
            binding_id,
            run_id,
            1,
            "incremental",
            &[],
            7,
            None,
            300,
        )
        .await
    });
    let webhook_client = client.clone();
    let webhook_base = server.base.clone();
    let webhook_payload = early_comment_payload();
    let webhook = tokio::spawn(async move {
        send(
            &webhook_client,
            &webhook_base,
            connection_id,
            "delivery-lock-barrier-comment",
            "issue_comment",
            &webhook_payload,
            WEBHOOK_SECRET,
        )
        .await
    });

    tokio::time::sleep(Duration::from_millis(250)).await;
    assert!(!finalize.is_finished());
    assert!(!webhook.is_finished());

    blocker.commit().await.unwrap();
    tokio::time::timeout(Duration::from_secs(10), finalize)
        .await
        .expect("finalize must not deadlock")
        .unwrap()
        .unwrap();
    let webhook_result = tokio::time::timeout(Duration::from_secs(10), webhook)
        .await
        .expect("webhook must not deadlock")
        .unwrap();
    assert_eq!(webhook_result.status(), StatusCode::ACCEPTED);
    let requested: bool = sqlx::query_scalar(
        "SELECT reconcile_requested FROM kshift.github_sync_state WHERE binding_id=$1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert!(requested);

    server.stop().await;
    db.cleanup().await;
}

#[tokio::test]
async fn same_second_webhook_conflicts_defer_to_authoritative_poll() {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Webhook conflict administrator", true)
        .await;
    let (project_id, connection_id, binding_id) = setup_binding(&db, admin_id).await;
    let secrets = Arc::new(
        InMemorySecretResolver::new([(WEBHOOK_SECRET_REF.to_owned(), WEBHOOK_SECRET.to_owned())])
            .await,
    );
    let server = start_webhook(db.pool.clone(), secrets).await;
    let client = test_client();
    let timestamp = "2026-12-08T09:40:00Z";

    // B arrives first. The older A event has the same provider tuple and then
    // arrives late; arrival order alone must not make A overwrite B.
    let seed = send(
        &client,
        &server.base,
        connection_id,
        "conflict-visible-seed",
        "issues",
        &issue_payload_for(7, "edited", timestamp, "visible-B"),
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(seed.status(), StatusCode::ACCEPTED);
    let after_seed = revision(&db.pool, binding_id).await;

    let conflict = send(
        &client,
        &server.base,
        connection_id,
        "conflict-visible-B",
        "issues",
        &issue_payload_for(7, "edited", timestamp, "visible-A"),
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(
        conflict.json::<serde_json::Value>().await.unwrap()["disposition"],
        "reconcile_required"
    );
    let (title, visibility, pending): (String, String, bool) = sqlx::query_as(
        "SELECT title, visibility, source_conflict_pending FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='7'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(title, "visible-B");
    assert_eq!(visibility, "visible");
    assert!(pending);
    let after_conflict = revision(&db.pool, binding_id).await;
    assert!(after_conflict > after_seed);
    let reason: String = sqlx::query_scalar(
        "SELECT reconcile_reason FROM kshift.github_sync_state WHERE binding_id=$1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(reason, "webhook_same_provider_conflict");

    let object_id: Uuid = sqlx::query_scalar(
        "SELECT id FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='7'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    let object = repository::load_object(&db.pool, project_id, object_id)
        .await
        .unwrap();
    let conflict_generation = repository::source_document_generation(&db.pool, object_id)
        .await
        .unwrap();
    let source_fresh = repository::store_source_document(
        &db.pool,
        project_id,
        &object,
        "must not clear a pending provider conflict",
        false,
        false,
        true,
        Uuid::new_v4(),
        "test-source-v1",
        100,
        Some(0),
        None,
        None,
        &[],
        conflict_generation,
        &[],
        7,
    )
    .await
    .unwrap();
    assert!(!source_fresh);
    let (freshness, dirty, pending): (String, bool, bool) = sqlx::query_as(
        "SELECT freshness, source_document_dirty, source_conflict_pending FROM kshift.github_external_object WHERE id=$1",
    )
    .bind(object_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(freshness, "stale");
    assert!(dirty);
    assert!(pending);

    // A duplicate conflicting webhook while pending is recorded but cannot
    // advance the projection again.
    let repeated = send(
        &client,
        &server.base,
        connection_id,
        "conflict-visible-A-repeat",
        "issues",
        &issue_payload_for(7, "edited", timestamp, "visible-A-repeat"),
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(
        repeated.json::<serde_json::Value>().await.unwrap()["disposition"],
        "reconcile_required"
    );
    assert_eq!(revision(&db.pool, binding_id).await, after_conflict);

    // Provider polling is authoritative and resolves the same-tuple conflict
    // with the provider snapshot, even though the webhook tuple is unchanged.
    apply_poll_issue(
        &db,
        binding_id,
        canonical_issue_data("authoritative-visible-B", timestamp),
    )
    .await;
    let (title, visibility, pending, source): (String, String, bool, String) = sqlx::query_as(
        "SELECT title, visibility, source_conflict_pending, fact_source FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='7'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(title, "authoritative-visible-B");
    assert_eq!(visibility, "visible");
    assert!(!pending);
    assert_eq!(source, "poll");

    // visible -> deleted same-tuple conflict must not tombstone directly.
    let delete_conflict = send(
        &client,
        &server.base,
        connection_id,
        "conflict-visible-to-deleted",
        "issues",
        &issue_payload_for(7, "deleted", timestamp, "authoritative-visible-B"),
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(
        delete_conflict.json::<serde_json::Value>().await.unwrap()["disposition"],
        "reconcile_required"
    );
    let (visibility, pending): (String, bool) = sqlx::query_as(
        "SELECT visibility, source_conflict_pending FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='7'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(visibility, "visible");
    assert!(pending);
    // A completed authoritative reconcile that does not observe the object is
    // the deletion proof; an equal-tuple deleted Webhook alone is not.
    apply_authoritative_reconcile_absence(&db, binding_id).await;
    let (visibility, pending): (String, bool) = sqlx::query_as(
        "SELECT visibility, source_conflict_pending FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='7'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(visibility, "deleted");
    assert!(!pending);

    // deleted -> visible same-tuple conflict must not resurrect directly, and
    // a complete reconcile that still cannot see the object must converge to
    // a clean tombstone rather than leaving the conflict pending forever.
    let deleted_seed = send(
        &client,
        &server.base,
        connection_id,
        "conflict-deleted-seed",
        "issues",
        &issue_payload_for(8, "deleted", timestamp, "deleted-A"),
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(
        deleted_seed.json::<serde_json::Value>().await.unwrap()["disposition"],
        "applied"
    );
    let visible_conflict = send(
        &client,
        &server.base,
        connection_id,
        "conflict-deleted-to-visible",
        "issues",
        &issue_payload_for(8, "edited", timestamp, "deleted-A"),
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(
        visible_conflict.json::<serde_json::Value>().await.unwrap()["disposition"],
        "reconcile_required"
    );
    let (visibility, pending): (String, bool) = sqlx::query_as(
        "SELECT visibility, source_conflict_pending FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='8'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(visibility, "deleted");
    assert!(pending);
    let before_reconcile = revision(&db.pool, binding_id).await;
    apply_authoritative_reconcile_absence(&db, binding_id).await;
    let (visibility, freshness, pending, dirty): (String, String, bool, bool) = sqlx::query_as(
        "SELECT visibility, freshness, source_conflict_pending, source_document_dirty FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='8'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(visibility, "deleted");
    assert_eq!(freshness, "fresh");
    assert!(!pending);
    assert!(!dirty);
    let after_reconcile = revision(&db.pool, binding_id).await;
    assert!(after_reconcile > before_reconcile);
    let binding_freshness: String =
        sqlx::query_scalar("SELECT freshness FROM kshift.github_project_binding WHERE id=$1")
            .bind(binding_id)
            .fetch_one(&db.pool)
            .await
            .unwrap();
    assert_eq!(binding_freshness, "fresh");
    apply_authoritative_reconcile_absence(&db, binding_id).await;
    assert_eq!(revision(&db.pool, binding_id).await, after_reconcile);

    // Explicit provider tombstone delivery uses the same conflict cleanup
    // path for an already-deleted object.
    let explicit_seed = send(
        &client,
        &server.base,
        connection_id,
        "conflict-explicit-deleted-seed",
        "issues",
        &issue_payload_for(9, "deleted", timestamp, "deleted-explicit"),
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(explicit_seed.status(), StatusCode::ACCEPTED);
    let explicit_conflict = send(
        &client,
        &server.base,
        connection_id,
        "conflict-explicit-visible",
        "issues",
        &issue_payload_for(9, "edited", timestamp, "deleted-explicit"),
        WEBHOOK_SECRET,
    )
    .await;
    assert_eq!(
        explicit_conflict.json::<serde_json::Value>().await.unwrap()["disposition"],
        "reconcile_required"
    );
    let before_explicit_tombstone = revision(&db.pool, binding_id).await;
    apply_explicit_tombstone(&db, binding_id, "9").await;
    let (visibility, freshness, pending, dirty): (String, String, bool, bool) = sqlx::query_as(
        "SELECT visibility, freshness, source_conflict_pending, source_document_dirty FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='9'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(visibility, "deleted");
    assert_eq!(freshness, "fresh");
    assert!(!pending);
    assert!(!dirty);
    assert!(revision(&db.pool, binding_id).await > before_explicit_tombstone);

    server.stop().await;
    db.cleanup().await;
}
