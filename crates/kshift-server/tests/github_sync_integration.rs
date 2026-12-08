use std::{
    sync::{
        atomic::{AtomicUsize, Ordering},
        Arc, Mutex,
    },
    time::Duration as StdDuration,
};

use chrono::{Duration as ChronoDuration, Utc};
use contract::{v1, GitHubService};
use domain::integration::{
    GitHubEffectiveAccess, GitHubFreshness, GitHubObjectKind, GitHubPermissionReason,
};
use futures_util::StreamExt;
use kshift_server::{
    auth::TokenAuthenticator,
    config::GitHubIntegrationConfig,
    core_api::ExecutionContext,
    core_github_api::{
        CoreGitHubApi, GitHubCapability, GitHubCoreAuthorization, GitHubCoreTarget,
        GitHubWatchEvent, GitHubWatchRequest,
    },
    github::{
        model::{
            GitHubCredentials, GitHubFetchError, GitHubFetchRequest, GitHubFetchResponse,
            GitHubObjectData, GitHubObjectPage, GitHubPermissionProbe, GitHubPullRequestDetail,
            GitHubRemoteConfig, GitHubRepositoryData, GitHubRepositoryPage, GitHubSource,
            GitHubSourceCommentData, GitHubSourceDocumentData,
        },
        repository,
        secret::{InMemorySecretResolver, SecretResolver, SecretValue},
        sync_worker::{GitHubSyncWorker, InstallationTokenSource},
    },
};

mod common;
use common::*;

struct FixtureSource {
    state: Mutex<FixtureState>,
}

struct FixtureState {
    issues: Vec<GitHubObjectData>,
    sub_issue: Option<GitHubObjectData>,
    access: GitHubEffectiveAccess,
    source_error: Option<domain::integration::GitHubSyncErrorClass>,
}

#[async_trait::async_trait]
impl GitHubSource for FixtureSource {
    async fn fetch(
        &self,
        _config: &GitHubRemoteConfig,
        _credentials: &GitHubCredentials,
        request: GitHubFetchRequest,
    ) -> Result<GitHubFetchResponse, GitHubFetchError> {
        let state = self.state.lock().expect("fixture lock should not poison");
        Ok(match request {
            GitHubFetchRequest::InstallationRepositories { .. } => {
                GitHubFetchResponse::Repositories(GitHubRepositoryPage {
                    repositories: vec![repository_data()],
                    next_cursor: None,
                    exhausted: true,
                })
            }
            GitHubFetchRequest::Repository { .. } => {
                GitHubFetchResponse::Repository(repository_data())
            }
            GitHubFetchRequest::Issues { cursor: None, .. } => {
                GitHubFetchResponse::Objects(GitHubObjectPage {
                    objects: state.issues.clone(),
                    exhausted: true,
                    ..GitHubObjectPage::default()
                })
            }
            GitHubFetchRequest::Issues { .. } => GitHubFetchResponse::Objects(GitHubObjectPage {
                exhausted: true,
                ..GitHubObjectPage::default()
            }),
            GitHubFetchRequest::SubIssues {
                issue_number: 1, ..
            } => {
                let child = state.sub_issue.clone().into_iter().collect::<Vec<_>>();
                GitHubFetchResponse::Objects(GitHubObjectPage {
                    relations: child
                        .iter()
                        .map(|child| kshift_server::github::model::GitHubRelationData {
                            source_external_object_id: "1".to_owned(),
                            target_external_object_id: child.external_object_id.clone(),
                            relation_kind: "parent_of".to_owned(),
                        })
                        .collect(),
                    objects: child,
                    exhausted: true,
                    ..GitHubObjectPage::default()
                })
            }
            GitHubFetchRequest::SubIssues { .. } => {
                GitHubFetchResponse::Objects(GitHubObjectPage {
                    exhausted: true,
                    ..GitHubObjectPage::default()
                })
            }
            GitHubFetchRequest::BlockedBy { issue_number, .. } => {
                GitHubFetchResponse::Objects(GitHubObjectPage {
                    relations: if issue_number == 1 && state.sub_issue.is_some() {
                        vec![kshift_server::github::model::GitHubRelationData {
                            source_external_object_id: "1".to_owned(),
                            target_external_object_id: "3".to_owned(),
                            relation_kind: "blocked_by".to_owned(),
                        }]
                    } else {
                        vec![]
                    },
                    exhausted: true,
                    ..GitHubObjectPage::default()
                })
            }
            GitHubFetchRequest::Discussions { .. } => {
                GitHubFetchResponse::Objects(GitHubObjectPage {
                    objects: vec![object(
                        GitHubObjectKind::Discussion,
                        "D_1",
                        "Discussion",
                        serde_json::json!({"number": 4}),
                    )],
                    exhausted: true,
                    ..GitHubObjectPage::default()
                })
            }
            GitHubFetchRequest::PullRequests { .. } => {
                GitHubFetchResponse::Objects(GitHubObjectPage {
                    objects: vec![object(
                        GitHubObjectKind::PullRequest,
                        "2",
                        "Pull request",
                        serde_json::json!({"number": 2, "head_sha": "abc123"}),
                    )],
                    exhausted: true,
                    ..GitHubObjectPage::default()
                })
            }
            GitHubFetchRequest::PullRequestDetails { numbers, .. } => {
                GitHubFetchResponse::PullRequestDetails(
                    numbers
                        .into_iter()
                        .map(|number| GitHubPullRequestDetail {
                            number,
                            reviews_complete: true,
                            checks_complete: true,
                            check_run_ids: vec!["C_1".to_owned()],
                            objects: vec![
                                object(
                                    GitHubObjectKind::Review,
                                    "R_1",
                                    "Review",
                                    serde_json::json!({"pull_request_number": number}),
                                ),
                                object(
                                    GitHubObjectKind::CheckRun,
                                    "C_1",
                                    "CI",
                                    serde_json::json!({"status": "completed"}),
                                ),
                            ],
                        })
                        .collect(),
                )
            }
            GitHubFetchRequest::PullRequestReviews { .. } => {
                GitHubFetchResponse::Objects(GitHubObjectPage {
                    objects: vec![object(
                        GitHubObjectKind::Review,
                        "R_1",
                        "Review",
                        serde_json::json!({"pull_request_number": 2}),
                    )],
                    exhausted: true,
                    ..GitHubObjectPage::default()
                })
            }
            GitHubFetchRequest::CheckRuns { .. } => {
                GitHubFetchResponse::Objects(GitHubObjectPage {
                    objects: vec![object(
                        GitHubObjectKind::CheckRun,
                        "C_1",
                        "CI",
                        serde_json::json!({"status": "completed"}),
                    )],
                    exhausted: true,
                    ..GitHubObjectPage::default()
                })
            }
            GitHubFetchRequest::Commits { .. } => GitHubFetchResponse::Objects(GitHubObjectPage {
                objects: vec![object(
                    GitHubObjectKind::Commit,
                    "abc123",
                    "Commit",
                    serde_json::json!({"files": []}),
                )],
                exhausted: true,
                ..GitHubObjectPage::default()
            }),
            GitHubFetchRequest::SourceDocument { .. } => {
                if let Some(class) = state.source_error {
                    return Err(GitHubFetchError {
                        class,
                        status: None,
                        retry_after_seconds: None,
                        rate_limit_reset_at: None,
                        rate_limit_remaining: None,
                        request_id: None,
                        message: "fixture response".to_owned(),
                    });
                }
                GitHubFetchResponse::SourceDocument(GitHubSourceDocumentData {
                    object: object(
                        GitHubObjectKind::Issue,
                        "1",
                        "Parent issue",
                        serde_json::json!({"number": 1}),
                    ),
                    body_markdown: "# GitHub original\n\nRaw body".to_owned(),
                    body_is_truncated: false,
                    comments_are_truncated: false,
                    comments: vec![GitHubSourceCommentData {
                        external_comment_id: "comment-1".to_owned(),
                        parent_external_comment_id: None,
                        author_login: Some("octocat".to_owned()),
                        body_markdown: "raw comment".to_owned(),
                        is_truncated: false,
                        source_created_at: Some(Utc::now()),
                        source_updated_at: Some(Utc::now()),
                        provider_position: 0,
                        source_url: None,
                    }],
                    next_cursor: None,
                    exhausted: true,
                })
            }
            GitHubFetchRequest::RepositoryPermission {
                full_name,
                github_user_id,
                ..
            } => GitHubFetchResponse::Permission(GitHubPermissionProbe {
                effective_access: state.access,
                source_version: Some(format!("{full_name}:{github_user_id}:v1")),
                github_user_id,
            }),
        })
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

struct ConcurrentFixtureSource {
    pulls: Vec<GitHubObjectData>,
    active: AtomicUsize,
    max_active: AtomicUsize,
    requests: AtomicUsize,
}

impl ConcurrentFixtureSource {
    fn new(pulls: Vec<GitHubObjectData>) -> Self {
        Self {
            pulls,
            active: AtomicUsize::new(0),
            max_active: AtomicUsize::new(0),
            requests: AtomicUsize::new(0),
        }
    }

    fn begin_request(&self) {
        self.requests.fetch_add(1, Ordering::Relaxed);
        let active = self.active.fetch_add(1, Ordering::SeqCst) + 1;
        self.max_active.fetch_max(active, Ordering::SeqCst);
    }

    fn end_request(&self) {
        self.active.fetch_sub(1, Ordering::SeqCst);
    }
}

#[async_trait::async_trait]
impl GitHubSource for ConcurrentFixtureSource {
    async fn fetch(
        &self,
        _config: &GitHubRemoteConfig,
        _credentials: &GitHubCredentials,
        request: GitHubFetchRequest,
    ) -> Result<GitHubFetchResponse, GitHubFetchError> {
        self.begin_request();
        tokio::time::sleep(StdDuration::from_millis(20)).await;
        let response = match request {
            GitHubFetchRequest::Repository { .. } => {
                GitHubFetchResponse::Repository(repository_data())
            }
            GitHubFetchRequest::PullRequests { cursor: None, .. } => {
                GitHubFetchResponse::Objects(GitHubObjectPage {
                    objects: self.pulls.clone(),
                    exhausted: true,
                    ..GitHubObjectPage::default()
                })
            }
            GitHubFetchRequest::PullRequestDetails { numbers, .. } => {
                GitHubFetchResponse::PullRequestDetails(
                    numbers
                        .into_iter()
                        .map(|number| GitHubPullRequestDetail {
                            number,
                            reviews_complete: true,
                            checks_complete: true,
                            check_run_ids: Vec::new(),
                            objects: Vec::new(),
                        })
                        .collect(),
                )
            }
            GitHubFetchRequest::PullRequests { .. }
            | GitHubFetchRequest::Issues { .. }
            | GitHubFetchRequest::Discussions { .. }
            | GitHubFetchRequest::Commits { .. }
            | GitHubFetchRequest::PullRequestReviews { .. }
            | GitHubFetchRequest::CheckRuns { .. } => {
                GitHubFetchResponse::Objects(GitHubObjectPage {
                    exhausted: true,
                    ..GitHubObjectPage::default()
                })
            }
            _ => GitHubFetchResponse::Objects(GitHubObjectPage {
                exhausted: true,
                ..GitHubObjectPage::default()
            }),
        };
        self.end_request();
        Ok(response)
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
        source_version: "repo-v1".to_owned(),
    }
}

fn object(
    kind: GitHubObjectKind,
    external_object_id: &str,
    title: &str,
    metadata: serde_json::Value,
) -> GitHubObjectData {
    let number = metadata
        .get("number")
        .and_then(serde_json::Value::as_u64)
        .unwrap_or(1);
    GitHubObjectData {
        kind,
        external_object_id: external_object_id.to_owned(),
        parent_external_object_id: None,
        source_version: format!("{external_object_id}-v1"),
        title: Some(title.to_owned()),
        workflow_state: Some("open".to_owned()),
        author_login: Some("octocat".to_owned()),
        source_url: format!("https://github.com/wyz541/Kshift/{number}"),
        external_updated_at: Some(Utc::now()),
        metadata,
        is_truncated: false,
    }
}

async fn setup_binding(
    db: &TestDatabase,
    admin_id: uuid::Uuid,
) -> (uuid::Uuid, uuid::Uuid, uuid::Uuid) {
    let project_id = uuid::Uuid::new_v4();
    let now = Utc::now();
    sqlx::query(
        "INSERT INTO kshift.project (id,name,time_zone,current_revision,created_by,created_at,updated_at) VALUES ($1,'GitHub',$2,1,$3,$4,$4)",
    )
    .bind(project_id)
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
    let repository_data = repository_data();
    let metadata = serde_json::to_value(&repository_data).unwrap();
    let binding = repository::bind_repository(
        &db.pool,
        admin_id,
        project_id,
        connection.id,
        &repository::GitHubRepositoryPageData {
            repository_id: repository_data.repository_id,
            full_name: repository_data.full_name,
            visibility: repository_data.visibility,
            default_branch: repository_data.default_branch,
            archived: repository_data.archived,
            source_url: repository_data.source_url,
            external_updated_at: repository_data.external_updated_at,
            metadata,
        },
    )
    .await
    .unwrap();
    (project_id, connection.id, binding.id)
}

fn fixture_source(access: GitHubEffectiveAccess) -> Arc<FixtureSource> {
    Arc::new(FixtureSource {
        state: Mutex::new(FixtureState {
            issues: vec![
                object(
                    GitHubObjectKind::Issue,
                    "1",
                    "Parent issue",
                    serde_json::json!({"number": 1, "sub_issue_count": 1, "issue_type": "Feature"}),
                ),
                object(
                    GitHubObjectKind::Issue,
                    "3",
                    "Child issue",
                    serde_json::json!({"number": 3, "sub_issue_count": 0, "blocked_by_count": 0}),
                ),
            ],
            sub_issue: Some(object(
                GitHubObjectKind::Issue,
                "3",
                "Child issue",
                serde_json::json!({"number": 3}),
            )),
            access,
            source_error: None,
        }),
    })
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn backfill_reconcile_permissions_and_source_reader_work() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = uuid::Uuid::new_v4();
    db.seed_user(admin_id, "Admin", true).await;
    let (project_id, _connection_id, binding_id) = setup_binding(&db, admin_id).await;
    let source = fixture_source(GitHubEffectiveAccess::Read);
    let secrets = Arc::new(
        InMemorySecretResolver::new([
            (
                "envelope:user-token".to_owned(),
                "user-token-value".to_owned(),
            ),
            (
                "envelope:refresh-token".to_owned(),
                "refresh-token-value".to_owned(),
            ),
        ])
        .await,
    );
    let worker = GitHubSyncWorker::new(
        db.pool.clone(),
        source.clone(),
        secrets.clone(),
        Arc::new(FixtureTokenSource),
        GitHubIntegrationConfig::default(),
        tokio_util::sync::CancellationToken::new(),
    );
    assert!(worker.run_once().await.unwrap());

    let objects =
        repository::list_objects(&db.pool, project_id, Some(binding_id), &[], true, 100, 0)
            .await
            .unwrap();
    assert!(objects
        .iter()
        .any(|object| object.kind == "issue" && object.external_object_id == "1"));
    assert!(objects
        .iter()
        .any(|object| object.kind == "issue" && object.external_object_id == "3"));
    assert!(objects.iter().any(|object| object.kind == "discussion"));
    assert!(objects.iter().any(|object| object.kind == "pull_request"));
    assert!(objects.iter().any(|object| object.kind == "review"));
    assert!(objects.iter().any(|object| object.kind == "check_run"));
    assert!(objects.iter().any(|object| object.kind == "commit"));
    let relation_count: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM kshift.github_object_relation WHERE binding_id = $1 AND relation_kind = 'parent_of'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(relation_count, 1);
    let parent = objects
        .iter()
        .find(|o| o.kind == "issue" && o.external_object_id == "1")
        .unwrap();
    assert_eq!(parent.metadata["issue_type"], "Feature");
    let relations = parent.metadata["native_relations"].as_array().unwrap();
    assert_eq!(relations.len(), 2);
    assert_eq!(relations[0]["kind"], "blocked_by");
    assert_eq!(relations[1]["kind"], "parent_of");
    let child = objects
        .iter()
        .find(|o| o.kind == "issue" && o.external_object_id == "3")
        .unwrap();
    assert_eq!(child.parent_external_object_id.as_deref(), Some("1"));
    let child_id = child.id;
    let targets: Vec<uuid::Uuid> = sqlx::query_scalar("SELECT target_object_id FROM kshift.github_object_relation WHERE binding_id = $1 AND authority = 'github_native'")
        .bind(binding_id).fetch_all(&db.pool).await.unwrap();
    assert_eq!(targets, vec![child_id, child_id]);
    let binding = repository::load_binding(&db.pool, project_id, Some(binding_id))
        .await
        .unwrap();
    assert_eq!(binding.freshness, GitHubFreshness::Fresh.as_str());
    assert!(binding.projection_revision > 0);

    let delivery_digest = [7_u8; 32];
    assert!(repository::record_delivery_hint(
        &db.pool,
        _connection_id,
        "delivery-1",
        "issues",
        Some("issue"),
        Some("1"),
        delivery_digest,
    )
    .await
    .unwrap());
    assert!(!repository::record_delivery_hint(
        &db.pool,
        _connection_id,
        "delivery-1",
        "issues",
        Some("issue"),
        Some("1"),
        delivery_digest,
    )
    .await
    .unwrap());

    let authenticator =
        TokenAuthenticator::from_entries([("github-api-token".to_owned(), admin_id)]).unwrap();
    let github = kshift_server::github::GitHubApi::new(
        db.pool.clone(),
        authenticator,
        source.clone(),
        secrets.clone(),
        Arc::new(FixtureTokenSource),
        GitHubIntegrationConfig::default(),
        tokio_util::sync::CancellationToken::new(),
    );
    repository::register_user_identity(
        &db.pool,
        admin_id,
        _connection_id,
        9001,
        "octocat",
        "envelope:user-token",
        "envelope:refresh-token",
        Utc::now() + ChronoDuration::hours(1),
        Some(Utc::now() + ChronoDuration::days(30)),
        &serde_json::json!({"contents": "read"}),
    )
    .await
    .unwrap();
    let permission = github
        .list_git_hub_objects(request(
            v1::ListGitHubObjectsRequest {
                project_id: project_id.to_string(),
                binding_id: Some(binding_id.to_string()),
                kinds: vec![],
                page_size: 20,
                page_token: None,
                include_tombstoned: false,
            },
            "github-api-token",
        ))
        .await
        .expect("authorized object list should succeed")
        .into_inner()
        .permission
        .unwrap();
    assert!(permission.allowed);
    assert_eq!(
        permission.reason,
        v1::GitHubPermissionReason::Allowed as i32
    );

    let issue_id = objects
        .iter()
        .find(|object| object.kind == "issue" && object.external_object_id == "1")
        .unwrap()
        .id;
    let source_response = github
        .get_git_hub_source_document(request(
            v1::GetGitHubSourceDocumentRequest {
                project_id: project_id.to_string(),
                object_id: issue_id.to_string(),
                comment_page_size: 20,
                comment_page_token: None,
            },
            "github-api-token",
        ))
        .await
        .expect("Source Reader should read raw source")
        .into_inner();
    assert_eq!(
        source_response.body_markdown,
        "# GitHub original\n\nRaw body"
    );
    assert_eq!(source_response.comments.len(), 1);
    assert!(!source_response.body_markdown.contains("Kshift"));

    use domain::integration::GitHubSyncErrorClass;
    let source_request = || {
        request(
            v1::GetGitHubSourceDocumentRequest {
                project_id: project_id.to_string(),
                object_id: issue_id.to_string(),
                comment_page_size: 20,
                comment_page_token: None,
            },
            "github-api-token",
        )
    };
    source.state.lock().unwrap().source_error = Some(GitHubSyncErrorClass::Transient);
    let stale = github
        .get_git_hub_source_document(source_request())
        .await
        .unwrap()
        .into_inner();
    assert_eq!(
        stale.object.unwrap().freshness,
        v1::GitHubFreshness::Stale as i32
    );
    assert_eq!(stale.body_markdown, source_response.body_markdown);
    assert!(stale.comments_are_truncated && stale.comments.is_empty());

    source.state.lock().unwrap().source_error = Some(GitHubSyncErrorClass::NotFound);
    let ambiguous = github
        .get_git_hub_source_document(source_request())
        .await
        .unwrap()
        .into_inner();
    let object = ambiguous.object.unwrap();
    assert_eq!(object.freshness, v1::GitHubFreshness::Error as i32);
    assert_eq!(
        object.visibility,
        v1::GitHubObjectVisibility::Visible as i32
    );
    assert!(ambiguous.body_markdown.is_empty() && ambiguous.comments.is_empty());

    source.state.lock().unwrap().source_error = Some(GitHubSyncErrorClass::Forbidden);
    let denied = github
        .get_git_hub_source_document(source_request())
        .await
        .unwrap_err();
    assert_eq!(denied.code(), tonic::Code::PermissionDenied);
    // Restore the fixture's permission cache after proving denial invalidated it.
    let identity = repository::load_user_identity(&db.pool, admin_id, "github.com")
        .await
        .unwrap()
        .unwrap();
    repository::cache_repository_access(
        &db.pool,
        identity.id,
        binding.repository_uuid,
        GitHubEffectiveAccess::Read,
        None,
        Utc::now(),
    )
    .await
    .unwrap();
    source.state.lock().unwrap().source_error = None;

    source.state.lock().unwrap().issues.clear();
    repository::queue_reconcile(&db.pool, binding_id)
        .await
        .unwrap();
    assert!(worker.run_once().await.unwrap());
    let issue_visibility: String = sqlx::query_scalar(
        "SELECT visibility FROM kshift.github_external_object WHERE binding_id = $1 AND kind = 'issue' AND external_object_id = '1'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(issue_visibility, "deleted");
    let deleted = github
        .get_git_hub_source_document(request(
            v1::GetGitHubSourceDocumentRequest {
                project_id: project_id.to_string(),
                object_id: issue_id.to_string(),
                comment_page_size: 20,
                comment_page_token: None,
            },
            "github-api-token",
        ))
        .await
        .unwrap()
        .into_inner();
    assert_eq!(
        deleted.object.unwrap().visibility,
        v1::GitHubObjectVisibility::Deleted as i32
    );
    assert!(deleted.body_markdown.is_empty() && deleted.comments.is_empty());

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn import_repository_reuses_binding_and_reports_backfill_checkpoint() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = uuid::Uuid::new_v4();
    db.seed_user(admin_id, "Admin", true).await;
    let connection = repository::configure_connection(
        &db.pool,
        admin_id,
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
    repository::register_user_identity(
        &db.pool,
        admin_id,
        connection.id,
        9001,
        "octocat",
        "envelope:user-token",
        "envelope:refresh-token",
        Utc::now() + ChronoDuration::hours(1),
        Some(Utc::now() + ChronoDuration::days(30)),
        &serde_json::json!({"contents": "read"}),
    )
    .await
    .unwrap();
    let source = fixture_source(GitHubEffectiveAccess::Read);
    let secrets = Arc::new(
        InMemorySecretResolver::new([
            (
                "envelope:user-token".to_owned(),
                "user-token-value".to_owned(),
            ),
            (
                "envelope:refresh-token".to_owned(),
                "refresh-token-value".to_owned(),
            ),
        ])
        .await,
    );
    let authenticator =
        TokenAuthenticator::from_entries([("github-api-token".to_owned(), admin_id)]).unwrap();
    let github = kshift_server::github::GitHubApi::new(
        db.pool.clone(),
        authenticator,
        source.clone(),
        secrets.clone(),
        Arc::new(FixtureTokenSource),
        GitHubIntegrationConfig::default(),
        tokio_util::sync::CancellationToken::new(),
    );
    let project_id = uuid::Uuid::new_v4();
    let imported = github
        .import_git_hub_repository(request(
            v1::ImportGitHubRepositoryRequest {
                connection_id: connection.id.to_string(),
                repository_id: 42,
                project_id: project_id.to_string(),
                project_name: "Imported Kshift".to_owned(),
                time_zone: "Asia/Shanghai".to_owned(),
                client_id: uuid::Uuid::new_v4().to_string(),
                command_id: uuid::Uuid::new_v4().to_string(),
            },
            "github-api-token",
        ))
        .await
        .expect("repository import should succeed")
        .into_inner();
    assert!(!imported.reused_existing);
    assert_eq!(
        imported.project.as_ref().unwrap().id,
        project_id.to_string()
    );
    let binding_id = imported.binding.as_ref().unwrap().binding_id.clone();

    let status = github
        .get_git_hub_sync_status(request(
            v1::GetGitHubSyncStatusRequest {
                project_id: project_id.to_string(),
                binding_id: binding_id.clone(),
            },
            "github-api-token",
        ))
        .await
        .expect("new import should expose sync status")
        .into_inner();
    assert!(!status.backfill_complete);
    assert_eq!(status.total_streams, 5);
    assert_eq!(status.pending_streams, 5);

    let duplicate = github
        .import_git_hub_repository(request(
            v1::ImportGitHubRepositoryRequest {
                connection_id: connection.id.to_string(),
                repository_id: 42,
                project_id: uuid::Uuid::new_v4().to_string(),
                project_name: "Duplicate Must Not Win".to_owned(),
                time_zone: "UTC".to_owned(),
                client_id: uuid::Uuid::new_v4().to_string(),
                command_id: uuid::Uuid::new_v4().to_string(),
            },
            "github-api-token",
        ))
        .await
        .expect("duplicate import should reuse existing binding")
        .into_inner();
    assert!(duplicate.reused_existing);
    assert_eq!(
        duplicate.project.as_ref().unwrap().id,
        project_id.to_string()
    );
    assert_eq!(duplicate.project.as_ref().unwrap().name, "Imported Kshift");

    let worker = GitHubSyncWorker::new(
        db.pool.clone(),
        source,
        secrets,
        Arc::new(FixtureTokenSource),
        GitHubIntegrationConfig::default(),
        tokio_util::sync::CancellationToken::new(),
    );
    assert!(worker.run_once().await.unwrap());
    let status = github
        .get_git_hub_sync_status(request(
            v1::GetGitHubSyncStatusRequest {
                project_id: project_id.to_string(),
                binding_id,
            },
            "github-api-token",
        ))
        .await
        .expect("backfilled import should expose sync status")
        .into_inner();
    assert!(status.backfill_complete);
    assert_eq!(status.completed_streams, 5);
    assert_eq!(status.pending_streams, 0);
    assert!(status.objects_seen > 0);
    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn core_github_authority_covers_all_github_capabilities_and_stream_reset() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = uuid::Uuid::new_v4();
    db.seed_user(admin_id, "Admin", true).await;
    let (project_id, connection_id, binding_id) = setup_binding(&db, admin_id).await;
    repository::register_user_identity(
        &db.pool,
        admin_id,
        connection_id,
        9001,
        "octocat",
        "envelope:user-token",
        "envelope:refresh-token",
        Utc::now() + ChronoDuration::hours(1),
        Some(Utc::now() + ChronoDuration::days(30)),
        &serde_json::json!({"contents": "write"}),
    )
    .await
    .unwrap();
    let source = fixture_source(GitHubEffectiveAccess::Write);
    let secrets = Arc::new(
        InMemorySecretResolver::new([
            (
                "envelope:user-token".to_owned(),
                "user-token-value".to_owned(),
            ),
            (
                "envelope:refresh-token".to_owned(),
                "refresh-token-value".to_owned(),
            ),
        ])
        .await,
    );
    let authenticator =
        TokenAuthenticator::from_entries([("github-api-token".to_owned(), admin_id)]).unwrap();
    let github = kshift_server::github::GitHubApi::new(
        db.pool.clone(),
        authenticator,
        source,
        secrets,
        Arc::new(FixtureTokenSource),
        GitHubIntegrationConfig::default(),
        tokio_util::sync::CancellationToken::new(),
    );
    let context = ExecutionContext::new(admin_id, true, uuid::Uuid::new_v4());
    let binding_scoped = [
        GitHubCapability::CommentCreate,
        GitHubCapability::DiscussionCreate,
        GitHubCapability::IssueCreate,
        GitHubCapability::IssueSetAssignees,
        GitHubCapability::IssueSetLabels,
        GitHubCapability::IssueSetMilestone,
        GitHubCapability::IssueSetState,
        GitHubCapability::ObjectsList,
        GitHubCapability::OperationAbandon,
        GitHubCapability::OperationGet,
        GitHubCapability::OperationList,
        GitHubCapability::OperationReconcile,
        GitHubCapability::OperationRetry,
        GitHubCapability::PullRequestCreate,
        GitHubCapability::SourceGet,
        GitHubCapability::SyncReconcile,
        GitHubCapability::SyncStatusGet,
        GitHubCapability::Watch,
    ];
    for capability in GitHubCapability::ALL {
        let target = GitHubCoreTarget {
            project_id: capability
                .requires_project_scope()
                .then_some(project_id)
                .or_else(|| capability.requires_admin().then_some(project_id)),
            binding_id: binding_scoped.contains(&capability).then_some(binding_id),
            connection_id: Some(connection_id),
        };
        <kshift_server::github::GitHubApi as CoreGitHubApi>::authorize(
            &github,
            &context,
            GitHubCoreAuthorization { capability, target },
        )
        .await
        .unwrap_or_else(|error| panic!("capability {} failed: {error}", capability.id()));
    }

    sqlx::query("UPDATE kshift.github_project_binding SET projection_revision = 5 WHERE id = $1")
        .bind(binding_id)
        .execute(&db.pool)
        .await
        .unwrap();
    let mut reset_stream = <kshift_server::github::GitHubApi as CoreGitHubApi>::watch(
        &github,
        &context,
        GitHubWatchRequest {
            project_id,
            binding_id,
            since_revision: 1,
        },
    )
    .await
    .unwrap();
    let reset = tokio::time::timeout(std::time::Duration::from_secs(3), reset_stream.next())
        .await
        .expect("reset should be delivered")
        .expect("stream should yield")
        .expect("reset should not be an error");
    assert!(matches!(reset, GitHubWatchEvent::ResetRequired(reset) if reset.current_revision == 5));

    let mut heartbeat_stream = <kshift_server::github::GitHubApi as CoreGitHubApi>::watch(
        &github,
        &context,
        GitHubWatchRequest {
            project_id,
            binding_id,
            since_revision: 5,
        },
    )
    .await
    .unwrap();
    let heartbeat =
        tokio::time::timeout(std::time::Duration::from_secs(3), heartbeat_stream.next())
            .await
            .expect("heartbeat should be delivered")
            .expect("stream should yield")
            .expect("heartbeat should not be an error");
    assert!(matches!(
        heartbeat,
        GitHubWatchEvent::Heartbeat { revision: 5, .. }
    ));

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn permission_intersection_hides_github_content() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = uuid::Uuid::new_v4();
    let viewer_id = uuid::Uuid::new_v4();
    db.seed_user(admin_id, "Admin", true).await;
    db.seed_user(viewer_id, "Viewer", false).await;
    let (project_id, connection_id, binding_id) = setup_binding(&db, admin_id).await;
    sqlx::query(
        "INSERT INTO kshift.project_member (project_id,user_id,role,created_at,updated_at) VALUES ($1,$2,'viewer',now(),now())",
    )
    .bind(project_id)
    .bind(viewer_id)
    .execute(&db.pool)
    .await
    .unwrap();
    repository::register_user_identity(
        &db.pool,
        viewer_id,
        connection_id,
        9002,
        "viewer",
        "envelope:viewer-token",
        "envelope:viewer-refresh",
        Utc::now() + ChronoDuration::hours(1),
        Some(Utc::now() + ChronoDuration::days(30)),
        &serde_json::json!({"contents": "read"}),
    )
    .await
    .unwrap();
    let source = fixture_source(GitHubEffectiveAccess::None);
    let secrets = Arc::new(
        InMemorySecretResolver::new([
            (
                "envelope:viewer-token".to_owned(),
                "viewer-access".to_owned(),
            ),
            (
                "envelope:viewer-refresh".to_owned(),
                "viewer-refresh-value".to_owned(),
            ),
        ])
        .await,
    );
    let authenticator =
        TokenAuthenticator::from_entries([("viewer-kshift-token".to_owned(), viewer_id)]).unwrap();
    let github = kshift_server::github::GitHubApi::new(
        db.pool.clone(),
        authenticator,
        source,
        secrets,
        Arc::new(FixtureTokenSource),
        GitHubIntegrationConfig::default(),
        tokio_util::sync::CancellationToken::new(),
    );
    let repositories = github
        .list_git_hub_repositories(request(
            v1::ListGitHubRepositoriesRequest {
                connection_id: connection_id.to_string(),
                page_size: 20,
                page_token: None,
            },
            "viewer-kshift-token",
        ))
        .await
        .expect("repository discovery should filter unauthorized candidates")
        .into_inner();
    assert!(repositories.repositories.is_empty());

    let bindings = github
        .list_git_hub_bindings(request(
            v1::ListGitHubBindingsRequest {
                project_id: project_id.to_string(),
            },
            "viewer-kshift-token",
        ))
        .await
        .expect("binding list should expose only authorization state")
        .into_inner();
    assert!(!bindings.permission.unwrap().allowed);
    assert!(bindings.bindings[0].repository.is_none());
    assert_eq!(
        bindings.bindings[0].error_summary.as_deref(),
        Some("GitHub authorization is required")
    );

    let denied = github
        .list_git_hub_objects(request(
            v1::ListGitHubObjectsRequest {
                project_id: project_id.to_string(),
                binding_id: Some(binding_id.to_string()),
                kinds: vec![],
                page_size: 20,
                page_token: None,
                include_tombstoned: false,
            },
            "viewer-kshift-token",
        ))
        .await
        .expect_err("GitHub repository denial must deny content");
    assert_eq!(denied.code(), tonic::Code::PermissionDenied);
    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn failure_classes_preserve_stale_projection_or_revoke_connection() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = uuid::Uuid::new_v4();
    db.seed_user(admin_id, "Admin", true).await;
    let (_project_id, connection_id, binding_id) = setup_binding(&db, admin_id).await;

    for (class, expected_freshness, expected_connection_state) in [
        (
            domain::integration::GitHubSyncErrorClass::Transient,
            "stale",
            "active",
        ),
        (
            domain::integration::GitHubSyncErrorClass::RateLimited,
            "stale",
            "active",
        ),
        (
            domain::integration::GitHubSyncErrorClass::Unauthorized,
            "unauthorized",
            "unauthorized",
        ),
    ] {
        repository::record_sync_failure(
            &db.pool,
            binding_id,
            None,
            class,
            "fixture token exchange failure",
        )
        .await
        .unwrap();
        let freshness: String =
            sqlx::query_scalar("SELECT freshness FROM kshift.github_project_binding WHERE id = $1")
                .bind(binding_id)
                .fetch_one(&db.pool)
                .await
                .unwrap();
        let connection_state: String =
            sqlx::query_scalar("SELECT state FROM kshift.github_connection WHERE id = $1")
                .bind(connection_id)
                .fetch_one(&db.pool)
                .await
                .unwrap();
        assert_eq!(freshness, expected_freshness, "class {}", class.as_str());
        assert_eq!(
            connection_state,
            expected_connection_state,
            "class {}",
            class.as_str()
        );
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn nested_hydration_is_bounded_parallel_and_request_count_is_stable() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = uuid::Uuid::new_v4();
    db.seed_user(admin_id, "Admin", true).await;
    let (project_id, _connection_id, binding_id) = setup_binding(&db, admin_id).await;
    let pulls = (1..=60)
        .map(|number| {
            object(
                GitHubObjectKind::PullRequest,
                &number.to_string(),
                &format!("PR {number}"),
                serde_json::json!({
                    "number": number,
                    "head_sha": format!("sha-{number}"),
                }),
            )
        })
        .collect::<Vec<_>>();
    let source = Arc::new(ConcurrentFixtureSource::new(pulls));
    let worker = GitHubSyncWorker::new(
        db.pool.clone(),
        source.clone(),
        Arc::new(InMemorySecretResolver::new([]).await),
        Arc::new(FixtureTokenSource),
        GitHubIntegrationConfig::default(),
        tokio_util::sync::CancellationToken::new(),
    );
    let started = std::time::Instant::now();
    assert!(worker.run_once().await.unwrap());
    assert_eq!(source.requests.load(Ordering::SeqCst), 8);
    assert!(source.max_active.load(Ordering::SeqCst) >= 2);
    assert!(source.max_active.load(Ordering::SeqCst) <= 4);
    assert!(started.elapsed() < StdDuration::from_secs(2));
    println!(
        "requests={} max_active={} elapsed_ms={}",
        source.requests.load(Ordering::SeqCst),
        source.max_active.load(Ordering::SeqCst),
        started.elapsed().as_millis()
    );
    let binding = repository::load_binding(&db.pool, project_id, Some(binding_id))
        .await
        .unwrap();
    assert_eq!(binding.freshness, GitHubFreshness::Fresh.as_str());
}

#[test]
fn permission_reason_is_stable_for_denied_result() {
    let decision = domain::integration::GitHubPermissionDecision::denied(
        GitHubPermissionReason::GithubRepoDenied,
        Utc::now(),
    );
    assert!(!decision.allowed);
    assert_eq!(decision.effective_access, GitHubEffectiveAccess::None);
}
