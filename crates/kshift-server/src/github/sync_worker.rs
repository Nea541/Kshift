use std::{collections::BTreeSet, sync::Arc, time::Duration};

use chrono::Utc;
use domain::integration::{GitHubFreshness, GitHubObjectKind, GitHubSyncErrorClass};
use tokio::{sync::Semaphore, task::JoinHandle};
use tokio_util::sync::CancellationToken;
use uuid::Uuid;

use crate::{config::GitHubIntegrationConfig, github::repository};

use super::{
    client::installation_access_token,
    model::{
        GitHubCredentials, GitHubFetchError, GitHubFetchRequest, GitHubFetchResponse,
        GitHubObjectPage, GitHubRemoteConfig, GitHubSource,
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
        let trigger = if work.reconcile_requested {
            work.reconcile_reason.as_deref().unwrap_or("reconcile")
        } else {
            "poll"
        };
        let run_id =
            repository::begin_sync_run(&self.pool, work.binding.id, mode, scan_generation, trigger)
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
        let mut observed_objects = BTreeSet::new();
        for kind in streams {
            expected.push((kind.as_str(), "all"));
            let cursor = repository::load_cursor(&self.pool, work.binding.id, kind, "all")
                .await
                .map_err(repository_error)?
                .filter(|(_, _, _, generation)| {
                    mode == "incremental" || *generation == scan_generation
                })
                .and_then(|(cursor, _, _, _)| cursor);
            let mut page_cursor = cursor;
            let mut pages = 0_u32;
            loop {
                if pages >= self.config.max_pages_per_run {
                    break;
                }
                let request = match kind {
                    GitHubObjectKind::Issue => GitHubFetchRequest::Issues {
                        full_name: work.binding.full_name.clone(),
                        cursor: page_cursor.clone(),
                        since,
                        limit: self.config.page_size,
                    },
                    GitHubObjectKind::Discussion => GitHubFetchRequest::Discussions {
                        full_name: work.binding.full_name.clone(),
                        cursor: page_cursor.clone(),
                        limit: self.config.page_size,
                    },
                    GitHubObjectKind::PullRequest => GitHubFetchRequest::PullRequests {
                        full_name: work.binding.full_name.clone(),
                        cursor: page_cursor.clone(),
                        limit: self.config.page_size,
                    },
                    GitHubObjectKind::Commit => GitHubFetchRequest::Commits {
                        full_name: work.binding.full_name.clone(),
                        branch: work.binding.default_branch.clone(),
                        since: since.or_else(|| Some(Utc::now() - chrono::Duration::days(90))),
                        cursor: page_cursor.clone(),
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
                self.hydrate_nested(
                    remote,
                    credentials,
                    kind,
                    &work.binding.full_name,
                    &mut page,
                )
                .await?;
                observed_objects.extend(page.objects.iter().map(|object| {
                    (
                        object.kind.as_str().to_owned(),
                        object.external_object_id.clone(),
                    )
                }));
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
                pages += 1;
                if page.exhausted || page.next_cursor.is_none() {
                    break;
                }
                page_cursor = page.next_cursor;
            }
        }
        let observed_objects = observed_objects.into_iter().collect::<Vec<_>>();
        repository::finalize_stream_run(
            &self.pool,
            work.binding.id,
            run_id,
            scan_generation,
            mode,
            &expected,
            &observed_objects,
            self.retention_days(),
            work.reconcile_requested_at,
            self.config
                .poll_interval
                .as_secs()
                .try_into()
                .unwrap_or(300),
        )
        .await
        .map_err(repository_error)?;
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
        match kind {
            GitHubObjectKind::Issue => {
                for issue in &mut page.objects {
                    let Some(number) = issue
                        .metadata
                        .get("number")
                        .and_then(serde_json::Value::as_u64)
                    else {
                        continue;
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
                        let mut cursor = None;
                        let mut complete = false;
                        for _ in 0..self.config.max_pages_per_run {
                            let full_name = full_name.to_owned();
                            let limit = self.config.page_size;
                            let request = if kind == "parent_of" {
                                GitHubFetchRequest::SubIssues {
                                    full_name,
                                    issue_number: number,
                                    cursor,
                                    limit,
                                }
                            } else {
                                GitHubFetchRequest::BlockedBy {
                                    full_name,
                                    issue_number: number,
                                    cursor,
                                    limit,
                                }
                            };
                            let GitHubFetchResponse::Objects(nested) =
                                self.fetch(remote, credentials, request).await?
                            else {
                                return Err(invalid_response(
                                    "issue relation request returned invalid response",
                                ));
                            };
                            truncated |= nested.relations_truncated;
                            relations.extend(nested.relations);
                            cursor = nested.next_cursor;
                            complete = cursor.is_none() && nested.exhausted;
                            if complete || cursor.is_none() || relations.len() >= 500 {
                                break;
                            }
                        }
                        truncated |= !complete;
                    }
                    relations.sort_unstable_by(|a, b| {
                        (&a.relation_kind, &a.target_external_object_id)
                            .cmp(&(&b.relation_kind, &b.target_external_object_id))
                    });
                    relations.dedup();
                    truncated |= relations.len() > 500;
                    relations.truncate(500);
                    issue.metadata["native_relations"] = serde_json::Value::Array(relations.iter().map(|relation| {
                        serde_json::json!({
                            "authority": "github_native", "kind": relation.relation_kind,
                            "target_kind": "issue", "target_external_object_id": relation.target_external_object_id,
                        })
                    }).collect());
                    issue.metadata["native_relations_truncated"] =
                        serde_json::Value::Bool(truncated);
                    page.relations.extend(relations);
                }
            }
            GitHubObjectKind::PullRequest => {
                let mut nested_objects = Vec::new();
                for pull in &mut page.objects {
                    let Some(number) = pull
                        .metadata
                        .get("number")
                        .and_then(serde_json::Value::as_u64)
                    else {
                        continue;
                    };
                    let mut review_cursor = None;
                    let mut reviews_complete = false;
                    for _ in 0..self.config.max_pages_per_run {
                        let response = self
                            .fetch(
                                remote,
                                credentials,
                                GitHubFetchRequest::PullRequestReviews {
                                    full_name: full_name.to_owned(),
                                    number,
                                    cursor: review_cursor.clone(),
                                    limit: self.config.page_size,
                                },
                            )
                            .await?;
                        let GitHubFetchResponse::Objects(review_page) = response else {
                            return Err(invalid_response(
                                "review request returned invalid response",
                            ));
                        };
                        nested_objects.extend(review_page.objects);
                        reviews_complete =
                            review_page.next_cursor.is_none() && review_page.exhausted;
                        if review_page.next_cursor.is_none() {
                            break;
                        }
                        review_cursor = review_page.next_cursor;
                    }
                    pull.metadata["reviews_complete"] = serde_json::Value::Bool(reviews_complete);
                    if let Some(head_sha) = pull
                        .metadata
                        .get("head_sha")
                        .and_then(serde_json::Value::as_str)
                    {
                        let mut check_cursor = None;
                        let mut checks_complete = false;
                        let mut ids = Vec::new();
                        for _ in 0..self.config.max_pages_per_run {
                            let response = self
                                .fetch(
                                    remote,
                                    credentials,
                                    GitHubFetchRequest::CheckRuns {
                                        full_name: full_name.to_owned(),
                                        git_ref: head_sha.to_owned(),
                                        cursor: check_cursor.clone(),
                                        limit: self.config.page_size,
                                    },
                                )
                                .await?;
                            let GitHubFetchResponse::Objects(check_page) = response else {
                                return Err(invalid_response(
                                    "check request returned invalid response",
                                ));
                            };
                            ids.extend(
                                check_page
                                    .objects
                                    .iter()
                                    .map(|check| check.external_object_id.clone()),
                            );
                            nested_objects.extend(check_page.objects);
                            checks_complete =
                                check_page.next_cursor.is_none() && check_page.exhausted;
                            if check_page.next_cursor.is_none() || ids.len() >= 500 {
                                break;
                            }
                            check_cursor = check_page.next_cursor;
                        }
                        ids.sort_unstable();
                        ids.dedup();
                        checks_complete &= ids.len() <= 500;
                        ids.truncate(500);
                        pull.metadata["check_run_ids"] = serde_json::json!(ids);
                        pull.metadata["checks_complete"] = serde_json::Value::Bool(checks_complete);
                    }
                }
                page.objects.extend(nested_objects);
            }
            _ => {}
        }
        Ok(())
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
