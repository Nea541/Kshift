use std::{
    collections::HashMap,
    sync::{
        atomic::{AtomicU64, Ordering},
        Arc,
    },
    time::{Duration, Instant},
};

use chrono::Utc;
use domain::integration::{GitHubFreshness, GitHubObjectKind, GitHubSyncErrorClass};
use futures_util::future::{try_join_all, BoxFuture};
use tokio::{sync::Semaphore, task::JoinHandle};
use tokio_util::sync::CancellationToken;
use uuid::Uuid;

use crate::{config::GitHubIntegrationConfig, github::repository};

use super::{
    client::installation_access_token,
    model::{
        GitHubCredentials, GitHubFetchError, GitHubFetchRequest, GitHubFetchResponse,
        GitHubObjectData, GitHubObjectPage, GitHubPullRequestDetail, GitHubRelationData,
        GitHubRemoteConfig, GitHubSource,
    },
    repository::{ApplyPage, SyncWork},
    secret::{SecretResolver, SecretValue},
};

/// Supplies short-lived installation tokens to the outbound worker.
#[async_trait::async_trait]
pub trait InstallationTokenSource: Send + Sync {
    async fn installation_token(
        &self,
        config: &GitHubRemoteConfig,
        secrets: Arc<dyn SecretResolver>,
    ) -> Result<SecretValue, GitHubFetchError>;
}

/// GitHub App JWT exchange implementation.
#[derive(Debug, Default)]
pub struct AppInstallationTokenSource;

#[async_trait::async_trait]
impl InstallationTokenSource for AppInstallationTokenSource {
    async fn installation_token(
        &self,
        config: &GitHubRemoteConfig,
        secrets: Arc<dyn SecretResolver>,
    ) -> Result<SecretValue, GitHubFetchError> {
        let private_key = secrets
            .resolve(&config.app_private_key_ref)
            .await
            .map_err(|error| GitHubFetchError {
                class: GitHubSyncErrorClass::Unauthorized,
                status: None,
                retry_after_seconds: None,
                rate_limit_reset_at: None,
                rate_limit_remaining: None,
                request_id: None,
                message: format!("GitHub App private key unavailable: {error}"),
            })?;
        installation_access_token(
            config,
            private_key.as_str(),
            Duration::from_secs(30),
            &config.user_agent,
        )
        .await
    }
}

/// Outbound polling and reconciliation worker.
pub struct GitHubSyncWorker {
    pool: sqlx::PgPool,
    source: Arc<dyn GitHubSource>,
    secrets: Arc<dyn SecretResolver>,
    token_source: Arc<dyn InstallationTokenSource>,
    config: GitHubIntegrationConfig,
    shutdown: CancellationToken,
    lease_owner: Uuid,
    request_slots: Arc<Semaphore>,
    request_count: AtomicU64,
}

struct SyncStreamState {
    kind: GitHubObjectKind,
    page_cursor: Option<String>,
    pages: u32,
    exhausted: bool,
    started: Instant,
    elapsed_ms: u64,
    requests: u64,
    top_level_objects: usize,
    nested_objects: usize,
}

impl GitHubSyncWorker {
    /// Construct one worker. Only one writer can claim a binding at a time.
    pub fn new(
        pool: sqlx::PgPool,
        source: Arc<dyn GitHubSource>,
        secrets: Arc<dyn SecretResolver>,
        token_source: Arc<dyn InstallationTokenSource>,
        config: GitHubIntegrationConfig,
        shutdown: CancellationToken,
    ) -> Self {
        Self {
            pool,
            source,
            secrets,
            token_source,
            request_slots: Arc::new(Semaphore::new(config.max_concurrent_requests)),
            request_count: AtomicU64::new(0),
            config,
            shutdown,
            lease_owner: Uuid::new_v4(),
        }
    }

    /// Run until shutdown, polling due bindings.
    pub async fn run_forever(self) {
        while !self.shutdown.is_cancelled() {
            match self.run_once().await {
                Ok(true) => {}
                Ok(false) => {
                    tokio::select! {
                        _ = self.shutdown.cancelled() => break,
                        _ = tokio::time::sleep(Duration::from_secs(5)) => {}
                    }
                }
                Err(error) => {
                    tracing::warn!(error = %error, "GitHub sync worker iteration failed");
                    tokio::select! {
                        _ = self.shutdown.cancelled() => break,
                        _ = tokio::time::sleep(Duration::from_secs(30)) => {}
                    }
                }
            }
        }
    }

    /// Claim and process at most one due binding.
    pub async fn run_once(&self) -> Result<bool, contract::ApiError> {
        let Some(work) = repository::claim_due_work(
            &self.pool,
            self.lease_owner,
            chrono::Duration::from_std(self.config.request_timeout + Duration::from_secs(60))
                .unwrap_or_else(|_| chrono::Duration::minutes(5)),
        )
        .await?
        else {
            return Ok(false);
        };
        self.sync_work(work).await?;
        Ok(true)
    }

    async fn sync_work(&self, work: SyncWork) -> Result<(), contract::ApiError> {
        let _permit = self.request_slots.acquire().await.map_err(|_| {
            contract::ApiError::Unavailable("GitHub worker is shutting down".to_owned())
        })?;
        let mode = if work.reconcile_requested {
            "reconcile"
        } else if !work.backfill_complete {
            "backfill"
        } else if work.last_full_scan_at.is_none_or(|last| {
            Utc::now() - last
                >= chrono::Duration::from_std(self.config.reconcile_interval)
                    .unwrap_or_else(|_| chrono::Duration::days(1))
        }) {
            "reconcile"
        } else {
            "incremental"
        };
        let scan_generation =
            repository::prepare_scan_generation(&self.pool, work.binding.id, mode).await?;
        let run_id =
            repository::begin_sync_run(&self.pool, work.binding.id, mode, scan_generation, "poll")
                .await?;
        let remote = GitHubRemoteConfig {
            host: work.connection.host.clone(),
            web_base: work.connection.web_base.clone(),
            rest_base: work.connection.rest_base.clone(),
            graphql_url: work.connection.graphql_url.clone(),
            app_id: work.connection.app_id,
            client_id: work.connection.client_id.clone(),
            installation_id: work.connection.installation_id,
            app_private_key_ref: work.connection.app_private_key_ref.clone(),
            user_agent: self.config.user_agent.clone(),
            capability_profile: work.connection.capability_profile.clone(),
        };
        let installation_token = match self
            .token_source
            .installation_token(&remote, self.secrets.clone())
            .await
        {
            Ok(token) => token,
            Err(error) => {
                self.record_failure(work.binding.id, Some(run_id), &error, &remote)
                    .await?;
                return Ok(());
            }
        };
        let credentials = GitHubCredentials {
            installation_token,
            user_token: None,
            github_login: None,
        };
        let result = self
            .sync_streams(&work, &remote, &credentials, mode, scan_generation, run_id)
            .await;
        match result {
            Ok(()) => Ok(()),
            Err(error) => {
                self.record_failure(work.binding.id, Some(run_id), &error, &remote)
                    .await?;
                Ok(())
            }
        }
    }

    async fn sync_streams(
        &self,
        work: &SyncWork,
        remote: &GitHubRemoteConfig,
        credentials: &GitHubCredentials,
        mode: &str,
        scan_generation: u64,
        run_id: Uuid,
    ) -> Result<(), GitHubFetchError> {
        let run_started = Instant::now();
        let run_requests_before = self.request_count.load(Ordering::Relaxed);
        let repository_started = Instant::now();
        let repository_requests_before = self.request_count.load(Ordering::Relaxed);
        let repository_page = GitHubObjectPage {
            repository: Some(
                match self
                    .fetch(
                        remote,
                        credentials,
                        GitHubFetchRequest::Repository {
                            full_name: work.binding.full_name.clone(),
                        },
                    )
                    .await?
                {
                    GitHubFetchResponse::Repository(repository)
                        if repository.repository_id == work.binding.repository_id =>
                    {
                        repository
                    }
                    GitHubFetchResponse::Repository(_) => {
                        return Err(invalid_response("GitHub repository identity changed"))
                    }
                    _ => {
                        return Err(invalid_response(
                            "repository request returned a non-repository response",
                        ))
                    }
                },
            ),
            exhausted: true,
            ..GitHubObjectPage::default()
        };
        repository::apply_page(
            &self.pool,
            ApplyPage {
                binding_id: work.binding.id,
                run_id,
                stream_kind: GitHubObjectKind::Repository,
                scope_key: "primary",
                query_fingerprint: "repository:v1",
                scan_generation,
                page: &repository_page,
                freshness: if mode == "incremental" {
                    GitHubFreshness::Fresh
                } else {
                    GitHubFreshness::Backfilling
                },
                retention_days: self.retention_days(),
            },
        )
        .await
        .map_err(repository_error)?;
        tracing::info!(
            binding_id = %work.binding.id,
            run_id = %run_id,
            mode,
            elapsed_ms = repository_started.elapsed().as_millis() as u64,
            requests = self.request_count.load(Ordering::Relaxed).saturating_sub(repository_requests_before),
            "GitHub repository metadata refreshed"
        );

        let since = if mode == "incremental" {
            work.binding.last_success_at
        } else {
            None
        };
        let streams = [
            GitHubObjectKind::Issue,
            GitHubObjectKind::Discussion,
            GitHubObjectKind::PullRequest,
            GitHubObjectKind::Commit,
        ];
        let mut expected = vec![("repository", "primary")];
        let mut stream_states = Vec::with_capacity(streams.len());
        for kind in streams {
            expected.push((kind.as_str(), "all"));
            let page_cursor = repository::load_cursor(&self.pool, work.binding.id, kind, "all")
                .await
                .map_err(repository_error)?
                .filter(|(_, _, _, generation)| {
                    mode == "incremental" || *generation == scan_generation
                })
                .and_then(|(cursor, _, _, _)| cursor);
            stream_states.push(SyncStreamState {
                kind,
                page_cursor,
                pages: 0,
                exhausted: false,
                started: Instant::now(),
                elapsed_ms: 0,
                requests: 0,
                top_level_objects: 0,
                nested_objects: 0,
            });
        }

        // Fetch one page from every stream before advancing any stream to its
        // second page. This keeps a single writer while ensuring Issue,
        // Discussion, PR and Commit first paint do not wait behind the longest
        // stream's remaining pages.
        while stream_states
            .iter()
            .any(|state| !state.exhausted && state.pages < self.config.max_pages_per_run)
        {
            for state in &mut stream_states {
                if state.exhausted || state.pages >= self.config.max_pages_per_run {
                    continue;
                }
                let page_requests_before = self.request_count.load(Ordering::Relaxed);
                let kind = state.kind;
                let request = match kind {
                    GitHubObjectKind::Issue => GitHubFetchRequest::Issues {
                        full_name: work.binding.full_name.clone(),
                        cursor: state.page_cursor.clone(),
                        since,
                        limit: self.config.page_size,
                    },
                    GitHubObjectKind::Discussion => GitHubFetchRequest::Discussions {
                        full_name: work.binding.full_name.clone(),
                        cursor: state.page_cursor.clone(),
                        limit: self.config.page_size,
                    },
                    GitHubObjectKind::PullRequest => GitHubFetchRequest::PullRequests {
                        full_name: work.binding.full_name.clone(),
                        cursor: state.page_cursor.clone(),
                        limit: self.config.page_size,
                    },
                    GitHubObjectKind::Commit => GitHubFetchRequest::Commits {
                        full_name: work.binding.full_name.clone(),
                        branch: work.binding.default_branch.clone(),
                        since: since.or_else(|| Some(Utc::now() - chrono::Duration::days(90))),
                        cursor: state.page_cursor.clone(),
                        limit: self.config.page_size,
                    },
                    _ => unreachable!(),
                };
                let mut page = match self.fetch(remote, credentials, request).await? {
                    GitHubFetchResponse::Objects(page) => page,
                    _ => {
                        return Err(invalid_response(
                            "object request returned a non-object response",
                        ))
                    }
                };
                if page.exhausted == page.next_cursor.is_some() {
                    return Err(invalid_response(
                        "GitHub object page has inconsistent continuation",
                    ));
                }
                state.top_level_objects += page.objects.len();
                let before_nested = page.objects.len();
                self.hydrate_nested(
                    remote,
                    credentials,
                    kind,
                    &work.binding.full_name,
                    &mut page,
                )
                .await?;
                state.nested_objects += page.objects.len().saturating_sub(before_nested);
                repository::apply_page(
                    &self.pool,
                    ApplyPage {
                        binding_id: work.binding.id,
                        run_id,
                        stream_kind: kind,
                        scope_key: "all",
                        query_fingerprint: query_fingerprint(kind),
                        scan_generation,
                        page: &page,
                        freshness: if mode == "incremental" {
                            GitHubFreshness::Fresh
                        } else {
                            GitHubFreshness::Backfilling
                        },
                        retention_days: self.retention_days(),
                    },
                )
                .await
                .map_err(repository_error)?;
                state.pages += 1;
                state.exhausted = page.exhausted || page.next_cursor.is_none();
                if state.exhausted || state.pages >= self.config.max_pages_per_run {
                    state.elapsed_ms = state.started.elapsed().as_millis() as u64;
                }
                state.page_cursor = page.next_cursor;
                state.requests += self
                    .request_count
                    .load(Ordering::Relaxed)
                    .saturating_sub(page_requests_before);
            }
        }

        for state in stream_states {
            tracing::info!(
                binding_id = %work.binding.id,
                run_id = %run_id,
                mode,
                stream = state.kind.as_str(),
                pages = state.pages,
                top_level_objects = state.top_level_objects,
                nested_objects = state.nested_objects,
                elapsed_ms = state.elapsed_ms,
                requests = state.requests,
                "GitHub sync stream completed"
            );
        }
        repository::finalize_stream_run(
            &self.pool,
            work.binding.id,
            run_id,
            scan_generation,
            mode,
            &expected,
            self.retention_days(),
            self.config
                .poll_interval
                .as_secs()
                .try_into()
                .unwrap_or(300),
        )
        .await
        .map_err(repository_error)?;
        tracing::info!(
            binding_id = %work.binding.id,
            run_id = %run_id,
            mode,
            elapsed_ms = run_started.elapsed().as_millis() as u64,
            requests = self
                .request_count
                .load(Ordering::Relaxed)
                .saturating_sub(run_requests_before),
            "GitHub sync run completed"
        );
        Ok(())
    }

    async fn hydrate_nested(
        &self,
        remote: &GitHubRemoteConfig,
        credentials: &GitHubCredentials,
        kind: GitHubObjectKind,
        full_name: &str,
        page: &mut GitHubObjectPage,
    ) -> Result<(), GitHubFetchError> {
        let max_concurrency = self.config.max_concurrent_requests.max(1);
        match kind {
            GitHubObjectKind::Issue => {
                let mut hydrated: Vec<(Vec<GitHubRelationData>, bool)> =
                    Vec::with_capacity(page.objects.len());
                for batch in page.objects.chunks(max_concurrency) {
                    let futures = batch
                        .iter()
                        .map(|issue| {
                            Box::pin(async move {
                                self.hydrate_issue_relations(remote, credentials, full_name, issue)
                                    .await
                            })
                                as BoxFuture<
                                    '_,
                                    Result<(Vec<GitHubRelationData>, bool), GitHubFetchError>,
                                >
                        })
                        .collect::<Vec<_>>();
                    hydrated.extend(try_join_all(futures).await?);
                }
                for (issue, (relations, truncated)) in page.objects.iter_mut().zip(hydrated) {
                    issue.metadata["native_relations"] = serde_json::Value::Array(
                        relations
                            .iter()
                            .map(|relation| {
                                serde_json::json!({
                                    "authority": "github_native",
                                    "kind": relation.relation_kind,
                                    "target_kind": "issue",
                                    "target_external_object_id": relation.target_external_object_id,
                                })
                            })
                            .collect(),
                    );
                    issue.metadata["native_relations_truncated"] =
                        serde_json::Value::Bool(truncated);
                    issue.is_truncated |= truncated;
                    page.relations.extend(relations);
                }
            }
            GitHubObjectKind::PullRequest => {
                let numbers = page
                    .objects
                    .iter()
                    .filter_map(|pull| {
                        pull.metadata
                            .get("number")
                            .and_then(serde_json::Value::as_u64)
                    })
                    .collect::<Vec<_>>();
                let mut details: HashMap<u64, GitHubPullRequestDetail> = HashMap::new();
                let batch_size = 25_usize;
                for batches in numbers.chunks(batch_size * max_concurrency) {
                    let futures = batches
                        .chunks(batch_size)
                        .map(|batch| {
                            Box::pin(async move {
                                let response = self
                                    .fetch(
                                        remote,
                                        credentials,
                                        GitHubFetchRequest::PullRequestDetails {
                                            full_name: full_name.to_owned(),
                                            numbers: batch.to_vec(),
                                            limit: self.config.page_size.min(100),
                                        },
                                    )
                                    .await?;
                                let GitHubFetchResponse::PullRequestDetails(details) = response
                                else {
                                    return Err(invalid_response(
                                        "PR detail request returned invalid response",
                                    ));
                                };
                                Ok(details)
                            })
                                as BoxFuture<
                                    '_,
                                    Result<Vec<GitHubPullRequestDetail>, GitHubFetchError>,
                                >
                        })
                        .collect::<Vec<_>>();
                    for batch in try_join_all(futures).await? {
                        for detail in batch {
                            details.insert(detail.number, detail);
                        }
                    }
                }
                let mut all_nested = Vec::new();
                for pull in &mut page.objects {
                    let Some(number) = pull
                        .metadata
                        .get("number")
                        .and_then(serde_json::Value::as_u64)
                    else {
                        continue;
                    };
                    let Some(detail) = details.remove(&number) else {
                        return Err(invalid_response("PR detail batch omitted a pull request"));
                    };
                    pull.metadata["reviews_complete"] =
                        serde_json::Value::Bool(detail.reviews_complete);
                    pull.metadata["check_run_ids"] = serde_json::json!(detail.check_run_ids);
                    pull.metadata["checks_complete"] =
                        serde_json::Value::Bool(detail.checks_complete);
                    pull.is_truncated |= !detail.reviews_complete || !detail.checks_complete;
                    all_nested.extend(detail.objects);
                }
                page.objects.extend(all_nested);
            }
            _ => {}
        }
        Ok(())
    }

    async fn hydrate_issue_relations(
        &self,
        remote: &GitHubRemoteConfig,
        credentials: &GitHubCredentials,
        full_name: &str,
        issue: &GitHubObjectData,
    ) -> Result<(Vec<GitHubRelationData>, bool), GitHubFetchError> {
        let Some(number) = issue
            .metadata
            .get("number")
            .and_then(serde_json::Value::as_u64)
        else {
            return Ok((Vec::new(), false));
        };
        let mut relations = Vec::new();
        let mut truncated = false;
        for (kind, count) in [
            ("parent_of", "sub_issue_count"),
            ("blocked_by", "blocked_by_count"),
        ] {
            if issue
                .metadata
                .get(count)
                .and_then(serde_json::Value::as_u64)
                == Some(0)
            {
                continue;
            }
            let (mut found, complete) = self
                .fetch_issue_relations(remote, credentials, full_name, number, kind)
                .await?;
            truncated |= !complete;
            relations.append(&mut found);
        }
        relations.sort_unstable_by(|a, b| {
            (&a.relation_kind, &a.target_external_object_id)
                .cmp(&(&b.relation_kind, &b.target_external_object_id))
        });
        relations.dedup();
        truncated |= relations.len() > 500;
        relations.truncate(500);
        Ok((relations, truncated))
    }

    async fn fetch_issue_relations(
        &self,
        remote: &GitHubRemoteConfig,
        credentials: &GitHubCredentials,
        full_name: &str,
        issue_number: u64,
        relation_kind: &str,
    ) -> Result<(Vec<GitHubRelationData>, bool), GitHubFetchError> {
        let mut cursor = None;
        let mut relations = Vec::new();
        for _ in 0..self.config.max_pages_per_run {
            let request = if relation_kind == "parent_of" {
                GitHubFetchRequest::SubIssues {
                    full_name: full_name.to_owned(),
                    issue_number,
                    cursor: cursor.clone(),
                    limit: self.config.page_size,
                }
            } else {
                GitHubFetchRequest::BlockedBy {
                    full_name: full_name.to_owned(),
                    issue_number,
                    cursor: cursor.clone(),
                    limit: self.config.page_size,
                }
            };
            let GitHubFetchResponse::Objects(nested) =
                self.fetch(remote, credentials, request).await?
            else {
                return Err(invalid_response(
                    "issue relation request returned invalid response",
                ));
            };
            relations.extend(nested.relations);
            cursor = nested.next_cursor;
            if cursor.is_none() && nested.exhausted || cursor.is_none() || relations.len() >= 500 {
                return Ok((relations, cursor.is_none() && nested.exhausted));
            }
        }
        Ok((relations, false))
    }

    async fn fetch(
        &self,
        remote: &GitHubRemoteConfig,
        credentials: &GitHubCredentials,
        request: GitHubFetchRequest,
    ) -> Result<GitHubFetchResponse, GitHubFetchError> {
        let mut attempt = 1_u32;
        loop {
            if let Some(wait) = repository::rate_limit_wait(
                &self.pool,
                &remote.host,
                &remote.installation_id.to_string(),
            )
            .await
            .map_err(repository_error)?
            {
                tokio::select! {
                    _ = self.shutdown.cancelled() => return Err(GitHubFetchError {
                        class: GitHubSyncErrorClass::Transient,
                        status: None,
                        retry_after_seconds: None,
                        rate_limit_reset_at: None,
                        rate_limit_remaining: None,
                        request_id: None,
                        message: "GitHub sync worker is shutting down".to_owned(),
                    }),
                    _ = tokio::time::sleep(
                        wait.to_std()
                            .unwrap_or(Duration::from_secs(60))
                            .min(self.config.retry_max_delay),
                    ) => {}
                }
            }
            self.request_count.fetch_add(1, Ordering::Relaxed);
            match self
                .source
                .fetch(remote, credentials, request.clone())
                .await
            {
                Ok(value) => return Ok(value),
                Err(error) if error.retryable() && attempt < self.config.retry_max_attempts => {
                    repository::record_rate_limit(
                        &self.pool,
                        &remote.host,
                        "installation",
                        &remote.installation_id.to_string(),
                        "core",
                        error.rate_limit_remaining,
                        error.rate_limit_reset_at,
                        error.retry_after_seconds,
                    )
                    .await
                    .ok();
                    let delay = retry_delay(&self.config, attempt, &error);
                    tokio::select! {
                        _ = self.shutdown.cancelled() => return Err(GitHubFetchError {
                            class: GitHubSyncErrorClass::Transient,
                            status: None,
                            retry_after_seconds: None,
                            rate_limit_reset_at: None,
                            rate_limit_remaining: None,
                            request_id: None,
                            message: "GitHub sync worker is shutting down".to_owned(),
                        }),
                        _ = tokio::time::sleep(delay) => {}
                    }
                    attempt += 1;
                }
                Err(error) => return Err(error),
            }
        }
    }

    async fn record_failure(
        &self,
        binding_id: Uuid,
        run_id: Option<Uuid>,
        error: &GitHubFetchError,
        remote: &GitHubRemoteConfig,
    ) -> Result<(), contract::ApiError> {
        repository::record_rate_limit(
            &self.pool,
            &remote.host,
            "installation",
            &remote.installation_id.to_string(),
            "core",
            error.rate_limit_remaining,
            error.rate_limit_reset_at,
            error.retry_after_seconds,
        )
        .await?;
        repository::record_sync_failure(&self.pool, binding_id, run_id, error.class, &error.message)
            .await
    }

    const fn retention_days(&self) -> i32 {
        7
    }
}

/// Spawn a worker from server startup.
pub fn spawn(
    pool: sqlx::PgPool,
    source: Arc<dyn GitHubSource>,
    secrets: Arc<dyn SecretResolver>,
    config: GitHubIntegrationConfig,
    shutdown: CancellationToken,
) -> JoinHandle<()> {
    let worker = GitHubSyncWorker::new(
        pool,
        source,
        secrets,
        Arc::new(AppInstallationTokenSource),
        config,
        shutdown,
    );
    tokio::spawn(worker.run_forever())
}

fn query_fingerprint(kind: GitHubObjectKind) -> &'static str {
    match kind {
        GitHubObjectKind::Issue => "issues:all:v1",
        GitHubObjectKind::Discussion => "discussions:all:v1",
        GitHubObjectKind::PullRequest => "pull_requests:all:v1",
        GitHubObjectKind::Commit => "commits:90d:v1",
        _ => "unsupported:v1",
    }
}

fn retry_delay(
    config: &GitHubIntegrationConfig,
    attempt: u32,
    error: &GitHubFetchError,
) -> Duration {
    if let Some(seconds) = error.retry_after_seconds {
        return Duration::from_secs(u64::from(seconds)).min(config.retry_max_delay);
    }
    if let Some(reset_at) = error.rate_limit_reset_at {
        let until_reset = reset_at - Utc::now();
        if until_reset > chrono::Duration::zero() {
            return until_reset
                .to_std()
                .unwrap_or(config.retry_initial_delay)
                .min(config.retry_max_delay);
        }
    }
    let multiplier = 1_u32 << attempt.saturating_sub(1).min(16);
    config
        .retry_initial_delay
        .saturating_mul(multiplier)
        .min(config.retry_max_delay)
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

fn repository_error(error: contract::ApiError) -> GitHubFetchError {
    GitHubFetchError {
        class: GitHubSyncErrorClass::InvalidResponse,
        status: None,
        retry_after_seconds: None,
        rate_limit_reset_at: None,
        rate_limit_remaining: None,
        request_id: None,
        message: error.to_string(),
    }
}
