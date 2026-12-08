use std::{sync::Arc, time::Duration};

use anyhow::{bail, Context};
use base64::{engine::general_purpose::URL_SAFE_NO_PAD, Engine as _};
use chrono::{DateTime, Utc};
use domain::integration::{GitHubEffectiveAccess, GitHubObjectKind, GitHubSyncErrorClass};
use reqwest::{header::HeaderValue, Client, Method, Response, StatusCode};
use rsa::{
    pkcs1::DecodeRsaPrivateKey,
    pkcs1v15::SigningKey,
    pkcs8::DecodePrivateKey,
    signature::{RandomizedSigner, SignatureEncoding},
    RsaPrivateKey,
};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::Sha256;
use tokio::sync::Semaphore;
use zeroize::Zeroizing;

use super::{
    model::{
        GitHubCredentials, GitHubFetchError, GitHubFetchRequest, GitHubFetchResponse,
        GitHubObjectData, GitHubObjectPage, GitHubPermissionProbe, GitHubPullRequestDetail,
        GitHubRelationData, GitHubRemoteConfig, GitHubRepositoryData, GitHubRepositoryPage,
        GitHubSource, GitHubSourceCommentData, GitHubSourceDocumentData,
    },
    secret::SecretValue,
};

const GITHUB_API_VERSION: &str = "2022-11-28";
const MAX_ERROR_BODY_CHARS: usize = 256;
const MAX_ISSUE_BODY_BYTES: usize = 512 * 1024;
const MAX_COMMENT_BODY_BYTES: usize = 128 * 1024;
const MAX_COMMIT_FILES: usize = 300;

/// Concrete GitHub HTTP source used by the outbound synchronization worker.
#[derive(Clone)]
pub struct ReqwestGitHubSource {
    pub(super) client: Client,
    pub(super) request_slots: Arc<Semaphore>,
}

impl std::fmt::Debug for ReqwestGitHubSource {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter
            .debug_struct("ReqwestGitHubSource")
            .field("available_permits", &self.request_slots.available_permits())
            .finish()
    }
}

impl ReqwestGitHubSource {
    /// Build the HTTP source with bounded concurrency and explicit timeout.
    pub fn new(
        request_timeout: Duration,
        max_concurrent_requests: usize,
        user_agent: &str,
    ) -> anyhow::Result<Self> {
        let _ = rustls::crypto::ring::default_provider().install_default();
        let mut headers = reqwest::header::HeaderMap::new();
        headers.insert(
            reqwest::header::USER_AGENT,
            HeaderValue::from_str(user_agent).context("invalid GitHub user agent")?,
        );
        headers.insert(
            reqwest::header::ACCEPT,
            HeaderValue::from_static("application/vnd.github+json"),
        );
        let client = Client::builder()
            .default_headers(headers)
            .timeout(request_timeout)
            .build()
            .context("failed to build GitHub HTTP client")?;
        Ok(Self {
            client,
            request_slots: Arc::new(Semaphore::new(max_concurrent_requests.clamp(1, 4))),
        })
    }

    async fn execute(
        &self,
        method: Method,
        url: String,
        token: &str,
        body: Option<Value>,
    ) -> Result<(Value, Option<String>), GitHubFetchError> {
        let _permit = self
            .request_slots
            .acquire()
            .await
            .map_err(|_| GitHubFetchError {
                class: GitHubSyncErrorClass::Transient,
                status: None,
                retry_after_seconds: None,
                rate_limit_reset_at: None,
                rate_limit_remaining: None,
                request_id: None,
                message: "GitHub request semaphore closed".to_owned(),
            })?;

        let mut request = self
            .client
            .request(method, &url)
            .header(reqwest::header::AUTHORIZATION, format!("Bearer {token}"))
            .header("X-GitHub-Api-Version", GITHUB_API_VERSION);
        if let Some(body) = body {
            request = request.json(&body);
        }
        let response = request
            .send()
            .await
            .map_err(|error| classify_reqwest_error(error, Some(token)))?;
        let request_id = response
            .headers()
            .get("x-github-request-id")
            .and_then(|value| value.to_str().ok())
            .map(str::to_owned);
        if !response.status().is_success() {
            return Err(classify_http_error(response, token).await);
        }
        let next = response
            .headers()
            .get(reqwest::header::LINK)
            .and_then(|value| value.to_str().ok())
            .and_then(parse_next_page);
        let bytes = response
            .bytes()
            .await
            .map_err(|error| classify_reqwest_error(error, Some(token)))?;
        let value = serde_json::from_slice(&bytes).map_err(|_| GitHubFetchError {
            class: GitHubSyncErrorClass::InvalidResponse,
            status: None,
            retry_after_seconds: None,
            rate_limit_reset_at: None,
            rate_limit_remaining: None,
            request_id,
            message: "GitHub returned invalid JSON".to_owned(),
        })?;
        Ok((value, next))
    }

    async fn fetch_repository(
        &self,
        config: &GitHubRemoteConfig,
        token: &str,
        full_name: &str,
    ) -> Result<GitHubRepositoryData, GitHubFetchError> {
        let url = format!(
            "{}/repos/{full_name}",
            config.rest_base.trim_end_matches('/')
        );
        let (value, _) = self.execute(Method::GET, url, token, None).await?;
        repository_from_json(&value)
    }

    async fn fetch_issues(
        &self,
        config: &GitHubRemoteConfig,
        token: &str,
        full_name: &str,
        cursor: Option<&str>,
        since: Option<DateTime<Utc>>,
        limit: u32,
    ) -> Result<GitHubObjectPage, GitHubFetchError> {
        let page = cursor
            .and_then(|value| value.parse::<u32>().ok())
            .unwrap_or(1);
        let mut url = format!(
            "{}/repos/{full_name}/issues?state=all&per_page={limit}&page={page}",
            config.rest_base.trim_end_matches('/')
        );
        if let Some(since) = since {
            url.push_str("&since=");
            url.push_str(&since.to_rfc3339());
        }
        let (value, next) = self.execute(Method::GET, url, token, None).await?;
        let items = value.as_array().ok_or_else(|| invalid_array("issues"))?;
        let mut objects = Vec::new();
        for item in items {
            if item.get("pull_request").is_some() {
                continue;
            }
            objects.push(issue_from_json(item)?);
        }
        let next_cursor = next.or_else(|| next_page_cursor(page, items.len(), limit));
        Ok(GitHubObjectPage {
            objects,
            exhausted: next_cursor.is_none(),
            next_cursor,
            ..GitHubObjectPage::default()
        })
    }

    async fn fetch_pull_requests(
        &self,
        config: &GitHubRemoteConfig,
        token: &str,
        full_name: &str,
        cursor: Option<&str>,
        limit: u32,
    ) -> Result<GitHubObjectPage, GitHubFetchError> {
        let page = cursor
            .and_then(|value| value.parse::<u32>().ok())
            .unwrap_or(1);
        let url = format!(
            "{}/repos/{full_name}/pulls?state=all&sort=updated&direction=desc&per_page={limit}&page={page}",
            config.rest_base.trim_end_matches('/')
        );
        let (value, next) = self.execute(Method::GET, url, token, None).await?;
        let items = value
            .as_array()
            .ok_or_else(|| invalid_array("pull requests"))?;
        let objects = items
            .iter()
            .map(pull_request_from_json)
            .collect::<Result<Vec<_>, _>>()?;
        let next_cursor = next.or_else(|| next_page_cursor(page, objects.len(), limit));
        Ok(GitHubObjectPage {
            exhausted: next_cursor.is_none(),
            next_cursor,
            objects,
            ..GitHubObjectPage::default()
        })
    }

    async fn graphql(
        &self,
        config: &GitHubRemoteConfig,
        token: &str,
        _full_name: &str,
        query: &str,
        variables: Value,
    ) -> Result<(Value, Option<String>), GitHubFetchError> {
        let body = json!({ "query": query, "variables": variables });
        let result = self
            .execute(Method::POST, config.graphql_url.clone(), token, Some(body))
            .await?;
        if let Some(errors) = result
            .0
            .get("errors")
            .and_then(Value::as_array)
            .filter(|errors| !errors.is_empty())
        {
            let kinds: Vec<_> = errors
                .iter()
                .filter_map(|error| error.get("type").and_then(Value::as_str))
                .collect();
            let mut error = invalid_response("GitHub GraphQL response contains errors");
            error.class = if kinds
                .iter()
                .any(|kind| matches!(*kind, "FORBIDDEN" | "UNAUTHORIZED"))
            {
                GitHubSyncErrorClass::Forbidden
            } else if kinds.contains(&"RATE_LIMITED") {
                GitHubSyncErrorClass::RateLimited
            } else if kinds.contains(&"NOT_FOUND") {
                GitHubSyncErrorClass::NotFound
            } else {
                GitHubSyncErrorClass::InvalidResponse
            };
            return Err(error);
        }
        Ok(result)
    }
}

#[async_trait::async_trait]
impl GitHubSource for ReqwestGitHubSource {
    async fn fetch(
        &self,
        config: &GitHubRemoteConfig,
        credentials: &GitHubCredentials,
        request: GitHubFetchRequest,
    ) -> Result<GitHubFetchResponse, GitHubFetchError> {
        let installation_token = credentials.installation_token.as_str();
        match request {
            GitHubFetchRequest::InstallationRepositories { cursor, limit } => self
                .fetch_installation_repositories(
                    config,
                    installation_token,
                    cursor.as_deref(),
                    limit,
                )
                .await
                .map(GitHubFetchResponse::Repositories),
            GitHubFetchRequest::Repository { full_name } => self
                .fetch_repository(config, installation_token, &full_name)
                .await
                .map(GitHubFetchResponse::Repository),
            GitHubFetchRequest::Issues {
                full_name,
                cursor,
                since,
                limit,
            } => self
                .fetch_issues(
                    config,
                    installation_token,
                    &full_name,
                    cursor.as_deref(),
                    since,
                    limit,
                )
                .await
                .map(GitHubFetchResponse::Objects),
            GitHubFetchRequest::Discussions {
                full_name,
                cursor,
                limit,
            } => self
                .fetch_discussions_with_repo(
                    config,
                    installation_token,
                    &full_name,
                    cursor.as_deref(),
                    limit,
                )
                .await
                .map(GitHubFetchResponse::Objects),
            GitHubFetchRequest::PullRequests {
                full_name,
                cursor,
                limit,
            } => self
                .fetch_pull_requests(
                    config,
                    installation_token,
                    &full_name,
                    cursor.as_deref(),
                    limit,
                )
                .await
                .map(GitHubFetchResponse::Objects),
            GitHubFetchRequest::PullRequestDetails {
                full_name,
                numbers,
                limit,
            } => self
                .fetch_pull_request_details(config, installation_token, &full_name, &numbers, limit)
                .await
                .map(GitHubFetchResponse::PullRequestDetails),
            GitHubFetchRequest::PullRequestReviews {
                full_name,
                number,
                cursor,
                limit,
            } => self
                .fetch_reviews(
                    config,
                    installation_token,
                    &full_name,
                    number,
                    cursor.as_deref(),
                    limit,
                )
                .await
                .map(GitHubFetchResponse::Objects),
            GitHubFetchRequest::CheckRuns {
                full_name,
                git_ref,
                cursor,
                limit,
            } => self
                .fetch_checks(
                    config,
                    installation_token,
                    &full_name,
                    &git_ref,
                    cursor.as_deref(),
                    limit,
                )
                .await
                .map(GitHubFetchResponse::Objects),
            GitHubFetchRequest::Commits {
                full_name,
                branch,
                since,
                cursor,
                limit,
            } => self
                .fetch_commits(
                    config,
                    installation_token,
                    &full_name,
                    &branch,
                    since,
                    cursor.as_deref(),
                    limit,
                )
                .await
                .map(GitHubFetchResponse::Objects),
            GitHubFetchRequest::SubIssues {
                full_name,
                issue_number,
                cursor,
                limit,
            } => self
                .fetch_issue_relations(
                    config,
                    installation_token,
                    &full_name,
                    issue_number,
                    "sub_issues",
                    "parent_of",
                    cursor.as_deref(),
                    limit,
                )
                .await
                .map(GitHubFetchResponse::Objects),
            GitHubFetchRequest::BlockedBy {
                full_name,
                issue_number,
                cursor,
                limit,
            } => self
                .fetch_issue_relations(
                    config,
                    installation_token,
                    &full_name,
                    issue_number,
                    "dependencies/blocked_by",
                    "blocked_by",
                    cursor.as_deref(),
                    limit,
                )
                .await
                .map(GitHubFetchResponse::Objects),
            GitHubFetchRequest::SourceDocument {
                full_name,
                kind,
                external_object_id,
                object_number,
                cursor,
                limit,
            } => self
                .fetch_source_document(
                    config,
                    installation_token,
                    &full_name,
                    kind,
                    &external_object_id,
                    object_number,
                    cursor.as_deref(),
                    limit,
                )
                .await
                .map(GitHubFetchResponse::SourceDocument),
            GitHubFetchRequest::RepositoryPermission {
                full_name,
                expected_repository_id,
                github_user_id,
                github_login,
            } => {
                let user_token = credentials
                    .user_token
                    .as_ref()
                    .ok_or_else(|| permission_error("user authorization is missing"))?;
                self.verify_repository_permission(
                    config,
                    user_token.as_str(),
                    &full_name,
                    expected_repository_id,
                    github_user_id,
                    &github_login,
                )
                .await
                .map(GitHubFetchResponse::Permission)
            }
        }
    }
}

impl ReqwestGitHubSource {
    async fn fetch_installation_repositories(
        &self,
        config: &GitHubRemoteConfig,
        token: &str,
        cursor: Option<&str>,
        limit: u32,
    ) -> Result<GitHubRepositoryPage, GitHubFetchError> {
        let page = page_number(cursor);
        let url = format!(
            "{}/installation/repositories?per_page={limit}&page={page}",
            config.rest_base.trim_end_matches('/')
        );
        let (value, next) = self.execute(Method::GET, url, token, None).await?;
        let items = value
            .get("repositories")
            .and_then(Value::as_array)
            .ok_or_else(|| invalid_array("installation repositories"))?;
        let repositories = items
            .iter()
            .map(repository_from_json)
            .collect::<Result<Vec<_>, _>>()?;
        Ok(GitHubRepositoryPage {
            next_cursor: next.or_else(|| next_page_cursor(page, repositories.len(), limit)),
            exhausted: repositories.len() < limit as usize,
            repositories,
        })
    }

    async fn fetch_discussions_with_repo(
        &self,
        config: &GitHubRemoteConfig,
        token: &str,
        full_name: &str,
        cursor: Option<&str>,
        limit: u32,
    ) -> Result<GitHubObjectPage, GitHubFetchError> {
        let (owner, name) = split_full_name(full_name)?;
        let query = r#"
          query($owner:String!,$name:String!,$first:Int!,$after:String){
            repository(owner:$owner,name:$name){
              discussions(first:$first,after:$after,orderBy:{field:UPDATED_AT,direction:DESC}){
                nodes{id number title body url closed closedAt isAnswered answerChosenAt answer{url} updatedAt createdAt category{name} author{login}}
                pageInfo{hasNextPage endCursor}
              }
            }
          }
        "#;
        let (value, _) = self
            .graphql(
                config,
                token,
                full_name,
                query,
                json!({"owner": owner, "name": name, "first": limit, "after": cursor}),
            )
            .await?;
        let connection = value
            .pointer("/data/repository/discussions")
            .ok_or_else(|| invalid_response("discussion connection missing"))?;
        let nodes = connection
            .get("nodes")
            .and_then(Value::as_array)
            .ok_or_else(|| invalid_response("discussion nodes missing"))?;
        let objects = nodes
            .iter()
            .map(discussion_from_json)
            .collect::<Result<Vec<_>, _>>()?;
        let (has_next, next_cursor) = graphql_page_info(connection)?;
        Ok(GitHubObjectPage {
            objects,
            next_cursor,
            exhausted: !has_next,
            ..GitHubObjectPage::default()
        })
    }

    async fn fetch_pull_request_details(
        &self,
        config: &GitHubRemoteConfig,
        token: &str,
        full_name: &str,
        numbers: &[u64],
        limit: u32,
    ) -> Result<Vec<GitHubPullRequestDetail>, GitHubFetchError> {
        if numbers.is_empty() {
            return Ok(Vec::new());
        }
        if numbers.len() > 25 {
            return Err(invalid_response("PR detail batch exceeds 25 items"));
        }
        let (owner, name) = split_full_name(full_name)?;
        let aliases = numbers
            .iter()
            .enumerate()
            .map(|(index, number)| {
                format!(
                    r#"
                    p{index}: pullRequest(number:{number}) {{
                      number
                      reviews(first:$reviewLimit) {{
                        nodes {{ databaseId id body state url submittedAt author {{ login }} commit {{ oid }} }}
                        pageInfo {{ hasNextPage }}
                      }}
                      commits(last:1) {{
                        nodes {{
                          commit {{
                            oid
                            statusCheckRollup {{
                              contexts(first:$checkLimit) {{
                                nodes {{
                                  __typename
                                  ... on CheckRun {{
                                    databaseId id name status conclusion detailsUrl url startedAt completedAt
                                  }}
                                }}
                                pageInfo {{ hasNextPage }}
                              }}
                            }}
                          }}
                        }}
                      }}
                    }}"#
                )
            })
            .collect::<Vec<_>>()
            .join("\n");
        let query = format!(
            "query($owner:String!,$name:String!,$reviewLimit:Int!,$checkLimit:Int!){{ repository(owner:$owner,name:$name){{{aliases}}} rateLimit {{ cost remaining resetAt }} }}"
        );
        let (value, _) = self
            .graphql(
                config,
                token,
                full_name,
                &query,
                json!({
                    "owner": owner,
                    "name": name,
                    "reviewLimit": limit.min(100),
                    "checkLimit": limit.min(100),
                }),
            )
            .await?;
        tracing::info!(
            pull_requests = numbers.len(),
            cost = value
                .pointer("/data/rateLimit/cost")
                .and_then(|value| value.as_u64()),
            remaining = value
                .pointer("/data/rateLimit/remaining")
                .and_then(|value| value.as_u64()),
            "GitHub PR detail batch fetched"
        );
        let mut details = Vec::with_capacity(numbers.len());
        for (index, expected_number) in numbers.iter().enumerate() {
            let node = value
                .pointer(&format!("/data/repository/p{index}"))
                .ok_or_else(|| invalid_response("PR detail batch omitted a pull request"))?;
            let number = required_u64(node, "number")?;
            if number != *expected_number {
                return Err(invalid_response("PR detail batch identity changed"));
            }
            let reviews = node
                .get("reviews")
                .ok_or_else(|| invalid_response("PR reviews missing"))?;
            let review_nodes = reviews
                .get("nodes")
                .and_then(Value::as_array)
                .ok_or_else(|| invalid_response("PR review nodes missing"))?;
            let mut objects = Vec::with_capacity(review_nodes.len());
            for review in review_nodes {
                let normalized = json!({
                    "id": review.get("databaseId"),
                    "html_url": review.get("url"),
                    "state": review.get("state"),
                    "submitted_at": review.get("submittedAt"),
                    "user": {"login": review.pointer("/author/login")},
                    "commit_id": review.pointer("/commit/oid"),
                });
                objects.push(review_from_json(number, &normalized)?);
            }
            let mut reviews_complete = !reviews
                .pointer("/pageInfo/hasNextPage")
                .and_then(Value::as_bool)
                .unwrap_or(false);
            let latest_commit = node
                .pointer("/commits/nodes/0/commit")
                .ok_or_else(|| invalid_response("PR commits missing"))?;
            let commit_oid = required_str(latest_commit, "oid")?;
            let mut check_run_ids = Vec::new();
            let mut checks_complete = match latest_commit.pointer("/statusCheckRollup/contexts") {
                None | Some(Value::Null) => true,
                Some(contexts) => {
                    let context_nodes = contexts
                        .get("nodes")
                        .and_then(Value::as_array)
                        .ok_or_else(|| invalid_response("PR status contexts missing"))?;
                    let mut needs_rest_fallback = false;
                    for check in context_nodes {
                        if check.get("__typename").and_then(Value::as_str) != Some("CheckRun") {
                            continue;
                        }
                        let Some(id) = check.get("databaseId").and_then(|value| {
                            value.as_i64().or_else(|| {
                                value.as_u64().and_then(|number| i64::try_from(number).ok())
                            })
                        }) else {
                            needs_rest_fallback = true;
                            break;
                        };
                        let Some(url) = check
                            .get("detailsUrl")
                            .and_then(Value::as_str)
                            .or_else(|| check.get("url").and_then(Value::as_str))
                        else {
                            needs_rest_fallback = true;
                            break;
                        };
                        let normalized = json!({
                            "id": id,
                            "name": check.get("name"),
                            "status": check.get("status"),
                            "conclusion": check.get("conclusion"),
                            "html_url": url,
                            "started_at": check.get("startedAt"),
                            "completed_at": check.get("completedAt"),
                        });
                        let object = check_run_from_json(commit_oid, &normalized)?;
                        check_run_ids.push(object.external_object_id.clone());
                        objects.push(object);
                    }
                    !needs_rest_fallback
                        && !contexts
                            .pointer("/pageInfo/hasNextPage")
                            .and_then(Value::as_bool)
                            .unwrap_or(false)
                }
            };
            if !reviews_complete {
                let (complete_reviews, complete) = self
                    .fetch_all_pull_request_reviews(config, token, full_name, number, limit)
                    .await?;
                objects.retain(|object| object.kind != GitHubObjectKind::Review);
                objects.extend(complete_reviews);
                reviews_complete = complete;
            }
            if !checks_complete {
                let (complete_checks, complete) = self
                    .fetch_all_check_runs(config, token, full_name, commit_oid, limit)
                    .await?;
                objects.retain(|object| object.kind != GitHubObjectKind::CheckRun);
                check_run_ids = complete_checks
                    .iter()
                    .map(|object| object.external_object_id.clone())
                    .collect();
                objects.extend(complete_checks);
                checks_complete = complete;
            }
            details.push(GitHubPullRequestDetail {
                number,
                reviews_complete,
                checks_complete,
                check_run_ids,
                objects,
            });
        }
        Ok(details)
    }

    async fn fetch_reviews(
        &self,
        config: &GitHubRemoteConfig,
        token: &str,
        full_name: &str,
        number: u64,
        cursor: Option<&str>,
        limit: u32,
    ) -> Result<GitHubObjectPage, GitHubFetchError> {
        let page = page_number(cursor);
        let url = format!(
            "{}/repos/{full_name}/pulls/{number}/reviews?per_page={limit}&page={page}",
            config.rest_base.trim_end_matches('/')
        );
        let (value, next) = self.execute(Method::GET, url, token, None).await?;
        let items = value.as_array().ok_or_else(|| invalid_array("reviews"))?;
        let objects = items
            .iter()
            .map(|item| review_from_json(number, item))
            .collect::<Result<Vec<_>, _>>()?;
        let next_cursor = next.or_else(|| next_page_cursor(page, objects.len(), limit));
        Ok(GitHubObjectPage {
            exhausted: next_cursor.is_none(),
            next_cursor,
            objects,
            ..GitHubObjectPage::default()
        })
    }

    async fn fetch_all_pull_request_reviews(
        &self,
        config: &GitHubRemoteConfig,
        token: &str,
        full_name: &str,
        number: u64,
        limit: u32,
    ) -> Result<(Vec<GitHubObjectData>, bool), GitHubFetchError> {
        let mut objects = Vec::new();
        let mut cursor = None;
        for _ in 0..100 {
            let page = self
                .fetch_reviews(config, token, full_name, number, cursor.as_deref(), limit)
                .await?;
            objects.extend(page.objects);
            if page.next_cursor.is_none() {
                return Ok((objects, page.exhausted));
            }
            cursor = page.next_cursor;
        }
        Ok((objects, false))
    }

    async fn fetch_checks(
        &self,
        config: &GitHubRemoteConfig,
        token: &str,
        full_name: &str,
        git_ref: &str,
        cursor: Option<&str>,
        limit: u32,
    ) -> Result<GitHubObjectPage, GitHubFetchError> {
        let page = page_number(cursor);
        let url = format!(
            "{}/repos/{full_name}/commits/{git_ref}/check-runs?filter=all&per_page={limit}&page={page}",
            config.rest_base.trim_end_matches('/')
        );
        let (value, next) = self.execute(Method::GET, url, token, None).await?;
        let items = value
            .get("check_runs")
            .and_then(Value::as_array)
            .ok_or_else(|| invalid_array("check runs"))?;
        let objects = items
            .iter()
            .map(|item| check_run_from_json(git_ref, item))
            .collect::<Result<Vec<_>, _>>()?;
        let next_cursor = next.or_else(|| next_page_cursor(page, objects.len(), limit));
        Ok(GitHubObjectPage {
            exhausted: next_cursor.is_none(),
            next_cursor,
            objects,
            ..GitHubObjectPage::default()
        })
    }

    async fn fetch_all_check_runs(
        &self,
        config: &GitHubRemoteConfig,
        token: &str,
        full_name: &str,
        git_ref: &str,
        limit: u32,
    ) -> Result<(Vec<GitHubObjectData>, bool), GitHubFetchError> {
        let mut objects = Vec::new();
        let mut cursor = None;
        for _ in 0..100 {
            let page = self
                .fetch_checks(config, token, full_name, git_ref, cursor.as_deref(), limit)
                .await?;
            objects.extend(page.objects);
            if page.next_cursor.is_none() {
                return Ok((objects, page.exhausted));
            }
            cursor = page.next_cursor;
        }
        Ok((objects, false))
    }

    #[allow(clippy::too_many_arguments)]
    async fn fetch_commits(
        &self,
        config: &GitHubRemoteConfig,
        token: &str,
        full_name: &str,
        branch: &str,
        since: Option<DateTime<Utc>>,
        cursor: Option<&str>,
        limit: u32,
    ) -> Result<GitHubObjectPage, GitHubFetchError> {
        let page = page_number(cursor);
        let mut url = format!(
            "{}/repos/{full_name}/commits?sha={branch}&per_page={limit}&page={page}",
            config.rest_base.trim_end_matches('/')
        );
        if let Some(since) = since {
            url.push_str("&since=");
            url.push_str(&since.to_rfc3339());
        }
        let (value, next) = self.execute(Method::GET, url, token, None).await?;
        let items = value.as_array().ok_or_else(|| invalid_array("commits"))?;
        let objects = items
            .iter()
            .map(|item| commit_from_json(item, None))
            .collect::<Result<Vec<_>, _>>()?;
        let next_cursor = next.or_else(|| next_page_cursor(page, objects.len(), limit));
        Ok(GitHubObjectPage {
            exhausted: next_cursor.is_none(),
            next_cursor,
            objects,
            ..GitHubObjectPage::default()
        })
    }

    #[allow(clippy::too_many_arguments)]
    async fn fetch_issue_relations(
        &self,
        config: &GitHubRemoteConfig,
        token: &str,
        full_name: &str,
        issue_number: u64,
        endpoint: &str,
        relation_kind: &str,
        cursor: Option<&str>,
        limit: u32,
    ) -> Result<GitHubObjectPage, GitHubFetchError> {
        let page = page_number(cursor);
        let repo_url = format!(
            "{}/repos/{full_name}",
            config.rest_base.trim_end_matches('/')
        );
        let (value, next) = self
            .execute(
                Method::GET,
                format!("{repo_url}/issues/{issue_number}/{endpoint}?per_page={limit}&page={page}"),
                token,
                None,
            )
            .await?;
        let items = value
            .as_array()
            .ok_or_else(|| invalid_array("issue relations"))?;
        let mut relations = Vec::new();
        let mut relations_truncated = false;
        for item in items {
            // Issue numbers are only unique within a repository. Do not expose content
            // or guess an identity for an issue outside this authorized binding.
            if !item
                .get("repository_url")
                .and_then(Value::as_str)
                .is_some_and(|url| url.eq_ignore_ascii_case(&repo_url))
                || item.get("pull_request").is_some()
            {
                relations_truncated = true;
                continue;
            }
            relations.push(GitHubRelationData {
                source_external_object_id: issue_number.to_string(),
                target_external_object_id: required_u64(item, "number")?.to_string(),
                relation_kind: relation_kind.to_owned(),
            });
        }
        let next_cursor = next.or_else(|| next_page_cursor(page, items.len(), limit));
        Ok(GitHubObjectPage {
            exhausted: next_cursor.is_none(),
            next_cursor,
            relations,
            relations_truncated,
            ..GitHubObjectPage::default()
        })
    }

    #[allow(clippy::too_many_arguments)]
    async fn fetch_source_document(
        &self,
        config: &GitHubRemoteConfig,
        token: &str,
        full_name: &str,
        kind: GitHubObjectKind,
        external_object_id: &str,
        object_number: Option<u64>,
        cursor: Option<&str>,
        limit: u32,
    ) -> Result<GitHubSourceDocumentData, GitHubFetchError> {
        match kind {
            GitHubObjectKind::Issue | GitHubObjectKind::PullRequest => {
                let number = object_number
                    .ok_or_else(|| invalid_response("issue or PR number is required"))?;
                let resource = if kind == GitHubObjectKind::PullRequest {
                    "pulls"
                } else {
                    "issues"
                };
                let issue_url = format!(
                    "{}/repos/{full_name}/{resource}/{number}",
                    config.rest_base.trim_end_matches('/')
                );
                let (object, _) = self.execute(Method::GET, issue_url, token, None).await?;
                let page = match cursor {
                    None => 1,
                    Some(value) => value
                        .parse::<u32>()
                        .ok()
                        .filter(|page| *page > 0)
                        .ok_or_else(|| invalid_response("invalid source comment page token"))?,
                };
                let comments_url = format!(
                    "{}/repos/{full_name}/issues/{number}/comments?per_page={limit}&page={page}",
                    config.rest_base.trim_end_matches('/')
                );
                let (comments, next) = self.execute(Method::GET, comments_url, token, None).await?;
                let object = if kind == GitHubObjectKind::PullRequest {
                    pull_request_from_json(&object)?
                } else {
                    issue_from_json(&object)?
                };
                Ok(source_document_from_issue(
                    object,
                    &comments,
                    next.or_else(|| {
                        next_page_cursor(page, comments.as_array().map_or(0, Vec::len), limit)
                    }),
                    i64::from(page - 1) * i64::from(limit),
                )?)
            }
            GitHubObjectKind::Discussion => {
                self.fetch_discussion_document(
                    config,
                    token,
                    full_name,
                    external_object_id,
                    cursor,
                    limit,
                )
                .await
            }
            GitHubObjectKind::Commit => {
                if cursor.is_some() {
                    return Err(invalid_response(
                        "commit source documents do not support comment pagination",
                    ));
                }
                let url = format!(
                    "{}/repos/{full_name}/commits/{external_object_id}",
                    config.rest_base.trim_end_matches('/')
                );
                let (value, _) = self.execute(Method::GET, url, token, None).await?;
                let object = commit_from_json(&value, Some(&value))?;
                Ok(GitHubSourceDocumentData {
                    body_markdown: commit_source_markdown(&object),
                    body_is_truncated: object.is_truncated,
                    comments_are_truncated: false,
                    comments: Vec::new(),
                    exhausted: true,
                    next_cursor: None,
                    object,
                })
            }
            _ => Err(GitHubFetchError {
                class: GitHubSyncErrorClass::InvalidResponse,
                status: None,
                retry_after_seconds: None,
                rate_limit_reset_at: None,
                rate_limit_remaining: None,
                request_id: None,
                message: "source document is available for Issue, PR, Discussion and Commit only"
                    .to_owned(),
            }),
        }
    }

    async fn fetch_discussion_document(
        &self,
        config: &GitHubRemoteConfig,
        token: &str,
        full_name: &str,
        discussion_id: &str,
        cursor: Option<&str>,
        limit: u32,
    ) -> Result<GitHubSourceDocumentData, GitHubFetchError> {
        let query = r#"
          query($id:ID!,$first:Int!,$after:String){
            node(id:$id){
              ... on Discussion {
                id number title body url closed closedAt isAnswered answerChosenAt answer{url} updatedAt createdAt category{name} author{login} repository{nameWithOwner}
                comments(first:$first,after:$after){
                  nodes{id body url createdAt updatedAt author{login} replies(first:9){nodes{id body url createdAt updatedAt author{login}} pageInfo{hasNextPage}}}
                  pageInfo{hasNextPage endCursor}
                }
              }
            }
          }
        "#;
        let (after, offset) = match cursor {
            None => (None, 0),
            Some(cursor) => {
                let (id, after, offset): (String, String, i64) = serde_json::from_str(cursor)
                    .map_err(|_| invalid_response("invalid Discussion comment page token"))?;
                if id != discussion_id || !(0..=i64::MAX / 2).contains(&offset) {
                    return Err(invalid_response("invalid Discussion comment page scope"));
                }
                (Some(after), offset)
            }
        };
        let (value, _) = self
            .graphql(
                config,
                token,
                full_name,
                query,
                json!({"id": discussion_id, "first": limit.min(10), "after": after}),
            )
            .await?;
        let node = value
            .pointer("/data/node")
            .ok_or_else(|| invalid_response("discussion node missing"))?;
        if !node
            .pointer("/repository/nameWithOwner")
            .and_then(Value::as_str)
            .is_some_and(|name| name.eq_ignore_ascii_case(full_name))
        {
            return Err(invalid_response(
                "discussion repository identity not verified",
            ));
        }
        let object = discussion_from_json(node)?;
        let connection = node
            .get("comments")
            .ok_or_else(|| invalid_response("discussion comments missing"))?;
        let (mut comments, comments_are_truncated) = parse_discussion_comments(connection, offset)?;
        bound_comment_page(&mut comments);
        let (has_next, cursor) = graphql_page_info(connection)?;
        let next_cursor = cursor.map(|cursor| {
            json!([discussion_id, cursor, offset + comments.len() as i64]).to_string()
        });
        let body = node.get("body").and_then(Value::as_str).unwrap_or_default();
        let (body, truncated) = bounded_text(body, MAX_ISSUE_BODY_BYTES);
        Ok(GitHubSourceDocumentData {
            object,
            body_markdown: body,
            body_is_truncated: truncated,
            comments_are_truncated,
            comments,
            next_cursor,
            exhausted: !has_next,
        })
    }

    async fn verify_repository_permission(
        &self,
        config: &GitHubRemoteConfig,
        user_token: &str,
        full_name: &str,
        expected_repository_id: Option<i64>,
        expected_user_id: i64,
        expected_login: &str,
    ) -> Result<GitHubPermissionProbe, GitHubFetchError> {
        let (user, _) = self
            .execute(
                Method::GET,
                format!("{}/user", config.rest_base.trim_end_matches('/')),
                user_token,
                None,
            )
            .await?;
        let actual_user_id = user.get("id").and_then(Value::as_i64);
        let actual_login = user.get("login").and_then(Value::as_str);
        if actual_user_id != Some(expected_user_id) || actual_login != Some(expected_login) {
            return Err(permission_error("user authorization identity mismatch"));
        }
        let (repo, _) = self
            .execute(
                Method::GET,
                format!(
                    "{}/repos/{full_name}",
                    config.rest_base.trim_end_matches('/')
                ),
                user_token,
                None,
            )
            .await?;
        if expected_repository_id
            .is_some_and(|id| repo.get("id").and_then(Value::as_i64) != Some(id))
        {
            return Err(permission_error("repository identity mismatch"));
        }
        let permissions = repo
            .get("permissions")
            .ok_or_else(|| permission_error("repository permissions missing"))?;
        let effective_access = if permissions.get("admin").and_then(Value::as_bool) == Some(true) {
            GitHubEffectiveAccess::Admin
        } else if permissions.get("maintain").and_then(Value::as_bool) == Some(true)
            || permissions.get("push").and_then(Value::as_bool) == Some(true)
        {
            GitHubEffectiveAccess::Write
        } else if permissions.get("triage").and_then(Value::as_bool) == Some(true)
            || permissions.get("pull").and_then(Value::as_bool) == Some(true)
        {
            GitHubEffectiveAccess::Read
        } else {
            GitHubEffectiveAccess::None
        };
        Ok(GitHubPermissionProbe {
            effective_access,
            source_version: repo
                .get("node_id")
                .and_then(Value::as_str)
                .or_else(|| repo.get("updated_at").and_then(Value::as_str))
                .map(str::to_owned),
            github_user_id: expected_user_id,
        })
    }
}

#[derive(Serialize)]
struct AppClaims {
    iat: i64,
    exp: i64,
    iss: i64,
}

#[derive(Deserialize)]
struct InstallationTokenResponse {
    token: String,
    expires_at: String,
}

#[derive(Debug)]
pub struct RefreshedUserToken {
    pub access_token: SecretValue,
    pub access_expires_at: DateTime<Utc>,
    pub refresh_token: Option<SecretValue>,
    pub refresh_expires_at: Option<DateTime<Utc>>,
    pub scope: Option<String>,
}

#[derive(Deserialize)]
struct UserTokenRefreshResponse {
    access_token: Option<String>,
    expires_in: Option<i64>,
    refresh_token: Option<String>,
    refresh_token_expires_in: Option<i64>,
    scope: Option<String>,
    error: Option<String>,
}

/// Refresh an expiring GitHub App user token.
pub async fn refresh_user_access_token(
    web_base: &str,
    client_id: &str,
    client_secret: &str,
    refresh_token: &str,
    request_timeout: Duration,
    user_agent: &str,
) -> anyhow::Result<RefreshedUserToken> {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let client = Client::builder()
        .timeout(request_timeout)
        .build()
        .context("failed to build GitHub OAuth client")?;
    let body = [
        ("client_id", client_id),
        ("client_secret", client_secret),
        ("grant_type", "refresh_token"),
        ("refresh_token", refresh_token),
    ]
    .into_iter()
    .map(|(key, value)| {
        format!(
            "{}={}",
            urlencoding::encode(key),
            urlencoding::encode(value)
        )
    })
    .collect::<Vec<_>>()
    .join("&");
    let response = client
        .post(format!(
            "{}/login/oauth/access_token",
            web_base.trim_end_matches('/')
        ))
        .header(reqwest::header::ACCEPT, "application/json")
        .header(reqwest::header::USER_AGENT, user_agent)
        .header(
            reqwest::header::CONTENT_TYPE,
            "application/x-www-form-urlencoded",
        )
        .body(body)
        .send()
        .await
        .context("GitHub user token refresh request failed")?;
    if !response.status().is_success() {
        bail!(
            "GitHub user token refresh failed with HTTP {}",
            response.status().as_u16()
        );
    }
    let token: UserTokenRefreshResponse = response
        .json()
        .await
        .context("GitHub user token refresh response is invalid")?;
    if let Some(error) = token.error {
        bail!("GitHub user token refresh rejected: {error}");
    }
    let access_token = token
        .access_token
        .filter(|value| !value.is_empty())
        .context("GitHub user token refresh response omitted access_token")?;
    let expires_in = token
        .expires_in
        .filter(|value| *value > 0)
        .context("GitHub user token refresh response omitted expires_in")?;
    let now = Utc::now();
    Ok(RefreshedUserToken {
        access_token: Zeroizing::new(access_token),
        access_expires_at: now + chrono::Duration::seconds(expires_in),
        refresh_token: token.refresh_token.map(Zeroizing::new),
        refresh_expires_at: token
            .refresh_token_expires_in
            .and_then(|seconds| (seconds > 0).then(|| now + chrono::Duration::seconds(seconds))),
        scope: token.scope,
    })
}

/// Exchange a GitHub App JWT for a short-lived installation token.
pub async fn installation_access_token(
    config: &GitHubRemoteConfig,
    private_key_pem: &str,
    request_timeout: Duration,
    user_agent: &str,
) -> Result<SecretValue, GitHubFetchError> {
    let _ = rustls::crypto::ring::default_provider().install_default();
    if !private_key_pem.contains("BEGIN RSA PRIVATE KEY")
        && !private_key_pem.contains("BEGIN PRIVATE KEY")
    {
        return Err(installation_token_error(
            GitHubSyncErrorClass::Unauthorized,
            "GitHub App private key must be PEM encoded",
        ));
    }
    let now = Utc::now().timestamp();
    let claims = AppClaims {
        iat: now - 60,
        exp: now + 540,
        iss: config.app_id,
    };
    let jwt = sign_app_jwt(&claims, private_key_pem).map_err(|error| {
        installation_token_error(
            GitHubSyncErrorClass::Unauthorized,
            format!("GitHub App private key is invalid: {error}"),
        )
    })?;
    let client = Client::builder()
        .timeout(request_timeout)
        .build()
        .map_err(|error| classify_reqwest_error(error, Some(jwt.as_str())))?;
    let response = client
        .post(format!(
            "{}/app/installations/{}/access_tokens",
            config.rest_base.trim_end_matches('/'),
            config.installation_id
        ))
        .header(reqwest::header::AUTHORIZATION, format!("Bearer {jwt}"))
        .header(reqwest::header::ACCEPT, "application/vnd.github+json")
        .header(reqwest::header::USER_AGENT, user_agent)
        .header("X-GitHub-Api-Version", GITHUB_API_VERSION)
        .send()
        .await
        .map_err(|error| classify_reqwest_error(error, Some(jwt.as_str())))?;
    if !response.status().is_success() {
        let mut error = classify_http_error(response, jwt.as_str()).await;
        if matches!(error.status, Some(404 | 410)) {
            error.class = GitHubSyncErrorClass::Unauthorized;
        }
        return Err(error);
    }
    let token: InstallationTokenResponse = response
        .json()
        .await
        .map_err(|error| classify_reqwest_error(error, Some(jwt.as_str())))?;
    chrono::DateTime::parse_from_rfc3339(&token.expires_at).map_err(|error| {
        installation_token_error(
            GitHubSyncErrorClass::InvalidResponse,
            format!("GitHub installation token expiry is invalid: {error}"),
        )
    })?;
    if token.token.is_empty() {
        return Err(installation_token_error(
            GitHubSyncErrorClass::InvalidResponse,
            "GitHub installation token is empty",
        ));
    }
    Ok(Zeroizing::new(token.token))
}

fn installation_token_error(
    class: GitHubSyncErrorClass,
    message: impl Into<String>,
) -> GitHubFetchError {
    GitHubFetchError {
        class,
        status: None,
        retry_after_seconds: None,
        rate_limit_reset_at: None,
        rate_limit_remaining: None,
        request_id: None,
        message: sanitize_error(&message.into(), None),
    }
}

fn sign_app_jwt(claims: &AppClaims, private_key_pem: &str) -> anyhow::Result<String> {
    let private_key = if private_key_pem.contains("BEGIN RSA PRIVATE KEY") {
        RsaPrivateKey::from_pkcs1_pem(private_key_pem)
            .context("invalid GitHub App PKCS#1 private key")?
    } else {
        RsaPrivateKey::from_pkcs8_pem(private_key_pem)
            .context("invalid GitHub App PKCS#8 private key")?
    };
    let signing_key = SigningKey::<Sha256>::new(private_key);
    let header = URL_SAFE_NO_PAD.encode(br#"{"alg":"RS256","typ":"JWT"}"#);
    let payload = URL_SAFE_NO_PAD.encode(serde_json::to_vec(claims)?);
    let message = format!("{header}.{payload}");
    let signature = signing_key.sign_with_rng(&mut rsa::rand_core::OsRng, message.as_bytes());
    Ok(format!(
        "{message}.{}",
        URL_SAFE_NO_PAD.encode(signature.to_bytes())
    ))
}

fn classify_reqwest_error(error: reqwest::Error, secret: Option<&str>) -> GitHubFetchError {
    let class = if error.is_timeout() || error.is_connect() || error.is_request() {
        GitHubSyncErrorClass::Transient
    } else if error.is_decode() {
        GitHubSyncErrorClass::InvalidResponse
    } else {
        GitHubSyncErrorClass::Unknown
    };
    GitHubFetchError {
        class,
        status: error.status().map(|status| status.as_u16()),
        retry_after_seconds: None,
        rate_limit_reset_at: None,
        rate_limit_remaining: None,
        request_id: None,
        message: sanitize_error(&error.to_string(), secret),
    }
}

async fn classify_http_error(response: Response, secret: &str) -> GitHubFetchError {
    let status = response.status();
    let headers = response.headers().clone();
    let request_id = headers
        .get("x-github-request-id")
        .and_then(|value| value.to_str().ok())
        .map(str::to_owned);
    let remaining = headers
        .get("x-ratelimit-remaining")
        .and_then(|value| value.to_str().ok())
        .and_then(|value| value.parse::<i32>().ok());
    let reset_at = headers
        .get("x-ratelimit-reset")
        .and_then(|value| value.to_str().ok())
        .and_then(|value| value.parse::<i64>().ok())
        .and_then(|value| DateTime::from_timestamp(value, 0));
    let retry_after_seconds = headers
        .get(reqwest::header::RETRY_AFTER)
        .and_then(|value| value.to_str().ok())
        .and_then(|value| value.parse::<u32>().ok());
    let class = match status {
        StatusCode::UNAUTHORIZED => GitHubSyncErrorClass::Unauthorized,
        StatusCode::FORBIDDEN if remaining == Some(0) || retry_after_seconds.is_some() => {
            GitHubSyncErrorClass::RateLimited
        }
        StatusCode::FORBIDDEN => GitHubSyncErrorClass::Forbidden,
        StatusCode::NOT_FOUND | StatusCode::GONE => GitHubSyncErrorClass::NotFound,
        StatusCode::TOO_MANY_REQUESTS => GitHubSyncErrorClass::RateLimited,
        status if status.is_server_error() => GitHubSyncErrorClass::Transient,
        _ => GitHubSyncErrorClass::InvalidResponse,
    };
    let body = response.text().await.unwrap_or_default();
    GitHubFetchError {
        class,
        status: Some(status.as_u16()),
        retry_after_seconds,
        rate_limit_reset_at: reset_at,
        rate_limit_remaining: remaining,
        request_id,
        message: sanitize_error(&body, Some(secret)),
    }
}

fn sanitize_error(value: &str, secret: Option<&str>) -> String {
    let redacted = secret.filter(|secret| !secret.is_empty()).map_or_else(
        || value.to_owned(),
        |secret| value.replace(secret, "[REDACTED]"),
    );
    redacted
        .chars()
        .filter(|character| !character.is_control())
        .take(MAX_ERROR_BODY_CHARS)
        .collect::<String>()
        .trim()
        .to_owned()
}

fn graphql_page_info(connection: &Value) -> Result<(bool, Option<String>), GitHubFetchError> {
    let has_next = connection
        .pointer("/pageInfo/hasNextPage")
        .and_then(Value::as_bool)
        .ok_or_else(|| invalid_response("GitHub GraphQL pageInfo missing"))?;
    let cursor = if has_next {
        Some(
            connection
                .pointer("/pageInfo/endCursor")
                .and_then(Value::as_str)
                .filter(|cursor| !cursor.is_empty())
                .ok_or_else(|| invalid_response("GitHub GraphQL continuation missing"))?
                .to_owned(),
        )
    } else {
        None
    };
    Ok((has_next, cursor))
}

fn page_number(cursor: Option<&str>) -> u32 {
    cursor.and_then(|value| value.parse().ok()).unwrap_or(1)
}

fn next_page_cursor(page: u32, count: usize, limit: u32) -> Option<String> {
    (count == limit as usize).then(|| page.saturating_add(1).to_string())
}

fn parse_next_page(link: &str) -> Option<String> {
    let part = link.split(',').find(|part| part.contains("rel=\"next\""))?;
    let url = part.split(';').next()?.trim().trim_matches(['<', '>']);
    let query = url.split_once('?')?.1;
    query.split('&').find_map(|pair| {
        let (key, value) = pair.split_once('=')?;
        (key == "page").then(|| value.to_owned())
    })
}

fn invalid_array(what: &str) -> GitHubFetchError {
    invalid_response(&format!("GitHub {what} response is not an array"))
}

fn invalid_response(message: &str) -> GitHubFetchError {
    GitHubFetchError {
        class: GitHubSyncErrorClass::InvalidResponse,
        status: None,
        retry_after_seconds: None,
        rate_limit_reset_at: None,
        rate_limit_remaining: None,
        request_id: None,
        message: message.to_owned(),
    }
}

fn permission_error(message: &str) -> GitHubFetchError {
    GitHubFetchError {
        class: GitHubSyncErrorClass::Forbidden,
        status: None,
        retry_after_seconds: None,
        rate_limit_reset_at: None,
        rate_limit_remaining: None,
        request_id: None,
        message: message.to_owned(),
    }
}

fn repository_from_json(value: &Value) -> Result<GitHubRepositoryData, GitHubFetchError> {
    Ok(GitHubRepositoryData {
        repository_id: required_i64(value, "id")?,
        full_name: required_str(value, "full_name")?.to_owned(),
        visibility: value
            .get("visibility")
            .and_then(Value::as_str)
            .unwrap_or("unknown")
            .to_owned(),
        default_branch: value
            .get("default_branch")
            .and_then(Value::as_str)
            .unwrap_or("main")
            .to_owned(),
        archived: value
            .get("archived")
            .and_then(Value::as_bool)
            .unwrap_or(false),
        source_url: required_str(value, "html_url")?.to_owned(),
        external_updated_at: optional_timestamp(value, "updated_at")?,
        source_version: value
            .get("node_id")
            .and_then(Value::as_str)
            .or_else(|| value.get("updated_at").and_then(Value::as_str))
            .unwrap_or("repository")
            .to_owned(),
    })
}

fn issue_from_json(value: &Value) -> Result<GitHubObjectData, GitHubFetchError> {
    let number = required_u64(value, "number")?;
    let body = value
        .get("body")
        .and_then(Value::as_str)
        .unwrap_or_default();
    let (body, is_truncated) = bounded_text(body, MAX_ISSUE_BODY_BYTES);
    Ok(GitHubObjectData {
        kind: GitHubObjectKind::Issue,
        external_object_id: number.to_string(),
        parent_external_object_id: None,
        source_version: required_str(value, "updated_at")?.to_owned(),
        title: value
            .get("title")
            .and_then(Value::as_str)
            .map(str::to_owned),
        workflow_state: value
            .get("state")
            .and_then(Value::as_str)
            .map(str::to_owned),
        author_login: value
            .pointer("/user/login")
            .and_then(Value::as_str)
            .map(str::to_owned),
        source_url: required_str(value, "html_url")?.to_owned(),
        external_updated_at: optional_timestamp(value, "updated_at")?,
        metadata: json!({
            "number": number,
            "body": body,
            "body_is_truncated": is_truncated,
            "labels": string_array(value.get("labels"), "name"),
            "assignees": string_array(value.get("assignees"), "login"),
            "milestone": value.pointer("/milestone/title").and_then(Value::as_str),
            "comments": value.get("comments").and_then(|value| value.as_u64()).unwrap_or(0),
            "issue_type": value.pointer("/type/name").and_then(Value::as_str),
            "state_reason": value.get("state_reason"),
            "created_at": value.get("created_at"),
            "closed_at": value.get("closed_at"),
            "sub_issue_count": value.pointer("/sub_issues_summary/total").and_then(|value| value.as_u64()),
            "blocked_by_count": value.pointer("/issue_dependencies_summary/blocked_by").and_then(|value| value.as_u64()),
        }),
        is_truncated,
    })
}

fn pull_request_from_json(value: &Value) -> Result<GitHubObjectData, GitHubFetchError> {
    let number = required_u64(value, "number")?;
    let merged_at = optional_timestamp(value, "merged_at")?;
    let body = value
        .get("body")
        .and_then(Value::as_str)
        .unwrap_or_default();
    let (body, is_truncated) = bounded_text(body, MAX_ISSUE_BODY_BYTES);
    Ok(GitHubObjectData {
        kind: GitHubObjectKind::PullRequest,
        external_object_id: number.to_string(),
        parent_external_object_id: None,
        source_version: required_str(value, "updated_at")?.to_owned(),
        title: value
            .get("title")
            .and_then(Value::as_str)
            .map(str::to_owned),
        workflow_state: value
            .get("state")
            .and_then(Value::as_str)
            .map(str::to_owned),
        author_login: value
            .pointer("/user/login")
            .and_then(Value::as_str)
            .map(str::to_owned),
        source_url: required_str(value, "html_url")?.to_owned(),
        external_updated_at: optional_timestamp(value, "updated_at")?,
        metadata: json!({
            "number": number,
            "body": body,
            "body_is_truncated": is_truncated,
            "draft": value.get("draft").and_then(Value::as_bool).unwrap_or(false),
            "merged": merged_at.is_some(),
            "merged_at": merged_at,
            // An unmerged PR can have a test merge SHA. It is not a merge receipt.
            "merge_commit_sha": merged_at.and_then(|_| value.get("merge_commit_sha").and_then(Value::as_str)),
            "created_at": value.get("created_at"),
            "closed_at": value.get("closed_at"),
            "head_ref": value.pointer("/head/ref").and_then(Value::as_str),
            "head_sha": value.pointer("/head/sha").and_then(Value::as_str),
            "base_ref": value.pointer("/base/ref").and_then(Value::as_str),
            "labels": string_array(value.get("labels"), "name"),
            "assignees": string_array(value.get("assignees"), "login"),
        }),
        is_truncated,
    })
}

fn discussion_from_json(value: &Value) -> Result<GitHubObjectData, GitHubFetchError> {
    let number = required_u64(value, "number")?;
    let body = value
        .get("body")
        .and_then(Value::as_str)
        .unwrap_or_default();
    let (body, is_truncated) = bounded_text(body, MAX_ISSUE_BODY_BYTES);
    Ok(GitHubObjectData {
        kind: GitHubObjectKind::Discussion,
        external_object_id: required_str(value, "id")?.to_owned(),
        parent_external_object_id: None,
        source_version: required_str(value, "updatedAt")?.to_owned(),
        title: value
            .get("title")
            .and_then(Value::as_str)
            .map(str::to_owned),
        workflow_state: value
            .get("closed")
            .and_then(Value::as_bool)
            .map(|closed| if closed { "closed" } else { "open" }.to_owned()),
        author_login: value
            .pointer("/author/login")
            .and_then(Value::as_str)
            .map(str::to_owned),
        source_url: required_str(value, "url")?.to_owned(),
        external_updated_at: optional_timestamp(value, "updatedAt")?,
        metadata: json!({
            "number": number,
            "body": body,
            "body_is_truncated": is_truncated,
            "category": value.pointer("/category/name").and_then(Value::as_str),
            "created_at": value.get("createdAt"),
            "closed_at": value.get("closedAt"),
            "is_answered": value.get("isAnswered"),
            "answer_chosen_at": value.get("answerChosenAt"),
            "answer_url": value.pointer("/answer/url"),
        }),
        is_truncated,
    })
}

fn review_from_json(number: u64, value: &Value) -> Result<GitHubObjectData, GitHubFetchError> {
    let id = required_i64(value, "id")?;
    Ok(GitHubObjectData {
        kind: GitHubObjectKind::Review,
        external_object_id: id.to_string(),
        parent_external_object_id: Some(number.to_string()),
        source_version: value
            .get("submitted_at")
            .and_then(Value::as_str)
            .unwrap_or("review")
            .to_owned(),
        title: None,
        workflow_state: value
            .get("state")
            .and_then(Value::as_str)
            .map(str::to_owned),
        author_login: value
            .pointer("/user/login")
            .and_then(Value::as_str)
            .map(str::to_owned),
        source_url: required_str(value, "html_url")?.to_owned(),
        external_updated_at: optional_timestamp(value, "submitted_at")?,
        metadata: json!({"pull_request_number": number, "commit_sha": value.get("commit_id"), "submitted_at": value.get("submitted_at")}),
        is_truncated: false,
    })
}

fn check_run_from_json(git_ref: &str, value: &Value) -> Result<GitHubObjectData, GitHubFetchError> {
    let id = required_i64(value, "id")?;
    Ok(GitHubObjectData {
        kind: GitHubObjectKind::CheckRun,
        external_object_id: id.to_string(),
        parent_external_object_id: Some(git_ref.to_owned()),
        source_version: value
            .get("completed_at")
            .and_then(Value::as_str)
            .or_else(|| value.get("started_at").and_then(Value::as_str))
            .unwrap_or("check_run")
            .to_owned(),
        title: value.get("name").and_then(Value::as_str).map(str::to_owned),
        workflow_state: value
            .get("conclusion")
            .and_then(Value::as_str)
            .or_else(|| value.get("status").and_then(Value::as_str))
            .map(str::to_owned),
        author_login: None,
        source_url: required_str(value, "html_url")?.to_owned(),
        external_updated_at: optional_timestamp(value, "completed_at")?,
        metadata: json!({"git_ref": git_ref, "status": value.get("status"), "conclusion": value.get("conclusion")}),
        is_truncated: false,
    })
}

fn commit_from_json(
    value: &Value,
    detail: Option<&Value>,
) -> Result<GitHubObjectData, GitHubFetchError> {
    let sha = required_str(value, "sha")?;
    let commit = value
        .get("commit")
        .ok_or_else(|| invalid_response("commit metadata missing"))?;
    let message = commit
        .get("message")
        .and_then(Value::as_str)
        .unwrap_or_default();
    let (message, is_truncated) = bounded_text(message, MAX_ISSUE_BODY_BYTES);
    let files = detail
        .and_then(|detail| detail.get("files"))
        .and_then(Value::as_array)
        .map(|files| {
            files
                .iter()
                .take(MAX_COMMIT_FILES)
                .map(|file| {
                    json!({
                        "filename": file.get("filename"),
                        "status": file.get("status"),
                        "additions": file.get("additions"),
                        "deletions": file.get("deletions"),
                        "changes": file.get("changes"),
                    })
                })
                .collect::<Vec<_>>()
        })
        .unwrap_or_default();
    let files_loaded = detail.is_some();
    let files_truncated = detail
        .and_then(|detail| detail.get("files"))
        .and_then(Value::as_array)
        .is_some_and(|files| files.len() > MAX_COMMIT_FILES)
        || !files_loaded;
    Ok(GitHubObjectData {
        kind: GitHubObjectKind::Commit,
        external_object_id: sha.to_owned(),
        parent_external_object_id: None,
        source_version: sha.to_owned(),
        title: message.lines().next().map(str::to_owned),
        workflow_state: None,
        author_login: commit
            .pointer("/author/name")
            .and_then(Value::as_str)
            .map(str::to_owned),
        source_url: required_str(value, "html_url")?.to_owned(),
        external_updated_at: optional_timestamp(commit, "committer/date")?,
        metadata: json!({
            "sha": sha,
            "message": message,
            "parents": value.get("parents"),
            "files": files,
            "files_truncated": files_truncated,
            "files_loaded": files_loaded,
            "author": commit.get("author"),
            "committer": commit.get("committer"),
        }),
        is_truncated: is_truncated || files_truncated,
    })
}

fn commit_source_markdown(object: &GitHubObjectData) -> String {
    let mut output = object
        .metadata
        .get("message")
        .and_then(Value::as_str)
        .unwrap_or_default()
        .to_owned();
    let files = object
        .metadata
        .get("files")
        .and_then(Value::as_array)
        .cloned()
        .unwrap_or_default();
    if files.is_empty() {
        return output;
    }
    output.push_str("\n\n## Changed files\n\n");
    for file in files {
        let filename = file
            .get("filename")
            .and_then(Value::as_str)
            .unwrap_or("(unknown file)");
        let additions = file.get("additions").and_then(Value::as_u64).unwrap_or(0);
        let deletions = file.get("deletions").and_then(Value::as_u64).unwrap_or(0);
        let status = file
            .get("status")
            .and_then(Value::as_str)
            .unwrap_or("modified");
        output.push_str(&format!(
            "- `{filename}` ({status}, +{additions}/-{deletions})\n"
        ));
    }
    if object.is_truncated {
        output.push_str("\n_File summary was truncated by Kshift limits._\n");
    }
    output
}

fn source_document_from_issue(
    object: GitHubObjectData,
    comments: &Value,
    next_cursor: Option<String>,
    offset: i64,
) -> Result<GitHubSourceDocumentData, GitHubFetchError> {
    let body = object
        .metadata
        .get("body")
        .and_then(Value::as_str)
        .unwrap_or_default()
        .to_owned();
    let body_is_truncated = object
        .metadata
        .get("body_is_truncated")
        .and_then(Value::as_bool)
        .unwrap_or(false);
    let items = comments
        .as_array()
        .ok_or_else(|| invalid_array("comments"))?;
    let mut comments = items
        .iter()
        .enumerate()
        .map(|(index, value)| comment_from_json(offset + index as i64, value))
        .collect::<Result<Vec<_>, _>>()?;
    bound_comment_page(&mut comments);
    Ok(GitHubSourceDocumentData {
        object,
        body_markdown: body,
        body_is_truncated,
        comments_are_truncated: false,
        exhausted: next_cursor.is_none(),
        next_cursor,
        comments,
    })
}

fn comment_from_json(
    position: i64,
    value: &Value,
) -> Result<GitHubSourceCommentData, GitHubFetchError> {
    let body = value
        .get("body")
        .and_then(Value::as_str)
        .unwrap_or_default();
    let (body, is_truncated) = bounded_text(body, MAX_COMMENT_BODY_BYTES);
    Ok(GitHubSourceCommentData {
        external_comment_id: required_i64(value, "id")?.to_string(),
        parent_external_comment_id: value
            .get("in_reply_to_id")
            .and_then(Value::as_i64)
            .map(|value| value.to_string()),
        author_login: value
            .pointer("/user/login")
            .and_then(Value::as_str)
            .map(str::to_owned),
        body_markdown: body,
        is_truncated,
        source_created_at: optional_timestamp(value, "created_at")?,
        source_updated_at: optional_timestamp(value, "updated_at")?,
        provider_position: position,
        source_url: value
            .get("html_url")
            .and_then(Value::as_str)
            .map(str::to_owned),
    })
}

fn parse_discussion_comments(
    connection: &Value,
    offset: i64,
) -> Result<(Vec<GitHubSourceCommentData>, bool), GitHubFetchError> {
    let nodes = connection
        .get("nodes")
        .and_then(Value::as_array)
        .ok_or_else(|| invalid_response("discussion comment nodes missing"))?;
    let mut comments = Vec::new();
    let mut position = offset;
    let mut truncated = false;
    for node in nodes {
        let mut comment = discussion_comment_from_json(node)?;
        comment.provider_position = position;
        position += 1;
        comments.push(comment);
        truncated |= node
            .pointer("/replies/pageInfo/hasNextPage")
            .and_then(Value::as_bool)
            == Some(true);
        if let Some(replies) = node.pointer("/replies/nodes").and_then(Value::as_array) {
            for reply in replies {
                let mut reply = discussion_comment_from_json(reply)?;
                reply.parent_external_comment_id =
                    node.get("id").and_then(Value::as_str).map(str::to_owned);
                reply.provider_position = position;
                position += 1;
                comments.push(reply);
            }
        }
    }
    Ok((comments, truncated))
}

fn discussion_comment_from_json(
    value: &Value,
) -> Result<GitHubSourceCommentData, GitHubFetchError> {
    let body = value
        .get("body")
        .and_then(Value::as_str)
        .unwrap_or_default();
    let (body, is_truncated) = bounded_text(body, MAX_COMMENT_BODY_BYTES);
    Ok(GitHubSourceCommentData {
        external_comment_id: required_str(value, "id")?.to_owned(),
        parent_external_comment_id: None,
        author_login: value
            .pointer("/author/login")
            .and_then(Value::as_str)
            .map(str::to_owned),
        body_markdown: body,
        is_truncated,
        source_created_at: optional_timestamp(value, "createdAt")?,
        source_updated_at: optional_timestamp(value, "updatedAt")?,
        provider_position: 0,
        source_url: value.get("url").and_then(Value::as_str).map(str::to_owned),
    })
}

// Leave headroom for JSON escaping and other response fields across gRPC and FFI.
fn bound_comment_page(comments: &mut [GitHubSourceCommentData]) {
    let mut remaining = 1024 * 1024;
    for comment in comments {
        if comment.body_markdown.len() > remaining {
            let (body, _) = bounded_text(&comment.body_markdown, remaining);
            comment.body_markdown = body;
            comment.is_truncated = true;
        }
        remaining -= comment.body_markdown.len();
    }
}

fn bounded_text(value: &str, max_bytes: usize) -> (String, bool) {
    if value.len() <= max_bytes {
        return (value.to_owned(), false);
    }
    let mut end = max_bytes;
    while !value.is_char_boundary(end) {
        end -= 1;
    }
    (value[..end].to_owned(), true)
}

fn required_str<'a>(value: &'a Value, field: &str) -> Result<&'a str, GitHubFetchError> {
    value
        .get(field)
        .and_then(Value::as_str)
        .ok_or_else(|| invalid_response(&format!("GitHub field {field} is missing")))
}

fn required_i64(value: &Value, field: &str) -> Result<i64, GitHubFetchError> {
    value
        .get(field)
        .and_then(Value::as_i64)
        .ok_or_else(|| invalid_response(&format!("GitHub field {field} is missing")))
}

fn required_u64(value: &Value, field: &str) -> Result<u64, GitHubFetchError> {
    value
        .get(field)
        .and_then(|value| value.as_u64())
        .ok_or_else(|| invalid_response(&format!("GitHub field {field} is missing")))
}

fn optional_timestamp(
    value: &Value,
    field: &str,
) -> Result<Option<DateTime<Utc>>, GitHubFetchError> {
    let Some(raw) = value.get(field).and_then(Value::as_str) else {
        return Ok(None);
    };
    DateTime::parse_from_rfc3339(raw)
        .map(|value| Some(value.with_timezone(&Utc)))
        .map_err(|_| invalid_response(&format!("GitHub timestamp {field} is invalid")))
}

fn string_array(value: Option<&Value>, field: &str) -> Vec<String> {
    value
        .and_then(Value::as_array)
        .map(|values| {
            values
                .iter()
                .filter_map(|value| value.get(field).and_then(Value::as_str))
                .map(str::to_owned)
                .collect()
        })
        .unwrap_or_default()
}

fn split_full_name(full_name: &str) -> Result<(&str, &str), GitHubFetchError> {
    full_name
        .split_once('/')
        .filter(|(owner, name)| !owner.is_empty() && !name.is_empty() && !name.contains('/'))
        .ok_or_else(|| invalid_response("repository full_name must be owner/name"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn next_link_parser_extracts_page() {
        assert_eq!(
            parse_next_page(
                "<https://api.github.com/repositories/1/issues?page=3&per_page=50>; rel=\"next\""
            )
            .as_deref(),
            Some("3")
        );
    }

    #[test]
    fn text_truncation_respects_utf8_boundary() {
        let (value, truncated) = bounded_text("你好世界", 7);
        assert!(truncated);
        assert!(value.is_char_boundary(value.len()));
    }

    #[test]
    fn provider_error_redacts_the_active_token() {
        let message = sanitize_error("request failed for secret-token", Some("secret-token"));
        assert_eq!(message, "request failed for [REDACTED]");
    }
}
