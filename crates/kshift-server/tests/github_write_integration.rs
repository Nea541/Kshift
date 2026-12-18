use std::{
    collections::VecDeque,
    sync::{
        atomic::{AtomicUsize, Ordering},
        Arc, Mutex,
    },
};

use chrono::{Duration as ChronoDuration, Utc};
use domain::{
    github_write::{
        GitHubMutation, GitHubOperationErrorClass, GitHubOperationResult, GitHubOperationState,
    },
    integration::GitHubEffectiveAccess,
};
use kshift_server::{
    config::GitHubIntegrationConfig,
    github::{
        model::{
            GitHubCredentials, GitHubFetchError, GitHubFetchRequest, GitHubFetchResponse,
            GitHubPermissionProbe, GitHubRemoteConfig, GitHubRepositoryData, GitHubSource,
            GitHubSourceDocumentData, GitHubWriteFailure, GitHubWriteOutcome, GitHubWriteRequest,
            GitHubWriteSource,
        },
        repository,
        secret::{InMemorySecretResolver, SecretResolver, SecretValue},
        sync_worker::InstallationTokenSource,
        write_repository::{self, SubmitOperation},
        write_worker::GitHubWriteWorker,
    },
};
use sha2::{Digest, Sha256};

mod common;
use common::*;

struct FixtureSource {
    permission: Mutex<GitHubEffectiveAccess>,
    workflow_document: Mutex<Option<GitHubSourceDocumentData>>,
    execute_outcomes: Mutex<VecDeque<GitHubWriteOutcome>>,
    reconcile_outcomes: Mutex<VecDeque<GitHubWriteOutcome>>,
    execute_count: AtomicUsize,
    reconcile_count: AtomicUsize,
}

#[async_trait::async_trait]
impl GitHubSource for FixtureSource {
    async fn fetch(
        &self,
        _config: &GitHubRemoteConfig,
        _credentials: &GitHubCredentials,
        request: GitHubFetchRequest,
    ) -> Result<GitHubFetchResponse, GitHubFetchError> {
        match request {
            GitHubFetchRequest::Repository { .. } => {
                Ok(GitHubFetchResponse::Repository(repository_data()))
            }
            GitHubFetchRequest::RepositoryPermission {
                full_name,
                github_user_id,
                ..
            } => Ok(GitHubFetchResponse::Permission(GitHubPermissionProbe {
                effective_access: *self.permission.lock().unwrap(),
                source_version: Some(format!("{full_name}:{github_user_id}:permission-v1")),
                github_user_id,
            })),
            GitHubFetchRequest::SourceDocument {
                external_object_id, ..
            } if self
                .workflow_document
                .lock()
                .unwrap()
                .as_ref()
                .is_some_and(|doc| doc.object.external_object_id == external_object_id) =>
            {
                Ok(GitHubFetchResponse::SourceDocument(
                    self.workflow_document.lock().unwrap().clone().unwrap(),
                ))
            }
            _ => Err(GitHubFetchError {
                class: domain::integration::GitHubSyncErrorClass::InvalidResponse,
                status: None,
                retry_after_seconds: None,
                rate_limit_reset_at: None,
                rate_limit_remaining: None,
                request_id: None,
                message: "unexpected fixture read request".to_owned(),
            }),
        }
    }
}

#[async_trait::async_trait]
impl GitHubWriteSource for FixtureSource {
    async fn execute_write(
        &self,
        _config: &GitHubRemoteConfig,
        _credentials: &GitHubCredentials,
        _request: GitHubWriteRequest,
    ) -> GitHubWriteOutcome {
        self.execute_count.fetch_add(1, Ordering::SeqCst);
        self.execute_outcomes
            .lock()
            .unwrap()
            .pop_front()
            .unwrap_or_else(|| confirmed("write-1", Some(1)))
    }

    async fn reconcile_write(
        &self,
        _config: &GitHubRemoteConfig,
        _credentials: &GitHubCredentials,
        _request: GitHubWriteRequest,
    ) -> GitHubWriteOutcome {
        self.reconcile_count.fetch_add(1, Ordering::SeqCst);
        self.reconcile_outcomes
            .lock()
            .unwrap()
            .pop_front()
            .unwrap_or_else(|| unknown(GitHubOperationErrorClass::Unknown, "still unknown"))
    }
}

#[derive(Debug)]
struct FixtureTokenSource;

#[async_trait::async_trait]
impl InstallationTokenSource for FixtureTokenSource {
    async fn installation_token(
        &self,
        _config: &GitHubRemoteConfig,
        _secrets: Arc<dyn SecretResolver>,
    ) -> Result<SecretValue, GitHubFetchError> {
        Ok(zeroize::Zeroizing::new("installation-token".to_owned()))
    }
}

fn repository_data() -> GitHubRepositoryData {
    GitHubRepositoryData {
        repository_id: 42,
        full_name: "wyz541/Kshift".to_owned(),
        visibility: "private".to_owned(),
        default_branch: "main".to_owned(),
        archived: false,
        source_url: "https://github.com/wyz541/Kshift".to_owned(),
        external_updated_at: Some(Utc::now()),
        source_version: "R_repository".to_owned(),
    }
}

fn create_issue(body: &str) -> GitHubMutation {
    GitHubMutation::CreateIssue {
        title: "Write through Kshift".to_owned(),
        body_markdown: body.to_owned(),
        labels: vec!["type:task".to_owned()],
        assignee_logins: vec!["octocat".to_owned()],
        milestone_number: None,
    }
}

fn confirmed(id: &str, number: Option<u64>) -> GitHubWriteOutcome {
    confirmed_by(id, number, "kshift-automation-bot")
}

fn confirmed_by(id: &str, number: Option<u64>, author_login: &str) -> GitHubWriteOutcome {
    let digest: [u8; 32] = Sha256::digest(id.as_bytes()).into();
    GitHubWriteOutcome::Confirmed(GitHubOperationResult {
        external_object_id: id.to_owned(),
        external_number: number,
        source_url: format!("https://github.com/wyz541/Kshift/issues/{id}"),
        source_version: format!("{id}-v1"),
        summary: serde_json::json!({
            "title": "Write through Kshift",
            "author_login": author_login
        }),
        response_sha256: digest,
    })
}

fn rejected(
    class: GitHubOperationErrorClass,
    retryable: bool,
    message: &str,
) -> GitHubWriteOutcome {
    GitHubWriteOutcome::Rejected(GitHubWriteFailure {
        class,
        http_status: Some(403),
        github_request_id: Some("github-request-1".to_owned()),
        retry_after_seconds: None,
        rate_limit_reset_at: None,
        message: message.to_owned(),
        retryable,
        response_sha256: None,
    })
}

fn rate_limited(message: &str) -> GitHubWriteOutcome {
    GitHubWriteOutcome::Rejected(GitHubWriteFailure {
        class: GitHubOperationErrorClass::RateLimited,
        http_status: Some(429),
        github_request_id: Some("github-request-rate".to_owned()),
        retry_after_seconds: Some(12),
        rate_limit_reset_at: None,
        message: message.to_owned(),
        retryable: true,
        response_sha256: None,
    })
}

fn unknown(class: GitHubOperationErrorClass, message: &str) -> GitHubWriteOutcome {
    GitHubWriteOutcome::Unknown(GitHubWriteFailure {
        class,
        http_status: Some(503),
        github_request_id: Some("github-request-unknown".to_owned()),
        retry_after_seconds: None,
        rate_limit_reset_at: None,
        message: message.to_owned(),
        retryable: false,
        response_sha256: None,
    })
}

async fn setup(
    db: &TestDatabase,
) -> (
    uuid::Uuid,
    uuid::Uuid,
    uuid::Uuid,
    Arc<InMemorySecretResolver>,
    Arc<FixtureSource>,
    GitHubWriteWorker,
) {
    let actor_id = uuid::Uuid::new_v4();
    db.seed_user(actor_id, "Writer", true).await;
    let project_id = uuid::Uuid::new_v4();
    let now = Utc::now();
    sqlx::query(
        "INSERT INTO kshift.project (id,workspace_id,name,time_zone,current_revision,created_by,created_at,updated_at) VALUES ($1,$2,'GitHub writes','UTC',1,$3,$4,$4)",
    )
    .bind(project_id)
    .bind(test_workspace_id())
    .bind(actor_id)
    .bind(now)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO kshift.project_member (project_id,user_id,role,created_at,updated_at) VALUES ($1,$2,'admin',$3,$3)",
    )
    .bind(project_id)
    .bind(actor_id)
    .bind(now)
    .execute(&db.pool)
    .await
    .unwrap();
    let connection = repository::configure_connection(
        &db.pool,
        actor_id,
        None,
        "github.com",
        "https://github.com",
        "https://api.github.com",
        "https://api.github.com/graphql",
        123,
        "client-id",
        456,
        "file:/tmp/app-private-key.pem",
        "file:/tmp/client-secret",
        None,
        "3.18",
        "github.com-v1",
    )
    .await
    .unwrap();
    repository::activate_connection(&db.pool, connection.id)
        .await
        .unwrap();
    let repo = repository_data();
    let metadata = serde_json::to_value(&repo).unwrap();
    let binding = repository::bind_repository(
        &db.pool,
        actor_id,
        project_id,
        connection.id,
        &repository::GitHubRepositoryPageData {
            repository_id: repo.repository_id,
            full_name: repo.full_name,
            visibility: repo.visibility,
            default_branch: repo.default_branch,
            archived: repo.archived,
            source_url: repo.source_url,
            external_updated_at: repo.external_updated_at,
            metadata,
        },
    )
    .await
    .unwrap();
    let secrets = Arc::new(
        InMemorySecretResolver::new([
            (
                "envelope:access-token".to_owned(),
                "user-access-token".to_owned(),
            ),
            (
                "envelope:refresh-token".to_owned(),
                "user-refresh-token".to_owned(),
            ),
            (
                "file:/tmp/client-secret".to_owned(),
                "client-secret".to_owned(),
            ),
        ])
        .await,
    );
    repository::register_user_identity(
        &db.pool,
        actor_id,
        connection.id,
        9001,
        "octocat",
        "envelope:access-token",
        "envelope:refresh-token",
        Utc::now() + ChronoDuration::hours(1),
        Some(Utc::now() + ChronoDuration::days(30)),
        &serde_json::json!({"contents": "write", "issues": "write"}),
    )
    .await
    .unwrap();
    let source = Arc::new(FixtureSource {
        workflow_document: Mutex::new(None),
        permission: Mutex::new(GitHubEffectiveAccess::Write),
        execute_outcomes: Mutex::new(VecDeque::new()),
        reconcile_outcomes: Mutex::new(VecDeque::new()),
        execute_count: AtomicUsize::new(0),
        reconcile_count: AtomicUsize::new(0),
    });
    let config = GitHubIntegrationConfig {
        enabled: true,
        writes_enabled: true,
        ..GitHubIntegrationConfig::default()
    };
    let worker = GitHubWriteWorker::new(
        db.pool.clone(),
        source.clone(),
        source.clone(),
        secrets.clone(),
        Arc::new(FixtureTokenSource),
        config,
        tokio_util::sync::CancellationToken::new(),
    );
    (project_id, actor_id, binding.id, secrets, source, worker)
}

async fn submit_issue(
    pool: &sqlx::PgPool,
    project_id: uuid::Uuid,
    binding_id: uuid::Uuid,
    actor_id: uuid::Uuid,
    client_id: uuid::Uuid,
    command_id: uuid::Uuid,
    mutation: &GitHubMutation,
) -> Result<domain::github_write::GitHubOperation, contract::ApiError> {
    let payload = serde_json::to_vec(mutation).unwrap();
    write_repository::submit_operation(
        pool,
        SubmitOperation {
            client_id,
            command_id,
            project_id,
            binding_id,
            actor_id,
            mutation,
            request_payload: &payload,
            request_summary: serde_json::json!({
                "kind": mutation.kind().as_str(),
                "title": "Write through Kshift",
                "body_sha256": hex::encode(Sha256::digest(body_for(mutation).as_bytes())),
            }),
            expected_projection_revision: None,
            expected_source_version: None,
            target_object_id: None,
            retention_days: 7,
            automation: None,
        },
    )
    .await
}

fn body_for(mutation: &GitHubMutation) -> &str {
    match mutation {
        GitHubMutation::CreateIssue { body_markdown, .. } => body_markdown,
        _ => "",
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn command_id_is_concurrent_idempotent_and_digest_bound() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let (project_id, actor_id, binding_id, _secrets, _source, _worker) = setup(&db).await;
    let client_id = uuid::Uuid::new_v4();
    let command_id = uuid::Uuid::new_v4();
    let first = create_issue("first body");
    let second = create_issue("second body");

    let (a, b) = tokio::join!(
        submit_issue(&db.pool, project_id, binding_id, actor_id, client_id, command_id, &first),
        submit_issue(&db.pool, project_id, binding_id, actor_id, client_id, command_id, &first)
    );
    let a = a.unwrap();
    let b = b.unwrap();
    assert_eq!(a.id, b.id);
    let conflict = submit_issue(
        &db.pool, project_id, binding_id, actor_id, client_id, command_id, &second,
    )
    .await
    .unwrap_err();
    assert!(matches!(conflict, contract::ApiError::AlreadyExists(_)));

    let lease_owner = uuid::Uuid::new_v4();
    let first_claim =
        write_repository::claim_due_operation(&db.pool, lease_owner, ChronoDuration::minutes(1))
            .await
            .unwrap();
    let second_claim = write_repository::claim_due_operation(
        &db.pool,
        uuid::Uuid::new_v4(),
        ChronoDuration::minutes(1),
    )
    .await
    .unwrap();
    assert!(first_claim.is_some());
    assert!(second_claim.is_none());
    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn confirmed_write_has_attempt_and_redacted_audit() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let (project_id, actor_id, binding_id, _secrets, source, worker) = setup(&db).await;
    let mutation = create_issue("SENSITIVE-BODY-DO-NOT-AUDIT");
    let operation = submit_issue(
        &db.pool,
        project_id,
        binding_id,
        actor_id,
        uuid::Uuid::new_v4(),
        uuid::Uuid::new_v4(),
        &mutation,
    )
    .await
    .unwrap();
    source
        .execute_outcomes
        .lock()
        .unwrap()
        .push_back(confirmed("I_123", Some(123)));
    assert!(worker.run_once().await.unwrap());
    let operation = write_repository::load_operation(&db.pool, project_id, operation.id)
        .await
        .unwrap();
    assert_eq!(operation.state, GitHubOperationState::Confirmed);
    assert_eq!(operation.attempt_count, 1);
    assert_eq!(operation.result.unwrap().external_number, Some(123));
    assert_eq!(operation.github_actor_id, Some(9001));
    assert_eq!(operation.github_actor_login.as_deref(), Some("octocat"));
    let attempts: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM kshift.github_outbound_attempt WHERE operation_id = $1 AND outcome = 'confirmed'",
    )
    .bind(operation.id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(attempts, 1);
    let audit: String = sqlx::query_scalar(
        "SELECT coalesce(string_agg(after_data::text, ' '), '') FROM kshift.audit_log WHERE entity_id = $1",
    )
    .bind(operation.id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert!(!audit.contains("SENSITIVE-BODY-DO-NOT-AUDIT"));
    assert!(!audit.contains("user-access-token"));
    assert!(audit.contains("octocat"));
    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn permission_403_and_rate_limit_paths_are_distinct() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let (project_id, actor_id, binding_id, _secrets, source, worker) = setup(&db).await;
    let forbidden = submit_issue(
        &db.pool,
        project_id,
        binding_id,
        actor_id,
        uuid::Uuid::new_v4(),
        uuid::Uuid::new_v4(),
        &create_issue("forbidden body"),
    )
    .await
    .unwrap();
    source.execute_outcomes.lock().unwrap().push_back(rejected(
        GitHubOperationErrorClass::PermissionDenied,
        false,
        "permission denied",
    ));
    assert!(worker.run_once().await.unwrap());
    let forbidden = write_repository::load_operation(&db.pool, project_id, forbidden.id)
        .await
        .unwrap();
    assert_eq!(forbidden.state, GitHubOperationState::Failed);
    assert_eq!(
        forbidden.error_class,
        Some(GitHubOperationErrorClass::PermissionDenied)
    );
    assert!(!forbidden.retryable);

    let limited = submit_issue(
        &db.pool,
        project_id,
        binding_id,
        actor_id,
        uuid::Uuid::new_v4(),
        uuid::Uuid::new_v4(),
        &create_issue("rate limited body"),
    )
    .await
    .unwrap();
    source
        .execute_outcomes
        .lock()
        .unwrap()
        .push_back(rate_limited("secondary rate limit"));
    assert!(worker.run_once().await.unwrap());
    let limited = write_repository::load_operation(&db.pool, project_id, limited.id)
        .await
        .unwrap();
    assert_eq!(limited.state, GitHubOperationState::Pending);
    assert!(limited.retryable);
    let next_attempt_at: chrono::DateTime<Utc> = sqlx::query_scalar(
        "SELECT next_attempt_at FROM kshift.github_outbound_operation WHERE id = $1",
    )
    .bind(limited.id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert!(next_attempt_at >= Utc::now() + ChronoDuration::seconds(9));
    let retry_after_seconds: Option<i32> = sqlx::query_scalar(
        "SELECT retry_after_seconds FROM kshift.github_outbound_attempt WHERE operation_id = $1 ORDER BY attempt_no DESC LIMIT 1",
    )
    .bind(limited.id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(retry_after_seconds, Some(12));
    assert!(!worker.run_once().await.unwrap());
    sqlx::query(
        "UPDATE kshift.github_outbound_operation SET next_attempt_at = now() WHERE id = $1",
    )
    .bind(limited.id)
    .execute(&db.pool)
    .await
    .unwrap();
    source
        .execute_outcomes
        .lock()
        .unwrap()
        .push_back(confirmed("I_rate", Some(9)));
    assert!(worker.run_once().await.unwrap());
    let limited = write_repository::load_operation(&db.pool, project_id, limited.id)
        .await
        .unwrap();
    assert_eq!(limited.state, GitHubOperationState::Confirmed);
    assert_eq!(limited.attempt_count, 2);
    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn ambiguous_result_requires_manual_reconcile_and_never_auto_retries() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let (project_id, actor_id, binding_id, _secrets, source, worker) = setup(&db).await;
    let operation = submit_issue(
        &db.pool,
        project_id,
        binding_id,
        actor_id,
        uuid::Uuid::new_v4(),
        uuid::Uuid::new_v4(),
        &create_issue("timeout body"),
    )
    .await
    .unwrap();
    source.execute_outcomes.lock().unwrap().push_back(unknown(
        GitHubOperationErrorClass::Ambiguous,
        "request timed out after send",
    ));
    assert!(worker.run_once().await.unwrap());
    let operation = write_repository::load_operation(&db.pool, project_id, operation.id)
        .await
        .unwrap();
    assert_eq!(operation.state, GitHubOperationState::Unknown);
    assert!(operation.requires_reconciliation());
    assert!(!worker.run_once().await.unwrap());
    assert_eq!(source.execute_count.load(Ordering::SeqCst), 1);

    source
        .reconcile_outcomes
        .lock()
        .unwrap()
        .push_back(confirmed("I_reconciled", Some(44)));
    let queued = write_repository::request_reconcile(&db.pool, project_id, operation.id, 7)
        .await
        .unwrap();
    assert!(queued.requires_reconciliation());
    assert!(worker.run_once().await.unwrap());
    let operation = write_repository::load_operation(&db.pool, project_id, operation.id)
        .await
        .unwrap();
    assert_eq!(operation.state, GitHubOperationState::Confirmed);
    assert_eq!(source.execute_count.load(Ordering::SeqCst), 1);
    assert_eq!(source.reconcile_count.load(Ordering::SeqCst), 1);
    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn revoked_permission_blocks_send_and_unknown_can_be_abandoned() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let (project_id, actor_id, binding_id, _secrets, source, worker) = setup(&db).await;
    *source.permission.lock().unwrap() = GitHubEffectiveAccess::Read;
    let operation = submit_issue(
        &db.pool,
        project_id,
        binding_id,
        actor_id,
        uuid::Uuid::new_v4(),
        uuid::Uuid::new_v4(),
        &create_issue("revoked body"),
    )
    .await
    .unwrap();
    assert!(worker.run_once().await.unwrap());
    let operation = write_repository::load_operation(&db.pool, project_id, operation.id)
        .await
        .unwrap();
    assert_eq!(operation.state, GitHubOperationState::Failed);
    assert_eq!(
        operation.error_class,
        Some(GitHubOperationErrorClass::PermissionDenied)
    );
    assert_eq!(source.execute_count.load(Ordering::SeqCst), 0);

    *source.permission.lock().unwrap() = GitHubEffectiveAccess::Write;
    let unknown_operation = submit_issue(
        &db.pool,
        project_id,
        binding_id,
        actor_id,
        uuid::Uuid::new_v4(),
        uuid::Uuid::new_v4(),
        &create_issue("unknown then abandon"),
    )
    .await
    .unwrap();
    source.execute_outcomes.lock().unwrap().push_back(unknown(
        GitHubOperationErrorClass::Unknown,
        "provider unavailable after send",
    ));
    assert!(worker.run_once().await.unwrap());
    *source.permission.lock().unwrap() = GitHubEffectiveAccess::Read;
    write_repository::request_reconcile(&db.pool, project_id, unknown_operation.id, 7)
        .await
        .unwrap();
    assert!(worker.run_once().await.unwrap());
    let still_unknown =
        write_repository::load_operation(&db.pool, project_id, unknown_operation.id)
            .await
            .unwrap();
    assert_eq!(still_unknown.state, GitHubOperationState::Unknown);
    assert!(still_unknown.requires_reconciliation());
    assert_eq!(source.execute_count.load(Ordering::SeqCst), 1);
    assert_eq!(source.reconcile_count.load(Ordering::SeqCst), 0);
    *source.permission.lock().unwrap() = GitHubEffectiveAccess::Write;
    let abandoned = write_repository::abandon_operation(
        &db.pool,
        project_id,
        unknown_operation.id,
        "verified absent in GitHub UI",
        7,
    )
    .await
    .unwrap();
    assert_eq!(abandoned.state, GitHubOperationState::Failed);
    assert_eq!(
        abandoned.error_class,
        Some(GitHubOperationErrorClass::Abandoned)
    );
    let audit: String = sqlx::query_scalar(
        "SELECT coalesce(string_agg(after_data::text, ' '), '') FROM kshift.audit_log WHERE entity_id = $1 AND command_name = 'abandon_github_mutation'",
    )
    .bind(unknown_operation.id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert!(!audit.contains("verified absent in GitHub UI"));
    assert!(audit.contains("reason_sha256"));
    db.cleanup().await;
}

#[tokio::test]
async fn discussion_writeback_replays_same_operation_after_provider_version_advances() {
    use domain::{
        github_write::DiscussionWritebackEvent,
        integration::{
            GitHubFreshness, GitHubObjectKind, GitHubObjectProjection, GitHubObjectVisibility,
        },
    };
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let (project_id, actor_id, binding_id, _, _, _) = setup(&db).await;
    let id = uuid::Uuid::new_v4();
    sqlx::query(r#"
        INSERT INTO kshift.github_external_object
        (id,binding_id,kind,external_object_id,source_version,payload_digest,source_url,last_synced_at,freshness,visibility,created_at,updated_at)
        VALUES ($1,$2,'discussion','D_1','v1',$3,'https://github.com/o/r/discussions/1',now(),'fresh','visible',now(),now())
    "#).bind(id).bind(binding_id).bind(vec![0_u8;32]).execute(&db.pool).await.unwrap();
    let observed = GitHubObjectProjection {
        id,
        binding_id,
        kind: GitHubObjectKind::Discussion,
        external_object_id: "D_1".to_owned(),
        parent_external_object_id: None,
        source_version: "v1".to_owned(),
        payload_digest: [0; 32],
        title: None,
        workflow_state: None,
        author_login: None,
        source_url: "https://github.com/o/r/discussions/1".to_owned(),
        external_updated_at: None,
        last_synced_at: Utc::now(),
        freshness: GitHubFreshness::Fresh,
        metadata: serde_json::json!({}),
        is_truncated: false,
        visibility: GitHubObjectVisibility::Visible,
        tombstoned_at: None,
    };
    let event = DiscussionWritebackEvent {
        event_id: uuid::Uuid::new_v4(),
        project_id,
        binding_id,
        discussion_id: id,
        expected_source_version: "v1".to_owned(),
        body_markdown: "Accepted step complete".to_owned(),
    };
    let plan = event.clone().plan(Some(&observed)).unwrap();
    let request: contract::v1::SubmitGitHubMutationRequest = plan.clone().into();
    assert_eq!(request.command_id, event.event_id.to_string());
    let mutation = contract::parse_github_mutation(request.mutation.unwrap()).unwrap();
    assert_eq!(mutation, plan.mutation);
    let payload = serde_json::to_vec(&mutation).unwrap();
    let submit = || SubmitOperation {
        client_id: plan.client_id,
        command_id: plan.command_id,
        project_id,
        binding_id,
        actor_id,
        mutation: &mutation,
        request_payload: &payload,
        request_summary: serde_json::json!({"kind": "add_comment"}),
        expected_projection_revision: None,
        expected_source_version: Some("v1".to_owned()),
        target_object_id: Some(id),
        retention_days: 7,
        automation: None,
    };
    let first = write_repository::submit_operation(&db.pool, submit())
        .await
        .unwrap();
    sqlx::query("UPDATE kshift.github_external_object SET source_version = 'v2' WHERE id = $1")
        .bind(id)
        .execute(&db.pool)
        .await
        .unwrap();
    let replay = write_repository::submit_operation(&db.pool, submit())
        .await
        .unwrap();
    assert_eq!(first.id, replay.id);
    let mut new_command = submit();
    new_command.command_id = uuid::Uuid::new_v4();
    assert!(matches!(
        write_repository::submit_operation(&db.pool, new_command).await,
        Err(contract::ApiError::Conflict { .. })
    ));
    db.cleanup().await;
}

#[path = "workflow_cases/mod.rs"]
mod workflow_cases;
