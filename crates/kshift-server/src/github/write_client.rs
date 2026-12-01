use chrono::DateTime;
use domain::{
    github_write::{
        GitHubMutation, GitHubMutationKind, GitHubOperationErrorClass, GitHubOperationResult,
    },
    integration::GitHubObjectKind,
};
use reqwest::{Method, Response, StatusCode};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};

use super::{
    client::ReqwestGitHubSource,
    model::{
        GitHubCredentials, GitHubRemoteConfig, GitHubWriteFailure, GitHubWriteOutcome,
        GitHubWriteRequest, GitHubWriteSource, GitHubWriteTarget,
    },
};

#[async_trait::async_trait]
impl GitHubWriteSource for ReqwestGitHubSource {
    async fn execute_write(
        &self,
        config: &GitHubRemoteConfig,
        credentials: &GitHubCredentials,
        request: GitHubWriteRequest,
    ) -> GitHubWriteOutcome {
        let Some(user_token) = credentials.user_token.as_ref() else {
            return rejected(
                GitHubOperationErrorClass::AuthorizationRequired,
                None,
                "user GitHub authorization is required for writes".to_owned(),
                false,
            );
        };
        let marker = request.operation_marker.clone();
        let result = match &request.mutation {
            GitHubMutation::CreateIssue {
                title,
                body_markdown,
                labels,
                assignee_logins,
                milestone_number,
            } => {
                let body = append_marker(body_markdown, &marker);
                self.rest_json(
                    Method::POST,
                    format!(
                        "{}/repos/{}/issues",
                        config.rest_base.trim_end_matches('/'),
                        request.full_name
                    ),
                    user_token.as_str(),
                    Some(json!({
                        "title": title,
                        "body": body,
                        "labels": labels,
                        "assignees": assignee_logins,
                        "milestone": milestone_number,
                    })),
                )
                .await
            }
            GitHubMutation::CreateDiscussion {
                category_id,
                title,
                body_markdown,
            } => {
                let body = append_marker(body_markdown, &marker);
                self.graphql_mutation(
                    config,
                    user_token.as_str(),
                    r#"mutation($input:CreateDiscussionInput!){createDiscussion(input:$input){discussion{id number url title body updatedAt}}}"#,
                    json!({
                        "input": {
                            "repositoryId": request.repository_node_id,
                            "categoryId": category_id,
                            "title": title,
                            "body": body,
                            "clientMutationId": request.operation_id.to_string(),
                        }
                    }),
                )
                .await
                .map(|value| {
                    value
                        .pointer("/data/createDiscussion/discussion")
                        .cloned()
                        .unwrap_or(value)
                })
            }
            GitHubMutation::AddComment { body_markdown, .. } => {
                let target = request.target.as_ref();
                let body = append_marker(body_markdown, &marker);
                if target.is_some_and(|target| target.kind == GitHubObjectKind::Discussion) {
                    self.graphql_mutation(
                        config,
                        user_token.as_str(),
                        r#"mutation($input:AddDiscussionCommentInput!){addDiscussionComment(input:$input){comment{id url body createdAt updatedAt}}}"#,
                        json!({
                            "input": {
                                "discussionId": target.unwrap().external_object_id,
                                "body": body,
                                "clientMutationId": request.operation_id.to_string(),
                            }
                        }),
                    )
                    .await
                    .map(|value| {
                        value
                            .pointer("/data/addDiscussionComment/comment")
                            .cloned()
                            .unwrap_or(value)
                    })
                } else {
                    let number = match require_number(target) {
                        Ok(number) => number,
                        Err(failure) => return outcome_from_failure(failure),
                    };
                    self.rest_json(
                        Method::POST,
                        format!(
                            "{}/repos/{}/issues/{number}/comments",
                            config.rest_base.trim_end_matches('/'),
                            request.full_name
                        ),
                        user_token.as_str(),
                        Some(json!({"body": body})),
                    )
                    .await
                }
            }
            GitHubMutation::SetLabels { labels, .. } => {
                return self
                    .patch_issue_and_read_back(
                        config,
                        user_token.as_str(),
                        &request,
                        json!({"labels": labels}),
                    )
                    .await;
            }
            GitHubMutation::SetAssignees {
                assignee_logins, ..
            } => {
                return self
                    .patch_issue_and_read_back(
                        config,
                        user_token.as_str(),
                        &request,
                        json!({"assignees": assignee_logins}),
                    )
                    .await;
            }
            GitHubMutation::SetMilestone {
                milestone_number, ..
            } => {
                return self
                    .patch_issue_and_read_back(
                        config,
                        user_token.as_str(),
                        &request,
                        json!({"milestone": milestone_number}),
                    )
                    .await;
            }
            GitHubMutation::SetState { state, .. } => {
                return self
                    .patch_issue_and_read_back(
                        config,
                        user_token.as_str(),
                        &request,
                        json!({"state": state.as_str()}),
                    )
                    .await;
            }
            GitHubMutation::CreatePullRequest {
                title,
                body_markdown,
                head_ref,
                base_ref,
                draft,
            } => {
                let body = append_marker(body_markdown, &marker);
                self.rest_json(
                    Method::POST,
                    format!(
                        "{}/repos/{}/pulls",
                        config.rest_base.trim_end_matches('/'),
                        request.full_name
                    ),
                    user_token.as_str(),
                    Some(json!({
                        "title": title,
                        "body": body,
                        "head": head_ref,
                        "base": base_ref,
                        "draft": draft,
                    })),
                )
                .await
            }
        };
        match result {
            Ok(value) => confirmed_from_value(&request, value),
            Err(failure) => outcome_from_failure(failure),
        }
    }

    async fn reconcile_write(
        &self,
        config: &GitHubRemoteConfig,
        credentials: &GitHubCredentials,
        request: GitHubWriteRequest,
    ) -> GitHubWriteOutcome {
        let Some(user_token) = credentials.user_token.as_ref() else {
            return rejected(
                GitHubOperationErrorClass::AuthorizationRequired,
                None,
                "user GitHub authorization is required for reconciliation".to_owned(),
                false,
            );
        };
        match &request.mutation {
            GitHubMutation::CreateIssue { .. } => {
                let response = self
                    .rest_json(
                        Method::GET,
                        format!(
                            "{}/repos/{}/issues?state=all&per_page=100",
                            config.rest_base.trim_end_matches('/'),
                            request.full_name
                        ),
                        user_token.as_str(),
                        None,
                    )
                    .await;
                reconcile_marker_list(response, &request.operation_marker, &request)
            }
            GitHubMutation::CreatePullRequest { .. } => {
                let response = self
                    .rest_json(
                        Method::GET,
                        format!(
                            "{}/repos/{}/pulls?state=all&per_page=100",
                            config.rest_base.trim_end_matches('/'),
                            request.full_name
                        ),
                        user_token.as_str(),
                        None,
                    )
                    .await;
                reconcile_marker_list(response, &request.operation_marker, &request)
            }
            GitHubMutation::AddComment { .. } => {
                let Some(target) = request.target.as_ref() else {
                    return unknown("comment target is unavailable".to_owned());
                };
                if target.kind == GitHubObjectKind::Discussion {
                    let response = self
                        .graphql_mutation(
                            config,
                            user_token.as_str(),
                            r#"query($id:ID!){node(id:$id){... on Discussion {comments(first:100){nodes{id url body createdAt updatedAt}}}}}"#,
                            json!({"id": target.external_object_id}),
                        )
                        .await;
                    return match response {
                        Ok(value) => {
                            let nodes = value
                                .pointer("/data/node/comments/nodes")
                                .and_then(Value::as_array)
                                .cloned()
                                .unwrap_or_default();
                            nodes
                                .iter()
                                .find(|node| {
                                    node.get("body")
                                        .and_then(Value::as_str)
                                        .is_some_and(|body| {
                                            body.contains(&request.operation_marker)
                                        })
                                })
                                .map(|node| confirmed_from_value(&request, node.clone()))
                                .unwrap_or_else(|| {
                                    unknown("discussion comment marker was not found".to_owned())
                                })
                        }
                        Err(failure) => outcome_from_failure(failure),
                    };
                }
                let Some(number) = target.number else {
                    return unknown("comment target number is unavailable".to_owned());
                };
                let response = self
                    .rest_json(
                        Method::GET,
                        format!(
                            "{}/repos/{}/issues/{number}/comments?per_page=100",
                            config.rest_base.trim_end_matches('/'),
                            request.full_name
                        ),
                        user_token.as_str(),
                        None,
                    )
                    .await;
                reconcile_marker_list(response, &request.operation_marker, &request)
            }
            GitHubMutation::CreateDiscussion { .. } => {
                let response = self
                    .graphql_mutation(
                        config,
                        user_token.as_str(),
                        r#"query($owner:String!,$name:String!){repository(owner:$owner,name:$name){discussions(first:100,orderBy:{field:UPDATED_AT,direction:DESC}){nodes{id number url title body updatedAt}}}}"#,
                        json!({
                            "owner": request.full_name.split_once('/').map(|v| v.0).unwrap_or_default(),
                            "name": request.full_name.split_once('/').map(|v| v.1).unwrap_or_default(),
                        }),
                    )
                    .await;
                match response {
                    Ok(value) => {
                        let nodes = value
                            .pointer("/data/repository/discussions/nodes")
                            .and_then(Value::as_array)
                            .cloned()
                            .unwrap_or_default();
                        nodes
                            .iter()
                            .find(|node| {
                                node.get("body")
                                    .and_then(Value::as_str)
                                    .is_some_and(|body| body.contains(&request.operation_marker))
                            })
                            .map(|node| confirmed_from_value(&request, node.clone()))
                            .unwrap_or_else(|| {
                                unknown("discussion marker was not found".to_owned())
                            })
                    }
                    Err(failure) => outcome_from_failure(failure),
                }
            }
            _ => {
                let Some(target) = request.target.as_ref() else {
                    return unknown("target is unavailable".to_owned());
                };
                let Some(number) = target.number else {
                    return unknown("target number is unavailable".to_owned());
                };
                let response = self
                    .rest_json(
                        Method::GET,
                        format!(
                            "{}/repos/{}/issues/{number}",
                            config.rest_base.trim_end_matches('/'),
                            request.full_name
                        ),
                        user_token.as_str(),
                        None,
                    )
                    .await;
                match response {
                    Ok(value) if mutation_matches(&request.mutation, &value) => {
                        confirmed_from_value(&request, value)
                    }
                    Ok(_) => unknown("target does not yet match the requested state".to_owned()),
                    Err(failure) => outcome_from_failure(failure),
                }
            }
        }
    }
}

impl ReqwestGitHubSource {
    async fn patch_issue(
        &self,
        config: &GitHubRemoteConfig,
        token: &str,
        request: &GitHubWriteRequest,
        patch: Value,
    ) -> Result<Value, GitHubWriteFailure> {
        let number = require_number(request.target.as_ref())?;
        self.rest_json(
            Method::PATCH,
            format!(
                "{}/repos/{}/issues/{number}",
                config.rest_base.trim_end_matches('/'),
                request.full_name
            ),
            token,
            Some(patch),
        )
        .await
    }

    async fn patch_issue_and_read_back(
        &self,
        config: &GitHubRemoteConfig,
        token: &str,
        request: &GitHubWriteRequest,
        patch: Value,
    ) -> GitHubWriteOutcome {
        match self.patch_issue(config, token, request, patch).await {
            Ok(_) => {}
            Err(failure) => return outcome_from_failure(failure),
        }
        let number = match require_number(request.target.as_ref()) {
            Ok(number) => number,
            Err(failure) => return outcome_from_failure(failure),
        };
        match self
            .rest_json(
                Method::GET,
                format!(
                    "{}/repos/{}/issues/{number}",
                    config.rest_base.trim_end_matches('/'),
                    request.full_name
                ),
                token,
                None,
            )
            .await
        {
            Ok(value) if mutation_matches(&request.mutation, &value) => {
                confirmed_from_value(request, value)
            }
            Ok(_) => unknown("write was acknowledged but read-back does not match".to_owned()),
            Err(failure) => GitHubWriteOutcome::Unknown(GitHubWriteFailure {
                class: GitHubOperationErrorClass::Ambiguous,
                http_status: failure.http_status,
                github_request_id: failure.github_request_id,
                retry_after_seconds: failure.retry_after_seconds,
                rate_limit_reset_at: failure.rate_limit_reset_at,
                message: format!(
                    "write was acknowledged but read-back failed: {}",
                    failure.message
                ),
                retryable: false,
                response_sha256: failure.response_sha256,
            }),
        }
    }

    async fn rest_json(
        &self,
        method: Method,
        url: String,
        token: &str,
        body: Option<Value>,
    ) -> Result<Value, GitHubWriteFailure> {
        let _permit = self
            .request_slots
            .acquire()
            .await
            .map_err(|_| GitHubWriteFailure {
                class: GitHubOperationErrorClass::Transient,
                http_status: None,
                github_request_id: None,
                retry_after_seconds: None,
                rate_limit_reset_at: None,
                message: "GitHub write concurrency semaphore closed".to_owned(),
                retryable: true,
                response_sha256: None,
            })?;
        let mut request = self
            .client
            .request(method, &url)
            .header(reqwest::header::AUTHORIZATION, format!("Bearer {token}"))
            .header(reqwest::header::ACCEPT, "application/vnd.github+json")
            .header("X-GitHub-Api-Version", "2022-11-28");
        if let Some(body) = body {
            request = request.json(&body);
        }
        let response = request.send().await.map_err(classify_write_reqwest)?;
        if !response.status().is_success() {
            return Err(classify_write_response(response, token).await);
        }
        let bytes = response.bytes().await.map_err(classify_write_reqwest)?;
        serde_json::from_slice(&bytes).map_err(|_| GitHubWriteFailure {
            class: GitHubOperationErrorClass::Unknown,
            http_status: None,
            github_request_id: None,
            retry_after_seconds: None,
            rate_limit_reset_at: None,
            message: "GitHub write response was invalid JSON".to_owned(),
            retryable: false,
            response_sha256: Some(digest(&bytes)),
        })
    }

    async fn graphql_mutation(
        &self,
        config: &GitHubRemoteConfig,
        token: &str,
        query: &str,
        variables: Value,
    ) -> Result<Value, GitHubWriteFailure> {
        let value = self
            .rest_json(
                Method::POST,
                config.graphql_url.clone(),
                token,
                Some(json!({"query": query, "variables": variables})),
            )
            .await?;
        if let Some(errors) = value.get("errors").and_then(Value::as_array) {
            if !errors.is_empty() {
                let message = errors
                    .iter()
                    .filter_map(|error| error.get("message").and_then(Value::as_str))
                    .collect::<Vec<_>>()
                    .join("; ");
                let class = if message.to_ascii_lowercase().contains("rate limit") {
                    GitHubOperationErrorClass::RateLimited
                } else if message.to_ascii_lowercase().contains("not found") {
                    GitHubOperationErrorClass::Validation
                } else if message.to_ascii_lowercase().contains("forbidden") {
                    GitHubOperationErrorClass::PermissionDenied
                } else {
                    GitHubOperationErrorClass::Validation
                };
                return Err(GitHubWriteFailure {
                    class,
                    http_status: Some(200),
                    github_request_id: None,
                    retry_after_seconds: None,
                    rate_limit_reset_at: None,
                    message: sanitize(&message, Some(token)),
                    retryable: class == GitHubOperationErrorClass::RateLimited,
                    response_sha256: Some(digest(value.to_string().as_bytes())),
                });
            }
        }
        Ok(value)
    }
}

fn require_number(target: Option<&GitHubWriteTarget>) -> Result<u64, GitHubWriteFailure> {
    target
        .and_then(|target| target.number)
        .ok_or_else(|| GitHubWriteFailure {
            class: GitHubOperationErrorClass::Validation,
            http_status: None,
            github_request_id: None,
            retry_after_seconds: None,
            rate_limit_reset_at: None,
            message: "GitHub target number is unavailable".to_owned(),
            retryable: false,
            response_sha256: None,
        })
}

fn confirmed_from_value(request: &GitHubWriteRequest, value: Value) -> GitHubWriteOutcome {
    let external_id = string_field(
        &value,
        &["node_id", "id", "sha"],
        request
            .target
            .as_ref()
            .map(|target| target.external_object_id.as_str()),
    );
    let number = value.get("number").and_then(Value::as_u64);
    let url = string_field(&value, &["html_url", "url"], None);
    let source_version = string_field(
        &value,
        &["updated_at", "updatedAt", "created_at", "createdAt", "sha"],
        Some(request.operation_id.to_string().as_str()),
    );
    let bytes = serde_json::to_vec(&value).unwrap_or_default();
    GitHubWriteOutcome::Confirmed(GitHubOperationResult {
        external_object_id: external_id,
        external_number: number,
        source_url: url,
        source_version,
        summary: json!({
            "mutation": request.mutation.kind().as_str(),
            "number": number,
            "title": value.get("title"),
        }),
        response_sha256: digest(&bytes),
    })
}

fn reconcile_marker_list(
    response: Result<Value, GitHubWriteFailure>,
    marker: &str,
    request: &GitHubWriteRequest,
) -> GitHubWriteOutcome {
    match response {
        Ok(value) => value
            .as_array()
            .and_then(|items| {
                items.iter().find(|item| {
                    item.get("body")
                        .and_then(Value::as_str)
                        .is_some_and(|body| body.contains(marker))
                })
            })
            .cloned()
            .map(|value| confirmed_from_value(request, value))
            .unwrap_or_else(|| unknown("operation marker was not found".to_owned())),
        Err(failure) => outcome_from_failure(failure),
    }
}

fn outcome_from_failure(failure: GitHubWriteFailure) -> GitHubWriteOutcome {
    if matches!(
        failure.class,
        GitHubOperationErrorClass::Ambiguous | GitHubOperationErrorClass::Unknown
    ) {
        GitHubWriteOutcome::Unknown(failure)
    } else {
        GitHubWriteOutcome::Rejected(failure)
    }
}

fn rejected(
    class: GitHubOperationErrorClass,
    status: Option<u16>,
    message: String,
    retryable: bool,
) -> GitHubWriteOutcome {
    GitHubWriteOutcome::Rejected(GitHubWriteFailure {
        class,
        http_status: status,
        github_request_id: None,
        retry_after_seconds: None,
        rate_limit_reset_at: None,
        message,
        retryable,
        response_sha256: None,
    })
}

fn unknown(message: String) -> GitHubWriteOutcome {
    GitHubWriteOutcome::Unknown(GitHubWriteFailure {
        class: GitHubOperationErrorClass::Unknown,
        http_status: None,
        github_request_id: None,
        retry_after_seconds: None,
        rate_limit_reset_at: None,
        message,
        retryable: false,
        response_sha256: None,
    })
}

fn classify_write_reqwest(error: reqwest::Error) -> GitHubWriteFailure {
    let class = if error.is_connect() {
        GitHubOperationErrorClass::Transient
    } else if error.is_timeout() || error.is_request() || error.is_body() {
        GitHubOperationErrorClass::Ambiguous
    } else {
        GitHubOperationErrorClass::Unknown
    };
    GitHubWriteFailure {
        class,
        http_status: error.status().map(|status| status.as_u16()),
        github_request_id: None,
        retry_after_seconds: None,
        rate_limit_reset_at: None,
        message: sanitize(&error.to_string(), None),
        retryable: class == GitHubOperationErrorClass::Transient,
        response_sha256: None,
    }
}

async fn classify_write_response(response: Response, token: &str) -> GitHubWriteFailure {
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
    let retry_after_seconds = headers
        .get(reqwest::header::RETRY_AFTER)
        .and_then(|value| value.to_str().ok())
        .and_then(|value| value.parse::<u32>().ok());
    let reset_at = headers
        .get("x-ratelimit-reset")
        .and_then(|value| value.to_str().ok())
        .and_then(|value| value.parse::<i64>().ok())
        .and_then(|value| DateTime::from_timestamp(value, 0));
    let body = response.bytes().await.unwrap_or_default();
    let class = match status {
        StatusCode::UNAUTHORIZED => GitHubOperationErrorClass::AuthorizationRequired,
        StatusCode::FORBIDDEN if remaining == Some(0) || retry_after_seconds.is_some() => {
            GitHubOperationErrorClass::RateLimited
        }
        StatusCode::FORBIDDEN => GitHubOperationErrorClass::PermissionDenied,
        StatusCode::TOO_MANY_REQUESTS => GitHubOperationErrorClass::RateLimited,
        StatusCode::CONFLICT => GitHubOperationErrorClass::Conflict,
        StatusCode::UNPROCESSABLE_ENTITY => GitHubOperationErrorClass::Validation,
        status if status.is_server_error() => GitHubOperationErrorClass::Ambiguous,
        _ => GitHubOperationErrorClass::Validation,
    };
    GitHubWriteFailure {
        class,
        http_status: Some(status.as_u16()),
        github_request_id: request_id,
        retry_after_seconds,
        rate_limit_reset_at: reset_at,
        message: sanitize(&String::from_utf8_lossy(&body), Some(token)),
        retryable: class == GitHubOperationErrorClass::RateLimited,
        response_sha256: Some(digest(&body)),
    }
}

fn mutation_matches(mutation: &GitHubMutation, value: &Value) -> bool {
    match mutation {
        GitHubMutation::SetLabels { labels, .. } => {
            sorted_strings(value.get("labels"), "name") == sorted(labels)
        }
        GitHubMutation::SetAssignees {
            assignee_logins, ..
        } => sorted_strings(value.get("assignees"), "login") == sorted(assignee_logins),
        GitHubMutation::SetMilestone {
            milestone_number, ..
        } => value.pointer("/milestone/number").and_then(Value::as_i64) == *milestone_number,
        GitHubMutation::SetState { state, .. } => {
            value.get("state").and_then(Value::as_str) == Some(state.as_str())
        }
        _ => false,
    }
}

fn sorted_strings(value: Option<&Value>, field: &str) -> Vec<String> {
    let mut values = value
        .and_then(Value::as_array)
        .map(|values| {
            values
                .iter()
                .filter_map(|value| value.get(field).and_then(Value::as_str))
                .map(str::to_owned)
                .collect::<Vec<_>>()
        })
        .unwrap_or_default();
    values.sort();
    values
}

fn sorted(values: &[String]) -> Vec<String> {
    let mut values = values.to_vec();
    values.sort();
    values
}

fn string_field(value: &Value, fields: &[&str], fallback: Option<&str>) -> String {
    fields
        .iter()
        .find_map(|field| value.get(*field).and_then(Value::as_str))
        .map(str::to_owned)
        .or_else(|| fallback.map(str::to_owned))
        .unwrap_or_default()
}

fn append_marker(body: &str, marker: &str) -> String {
    if body.contains(marker) {
        body.to_owned()
    } else if body.is_empty() {
        marker.to_owned()
    } else {
        format!("{body}\n\n{marker}")
    }
}

fn digest(bytes: &[u8]) -> [u8; 32] {
    Sha256::digest(bytes).into()
}

fn sanitize(value: &str, secret: Option<&str>) -> String {
    let redacted = secret.filter(|secret| !secret.is_empty()).map_or_else(
        || value.to_owned(),
        |secret| value.replace(secret, "[REDACTED]"),
    );
    redacted
        .chars()
        .filter(|character| !character.is_control())
        .take(512)
        .collect::<String>()
        .trim()
        .to_owned()
}

#[allow(dead_code)]
fn _kind_for_test(kind: GitHubMutationKind) -> &'static str {
    kind.as_str()
}
