use std::{
    path::PathBuf,
    sync::{Arc, Mutex},
    time::Duration,
};

use chrono::{Duration as ChronoDuration, TimeZone, Utc};
use contract::{
    v1,
    v1::{
        delivery_pipeline_service_server::DeliveryPipelineServiceServer,
        git_hub_service_server::{GitHubService, GitHubServiceServer},
    },
};
use domain::integration::{
    compute_freshness, GitHubEffectiveAccess, GitHubFreshness, GitHubObjectKind,
    GitHubPermissionReason,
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
            GitHubObjectData, GitHubObjectPage, GitHubPermissionProbe, GitHubRemoteConfig,
            GitHubRepositoryData, GitHubRepositoryPage, GitHubSource, GitHubSourceCommentData,
            GitHubSourceDocumentData,
        },
        repository,
        secret::{InMemorySecretResolver, SecretResolver, SecretValue},
        sync_worker::{GitHubSyncWorker, InstallationTokenSource},
        GitHubApi,
    },
    workflow::pipeline::PipelineApi,
};
use prost::Message;
use sha2::{Digest, Sha256};

mod common;
use common::*;

struct FixtureSource {
    state: Mutex<FixtureState>,
}

#[derive(Clone, Debug)]
struct FixtureCommentPage {
    cursor: Option<String>,
    comments: Vec<GitHubSourceCommentData>,
    comments_are_truncated: bool,
    next_cursor: Option<String>,
    exhausted: bool,
}

struct FixtureState {
    issues: Vec<GitHubObjectData>,
    issue_next_page: Option<Vec<GitHubObjectData>>,
    sub_issue: Option<GitHubObjectData>,
    relation_page_incomplete: bool,
    review_page_incomplete: bool,
    check_page_incomplete: bool,
    access: GitHubEffectiveAccess,
    source_error: Option<domain::integration::GitHubSyncErrorClass>,
    comments: Vec<GitHubSourceCommentData>,
    comments_are_truncated: bool,
    comments_exhausted: bool,
    next_comment_cursor: Option<String>,
    comment_page_chain: Option<Vec<FixtureCommentPage>>,
    provider_comment_count: u64,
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
                GitHubFetchResponse::Repository(stable_repository_data())
            }
            GitHubFetchRequest::Issues { cursor: None, .. } => {
                GitHubFetchResponse::Objects(GitHubObjectPage {
                    objects: state.issues.clone(),
                    next_cursor: state
                        .issue_next_page
                        .as_ref()
                        .map(|_| "issue-page-2".to_owned()),
                    exhausted: state.issue_next_page.is_none(),
                    ..GitHubObjectPage::default()
                })
            }
            GitHubFetchRequest::Issues {
                cursor: Some(cursor),
                ..
            } if cursor == "issue-page-2" => GitHubFetchResponse::Objects(GitHubObjectPage {
                objects: state.issue_next_page.clone().unwrap_or_default(),
                exhausted: true,
                ..GitHubObjectPage::default()
            }),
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
                    next_cursor: state
                        .relation_page_incomplete
                        .then(|| "sub-issue-page-2".to_owned()),
                    exhausted: !state.relation_page_incomplete,
                    relations_truncated: state.relation_page_incomplete,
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
            GitHubFetchRequest::PullRequestReviews { .. } => {
                GitHubFetchResponse::Objects(GitHubObjectPage {
                    objects: vec![object(
                        GitHubObjectKind::Review,
                        "R_1",
                        "Review",
                        serde_json::json!({"pull_request_number": 2}),
                    )],
                    next_cursor: state
                        .review_page_incomplete
                        .then(|| "review-page-2".to_owned()),
                    exhausted: !state.review_page_incomplete,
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
                    next_cursor: state
                        .check_page_incomplete
                        .then(|| "check-page-2".to_owned()),
                    exhausted: !state.check_page_incomplete,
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
            GitHubFetchRequest::SourceDocument {
                kind,
                external_object_id,
                object_number,
                cursor,
                ..
            } => {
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
                let page = state
                    .comment_page_chain
                    .as_ref()
                    .and_then(|pages| pages.iter().find(|page| page.cursor == cursor).cloned());
                GitHubFetchResponse::SourceDocument(GitHubSourceDocumentData {
                    object: object(
                        kind,
                        &external_object_id,
                        "Source fixture",
                        serde_json::json!({"number": object_number.unwrap_or(1)}),
                    ),
                    body_markdown: if kind == GitHubObjectKind::Discussion {
                        "现象 problem：外部事实需要裁决。\n影响 impact：开发者与 Agent。\n复现步骤 steps：导入后读取。".to_owned()
                    } else {
                        "# GitHub original\n\n目标 Goal: deliver the pipeline.\n非目标 Non-goal: no external writes.\n验收 Acceptance: Given When Then.".to_owned()
                    },
                    body_is_truncated: false,
                    comments_are_truncated: page
                        .as_ref()
                        .map_or(state.comments_are_truncated, |page| {
                            page.comments_are_truncated
                        }),
                    provider_comment_count: Some(if kind == GitHubObjectKind::Discussion {
                        state
                            .comments
                            .iter()
                            .filter(|comment| comment.parent_external_comment_id.is_none())
                            .count() as u64
                    } else {
                        state.provider_comment_count
                    }),
                    comments: page
                        .as_ref()
                        .map_or_else(|| state.comments.clone(), |page| page.comments.clone()),
                    next_cursor: page.as_ref().map_or_else(
                        || state.next_comment_cursor.clone(),
                        |page| page.next_cursor.clone(),
                    ),
                    exhausted: page
                        .as_ref()
                        .map_or(state.comments_exhausted, |page| page.exhausted),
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

async fn pipeline_text_results(
    client: &mut v1::delivery_pipeline_service_client::DeliveryPipelineServiceClient<
        tonic::transport::Channel,
    >,
    project_id: uuid::Uuid,
    anchor_object_id: uuid::Uuid,
) -> Vec<(String, i32)> {
    let snapshot = client
        .get_delivery_pipeline(request(
            v1::GetDeliveryPipelineRequest {
                project_id: project_id.to_string(),
                anchor_object_id: anchor_object_id.to_string(),
                ruleset_version: None,
            },
            "source-reader-token",
        ))
        .await
        .expect("pipeline should read persisted Source Reader facts")
        .into_inner()
        .snapshot
        .expect("pipeline snapshot");
    snapshot
        .nodes
        .iter()
        .flat_map(|node| &node.rules)
        .filter(|rule| matches!(rule.rule_code.as_str(), "TEXT-030" | "TEXT-031"))
        .map(|rule| (rule.rule_code.clone(), rule.result))
        .collect()
}

async fn stored_object_digest_and_revision(
    db: &TestDatabase,
    project_id: uuid::Uuid,
    binding_id: uuid::Uuid,
    kind: GitHubObjectKind,
    external_object_id: &str,
) -> (repository::ObjectRecord, i64) {
    let object_id = sqlx::query_scalar::<_, uuid::Uuid>(
        "SELECT id FROM kshift.github_external_object WHERE binding_id=$1 AND kind=$2 AND external_object_id=$3",
    )
    .bind(binding_id)
    .bind(kind.as_str())
    .bind(external_object_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    let object = repository::load_object(&db.pool, project_id, object_id)
        .await
        .unwrap();
    let stored_digest: Vec<u8> =
        sqlx::query_scalar("SELECT payload_digest FROM kshift.github_external_object WHERE id=$1")
            .bind(object_id)
            .fetch_one(&db.pool)
            .await
            .unwrap();
    let canonical = GitHubObjectData {
        kind,
        external_object_id: object.external_object_id.clone(),
        parent_external_object_id: object.parent_external_object_id.clone(),
        source_version: object.source_version.clone(),
        title: object.title.clone(),
        workflow_state: object.workflow_state.clone(),
        author_login: object.author_login.clone(),
        source_url: object.source_url.clone(),
        external_updated_at: object.external_updated_at,
        metadata: object.metadata.clone(),
        is_truncated: object.is_truncated,
    };
    let expected_digest = Sha256::digest(serde_json::to_vec(&canonical).unwrap()).to_vec();
    assert_eq!(
        stored_digest, expected_digest,
        "{kind:?} {external_object_id}"
    );
    let revision = sqlx::query_scalar::<_, i64>(
        "SELECT projection_revision FROM kshift.github_project_binding WHERE id=$1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    (object, revision)
}

#[derive(Debug, sqlx::FromRow)]
struct StoredCommentFixture {
    binding_id: uuid::Uuid,
    object_id: uuid::Uuid,
    body_markdown: String,
    author_login: Option<String>,
    provider_position: i64,
    parent_external_comment_id: Option<String>,
    source_created_at: Option<chrono::DateTime<Utc>>,
    source_updated_at: Option<chrono::DateTime<Utc>>,
    source_url: Option<String>,
    deleted_at: Option<chrono::DateTime<Utc>>,
}

#[derive(Debug, sqlx::FromRow)]
struct StoredReplyFixture {
    parent_external_comment_id: Option<String>,
    provider_position: i64,
    source_updated_at: Option<chrono::DateTime<Utc>>,
    source_url: Option<String>,
    deleted_at: Option<chrono::DateTime<Utc>>,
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
        external_updated_at: Some(
            chrono::DateTime::parse_from_rfc3339("2026-12-08T08:00:00Z")
                .unwrap()
                .with_timezone(&Utc),
        ),
        source_version: "repo-v1".to_owned(),
    }
}

fn stable_repository_data() -> GitHubRepositoryData {
    let mut repository = repository_data();
    repository.external_updated_at = Some(
        chrono::DateTime::parse_from_rfc3339("2026-12-08T08:00:00Z")
            .unwrap()
            .with_timezone(&Utc),
    );
    repository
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
        external_updated_at: Some(
            chrono::DateTime::parse_from_rfc3339("2026-12-08T08:00:00Z")
                .unwrap()
                .with_timezone(&Utc),
        ),
        metadata,
        is_truncated: false,
    }
}

const APPLY_PAGE_BENCHMARK_OBJECTS: usize = 50;
const APPLY_PAGE_BENCHMARK_RELATIONS_PER_OBJECT: usize = 8;
const APPLY_PAGE_BENCHMARK_SEED_OBJECTS: usize = 60;

fn apply_page_benchmark_relations(
    object_count: usize,
) -> Vec<kshift_server::github::model::GitHubRelationData> {
    const OFFSETS: [usize; APPLY_PAGE_BENCHMARK_RELATIONS_PER_OBJECT] =
        [1, 7, 13, 19, 29, 37, 43, 47];
    let mut relations = Vec::with_capacity(object_count * OFFSETS.len());
    for index in 0..object_count {
        for (edge, offset) in OFFSETS.into_iter().enumerate() {
            relations.push(kshift_server::github::model::GitHubRelationData {
                source_external_object_id: (1000 + index).to_string(),
                target_external_object_id: (1000 + ((index + offset) % object_count)).to_string(),
                relation_kind: if edge % 2 == 0 {
                    "parent_of".to_owned()
                } else {
                    "blocked_by".to_owned()
                },
            });
        }
    }
    relations
}

fn apply_page_benchmark_page(
    object_count: usize,
    source_version: &str,
    updated_at: chrono::DateTime<Utc>,
    tombstone_ids: &[String],
) -> GitHubObjectPage {
    let relations = apply_page_benchmark_relations(object_count);
    let mut objects = Vec::with_capacity(object_count);
    for index in 0..object_count {
        let external_object_id = (1000 + index).to_string();
        let native_relations = relations
            .iter()
            .filter(|relation| relation.source_external_object_id == external_object_id)
            .map(|relation| {
                serde_json::json!({
                    "kind": relation.relation_kind,
                    "target_external_object_id": relation.target_external_object_id,
                    "authority": "github_native",
                })
            })
            .collect::<Vec<_>>();
        objects.push(GitHubObjectData {
            kind: GitHubObjectKind::Issue,
            external_object_id,
            parent_external_object_id: None,
            source_version: source_version.to_owned(),
            title: Some(format!("Benchmark issue {index}")),
            workflow_state: Some("open".to_owned()),
            author_login: Some("benchmark-user".to_owned()),
            source_url: format!("https://github.com/wyz541/Kshift/issues/{index}"),
            external_updated_at: Some(updated_at),
            metadata: serde_json::json!({
                "number": 1000 + index,
                "issue_type": "Task",
                "sub_issue_count": APPLY_PAGE_BENCHMARK_RELATIONS_PER_OBJECT,
                "blocked_by_count": APPLY_PAGE_BENCHMARK_RELATIONS_PER_OBJECT,
                "native_relations": native_relations,
            }),
            is_truncated: false,
        });
    }
    GitHubObjectPage {
        repository: None,
        objects,
        relations,
        relations_truncated: false,
        tombstone_external_object_ids: tombstone_ids.to_vec(),
        next_cursor: None,
        exhausted: true,
    }
}

async fn apply_page_semantic_sha256(pool: &sqlx::PgPool, binding_id: uuid::Uuid) -> String {
    let snapshot: String = sqlx::query_scalar(
        r#"
        SELECT jsonb_build_object(
            'projection_revision', (
                SELECT projection_revision
                FROM kshift.github_project_binding
                WHERE id = $1
            ),
            'objects', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'kind', object.kind,
                    'external_object_id', object.external_object_id,
                    'parent_external_object_id', object.parent_external_object_id,
                    'source_version', object.source_version,
                    'payload_digest', encode(object.payload_digest, 'hex'),
                    'title', object.title,
                    'workflow_state', object.workflow_state,
                    'author_login', object.author_login,
                    'source_url', object.source_url,
                    'external_updated_at', CASE
                        WHEN object.external_updated_at IS NULL THEN NULL
                        ELSE to_char(object.external_updated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
                    END,
                    'freshness', object.freshness,
                    'metadata', object.metadata,
                    'is_truncated', object.is_truncated,
                    'visibility', object.visibility,
                    'tombstoned', object.tombstoned_at IS NOT NULL,
                    'last_seen_generation', object.last_seen_generation,
                    'source_document_dirty', object.source_document_dirty,
                    'source_document_generation', object.source_document_generation,
                    'source_conflict_pending', object.source_conflict_pending,
                    'fact_source', object.fact_source
                ) ORDER BY object.kind, object.external_object_id)
                FROM kshift.github_external_object object
                WHERE object.binding_id = $1
            ), '[]'::jsonb),
            'relations', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'source_kind', source.kind,
                    'source_external_object_id', source.external_object_id,
                    'target_external_object_id', relation.target_external_object_id,
                    'target_external_object_kind', target.kind,
                    'target_external_object_id_resolved', target.external_object_id,
                    'relation_kind', relation.relation_kind,
                    'authority', relation.authority
                ) ORDER BY source.kind, source.external_object_id,
                           relation.relation_kind, relation.target_external_object_id)
                FROM kshift.github_object_relation relation
                JOIN kshift.github_external_object source
                  ON source.id = relation.source_object_id
                LEFT JOIN kshift.github_external_object target
                  ON target.id = relation.target_object_id
                WHERE relation.binding_id = $1
            ), '[]'::jsonb),
            'fact_invalidation_count', (
                SELECT count(*)
                FROM kshift.github_fact_invalidation
                WHERE binding_id = $1
            ),
            'cursor', (
                SELECT jsonb_build_object(
                    'stream_kind', stream_kind,
                    'scope_key', scope_key,
                    'query_fingerprint', query_fingerprint,
                    'scan_generation', scan_generation,
                    'page_cursor', page_cursor,
                    'etag', etag,
                    'stream_completed', stream_completed
                )
                FROM kshift.github_sync_cursor
                WHERE binding_id = $1 AND stream_kind = 'issue' AND scope_key = 'all'
            )
        )::text
        "#,
    )
    .bind(binding_id)
    .fetch_one(pool)
    .await
    .unwrap();
    format!("{:x}", Sha256::digest(snapshot.as_bytes()))
}

fn percentile_95(values: &[Duration]) -> Duration {
    let mut ordered = values.to_vec();
    ordered.sort_unstable();
    let index = ((ordered.len() * 95).div_ceil(100)).saturating_sub(1);
    ordered[index]
}

fn percentile_50(values: &[Duration]) -> Duration {
    let mut ordered = values.to_vec();
    ordered.sort_unstable();
    let index = ((ordered.len() * 50).div_ceil(100)).saturating_sub(1);
    ordered[index]
}

async fn setup_binding(
    db: &TestDatabase,
    admin_id: uuid::Uuid,
) -> (uuid::Uuid, uuid::Uuid, uuid::Uuid) {
    let project_id = uuid::Uuid::new_v4();
    let now = Utc::now();
    sqlx::query(
        "INSERT INTO kshift.project (id,workspace_id,name,time_zone,current_revision,created_by,created_at,updated_at) VALUES ($1,$2,'GitHub',$3,1,$4,$5,$5)",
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
            issue_next_page: None,
            sub_issue: Some(object(
                GitHubObjectKind::Issue,
                "3",
                "Child issue",
                serde_json::json!({"number": 3}),
            )),
            relation_page_incomplete: false,
            review_page_incomplete: false,
            check_page_incomplete: false,
            access,
            source_error: None,
            comments: vec![
                GitHubSourceCommentData {
                    external_comment_id: "comment-1".to_owned(),
                    parent_external_comment_id: None,
                    author_login: Some("octocat".to_owned()),
                    body_markdown: "技术方案 design；风险 risk；监控 monitor；回滚 rollback"
                        .to_owned(),
                    is_truncated: false,
                    source_created_at: Some(
                        chrono::DateTime::parse_from_rfc3339("2026-12-08T00:00:00.123456789Z")
                            .unwrap()
                            .with_timezone(&Utc),
                    ),
                    source_updated_at: Some(
                        chrono::DateTime::parse_from_rfc3339("2026-12-08T00:00:01.987654321Z")
                            .unwrap()
                            .with_timezone(&Utc),
                    ),
                    provider_position: 0,
                    source_url: Some(
                        "https://github.com/wyz541/Kshift/issues/1#issuecomment-1".to_owned(),
                    ),
                },
                GitHubSourceCommentData {
                    external_comment_id: "comment-2".to_owned(),
                    parent_external_comment_id: Some("comment-1".to_owned()),
                    author_login: Some("reviewer".to_owned()),
                    body_markdown: "reply: 监控和回滚已确认".to_owned(),
                    is_truncated: false,
                    source_created_at: Some(Utc::now()),
                    source_updated_at: None,
                    provider_position: 1,
                    source_url: Some(
                        "https://github.com/wyz541/Kshift/issues/1#issuecomment-2".to_owned(),
                    ),
                },
            ],
            comments_are_truncated: false,
            comments_exhausted: true,
            next_comment_cursor: None,
            comment_page_chain: None,
            provider_comment_count: 2,
        }),
    })
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn apply_page_batch_preserves_large_page_semantics() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = uuid::Uuid::new_v4();
    db.seed_user(admin_id, "Apply Page Batch Admin", true).await;
    let (_, _, binding_id) = setup_binding(&db, admin_id).await;
    let run_id = uuid::Uuid::new_v4();
    let updated_v1 = chrono::DateTime::parse_from_rfc3339("2026-12-13T10:00:00Z")
        .unwrap()
        .with_timezone(&Utc);
    let updated_v2 = chrono::DateTime::parse_from_rfc3339("2026-12-13T11:00:00Z")
        .unwrap()
        .with_timezone(&Utc);
    let seed_page = apply_page_benchmark_page(
        APPLY_PAGE_BENCHMARK_SEED_OBJECTS,
        "benchmark-v1",
        updated_v1,
        &[],
    );
    repository::apply_page(
        &db.pool,
        repository::ApplyPage {
            binding_id,
            run_id,
            stream_kind: GitHubObjectKind::Issue,
            scope_key: "all",
            query_fingerprint: "issues:v1",
            scan_generation: 1,
            page: &seed_page,
            freshness: GitHubFreshness::Fresh,
            retention_days: 7,
        },
    )
    .await
    .unwrap();

    let local_source_id =
        kshift_server::github::model::object_id(binding_id, GitHubObjectKind::Issue, "1000");
    let local_target_id =
        kshift_server::github::model::object_id(binding_id, GitHubObjectKind::Issue, "1001");
    sqlx::query(
        "DELETE FROM kshift.github_object_relation WHERE binding_id=$1 AND source_object_id=$2 AND relation_kind='parent_of' AND target_external_object_id='1001'",
    )
    .bind(binding_id)
    .bind(local_source_id)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO kshift.github_object_relation(id,binding_id,source_object_id,target_external_object_id,target_object_id,relation_kind,authority,created_at) VALUES($1,$2,$3,'1001',$4,'parent_of','kshift_local',$5)",
    )
    .bind(uuid::Uuid::new_v4())
    .bind(binding_id)
    .bind(local_source_id)
    .bind(local_target_id)
    .bind(Utc::now())
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO kshift.github_fact_invalidation(binding_id,kind,external_object_id,invalidated_at,delivery_id,reason) VALUES($1,'issue','1001',$2,'delivery-batch','pull_request_review')",
    )
    .bind(binding_id)
    .bind(Utc::now())
    .execute(&db.pool)
    .await
    .unwrap();

    let tombstone_ids = (1050..1060)
        .map(|value| value.to_string())
        .collect::<Vec<_>>();
    let mut page = apply_page_benchmark_page(
        APPLY_PAGE_BENCHMARK_OBJECTS,
        "benchmark-v2",
        updated_v2,
        &tombstone_ids,
    );
    // Provider pages should be unique, but duplicate relation rows must remain
    // idempotent rather than making the set-based upsert affect a row twice.
    page.relations.push(page.relations[0].clone());
    let outcome = repository::apply_page(
        &db.pool,
        repository::ApplyPage {
            binding_id,
            run_id,
            stream_kind: GitHubObjectKind::Issue,
            scope_key: "all",
            query_fingerprint: "issues:v1",
            scan_generation: 2,
            page: &page,
            freshness: GitHubFreshness::Fresh,
            retention_days: 7,
        },
    )
    .await
    .unwrap();
    assert_eq!(outcome.objects_seen, APPLY_PAGE_BENCHMARK_OBJECTS);
    assert_eq!(outcome.objects_changed, 60);

    let counts: (i64, i64, i64, i64, i64) = sqlx::query_as(
        r#"
        SELECT
            count(*),
            count(*) FILTER (WHERE visibility = 'deleted'),
            (SELECT count(*) FROM kshift.github_object_relation WHERE binding_id = $1),
            (SELECT count(*) FROM kshift.github_object_relation WHERE binding_id = $1 AND authority = 'github_native'),
            (SELECT count(*) FROM kshift.github_object_relation WHERE binding_id = $1 AND target_object_id IS NOT NULL)
        FROM kshift.github_external_object
        WHERE binding_id = $1
        "#,
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(counts, (60, 10, 480, 479, 480));

    let local_authority: String = sqlx::query_scalar(
        "SELECT authority FROM kshift.github_object_relation WHERE binding_id=$1 AND source_object_id=$2 AND relation_kind='parent_of' AND target_external_object_id='1001'",
    )
    .bind(binding_id)
    .bind(local_source_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(local_authority, "kshift_local");

    let invalidated_object: (String, String, bool, i64) = sqlx::query_as(
        "SELECT source_version,freshness,source_document_dirty,source_document_generation FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='1001'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(
        invalidated_object,
        ("benchmark-v2".to_owned(), "stale".to_owned(), true, 2)
    );
    let pending_invalidations: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM kshift.github_fact_invalidation WHERE binding_id=$1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(pending_invalidations, 0);

    let digest_after_first = apply_page_semantic_sha256(&db.pool, binding_id).await;
    let revision_after_first: i64 = sqlx::query_scalar(
        "SELECT projection_revision FROM kshift.github_project_binding WHERE id=$1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    repository::apply_page(
        &db.pool,
        repository::ApplyPage {
            binding_id,
            run_id,
            stream_kind: GitHubObjectKind::Issue,
            scope_key: "all",
            query_fingerprint: "issues:v1",
            scan_generation: 2,
            page: &page,
            freshness: GitHubFreshness::Fresh,
            retention_days: 7,
        },
    )
    .await
    .unwrap();
    let digest_after_repeat = apply_page_semantic_sha256(&db.pool, binding_id).await;
    let revision_after_repeat: i64 = sqlx::query_scalar(
        "SELECT projection_revision FROM kshift.github_project_binding WHERE id=$1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(digest_after_repeat, digest_after_first);
    assert_eq!(revision_after_repeat, revision_after_first);

    let retained_relation_id: uuid::Uuid = sqlx::query_scalar(
        "SELECT id FROM kshift.github_object_relation WHERE binding_id=$1 AND source_object_id=$2 AND relation_kind='blocked_by' AND target_external_object_id='1007'",
    )
    .bind(binding_id)
    .bind(local_source_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    let mut replacement_page = page.clone();
    replacement_page.relations.retain(|relation| {
        relation.source_external_object_id != "1000" || relation.target_external_object_id == "1007"
    });
    repository::apply_page(
        &db.pool,
        repository::ApplyPage {
            binding_id,
            run_id,
            stream_kind: GitHubObjectKind::Issue,
            scope_key: "all",
            query_fingerprint: "issues:v1",
            scan_generation: 2,
            page: &replacement_page,
            freshness: GitHubFreshness::Fresh,
            retention_days: 7,
        },
    )
    .await
    .unwrap();
    let replaced_counts: (i64, i64, i64) = sqlx::query_as(
        r#"
        SELECT
            (SELECT count(*) FROM kshift.github_object_relation WHERE binding_id=$1),
            (SELECT count(*) FROM kshift.github_object_relation WHERE binding_id=$1 AND authority='github_native'),
            (SELECT count(*) FROM kshift.github_object_relation WHERE binding_id=$1 AND authority='kshift_local')
        "#,
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(replaced_counts, (474, 473, 1));
    let retained_after_replacement: uuid::Uuid = sqlx::query_scalar(
        "SELECT id FROM kshift.github_object_relation WHERE binding_id=$1 AND source_object_id=$2 AND relation_kind='blocked_by' AND target_external_object_id='1007'",
    )
    .bind(binding_id)
    .bind(local_source_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(retained_after_replacement, retained_relation_id);

    repository::apply_page(
        &db.pool,
        repository::ApplyPage {
            binding_id,
            run_id,
            stream_kind: GitHubObjectKind::Issue,
            scope_key: "all",
            query_fingerprint: "issues:v1",
            scan_generation: 2,
            page: &page,
            freshness: GitHubFreshness::Fresh,
            retention_days: 7,
        },
    )
    .await
    .unwrap();
    let restored_counts: (i64, i64) = sqlx::query_as(
        r#"
        SELECT
            (SELECT count(*) FROM kshift.github_object_relation WHERE binding_id=$1),
            (SELECT count(*) FROM kshift.github_object_relation WHERE binding_id=$1 AND authority='github_native')
        "#,
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(restored_counts, (480, 479));
    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
#[ignore = "manual PostgreSQL apply_page performance benchmark"]
async fn apply_page_set_based_performance_benchmark() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    sqlx::query("CREATE EXTENSION IF NOT EXISTS pg_stat_statements")
        .execute(&db.pool)
        .await
        .expect("pg_stat_statements must be available in the benchmark PostgreSQL cluster");
    let admin_id = uuid::Uuid::new_v4();
    db.seed_user(admin_id, "Apply Page Benchmark Admin", true)
        .await;
    let (project_id, _, binding_id) = setup_binding(&db, admin_id).await;
    let run_id = uuid::Uuid::new_v4();
    let updated_v1 = chrono::DateTime::parse_from_rfc3339("2026-12-13T10:00:00Z")
        .unwrap()
        .with_timezone(&Utc);
    let updated_v2 = chrono::DateTime::parse_from_rfc3339("2026-12-13T11:00:00Z")
        .unwrap()
        .with_timezone(&Utc);
    let seed_page = apply_page_benchmark_page(
        APPLY_PAGE_BENCHMARK_SEED_OBJECTS,
        "benchmark-v1",
        updated_v1,
        &[],
    );
    repository::apply_page(
        &db.pool,
        repository::ApplyPage {
            binding_id,
            run_id,
            stream_kind: GitHubObjectKind::Issue,
            scope_key: "all",
            query_fingerprint: "issues:v1",
            scan_generation: 1,
            page: &seed_page,
            freshness: GitHubFreshness::Fresh,
            retention_days: 7,
        },
    )
    .await
    .unwrap();

    let tombstone_ids = (1050..1060)
        .map(|value| value.to_string())
        .collect::<Vec<_>>();
    let benchmark_page = apply_page_benchmark_page(
        APPLY_PAGE_BENCHMARK_OBJECTS,
        "benchmark-v2",
        updated_v2,
        &tombstone_ids,
    );
    let apply = || {
        repository::apply_page(
            &db.pool,
            repository::ApplyPage {
                binding_id,
                run_id,
                stream_kind: GitHubObjectKind::Issue,
                scope_key: "all",
                query_fingerprint: "issues:v1",
                scan_generation: 2,
                page: &benchmark_page,
                freshness: GitHubFreshness::Fresh,
                retention_days: 7,
            },
        )
    };
    let warm = apply().await.unwrap();
    let digest_after_warm = apply_page_semantic_sha256(&db.pool, binding_id).await;

    let mut durations = Vec::with_capacity(30);
    for _ in 0..30 {
        let started = std::time::Instant::now();
        apply().await.unwrap();
        durations.push(started.elapsed());
    }
    let digest_after_samples = apply_page_semantic_sha256(&db.pool, binding_id).await;

    sqlx::query("SELECT pg_stat_statements_reset()")
        .execute(&db.pool)
        .await
        .unwrap();
    let _: i64 = sqlx::query_scalar(
        "SELECT COALESCE(sum(calls), 0)::bigint FROM pg_stat_statements WHERE dbid = (SELECT oid FROM pg_database WHERE datname = current_database())",
    )
    .fetch_one(&db.pool)
    .await
    .unwrap();
    apply().await.unwrap();
    let statement_count: i64 = sqlx::query_scalar(
        "SELECT COALESCE(sum(calls), 0)::bigint FROM pg_stat_statements WHERE dbid = (SELECT oid FROM pg_database WHERE datname = current_database())",
    )
    .fetch_one(&db.pool)
    .await
    .unwrap();
    // The calibration SELECT itself is present in the next aggregate.
    let statement_count = statement_count.saturating_sub(1);
    let digest_after_counted_apply = apply_page_semantic_sha256(&db.pool, binding_id).await;

    let object_counts: (i64, i64, i64) = sqlx::query_as(
        r#"
        SELECT count(*),
               count(*) FILTER (WHERE visibility = 'deleted'),
               (SELECT count(*) FROM kshift.github_object_relation WHERE binding_id = $1)
        FROM kshift.github_external_object
        WHERE binding_id = $1
        "#,
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();

    assert_eq!(warm.objects_seen, APPLY_PAGE_BENCHMARK_OBJECTS);
    assert_eq!(object_counts, (60, 10, 480));
    assert_eq!(digest_after_samples, digest_after_warm);
    assert_eq!(digest_after_counted_apply, digest_after_warm);

    println!(
        "APPLY_PAGE_BENCHMARK {}",
        serde_json::json!({
            "fixture": "postgresql18-local",
            "objects": APPLY_PAGE_BENCHMARK_OBJECTS,
            "seed_objects": APPLY_PAGE_BENCHMARK_SEED_OBJECTS,
            "relations_per_object": APPLY_PAGE_BENCHMARK_RELATIONS_PER_OBJECT,
            "page_relations": benchmark_page.relations.len(),
            "stored_relations": object_counts.2,
            "tombstones": tombstone_ids.len(),
            "samples": durations.len(),
            "p50_ms": percentile_50(&durations).as_secs_f64() * 1_000.0,
            "p95_ms": percentile_95(&durations).as_secs_f64() * 1_000.0,
            "sql_statements": statement_count,
            "semantic_sha256": digest_after_warm,
            "project_id": project_id,
            "binding_id": binding_id,
        })
    );
    assert_ne!(digest_after_warm, "");
    db.cleanup().await;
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
        "# GitHub original\n\n目标 Goal: deliver the pipeline.\n非目标 Non-goal: no external writes.\n验收 Acceptance: Given When Then."
    );
    assert_eq!(source_response.comments.len(), 2);
    assert!(!source_response.body_markdown.contains("Kshift"));

    let stored_comment: StoredCommentFixture = sqlx::query_as(
        "SELECT binding_id,object_id,body_markdown,author_login,provider_position,parent_external_comment_id,source_created_at,source_updated_at,source_url,deleted_at FROM kshift.github_source_comment WHERE object_id=$1 AND external_comment_id='comment-1'",
    )
    .bind(issue_id)
    .fetch_one(&db.pool)
    .await
    .expect("Source Reader comments must be persisted");
    assert_eq!(stored_comment.binding_id, binding_id);
    assert_eq!(stored_comment.object_id, issue_id);
    assert_eq!(
        stored_comment.body_markdown,
        "技术方案 design；风险 risk；监控 monitor；回滚 rollback"
    );
    assert_eq!(stored_comment.author_login.as_deref(), Some("octocat"));
    assert_eq!(stored_comment.provider_position, 0);
    assert_eq!(stored_comment.parent_external_comment_id, None);
    assert!(
        stored_comment.source_created_at.is_some() && stored_comment.source_updated_at.is_some()
    );
    assert!(stored_comment
        .source_url
        .as_deref()
        .is_some_and(|url| url.ends_with("#issuecomment-1")));
    assert_eq!(stored_comment.deleted_at, None);
    let stored_reply: StoredReplyFixture = sqlx::query_as(
        "SELECT parent_external_comment_id,provider_position,source_updated_at,source_url,deleted_at FROM kshift.github_source_comment WHERE object_id=$1 AND external_comment_id='comment-2'",
    )
    .bind(issue_id)
    .fetch_one(&db.pool)
    .await
    .expect("reply comments must keep their parent identity");
    assert_eq!(
        stored_reply.parent_external_comment_id.as_deref(),
        Some("comment-1")
    );
    assert_eq!(stored_reply.provider_position, 1);
    assert_eq!(stored_reply.source_updated_at, None);
    assert!(stored_reply
        .source_url
        .as_deref()
        .is_some_and(|url| url.ends_with("#issuecomment-2")));
    assert_eq!(stored_reply.deleted_at, None);
    let (source_comments_truncated, source_comments_complete): (bool, bool) = sqlx::query_as(
        "SELECT comments_are_truncated,comments_complete FROM kshift.github_source_document WHERE object_id=$1",
    )
    .bind(issue_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert!(!source_comments_truncated && source_comments_complete);
    let revision_before_repeat: i64 = sqlx::query_scalar(
        "SELECT projection_revision FROM kshift.github_project_binding WHERE id=$1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    let fetched_before_repeat: Vec<(String, chrono::DateTime<Utc>)> = sqlx::query_as(
        "SELECT external_comment_id,fetched_at FROM kshift.github_source_comment WHERE binding_id=$1 AND object_id=$2 ORDER BY external_comment_id",
    )
    .bind(binding_id)
    .bind(issue_id)
    .fetch_all(&db.pool)
    .await
    .unwrap();
    tokio::time::sleep(Duration::from_millis(5)).await;
    let repeated = github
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
        .expect("repeated Source Reader read should succeed")
        .into_inner();
    assert_eq!(repeated.comments, source_response.comments);
    let stored_comment_identities: Vec<(String, i64)> = sqlx::query_as(
        "SELECT external_comment_id,count(*) FROM kshift.github_source_comment WHERE binding_id=$1 AND object_id=$2 GROUP BY external_comment_id ORDER BY external_comment_id",
    )
    .bind(binding_id)
    .bind(issue_id)
    .fetch_all(&db.pool)
    .await
    .unwrap();
    assert_eq!(
        stored_comment_identities,
        vec![("comment-1".to_owned(), 1), ("comment-2".to_owned(), 1)]
    );
    let fetched_after_repeat: Vec<(String, chrono::DateTime<Utc>)> = sqlx::query_as(
        "SELECT external_comment_id,fetched_at FROM kshift.github_source_comment WHERE binding_id=$1 AND object_id=$2 ORDER BY external_comment_id",
    )
    .bind(binding_id)
    .bind(issue_id)
    .fetch_all(&db.pool)
    .await
    .unwrap();
    assert_eq!(fetched_after_repeat.len(), fetched_before_repeat.len());
    for ((before_id, before), (after_id, after)) in
        fetched_before_repeat.iter().zip(&fetched_after_repeat)
    {
        assert_eq!(before_id, after_id);
        assert!(after > before, "fetched_at must refresh for {after_id}");
    }
    let revision_after_repeat: i64 = sqlx::query_scalar(
        "SELECT projection_revision FROM kshift.github_project_binding WHERE id=$1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    let repeat_events: Vec<(i64, String)> = sqlx::query_as(
        "SELECT revision,event_kind FROM kshift.github_projection_event WHERE binding_id=$1 AND revision>$2 ORDER BY revision",
    )
    .bind(binding_id)
    .bind(revision_before_repeat)
    .fetch_all(&db.pool)
    .await
    .unwrap();
    assert_eq!(
        revision_after_repeat, revision_before_repeat,
        "same canonical Source Reader page advanced revision for binding {binding_id}, object {issue_id}, comments {stored_comment_identities:?}: {repeat_events:?}"
    );
    let original_comments = source.state.lock().unwrap().comments.clone();

    // A non-final page is additive: unseen comments must not be treated as deleted.
    {
        let mut state = source.state.lock().unwrap();
        state.comments = original_comments[..1].to_vec();
        state.comments_exhausted = false;
        state.next_comment_cursor = Some("2".to_owned());
    }
    let first_comment_page = github
        .get_git_hub_source_document(request(
            v1::GetGitHubSourceDocumentRequest {
                project_id: project_id.to_string(),
                object_id: issue_id.to_string(),
                comment_page_size: 1,
                comment_page_token: None,
            },
            "github-api-token",
        ))
        .await
        .unwrap()
        .into_inner();
    assert_eq!(first_comment_page.comments.len(), 1);
    let (page_truncated, page_complete, active_comments): (bool, bool, i64) = sqlx::query_as(
        r#"
        SELECT d.comments_are_truncated,d.comments_complete,
               (SELECT count(*) FROM kshift.github_source_comment c
                WHERE c.object_id=d.object_id AND c.deleted_at IS NULL)
        FROM kshift.github_source_document d WHERE d.object_id=$1
        "#,
    )
    .bind(issue_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert!(!page_truncated && !page_complete);
    assert_eq!(active_comments, 2);

    // A provider-truncated reply preview persists the incomplete marker rather
    // than silently treating the visible comments as the complete thread.
    {
        let mut state = source.state.lock().unwrap();
        state.comments = original_comments.clone();
        state.comments_exhausted = true;
        state.next_comment_cursor = None;
        state.comments_are_truncated = true;
    }
    github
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
        .unwrap();
    let (truncated, complete): (bool, bool) = sqlx::query_as(
        "SELECT comments_are_truncated,comments_complete FROM kshift.github_source_document WHERE object_id=$1",
    )
    .bind(issue_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert!(truncated && !complete);

    // A complete empty snapshot retires absent comments as tombstones. Reappearing
    // provider identities clear the tombstone on the next authoritative snapshot.
    {
        let mut state = source.state.lock().unwrap();
        state.comments.clear();
        state.comments_are_truncated = false;
        state.comments_exhausted = true;
        state.next_comment_cursor = None;
        state.provider_comment_count = 0;
    }
    let empty_snapshot = github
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
    assert!(empty_snapshot.comments.is_empty());
    let deleted_comments: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM kshift.github_source_comment WHERE object_id=$1 AND deleted_at IS NOT NULL",
    )
    .bind(issue_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(deleted_comments, 2);
    assert!(repository::load_comments(&db.pool, issue_id, 20, 0)
        .await
        .unwrap()
        .is_empty());

    {
        let mut state = source.state.lock().unwrap();
        state.comments = original_comments.clone();
        state.comments_are_truncated = false;
        state.comments_exhausted = true;
        state.next_comment_cursor = None;
        state.provider_comment_count = 2;
    }
    github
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
        .unwrap();
    let restored = repository::load_comments(&db.pool, issue_id, 20, 0)
        .await
        .unwrap();
    assert_eq!(restored.len(), 2);
    assert_eq!(
        restored[1].parent_external_comment_id.as_deref(),
        Some("comment-1")
    );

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
    let (object_freshness, object_dirty): (String, bool) = sqlx::query_as(
        "SELECT freshness,source_document_dirty FROM kshift.github_external_object WHERE id=$1",
    )
    .bind(issue_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(object_freshness, "stale");
    assert!(object_dirty);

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
async fn multi_run_backfill_promotes_objects_seen_before_the_final_page() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = uuid::Uuid::new_v4();
    db.seed_user(admin_id, "Backfill Admin", true).await;
    let (project_id, _, binding_id) = setup_binding(&db, admin_id).await;
    let source = fixture_source(GitHubEffectiveAccess::Read);
    {
        let mut state = source.state.lock().unwrap();
        state.issues = vec![object(
            GitHubObjectKind::Issue,
            "101",
            "Early page A",
            serde_json::json!({"number": 101, "sub_issue_count": 0, "blocked_by_count": 0}),
        )];
        state.issue_next_page = Some(vec![object(
            GitHubObjectKind::Issue,
            "102",
            "Final page B",
            serde_json::json!({"number": 102, "sub_issue_count": 0, "blocked_by_count": 0}),
        )]);
        state.sub_issue = None;
    }
    let secrets = Arc::new(InMemorySecretResolver::new(Vec::<(String, String)>::new()).await);
    let worker = GitHubSyncWorker::new(
        db.pool.clone(),
        source,
        secrets,
        Arc::new(FixtureTokenSource),
        GitHubIntegrationConfig {
            max_pages_per_run: 1,
            ..GitHubIntegrationConfig::default()
        },
        tokio_util::sync::CancellationToken::new(),
    );

    assert!(worker.run_once().await.unwrap());
    let first_run: (String, bool) = sqlx::query_as(
        "SELECT freshness,is_truncated FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='101'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(first_run, ("backfilling".to_owned(), false));
    let late_on_first_run: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='102'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(late_on_first_run, 0);

    sqlx::query(
        "UPDATE kshift.github_sync_state SET next_poll_at=now(),lease_owner=NULL,lease_expires_at=NULL WHERE binding_id=$1",
    )
    .bind(binding_id)
    .execute(&db.pool)
    .await
    .unwrap();
    assert!(worker.run_once().await.unwrap());

    let issues = repository::list_objects(
        &db.pool,
        project_id,
        Some(binding_id),
        &[GitHubObjectKind::Issue],
        false,
        100,
        0,
    )
    .await
    .unwrap();
    let early = issues
        .iter()
        .find(|object| object.external_object_id == "101")
        .unwrap();
    let late = issues
        .iter()
        .find(|object| object.external_object_id == "102")
        .unwrap();
    assert_eq!(early.freshness, "fresh");
    assert_eq!(late.freshness, "fresh");
    assert!(!early.is_truncated && !late.is_truncated);

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn older_reconcile_observation_does_not_advance_promotion_generation_or_tombstone() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = uuid::Uuid::new_v4();
    db.seed_user(admin_id, "Old Observation Admin", true).await;
    let (_, _, binding_id) = setup_binding(&db, admin_id).await;
    let source = fixture_source(GitHubEffectiveAccess::Read);
    let worker = GitHubSyncWorker::new(
        db.pool.clone(),
        source.clone(),
        Arc::new(InMemorySecretResolver::new(Vec::<(String, String)>::new()).await),
        Arc::new(FixtureTokenSource),
        GitHubIntegrationConfig::default(),
        tokio_util::sync::CancellationToken::new(),
    );
    assert!(worker.run_once().await.unwrap());
    let before: (String, i64) = sqlx::query_as(
        "SELECT source_version,last_seen_generation FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='1'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    let before_source_version = before.0;
    let before_last_seen = before.1;

    {
        let mut state = source.state.lock().unwrap();
        let issue = state
            .issues
            .iter_mut()
            .find(|issue| issue.external_object_id == "1")
            .unwrap();
        issue.source_version = "older-v0".to_owned();
        issue.external_updated_at = Some(
            chrono::DateTime::parse_from_rfc3339("2026-12-07T08:00:00Z")
                .unwrap()
                .with_timezone(&Utc),
        );
    }
    sqlx::query(
        "UPDATE kshift.github_external_object SET freshness='stale',last_synced_at=now()-interval '1 hour' WHERE binding_id=$1 AND kind='issue' AND external_object_id='1'",
    )
    .bind(binding_id)
    .execute(&db.pool)
    .await
    .unwrap();
    let stale_last_synced: chrono::DateTime<Utc> = sqlx::query_scalar(
        "SELECT last_synced_at FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='1'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    repository::queue_reconcile(&db.pool, binding_id)
        .await
        .unwrap();
    assert!(worker.run_once().await.unwrap());

    let scan_generation: i64 = sqlx::query_scalar(
        "SELECT scan_generation FROM kshift.github_sync_state WHERE binding_id=$1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    let after: (
        String,
        String,
        String,
        i64,
        chrono::DateTime<Utc>,
        chrono::DateTime<Utc>,
    ) = sqlx::query_as(
        "SELECT source_version,freshness,visibility,last_seen_generation,last_synced_at,updated_at FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='1'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(after.0, before_source_version);
    assert_eq!(after.1, "stale");
    assert_eq!(after.2, "visible");
    assert_eq!(after.3, before_last_seen);
    assert!(after.3 < scan_generation);
    assert_eq!(after.4, stale_last_synced);
    assert!(after.5 >= stale_last_synced);
    assert_eq!(
        compute_freshness(
            GitHubFreshness::Stale,
            Some(after.4),
            Utc::now(),
            ChronoDuration::minutes(10),
        ),
        GitHubFreshness::Stale
    );

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn same_version_different_payload_conflict_survives_complete_reconcile() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = uuid::Uuid::new_v4();
    db.seed_user(admin_id, "Same Version Conflict Admin", true)
        .await;
    let (_, _, binding_id) = setup_binding(&db, admin_id).await;
    let source = fixture_source(GitHubEffectiveAccess::Read);
    let worker = GitHubSyncWorker::new(
        db.pool.clone(),
        source.clone(),
        Arc::new(InMemorySecretResolver::new(Vec::<(String, String)>::new()).await),
        Arc::new(FixtureTokenSource),
        GitHubIntegrationConfig::default(),
        tokio_util::sync::CancellationToken::new(),
    );
    assert!(worker.run_once().await.unwrap());
    let before: (String, String, i64, chrono::DateTime<Utc>) = sqlx::query_as(
        "SELECT source_version,title,last_seen_generation,last_synced_at FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='1'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    {
        let mut state = source.state.lock().unwrap();
        state
            .issues
            .iter_mut()
            .find(|issue| issue.external_object_id == "1")
            .unwrap()
            .title = Some("same-version conflicting title".to_owned());
    }
    repository::queue_reconcile(&db.pool, binding_id)
        .await
        .unwrap();
    assert!(worker.run_once().await.unwrap());

    let after: (String, String, String, bool, i64, chrono::DateTime<Utc>) = sqlx::query_as(
        "SELECT source_version,title,freshness,source_conflict_pending,last_seen_generation,last_synced_at FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='1'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(after.0, before.0);
    assert_eq!(after.1, before.1);
    assert_eq!(after.2, "stale");
    assert!(after.3);
    assert_eq!(after.4, before.2);
    assert_eq!(after.5, before.3);
    let run_state: String = sqlx::query_scalar(
        "SELECT state FROM kshift.github_sync_run WHERE binding_id=$1 ORDER BY started_at DESC LIMIT 1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(run_state, "complete");

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn nested_relation_review_and_check_truncation_never_promotes_fresh() {
    for (label, relation_incomplete, review_incomplete, check_incomplete) in [
        ("relation", true, false, false),
        ("review", false, true, false),
        ("check", false, false, true),
    ] {
        let Some(db) = TestDatabase::create().await else {
            return;
        };
        let admin_id = uuid::Uuid::new_v4();
        db.seed_user(admin_id, &format!("{label} Admin"), true)
            .await;
        let (project_id, _, binding_id) = setup_binding(&db, admin_id).await;
        let source = fixture_source(GitHubEffectiveAccess::Read);
        let worker = GitHubSyncWorker::new(
            db.pool.clone(),
            source.clone(),
            Arc::new(InMemorySecretResolver::new(Vec::<(String, String)>::new()).await),
            Arc::new(FixtureTokenSource),
            GitHubIntegrationConfig {
                max_pages_per_run: 1,
                ..GitHubIntegrationConfig::default()
            },
            tokio_util::sync::CancellationToken::new(),
        );
        assert!(worker.run_once().await.unwrap(), "{label}");
        let (_, revision_before) = stored_object_digest_and_revision(
            &db,
            project_id,
            binding_id,
            GitHubObjectKind::PullRequest,
            "2",
        )
        .await;
        {
            let mut state = source.state.lock().unwrap();
            state.relation_page_incomplete = relation_incomplete;
            state.review_page_incomplete = review_incomplete;
            state.check_page_incomplete = check_incomplete;
        }
        sqlx::query(
            "UPDATE kshift.github_sync_state SET next_poll_at=now(),lease_owner=NULL,lease_expires_at=NULL,reconcile_requested=false WHERE binding_id=$1",
        )
        .bind(binding_id)
        .execute(&db.pool)
        .await
        .unwrap();
        assert!(worker.run_once().await.unwrap(), "{label}");

        let run_mode: String = sqlx::query_scalar(
            "SELECT mode FROM kshift.github_sync_run WHERE binding_id=$1 ORDER BY started_at DESC LIMIT 1",
        )
        .bind(binding_id)
        .fetch_one(&db.pool)
        .await
        .unwrap();
        assert_eq!(run_mode, "incremental", "{label}");

        let (issue, revision_after) = stored_object_digest_and_revision(
            &db,
            project_id,
            binding_id,
            GitHubObjectKind::Issue,
            "1",
        )
        .await;
        let (pull, _) = stored_object_digest_and_revision(
            &db,
            project_id,
            binding_id,
            GitHubObjectKind::PullRequest,
            "2",
        )
        .await;

        if relation_incomplete {
            assert_eq!(issue.freshness, "stale", "{label}");
            assert!(issue.is_truncated, "{label}");
            assert_eq!(
                issue.metadata["native_relations_truncated"],
                serde_json::json!(true),
                "{label}"
            );
            assert_eq!(pull.freshness, "fresh", "{label}");
        } else {
            assert_eq!(issue.freshness, "fresh", "{label}");
            assert!(!issue.is_truncated, "{label}");
            assert_eq!(pull.freshness, "stale", "{label}");
            assert!(pull.is_truncated, "{label}");
        }
        if review_incomplete {
            assert_eq!(
                pull.metadata["reviews_complete"],
                serde_json::json!(false),
                "{label}"
            );
        }
        if check_incomplete {
            assert_eq!(
                pull.metadata["checks_complete"],
                serde_json::json!(false),
                "{label}"
            );
        }
        assert!(revision_after > revision_before, "{label}");
        let changed_object_id = if relation_incomplete {
            issue.id
        } else {
            pull.id
        };
        let event_payload: Vec<u8> = sqlx::query_scalar(
            "SELECT payload FROM kshift.github_projection_event WHERE binding_id=$1 AND revision=$2",
        )
        .bind(binding_id)
        .bind(revision_after)
        .fetch_one(&db.pool)
        .await
        .unwrap();
        let event = v1::GitHubProjectionEvent::decode(event_payload.as_slice()).unwrap();
        assert!(event.changes.iter().any(|change| matches!(
            change.change.as_ref(),
            Some(v1::git_hub_projection_change::Change::ObjectId(id))
                if id == &changed_object_id.to_string()
        )));

        sqlx::query(
            "UPDATE kshift.github_sync_state SET next_poll_at=now(),lease_owner=NULL,lease_expires_at=NULL,reconcile_requested=false WHERE binding_id=$1",
        )
        .bind(binding_id)
        .execute(&db.pool)
        .await
        .unwrap();
        assert!(worker.run_once().await.unwrap(), "{label}");
        let (_, revision_after_repeat) = stored_object_digest_and_revision(
            &db,
            project_id,
            binding_id,
            GitHubObjectKind::PullRequest,
            "2",
        )
        .await;
        assert_eq!(revision_after_repeat, revision_after, "{label}");
        db.cleanup().await;
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn truncated_incremental_observations_are_stale_on_insert_and_version_change() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = uuid::Uuid::new_v4();
    db.seed_user(admin_id, "Incremental Truncation Admin", true)
        .await;
    let (project_id, _, binding_id) = setup_binding(&db, admin_id).await;
    let run_id = uuid::Uuid::new_v4();
    let mut observation = object(
        GitHubObjectKind::Issue,
        "77",
        "Truncated insertion",
        serde_json::json!({"number": 77, "sub_issue_count": 0, "blocked_by_count": 0}),
    );
    observation.is_truncated = true;
    observation.source_version = "v1".to_owned();
    observation.external_updated_at = Some(
        chrono::DateTime::parse_from_rfc3339("2026-12-09T10:00:00Z")
            .unwrap()
            .with_timezone(&Utc),
    );
    let page = GitHubObjectPage {
        objects: vec![observation.clone()],
        exhausted: true,
        ..GitHubObjectPage::default()
    };
    repository::apply_page(
        &db.pool,
        repository::ApplyPage {
            binding_id,
            run_id,
            stream_kind: GitHubObjectKind::Issue,
            scope_key: "all",
            query_fingerprint: "issues:v1",
            scan_generation: 1,
            page: &page,
            freshness: GitHubFreshness::Fresh,
            retention_days: 7,
        },
    )
    .await
    .unwrap();
    let inserted: (String, bool) = sqlx::query_as(
        "SELECT freshness,is_truncated FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='77'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(inserted, ("stale".to_owned(), true));

    observation.title = Some("Truncated version change".to_owned());
    observation.source_version = "v2".to_owned();
    observation.external_updated_at = Some(
        chrono::DateTime::parse_from_rfc3339("2026-12-09T10:01:00Z")
            .unwrap()
            .with_timezone(&Utc),
    );
    let page = GitHubObjectPage {
        objects: vec![observation.clone()],
        exhausted: true,
        ..GitHubObjectPage::default()
    };
    repository::apply_page(
        &db.pool,
        repository::ApplyPage {
            binding_id,
            run_id,
            stream_kind: GitHubObjectKind::Issue,
            scope_key: "all",
            query_fingerprint: "issues:v1",
            scan_generation: 1,
            page: &page,
            freshness: GitHubFreshness::Fresh,
            retention_days: 7,
        },
    )
    .await
    .unwrap();
    let version_changed: (String, bool) = sqlx::query_as(
        "SELECT freshness,is_truncated FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='77'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(version_changed, ("stale".to_owned(), true));

    observation.title = Some("Complete version change".to_owned());
    observation.source_version = "v3".to_owned();
    observation.external_updated_at = Some(
        chrono::DateTime::parse_from_rfc3339("2026-12-09T10:02:00Z")
            .unwrap()
            .with_timezone(&Utc),
    );
    observation.is_truncated = false;
    let page = GitHubObjectPage {
        objects: vec![observation.clone()],
        exhausted: true,
        ..GitHubObjectPage::default()
    };
    repository::apply_page(
        &db.pool,
        repository::ApplyPage {
            binding_id,
            run_id,
            stream_kind: GitHubObjectKind::Issue,
            scope_key: "all",
            query_fingerprint: "issues:v1",
            scan_generation: 1,
            page: &page,
            freshness: GitHubFreshness::Fresh,
            retention_days: 7,
        },
    )
    .await
    .unwrap();
    let recovered: (String, bool) = sqlx::query_as(
        "SELECT freshness,is_truncated FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='77'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(recovered, ("fresh".to_owned(), false));

    let (_, revision_before_conflict) = stored_object_digest_and_revision(
        &db,
        project_id,
        binding_id,
        GitHubObjectKind::Issue,
        "77",
    )
    .await;
    let mut same_version_conflict = observation;
    same_version_conflict.title = Some("Conflicting truncated observation".to_owned());
    same_version_conflict.is_truncated = true;
    let page = GitHubObjectPage {
        objects: vec![same_version_conflict],
        exhausted: true,
        ..GitHubObjectPage::default()
    };
    repository::apply_page(
        &db.pool,
        repository::ApplyPage {
            binding_id,
            run_id,
            stream_kind: GitHubObjectKind::Issue,
            scope_key: "all",
            query_fingerprint: "issues:v1",
            scan_generation: 1,
            page: &page,
            freshness: GitHubFreshness::Fresh,
            retention_days: 7,
        },
    )
    .await
    .unwrap();
    let conflict: (String, bool) = sqlx::query_as(
        "SELECT freshness,is_truncated FROM kshift.github_external_object WHERE binding_id=$1 AND kind='issue' AND external_object_id='77'",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(conflict, ("stale".to_owned(), false));
    let (_, revision_after_conflict) = stored_object_digest_and_revision(
        &db,
        project_id,
        binding_id,
        GitHubObjectKind::Issue,
        "77",
    )
    .await;
    assert_eq!(revision_after_conflict, revision_before_conflict);

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn complete_finalize_promotes_only_eligible_objects_observed_by_the_run() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = uuid::Uuid::new_v4();
    db.seed_user(admin_id, "Freshness Admin", true).await;
    let (_, _, binding_id) = setup_binding(&db, admin_id).await;
    sqlx::query(
        "UPDATE kshift.github_sync_state SET scan_generation=2,backfill_complete=true,last_full_scan_at=now() WHERE binding_id=$1",
    )
    .bind(binding_id)
    .execute(&db.pool)
    .await
    .unwrap();
    let scan_generation = repository::prepare_scan_generation(&db.pool, binding_id, "reconcile")
        .await
        .unwrap();
    assert_eq!(scan_generation, 3);

    let fixtures = [
        ("healthy", "issue", false, false, false),
        ("dirty", "discussion", true, false, false),
        ("truncated", "pull_request", false, true, false),
        ("conflicted", "commit", false, false, true),
        ("unobserved", "review", false, false, false),
    ];
    for (external_object_id, kind, dirty, truncated, conflict) in fixtures {
        let last_seen_generation = if external_object_id == "unobserved" {
            scan_generation - 1
        } else {
            scan_generation
        };
        sqlx::query(
            r#"
            INSERT INTO kshift.github_external_object (
                id,binding_id,kind,external_object_id,source_version,payload_digest,
                title,source_url,external_updated_at,last_synced_at,freshness,metadata,
                is_truncated,visibility,last_seen_generation,created_at,updated_at,
                source_document_dirty,source_conflict_pending
            )
            VALUES ($1,$2,$3,$4,'v1',decode(repeat('00',32),'hex'),$4,$5,now(),now(),
                'backfilling','{}',$6,'visible',$7,now(),now(),$8,$9)
            "#,
        )
        .bind(uuid::Uuid::new_v4())
        .bind(binding_id)
        .bind(kind)
        .bind(external_object_id)
        .bind(format!(
            "https://github.com/wyz541/Kshift/{external_object_id}"
        ))
        .bind(truncated)
        .bind(i64::try_from(last_seen_generation).unwrap())
        .bind(dirty)
        .bind(conflict)
        .execute(&db.pool)
        .await
        .unwrap();
    }

    let run_id = repository::begin_sync_run(
        &db.pool,
        binding_id,
        "reconcile",
        scan_generation,
        "freshness-regression",
    )
    .await
    .unwrap();
    repository::finalize_stream_run(
        &db.pool,
        binding_id,
        run_id,
        scan_generation,
        "reconcile",
        &[],
        7,
        None,
        300,
    )
    .await
    .unwrap();

    let rows: Vec<(String, String, String)> = sqlx::query_as(
        "SELECT external_object_id,freshness,visibility FROM kshift.github_external_object WHERE binding_id=$1 ORDER BY external_object_id",
    )
    .bind(binding_id)
    .fetch_all(&db.pool)
    .await
    .unwrap();
    assert_eq!(
        rows,
        vec![
            (
                "conflicted".to_owned(),
                "backfilling".to_owned(),
                "visible".to_owned()
            ),
            (
                "dirty".to_owned(),
                "backfilling".to_owned(),
                "visible".to_owned()
            ),
            (
                "healthy".to_owned(),
                "fresh".to_owned(),
                "visible".to_owned()
            ),
            (
                "truncated".to_owned(),
                "backfilling".to_owned(),
                "visible".to_owned()
            ),
            (
                "unobserved".to_owned(),
                "backfilling".to_owned(),
                "visible".to_owned()
            ),
        ]
    );

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn source_reader_comment_persistence_over_tls_postgres() {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = uuid::Uuid::new_v4();
    db.seed_user(admin_id, "Source Reader Admin", true).await;
    let (project_id, connection_id, binding_id) = setup_binding(&db, admin_id).await;
    sqlx::query("UPDATE kshift.github_project_binding SET freshness='fresh', last_success_at=now(), updated_at=now() WHERE id=$1")
        .bind(binding_id)
        .execute(&db.pool)
        .await
        .unwrap();
    sqlx::query("UPDATE kshift.github_sync_state SET backfill_complete=true,last_success_at=now(),last_attempt_at=now(),updated_at=now() WHERE binding_id=$1")
        .bind(binding_id)
        .execute(&db.pool)
        .await
        .unwrap();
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
        &serde_json::json!({"contents": "read"}),
    )
    .await
    .unwrap();
    let object_id = uuid::Uuid::new_v4();
    sqlx::query(
        r#"
        INSERT INTO kshift.github_external_object (
            id,binding_id,kind,external_object_id,source_version,payload_digest,
            title,workflow_state,author_login,source_url,last_synced_at,freshness,
            metadata,is_truncated,visibility,created_at,updated_at
        )
        VALUES ($1,$2,'issue','1','issue-v1',decode(repeat('00',32),'hex'),
                'Parent issue','open','octocat','https://github.com/wyz541/Kshift/issues/1',
                now(),'fresh',$3,false,'visible',now(),now())
        "#,
    )
    .bind(object_id)
    .bind(binding_id)
    .bind(serde_json::json!({"number": 1, "comments": 2}))
    .execute(&db.pool)
    .await
    .unwrap();
    let pull_request_id = uuid::Uuid::new_v4();
    let discussion_id = uuid::Uuid::new_v4();
    for (id, kind, external_id, number, url) in [
        (
            pull_request_id,
            "pull_request",
            "2",
            2,
            "https://github.com/wyz541/Kshift/pull/2",
        ),
        (
            discussion_id,
            "discussion",
            "D_1",
            1,
            "https://github.com/wyz541/Kshift/discussions/1",
        ),
    ] {
        sqlx::query(
            r#"
            INSERT INTO kshift.github_external_object (
                id,binding_id,kind,external_object_id,source_version,payload_digest,
                title,workflow_state,author_login,source_url,last_synced_at,freshness,
                metadata,is_truncated,visibility,created_at,updated_at
            )
            VALUES ($1,$2,$3,$4,$5,decode(repeat('00',32),'hex'),
                    'Source fixture','open','octocat',$6,now(),'fresh',$7,false,'visible',now(),now())
            "#,
        )
        .bind(id)
        .bind(binding_id)
        .bind(kind)
        .bind(external_id)
        .bind(format!("{external_id}-v1"))
        .bind(url)
        .bind(serde_json::json!({"number": number, "comments": 2}))
        .execute(&db.pool)
        .await
        .unwrap();
    }
    sqlx::query(
        "INSERT INTO kshift.github_object_relation(id,binding_id,source_object_id,target_external_object_id,target_object_id,relation_kind,authority,created_at) VALUES($1,$2,$3,'1',$4,'linked_issue','kshift_local',now())",
    )
    .bind(uuid::Uuid::new_v4())
    .bind(binding_id)
    .bind(discussion_id)
    .bind(object_id)
    .execute(&db.pool)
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
    let auth =
        TokenAuthenticator::from_entries([("source-reader-token".to_owned(), admin_id)]).unwrap();
    let github = GitHubApi::new(
        db.pool.clone(),
        auth,
        source.clone(),
        secrets,
        Arc::new(FixtureTokenSource),
        GitHubIntegrationConfig::default(),
        tokio_util::sync::CancellationToken::new(),
    );
    let pipeline = PipelineApi::new(
        db.pool.clone(),
        TokenAuthenticator::from_entries([("source-reader-token".to_owned(), admin_id)]).unwrap(),
        Duration::from_secs(600),
    );
    let tls = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/tls");
    let cert = std::fs::read(tls.join("server.pem")).unwrap();
    let key = std::fs::read(tls.join("server-key.pem")).unwrap();
    let ca = std::fs::read(tls.join("ca.pem")).unwrap();
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = listener.local_addr().unwrap().to_string();
    let shutdown = tokio_util::sync::CancellationToken::new();
    let server = tokio::spawn(
        tonic::transport::Server::builder()
            .tls_config(
                tonic::transport::ServerTlsConfig::new()
                    .identity(tonic::transport::Identity::from_pem(cert, key)),
            )
            .unwrap()
            .add_service(GitHubServiceServer::new(github))
            .add_service(DeliveryPipelineServiceServer::new(pipeline))
            .serve_with_incoming_shutdown(
                tokio_stream::wrappers::TcpListenerStream::new(listener),
                shutdown.clone().cancelled_owned(),
            ),
    );
    tokio::time::sleep(Duration::from_millis(100)).await;
    let channel = tonic::transport::Endpoint::from_shared(format!("https://{address}"))
        .unwrap()
        .tls_config(
            tonic::transport::ClientTlsConfig::new()
                .domain_name("localhost")
                .ca_certificate(tonic::transport::Certificate::from_pem(ca)),
        )
        .unwrap()
        .connect()
        .await
        .unwrap();
    let mut client = v1::git_hub_service_client::GitHubServiceClient::new(channel.clone());
    let mut pipeline_client =
        v1::delivery_pipeline_service_client::DeliveryPipelineServiceClient::new(channel);
    let response = client
        .get_git_hub_source_document(request(
            v1::GetGitHubSourceDocumentRequest {
                project_id: project_id.to_string(),
                object_id: object_id.to_string(),
                comment_page_size: 20,
                comment_page_token: None,
            },
            "source-reader-token",
        ))
        .await
        .expect("TLS Source Reader should return the real fixture comments")
        .into_inner();
    assert_eq!(response.comments.len(), 2);
    let persisted: Vec<(String, Option<String>, i64, bool, bool)> = sqlx::query_as(
        r#"
        SELECT external_comment_id,parent_external_comment_id,provider_position,
               deleted_at IS NULL,source_url IS NOT NULL
        FROM kshift.github_source_comment
        WHERE binding_id=$1 AND object_id=$2
        ORDER BY provider_position
        "#,
    )
    .bind(binding_id)
    .bind(object_id)
    .fetch_all(&db.pool)
    .await
    .unwrap();
    assert_eq!(persisted.len(), 2);
    assert_eq!(persisted[0].0, "comment-1");
    assert_eq!(persisted[0].1, None);
    assert_eq!(persisted[0].2, 0);
    assert!(persisted[0].3 && persisted[0].4);
    assert_eq!(persisted[1].0, "comment-2");
    assert_eq!(persisted[1].1.as_deref(), Some("comment-1"));
    assert_eq!(persisted[1].2, 1);
    assert!(persisted[1].3 && persisted[1].4);
    let (truncated, complete): (bool, bool) = sqlx::query_as(
        "SELECT comments_are_truncated,comments_complete FROM kshift.github_source_document WHERE object_id=$1",
    )
    .bind(object_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert!(!truncated && complete);

    for (id, number) in [(pull_request_id, 2_u64), (discussion_id, 1_u64)] {
        let response = client
            .get_git_hub_source_document(request(
                v1::GetGitHubSourceDocumentRequest {
                    project_id: project_id.to_string(),
                    object_id: id.to_string(),
                    comment_page_size: 20,
                    comment_page_token: None,
                },
                "source-reader-token",
            ))
            .await
            .expect("Issue, PR and Discussion Source Reader share the same persistence path")
            .into_inner();
        assert_eq!(response.comments.len(), 2);
        assert_eq!(
            response.object.as_ref().unwrap().metadata_json,
            serde_json::json!({"number": number}).to_string()
        );
        let persisted: Vec<(String, Option<String>, i64)> = sqlx::query_as(
            "SELECT external_comment_id,parent_external_comment_id,provider_position FROM kshift.github_source_comment WHERE binding_id=$1 AND object_id=$2 AND deleted_at IS NULL ORDER BY provider_position",
        )
        .bind(binding_id)
        .bind(id)
        .fetch_all(&db.pool)
        .await
        .unwrap();
        assert_eq!(persisted.len(), 2);
        assert_eq!(persisted[0].0, "comment-1");
        assert_eq!(persisted[0].1, None);
        assert_eq!(persisted[0].2, 0);
        assert_eq!(persisted[1].0, "comment-2");
        assert_eq!(persisted[1].1.as_deref(), Some("comment-1"));
        assert_eq!(persisted[1].2, 1);
    }

    let baseline = pipeline_text_results(&mut pipeline_client, project_id, discussion_id).await;
    assert_eq!(
        baseline,
        vec![
            ("TEXT-030".to_owned(), v1::PipelineRuleResult::Pass as i32),
            ("TEXT-031".to_owned(), v1::PipelineRuleResult::Pass as i32),
        ]
    );

    {
        let mut state = source.state.lock().unwrap();
        state.provider_comment_count = 1;
        state.comment_page_chain = Some(vec![
            FixtureCommentPage {
                cursor: None,
                comments: Vec::new(),
                comments_are_truncated: false,
                next_cursor: Some("comments-page-2".to_owned()),
                exhausted: false,
            },
            FixtureCommentPage {
                cursor: Some("comments-page-2".to_owned()),
                comments: vec![GitHubSourceCommentData {
                    external_comment_id: "comment-3".to_owned(),
                    parent_external_comment_id: None,
                    author_login: Some("reviewer".to_owned()),
                    body_markdown: "仅记录后续补充。".to_owned(),
                    is_truncated: false,
                    source_created_at: Some(Utc::now()),
                    source_updated_at: None,
                    provider_position: 1,
                    source_url: Some(
                        "https://github.com/wyz541/Kshift/issues/1#issuecomment-3".to_owned(),
                    ),
                }],
                comments_are_truncated: false,
                next_cursor: None,
                exhausted: true,
            },
        ]);
    }
    let partial_page = client
        .get_git_hub_source_document(request(
            v1::GetGitHubSourceDocumentRequest {
                project_id: project_id.to_string(),
                object_id: object_id.to_string(),
                comment_page_size: 1,
                comment_page_token: None,
            },
            "source-reader-token",
        ))
        .await
        .expect("non-final page should be accepted")
        .into_inner();
    let next_page = partial_page
        .next_comment_page_token
        .clone()
        .expect("non-final page must return an opaque continuation token");
    assert!(!partial_page.comments_are_truncated);
    let cached_identities: Vec<(String, Option<chrono::DateTime<Utc>>)> = sqlx::query_as(
        "SELECT external_comment_id,deleted_at FROM kshift.github_source_comment WHERE object_id=$1 ORDER BY external_comment_id",
    )
    .bind(object_id)
    .fetch_all(&db.pool)
    .await
    .unwrap();
    assert_eq!(
        cached_identities,
        vec![
            ("comment-1".to_owned(), None),
            ("comment-2".to_owned(), None),
        ]
    );
    let partial_pipeline =
        pipeline_text_results(&mut pipeline_client, project_id, discussion_id).await;
    assert_eq!(
        partial_pipeline,
        vec![
            (
                "TEXT-030".to_owned(),
                v1::PipelineRuleResult::Unknown as i32
            ),
            (
                "TEXT-031".to_owned(),
                v1::PipelineRuleResult::Unknown as i32
            ),
        ],
        "cached keyword comments must not PASS before the multi-page snapshot is complete"
    );

    source.state.lock().unwrap().provider_comment_count = 2;
    let count_mismatch = client
        .get_git_hub_source_document(request(
            v1::GetGitHubSourceDocumentRequest {
                project_id: project_id.to_string(),
                object_id: object_id.to_string(),
                comment_page_size: 1,
                comment_page_token: Some(next_page.clone()),
            },
            "source-reader-token",
        ))
        .await
        .unwrap_err();
    assert_eq!(count_mismatch.code(), tonic::Code::FailedPrecondition);
    let (complete_after_count_mismatch, active_after_count_mismatch): (bool, i64) = sqlx::query_as(
        "SELECT d.comments_complete,(SELECT count(*) FROM kshift.github_source_comment c WHERE c.object_id=d.object_id AND c.deleted_at IS NULL) FROM kshift.github_source_document d WHERE d.object_id=$1",
    )
    .bind(object_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert!(!complete_after_count_mismatch);
    assert_eq!(active_after_count_mismatch, 2);
    source.state.lock().unwrap().provider_comment_count = 1;

    let page_size_changed = client
        .get_git_hub_source_document(request(
            v1::GetGitHubSourceDocumentRequest {
                project_id: project_id.to_string(),
                object_id: object_id.to_string(),
                comment_page_size: 20,
                comment_page_token: Some(next_page.clone()),
            },
            "source-reader-token",
        ))
        .await
        .unwrap_err();
    assert_eq!(page_size_changed.code(), tonic::Code::FailedPrecondition);

    let mut missing_page_size: serde_json::Value = serde_json::from_str(&next_page).unwrap();
    missing_page_size
        .as_object_mut()
        .unwrap()
        .remove("page_size");
    let missing_page_size = client
        .get_git_hub_source_document(request(
            v1::GetGitHubSourceDocumentRequest {
                project_id: project_id.to_string(),
                object_id: object_id.to_string(),
                comment_page_size: 1,
                comment_page_token: Some(missing_page_size.to_string()),
            },
            "source-reader-token",
        ))
        .await
        .unwrap_err();
    assert_eq!(missing_page_size.code(), tonic::Code::InvalidArgument);

    let mut version_changed_token: serde_json::Value = serde_json::from_str(&next_page).unwrap();
    version_changed_token["source_version"] = serde_json::Value::String("other-version".to_owned());
    let version_changed = client
        .get_git_hub_source_document(request(
            v1::GetGitHubSourceDocumentRequest {
                project_id: project_id.to_string(),
                object_id: object_id.to_string(),
                comment_page_size: 1,
                comment_page_token: Some(version_changed_token.to_string()),
            },
            "source-reader-token",
        ))
        .await
        .unwrap_err();
    assert_eq!(version_changed.code(), tonic::Code::FailedPrecondition);

    let mut forged_token: serde_json::Value = serde_json::from_str(&next_page).unwrap();
    forged_token["provider_cursor"] = serde_json::Value::String("skipped-page".to_owned());
    let discontinuity = client
        .get_git_hub_source_document(request(
            v1::GetGitHubSourceDocumentRequest {
                project_id: project_id.to_string(),
                object_id: object_id.to_string(),
                comment_page_size: 1,
                comment_page_token: Some(forged_token.to_string()),
            },
            "source-reader-token",
        ))
        .await
        .unwrap_err();
    assert_eq!(discontinuity.code(), tonic::Code::FailedPrecondition);

    let revision_before_final: i64 = sqlx::query_scalar(
        "SELECT projection_revision FROM kshift.github_project_binding WHERE id=$1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    let final_request = || {
        request(
            v1::GetGitHubSourceDocumentRequest {
                project_id: project_id.to_string(),
                object_id: object_id.to_string(),
                comment_page_size: 1,
                comment_page_token: Some(next_page.clone()),
            },
            "source-reader-token",
        )
    };
    let mut final_client_a = client.clone();
    let mut final_client_b = client.clone();
    let (final_a, final_b) = tokio::join!(
        final_client_a.get_git_hub_source_document(final_request()),
        final_client_b.get_git_hub_source_document(final_request())
    );
    let final_page = final_a
        .expect("first concurrent continuation should complete")
        .into_inner();
    final_b.expect("exact continuation retry should be idempotent");
    assert_eq!(final_page.comments.len(), 1);
    assert!(final_page.next_comment_page_token.is_none());
    let final_events: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM kshift.github_projection_event WHERE binding_id=$1 AND revision>$2 AND event_kind='source_document_refreshed'",
    )
    .bind(binding_id)
    .bind(revision_before_final)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(
        final_events, 1,
        "concurrent continuation must commit one page-chain transition"
    );
    let final_comment_state: Vec<(String, bool)> = sqlx::query_as(
        "SELECT external_comment_id,deleted_at IS NULL FROM kshift.github_source_comment WHERE object_id=$1 ORDER BY external_comment_id",
    )
    .bind(object_id)
    .fetch_all(&db.pool)
    .await
    .unwrap();
    assert_eq!(
        final_comment_state,
        vec![
            ("comment-1".to_owned(), false),
            ("comment-2".to_owned(), false),
            ("comment-3".to_owned(), true),
        ]
    );
    let final_pipeline =
        pipeline_text_results(&mut pipeline_client, project_id, discussion_id).await;
    assert_eq!(
        final_pipeline,
        vec![
            ("TEXT-030".to_owned(), v1::PipelineRuleResult::Fail as i32),
            ("TEXT-031".to_owned(), v1::PipelineRuleResult::Fail as i32),
        ],
        "tombstoned old comments must no longer satisfy the text rules"
    );
    let overlap_object_id = uuid::Uuid::new_v4();
    sqlx::query(
        r#"
        INSERT INTO kshift.github_external_object (
            id,binding_id,kind,external_object_id,source_version,payload_digest,
            title,workflow_state,author_login,source_url,last_synced_at,freshness,
            metadata,is_truncated,visibility,created_at,updated_at
        )
        VALUES ($1,$2,'issue','100','issue-100-v1',decode(repeat('00',32),'hex'),
                'Overlap issue','open','octocat','https://github.com/wyz541/Kshift/issues/100',
                now(),'fresh',$3,false,'visible',now(),now())
        "#,
    )
    .bind(overlap_object_id)
    .bind(binding_id)
    .bind(serde_json::json!({"number": 100, "comments": 3}))
    .execute(&db.pool)
    .await
    .unwrap();
    let overlap_comment = |body: &str, position: i64| GitHubSourceCommentData {
        external_comment_id: if position == 0 {
            "overlap-comment-1".to_owned()
        } else {
            "overlap-comment-2".to_owned()
        },
        parent_external_comment_id: None,
        author_login: Some("octocat".to_owned()),
        body_markdown: body.to_owned(),
        is_truncated: false,
        source_created_at: Some(Utc.timestamp_opt(1, 0).unwrap()),
        source_updated_at: None,
        provider_position: position,
        source_url: Some(format!(
            "https://github.com/wyz541/Kshift/issues/100#issuecomment-{position}"
        )),
    };
    {
        let mut state = source.state.lock().unwrap();
        state.provider_comment_count = 3;
        state.comment_page_chain = Some(vec![
            FixtureCommentPage {
                cursor: None,
                comments: vec![overlap_comment("overlap-1", 0)],
                comments_are_truncated: false,
                next_cursor: Some("overlap-page-2".to_owned()),
                exhausted: false,
            },
            FixtureCommentPage {
                cursor: Some("overlap-page-2".to_owned()),
                comments: vec![
                    overlap_comment("overlap-1", 0),
                    overlap_comment("overlap-2", 1),
                ],
                comments_are_truncated: false,
                next_cursor: Some("overlap-page-3".to_owned()),
                exhausted: false,
            },
            FixtureCommentPage {
                cursor: Some("overlap-page-3".to_owned()),
                comments: vec![overlap_comment("overlap-2", 1)],
                comments_are_truncated: false,
                next_cursor: Some("overlap-page-4".to_owned()),
                exhausted: false,
            },
        ]);
    }
    let overlap_first = client
        .get_git_hub_source_document(request(
            v1::GetGitHubSourceDocumentRequest {
                project_id: project_id.to_string(),
                object_id: overlap_object_id.to_string(),
                comment_page_size: 1,
                comment_page_token: None,
            },
            "source-reader-token",
        ))
        .await
        .unwrap()
        .into_inner();
    let overlap_token = overlap_first
        .next_comment_page_token
        .expect("overlap page chain must continue");
    let mut overlap_client = client.clone();
    let overlap_second = overlap_client
        .get_git_hub_source_document(request(
            v1::GetGitHubSourceDocumentRequest {
                project_id: project_id.to_string(),
                object_id: overlap_object_id.to_string(),
                comment_page_size: 1,
                comment_page_token: Some(overlap_token.clone()),
            },
            "source-reader-token",
        ))
        .await
        .unwrap()
        .into_inner();
    let overlap_ids = || {
        overlap_second
            .comments
            .iter()
            .map(|comment| comment.external_comment_id.as_str())
            .collect::<Vec<_>>()
    };
    assert_eq!(overlap_ids(), vec!["overlap-comment-2"]);
    let overlap_retry = overlap_client
        .get_git_hub_source_document(request(
            v1::GetGitHubSourceDocumentRequest {
                project_id: project_id.to_string(),
                object_id: overlap_object_id.to_string(),
                comment_page_size: 1,
                comment_page_token: Some(overlap_token.clone()),
            },
            "source-reader-token",
        ))
        .await
        .unwrap()
        .into_inner();
    assert_eq!(
        overlap_retry
            .comments
            .iter()
            .map(|comment| comment.external_comment_id.as_str())
            .collect::<Vec<_>>(),
        overlap_ids(),
        "exact retry must return the same filtered page response"
    );
    let overlap_empty_token = overlap_second
        .next_comment_page_token
        .clone()
        .expect("overlap page 2 must continue to page 3");
    let overlap_empty = overlap_client
        .get_git_hub_source_document(request(
            v1::GetGitHubSourceDocumentRequest {
                project_id: project_id.to_string(),
                object_id: overlap_object_id.to_string(),
                comment_page_size: 1,
                comment_page_token: Some(overlap_empty_token.clone()),
            },
            "source-reader-token",
        ))
        .await
        .unwrap()
        .into_inner();
    assert!(overlap_empty.comments.is_empty());
    let overlap_empty_retry = overlap_client
        .get_git_hub_source_document(request(
            v1::GetGitHubSourceDocumentRequest {
                project_id: project_id.to_string(),
                object_id: overlap_object_id.to_string(),
                comment_page_size: 1,
                comment_page_token: Some(overlap_empty_token.clone()),
            },
            "source-reader-token",
        ))
        .await
        .unwrap()
        .into_inner();
    assert!(overlap_empty_retry.comments.is_empty());
    let revision_before_conflict: i64 = sqlx::query_scalar(
        "SELECT projection_revision FROM kshift.github_project_binding WHERE id=$1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    {
        let mut state = source.state.lock().unwrap();
        state.comment_page_chain.as_mut().unwrap()[2].comments =
            vec![overlap_comment("overlap-2 changed", 1)];
    }
    let overlap_conflict = overlap_client
        .get_git_hub_source_document(request(
            v1::GetGitHubSourceDocumentRequest {
                project_id: project_id.to_string(),
                object_id: overlap_object_id.to_string(),
                comment_page_size: 1,
                comment_page_token: Some(overlap_empty_token.clone()),
            },
            "source-reader-token",
        ))
        .await
        .unwrap_err();
    assert_eq!(overlap_conflict.code(), tonic::Code::FailedPrecondition);
    let revision_after_conflict: i64 = sqlx::query_scalar(
        "SELECT projection_revision FROM kshift.github_project_binding WHERE id=$1",
    )
    .bind(binding_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(revision_after_conflict, revision_before_conflict);
    let stored_overlap_body: String = sqlx::query_scalar(
        "SELECT body_markdown FROM kshift.github_source_comment WHERE object_id=$1 AND external_comment_id='overlap-comment-2'",
    )
    .bind(overlap_object_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(stored_overlap_body, "overlap-2");

    {
        let mut state = source.state.lock().unwrap();
        state.comment_page_chain.as_mut().unwrap()[2].comments =
            vec![overlap_comment("overlap-2", 1)];
    }
    sqlx::query(
        "UPDATE kshift.github_source_document SET comments_last_page_ids=NULL WHERE object_id=$1",
    )
    .bind(overlap_object_id)
    .execute(&db.pool)
    .await
    .unwrap();
    let legacy_retry = overlap_client
        .get_git_hub_source_document(request(
            v1::GetGitHubSourceDocumentRequest {
                project_id: project_id.to_string(),
                object_id: overlap_object_id.to_string(),
                comment_page_size: 1,
                comment_page_token: Some(overlap_empty_token),
            },
            "source-reader-token",
        ))
        .await
        .unwrap_err();
    assert_eq!(legacy_retry.code(), tonic::Code::FailedPrecondition);
    assert!(legacy_retry
        .message()
        .contains("lacks a persisted page response"));

    shutdown.cancel();
    server.await.unwrap().unwrap();
    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn older_source_reader_observation_cannot_resurrect_a_newer_tombstone() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = uuid::Uuid::new_v4();
    db.seed_user(admin_id, "Source ordering administrator", true)
        .await;
    let (project_id, _connection_id, binding_id) = setup_binding(&db, admin_id).await;
    let object_id = uuid::Uuid::new_v4();
    sqlx::query(
        r#"
        INSERT INTO kshift.github_external_object (
            id,binding_id,kind,external_object_id,source_version,payload_digest,
            title,workflow_state,author_login,source_url,last_synced_at,freshness,
            metadata,is_truncated,visibility,created_at,updated_at
        )
        VALUES ($1,$2,'issue','348','issue-348-v1',decode(repeat('00',32),'hex'),
                'Ordering issue','open','octocat','https://github.com/wyz541/Kshift/issues/348',
                now(),'fresh',$3,false,'visible',now(),now())
        "#,
    )
    .bind(object_id)
    .bind(binding_id)
    .bind(serde_json::json!({"number": 348, "comments": 1}))
    .execute(&db.pool)
    .await
    .unwrap();
    let object = repository::load_object(&db.pool, project_id, object_id)
        .await
        .unwrap();
    let comment = GitHubSourceCommentData {
        external_comment_id: "comment-348".to_owned(),
        parent_external_comment_id: None,
        author_login: Some("octocat".to_owned()),
        body_markdown: "keep this comment until the newer snapshot".to_owned(),
        is_truncated: false,
        source_created_at: Some(Utc.timestamp_opt(1, 0).unwrap()),
        source_updated_at: Some(Utc.timestamp_opt(2, 0).unwrap()),
        provider_position: 0,
        source_url: Some("https://github.com/wyz541/Kshift/issues/348#issuecomment-1".to_owned()),
    };

    let seed_token = repository::begin_source_document_read(&db.pool, object_id)
        .await
        .unwrap();
    assert!(repository::store_source_document(
        &db.pool,
        project_id,
        &object,
        "issue body",
        false,
        false,
        true,
        uuid::Uuid::new_v4(),
        &object.source_version,
        100,
        Some(1),
        None,
        None,
        &["comment-348".to_owned()],
        seed_token,
        std::slice::from_ref(&comment),
        7,
    )
    .await
    .unwrap());

    let older_token = repository::begin_source_document_read(&db.pool, object_id)
        .await
        .unwrap();
    let newer_token = repository::begin_source_document_read(&db.pool, object_id)
        .await
        .unwrap();
    assert!(repository::store_source_document(
        &db.pool,
        project_id,
        &object,
        "issue body",
        false,
        false,
        true,
        uuid::Uuid::new_v4(),
        &object.source_version,
        100,
        Some(0),
        None,
        None,
        &[],
        newer_token,
        &[],
        7,
    )
    .await
    .unwrap());

    assert!(!repository::store_source_document(
        &db.pool,
        project_id,
        &object,
        "issue body",
        false,
        false,
        true,
        uuid::Uuid::new_v4(),
        &object.source_version,
        100,
        Some(1),
        None,
        None,
        &["comment-348".to_owned()],
        older_token,
        std::slice::from_ref(&comment),
        7,
    )
    .await
    .unwrap());

    let active_deleted: Option<chrono::DateTime<Utc>> = sqlx::query_scalar(
        "SELECT deleted_at FROM kshift.github_source_comment WHERE object_id=$1 AND external_comment_id='comment-348'",
    )
    .bind(object_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert!(active_deleted.is_some());
    let freshness: String =
        sqlx::query_scalar("SELECT freshness FROM kshift.github_external_object WHERE id=$1")
            .bind(object_id)
            .fetch_one(&db.pool)
            .await
            .unwrap();
    assert_eq!(freshness, "fresh");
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

#[test]
fn permission_reason_is_stable_for_denied_result() {
    let decision = domain::integration::GitHubPermissionDecision::denied(
        GitHubPermissionReason::GithubRepoDenied,
        Utc::now(),
    );
    assert!(!decision.allowed);
    assert_eq!(decision.effective_access, GitHubEffectiveAccess::None);
}
