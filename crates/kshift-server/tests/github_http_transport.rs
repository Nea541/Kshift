use std::{sync::Arc, time::Duration};

use domain::{
    github_write::{GitHubMutation, GitHubOperationErrorClass},
    integration::{GitHubObjectKind, GitHubSyncErrorClass},
};
use kshift_server::github::{
    model::{
        GitHubCredentials, GitHubFetchRequest, GitHubFetchResponse, GitHubRemoteConfig,
        GitHubSource, GitHubWriteOutcome, GitHubWriteRequest, GitHubWriteSource, GitHubWriteTarget,
    },
    secret::InMemorySecretResolver,
    sync_worker::{AppInstallationTokenSource, InstallationTokenSource},
};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::TcpListener,
};

async fn serve_once(
    status: &str,
    headers: &[(&str, &str)],
    body: &'static str,
) -> (String, tokio::task::JoinHandle<String>) {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = listener.local_addr().unwrap();
    let status = status.to_owned();
    let headers = headers
        .iter()
        .map(|(name, value)| format!("{name}: {value}\r\n"))
        .collect::<String>();
    let task = tokio::spawn(async move {
        let (mut socket, _) = listener.accept().await.unwrap();
        let mut request = vec![0_u8; 8192];
        let count = socket.read(&mut request).await.unwrap();
        let request = String::from_utf8_lossy(&request[..count]).to_string();
        let response = format!(
            "HTTP/1.1 {status}\r\n{headers}Content-Length: {}\r\nConnection: close\r\n\r\n{body}",
            body.len()
        );
        socket.write_all(response.as_bytes()).await.unwrap();
        socket.shutdown().await.unwrap();
        request
    });
    (format!("http://{address}"), task)
}

async fn serve_sequence(
    responses: Vec<&'static str>,
) -> (String, tokio::task::JoinHandle<Vec<String>>) {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = listener.local_addr().unwrap();
    let task = tokio::spawn(async move {
        let mut requests = Vec::with_capacity(responses.len());
        for body in responses {
            let (mut socket, _) = listener.accept().await.unwrap();
            let mut request = vec![0_u8; 16384];
            let count = socket.read(&mut request).await.unwrap();
            requests.push(String::from_utf8_lossy(&request[..count]).to_string());
            let response = format!(
                "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
                body.len()
            );
            socket.write_all(response.as_bytes()).await.unwrap();
            socket.shutdown().await.unwrap();
        }
        requests
    });
    (format!("http://{address}"), task)
}

fn config(base: String) -> GitHubRemoteConfig {
    GitHubRemoteConfig {
        host: "github.com".to_owned(),
        web_base: "https://github.com".to_owned(),
        rest_base: base.clone(),
        graphql_url: format!("{base}/graphql"),
        app_id: 1,
        client_id: "client-id".to_owned(),
        installation_id: 2,
        app_private_key_ref: "unused".to_owned(),
        user_agent: "Kshift-Test/1.0".to_owned(),
        capability_profile: "github.com-v1".to_owned(),
    }
}

fn credentials() -> GitHubCredentials {
    GitHubCredentials {
        installation_token: zeroize::Zeroizing::new("installation-token".to_owned()),
        user_token: Some(zeroize::Zeroizing::new("user-token".to_owned())),
        github_login: Some("octocat".to_owned()),
    }
}

#[tokio::test]
async fn reqwest_source_sends_auth_and_normalizes_repository_json() {
    let (base, request) = serve_once(
        "200 OK",
        &[("Content-Type", "application/json")],
        r#"{"id":42,"full_name":"wyz541/Kshift","visibility":"private","default_branch":"main","archived":false,"html_url":"https://github.com/wyz541/Kshift","updated_at":"2026-12-01T00:00:00Z","node_id":"R_1"}"#,
    )
    .await;
    let source = kshift_server::github::ReqwestGitHubSource::new(
        Duration::from_secs(5),
        1,
        "Kshift-Test/1.0",
    )
    .unwrap();
    let response = source
        .fetch(
            &config(base),
            &credentials(),
            GitHubFetchRequest::Repository {
                full_name: "wyz541/Kshift".to_owned(),
            },
        )
        .await
        .unwrap();
    let GitHubFetchResponse::Repository(repository) = response else {
        panic!("expected repository response");
    };
    assert_eq!(repository.repository_id, 42);
    assert_eq!(repository.full_name, "wyz541/Kshift");
    let request = request.await.unwrap();
    assert!(request.starts_with("GET /repos/wyz541/Kshift HTTP/1.1"));
    assert!(request
        .to_ascii_lowercase()
        .contains("authorization: bearer installation-token"));
}

#[tokio::test]
async fn reqwest_source_classifies_secondary_rate_limit_without_leaking_body_to_logs() {
    let (base, _request) = serve_once(
        "403 Forbidden",
        &[("Retry-After", "17"), ("X-GitHub-Request-Id", "req-1")],
        r#"{"message":"secondary rate limit"}"#,
    )
    .await;
    let source = kshift_server::github::ReqwestGitHubSource::new(
        Duration::from_secs(5),
        1,
        "Kshift-Test/1.0",
    )
    .unwrap();
    let error = source
        .fetch(
            &config(base),
            &credentials(),
            GitHubFetchRequest::InstallationRepositories {
                cursor: None,
                limit: 10,
            },
        )
        .await
        .unwrap_err();
    assert_eq!(error.class, GitHubSyncErrorClass::RateLimited);
    assert_eq!(error.retry_after_seconds, Some(17));
    assert_eq!(error.request_id.as_deref(), Some("req-1"));
}

#[tokio::test]
async fn commit_backfill_uses_one_list_request_without_n_plus_one_details() {
    let (base, request) = serve_once(
        "200 OK",
        &[("Content-Type", "application/json")],
        r#"[
          {
            "sha":"aaa",
            "html_url":"https://github.com/wyz541/Kshift/commit/aaa",
            "parents":[],
            "commit":{"message":"first","author":{"name":"A"},"committer":{"date":"2026-12-08T00:00:00Z"}}
          },
          {
            "sha":"bbb",
            "html_url":"https://github.com/wyz541/Kshift/commit/bbb",
            "parents":[{"sha":"aaa"}],
            "commit":{"message":"second","author":{"name":"B"},"committer":{"date":"2026-12-08T00:01:00Z"}}
          }
        ]"#,
    )
    .await;
    let source = kshift_server::github::ReqwestGitHubSource::new(
        Duration::from_secs(5),
        1,
        "Kshift-Test/1.0",
    )
    .unwrap();
    let response = source
        .fetch(
            &config(base),
            &credentials(),
            GitHubFetchRequest::Commits {
                full_name: "wyz541/Kshift".to_owned(),
                branch: "main".to_owned(),
                since: None,
                cursor: None,
                limit: 50,
            },
        )
        .await
        .unwrap();
    let GitHubFetchResponse::Objects(page) = response else {
        panic!("expected commit page");
    };
    assert_eq!(page.objects.len(), 2);
    assert!(page.objects.iter().all(|commit| {
        commit.metadata["files_loaded"] == false && commit.metadata["files_truncated"] == true
    }));
    let request = request.await.unwrap();
    assert!(request.starts_with("GET /repos/wyz541/Kshift/commits?"));
    assert!(!request.starts_with("GET /repos/wyz541/Kshift/commits/aaa"));
}

#[tokio::test]
async fn commit_source_reader_fetches_file_summary_on_demand() {
    let body = r#"{
      "sha":"aaa",
      "html_url":"https://github.com/wyz541/Kshift/commit/aaa",
      "parents":[{"sha":"parent"}],
      "commit":{"message":"Add import progress\n\nExplain the change.","author":{"name":"A"},"committer":{"date":"2026-12-08T00:00:00Z"}},
      "files":[{"filename":"client.rs","status":"modified","additions":7,"deletions":2,"changes":9}]
    }"#;
    let (base, request) = serve_once("200 OK", &[("Content-Type", "application/json")], body).await;
    let source = kshift_server::github::ReqwestGitHubSource::new(
        Duration::from_secs(5),
        1,
        "Kshift-Test/1.0",
    )
    .unwrap();
    let response = source
        .fetch(
            &config(base),
            &credentials(),
            GitHubFetchRequest::SourceDocument {
                full_name: "wyz541/Kshift".to_owned(),
                kind: GitHubObjectKind::Commit,
                external_object_id: "aaa".to_owned(),
                object_number: None,
                cursor: None,
                limit: 50,
            },
        )
        .await
        .unwrap();
    let GitHubFetchResponse::SourceDocument(document) = response else {
        panic!("expected commit source document");
    };
    assert_eq!(document.object.metadata["files_loaded"], true);
    assert_eq!(
        document.object.metadata["files"][0]["filename"],
        "client.rs"
    );
    assert!(document.body_markdown.contains("Add import progress"));
    assert!(document.body_markdown.contains("client.rs"));
    assert!(document.comments.is_empty());
    let request = request.await.unwrap();
    assert!(request.starts_with("GET /repos/wyz541/Kshift/commits/aaa"));
}

#[tokio::test]
async fn pull_request_details_batches_reviews_and_checks_in_one_graphql_request() {
    let body = r#"{
      "data": {
        "repository": {
          "p0": {
            "number": 2,
            "reviews": {
              "nodes": [{"databaseId":10,"id":"R1","body":"","state":"APPROVED","url":"https://github.com/wyz541/Kshift/pull/2#review-10","submittedAt":"2026-12-08T00:00:00Z","author":{"login":"octocat"},"commit":{"oid":"head-2"}}],
              "pageInfo": {"hasNextPage": false}
            },
            "commits": {"nodes":[{"commit":{"oid":"head-2","statusCheckRollup":{"contexts":{"nodes":[{"__typename":"CheckRun","databaseId":20,"id":"C1","name":"verify","status":"COMPLETED","conclusion":"SUCCESS","detailsUrl":"https://github.com/wyz541/Kshift/runs/20","startedAt":"2026-12-08T00:00:00Z","completedAt":"2026-12-08T00:01:00Z"}],"pageInfo":{"hasNextPage":false}}}}}]}
          },
          "p1": {
            "number": 3,
            "reviews": {"nodes":[],"pageInfo":{"hasNextPage":false}},
            "commits": {"nodes":[{"commit":{"oid":"head-3","statusCheckRollup":null}}]}
          }
        }
      }
    }"#;
    let (base, request) = serve_once("200 OK", &[("Content-Type", "application/json")], body).await;
    let source = kshift_server::github::ReqwestGitHubSource::new(
        Duration::from_secs(5),
        1,
        "Kshift-Test/1.0",
    )
    .unwrap();
    let response = source
        .fetch(
            &config(base),
            &credentials(),
            GitHubFetchRequest::PullRequestDetails {
                full_name: "wyz541/Kshift".to_owned(),
                numbers: vec![2, 3],
                limit: 50,
            },
        )
        .await
        .unwrap();
    let GitHubFetchResponse::PullRequestDetails(details) = response else {
        panic!("expected batched PR details");
    };
    assert_eq!(details.len(), 2);
    assert_eq!(details[0].number, 2);
    assert_eq!(details[0].check_run_ids, vec!["20"]);
    assert_eq!(details[0].objects.len(), 2);
    assert_eq!(details[0].objects[0].kind, GitHubObjectKind::Review);
    assert_eq!(details[0].objects[1].kind, GitHubObjectKind::CheckRun);
    assert!(details[0].reviews_complete && details[0].checks_complete);
    assert!(details[1].objects.is_empty());
    assert!(details[1].reviews_complete && details[1].checks_complete);
    let request = request.await.unwrap();
    assert!(request.starts_with("POST /graphql HTTP/1.1"));
    assert!(request.contains("p0: pullRequest(number:2)"));
    assert!(request.contains("p1: pullRequest(number:3)"));
}

#[tokio::test]
async fn pull_request_details_fall_back_to_paginated_rest_for_truncated_or_nullable_connections() {
    let graphql = r#"{
      "data": {
        "repository": {
          "p0": {
            "number": 2,
            "reviews": {
              "nodes": [{"databaseId":10,"id":"R1","body":"","state":"APPROVED","url":"https://github.com/wyz541/Kshift/pull/2#review-10","submittedAt":"2026-12-08T00:00:00Z","author":{"login":"octocat"},"commit":{"oid":"head-2"}}],
              "pageInfo": {"hasNextPage": true}
            },
            "commits": {"nodes":[{"commit":{"oid":"head-2","statusCheckRollup":{"contexts":{"nodes":[{"__typename":"CheckRun","databaseId":null,"id":"C1","name":"first","status":"COMPLETED","conclusion":"SUCCESS","detailsUrl":null,"url":"https://github.com/wyz541/Kshift/runs/20","startedAt":"2026-12-08T00:00:00Z","completedAt":"2026-12-08T00:01:00Z"}],"pageInfo":{"hasNextPage":false}}}}}]}
          }
        }
      }
    }"#;
    let reviews = r#"[
      {"id":10,"state":"APPROVED","html_url":"https://github.com/wyz541/Kshift/pull/2#review-10","submitted_at":"2026-12-08T00:00:00Z","user":{"login":"octocat"},"commit_id":"head-2"},
      {"id":11,"state":"COMMENTED","html_url":"https://github.com/wyz541/Kshift/pull/2#review-11","submitted_at":"2026-12-08T00:02:00Z","user":{"login":"hubot"},"commit_id":"head-2"}
    ]"#;
    let checks = r#"{"total_count":2,"check_runs":[
      {"id":20,"name":"first","status":"completed","conclusion":"success","html_url":"https://github.com/wyz541/Kshift/runs/20","started_at":"2026-12-08T00:00:00Z","completed_at":"2026-12-08T00:01:00Z"},
      {"id":21,"name":"second","status":"completed","conclusion":"failure","html_url":"https://github.com/wyz541/Kshift/runs/21","started_at":"2026-12-08T00:00:00Z","completed_at":"2026-12-08T00:03:00Z"}
    ]}"#;
    let (base, requests) = serve_sequence(vec![graphql, reviews, checks]).await;
    let source = kshift_server::github::ReqwestGitHubSource::new(
        Duration::from_secs(5),
        1,
        "Kshift-Test/1.0",
    )
    .unwrap();
    let response = source
        .fetch(
            &config(base),
            &credentials(),
            GitHubFetchRequest::PullRequestDetails {
                full_name: "wyz541/Kshift".to_owned(),
                numbers: vec![2],
                limit: 50,
            },
        )
        .await
        .unwrap();
    let GitHubFetchResponse::PullRequestDetails(details) = response else {
        panic!("expected batched PR details");
    };
    assert_eq!(details.len(), 1);
    assert!(details[0].reviews_complete);
    assert!(details[0].checks_complete);
    assert_eq!(details[0].check_run_ids, vec!["20", "21"]);
    assert_eq!(
        details[0]
            .objects
            .iter()
            .filter(|object| object.kind == GitHubObjectKind::Review)
            .count(),
        2
    );
    assert_eq!(
        details[0]
            .objects
            .iter()
            .filter(|object| object.kind == GitHubObjectKind::CheckRun)
            .count(),
        2
    );
    let requests = requests.await.unwrap();
    assert_eq!(requests.len(), 3);
    assert!(requests[0].starts_with("POST /graphql HTTP/1.1"));
    assert!(requests[1].starts_with("GET /repos/wyz541/Kshift/pulls/2/reviews?"));
    assert!(requests[2].starts_with("GET /repos/wyz541/Kshift/commits/head-2/check-runs?"));
}

#[tokio::test]
async fn user_token_refresh_rotates_expiring_tokens() {
    let (base, request) = serve_once(
        "200 OK",
        &[("Content-Type", "application/json")],
        r#"{"access_token":"new-access","expires_in":28800,"refresh_token":"new-refresh","refresh_token_expires_in":15897600,"scope":"repo"}"#,
    )
    .await;
    let refreshed = kshift_server::github::client::refresh_user_access_token(
        &base,
        "client-id",
        "client-secret",
        "old-refresh",
        Duration::from_secs(5),
        "Kshift-Test/1.0",
    )
    .await
    .unwrap();
    assert_eq!(refreshed.access_token.as_str(), "new-access");
    assert_eq!(
        refreshed.refresh_token.as_ref().map(|value| value.as_str()),
        Some("new-refresh")
    );
    assert!(refreshed.access_expires_at > chrono::Utc::now());
    let request = request.await.unwrap();
    assert!(request.starts_with("POST /login/oauth/access_token HTTP/1.1"));
    assert!(request.contains("grant_type=refresh_token"));
    assert!(request.contains("refresh_token=old-refresh"));
}

const TEST_APP_PRIVATE_KEY: &str = include_str!("../../../fixtures/tls/server-key.pem");

#[tokio::test]
async fn installation_token_exchange_returns_token_on_success() {
    let (base, request) = serve_once(
        "201 Created",
        &[("Content-Type", "application/json")],
        r#"{"token":"installation-token","expires_at":"2026-12-09T00:00:00Z"}"#,
    )
    .await;
    let token = kshift_server::github::client::installation_access_token(
        &config(base),
        TEST_APP_PRIVATE_KEY,
        Duration::from_secs(5),
        "Kshift-Test/1.0",
    )
    .await
    .expect("valid installation token response");
    assert_eq!(token.as_str(), "installation-token");
    let request = request.await.unwrap();
    assert!(request.starts_with("POST /app/installations/2/access_tokens HTTP/1.1"));
    assert!(request
        .to_ascii_lowercase()
        .contains("authorization: bearer"));
}

#[tokio::test]
async fn installation_token_exchange_classifies_provider_failures() {
    for (status, headers, body, expected) in [
        (
            "401 Unauthorized",
            vec![("X-GitHub-Request-Id", "token-401")],
            r#"{"message":"bad credentials"}"#,
            GitHubSyncErrorClass::Unauthorized,
        ),
        (
            "404 Not Found",
            vec![("X-GitHub-Request-Id", "token-404")],
            r#"{"message":"installation not found"}"#,
            GitHubSyncErrorClass::Unauthorized,
        ),
        (
            "410 Gone",
            vec![("X-GitHub-Request-Id", "token-410")],
            r#"{"message":"installation gone"}"#,
            GitHubSyncErrorClass::Unauthorized,
        ),
        (
            "429 Too Many Requests",
            vec![("Retry-After", "9"), ("X-GitHub-Request-Id", "token-429")],
            r#"{"message":"rate limited"}"#,
            GitHubSyncErrorClass::RateLimited,
        ),
        (
            "503 Service Unavailable",
            vec![("X-GitHub-Request-Id", "token-503")],
            r#"{"message":"temporarily unavailable"}"#,
            GitHubSyncErrorClass::Transient,
        ),
        (
            "201 Created",
            vec![("Content-Type", "application/json")],
            "not-json",
            GitHubSyncErrorClass::InvalidResponse,
        ),
        (
            "201 Created",
            vec![("Content-Type", "application/json")],
            r#"{"token":"","expires_at":"2026-12-09T00:00:00Z"}"#,
            GitHubSyncErrorClass::InvalidResponse,
        ),
        (
            "201 Created",
            vec![("Content-Type", "application/json")],
            r#"{"token":"installation-token","expires_at":"bad"}"#,
            GitHubSyncErrorClass::InvalidResponse,
        ),
    ] {
        let (base, request) = serve_once(status, &headers, body).await;
        let error = match kshift_server::github::client::installation_access_token(
            &config(base),
            TEST_APP_PRIVATE_KEY,
            Duration::from_secs(5),
            "Kshift-Test/1.0",
        )
        .await
        {
            Ok(_) => panic!("expected installation token failure"),
            Err(error) => error,
        };
        assert_eq!(error.class, expected, "status {status}");
        if expected == GitHubSyncErrorClass::RateLimited {
            assert_eq!(error.retry_after_seconds, Some(9));
        }
        let _ = request.await.unwrap();
    }
}

#[tokio::test]
async fn app_installation_token_source_preserves_transient_classification() {
    let (base, _request) = serve_once(
        "503 Service Unavailable",
        &[("X-GitHub-Request-Id", "token-source-503")],
        r#"{"message":"temporarily unavailable"}"#,
    )
    .await;
    let mut remote = config(base);
    remote.app_private_key_ref = "file:/test-app-private-key.pem".to_owned();
    let secrets = Arc::new(
        InMemorySecretResolver::new([(
            remote.app_private_key_ref.clone(),
            TEST_APP_PRIVATE_KEY.to_owned(),
        )])
        .await,
    );
    let error = match AppInstallationTokenSource
        .installation_token(&remote, secrets)
        .await
    {
        Ok(_) => panic!("expected transient installation token failure"),
        Err(error) => error,
    };
    assert_eq!(error.class, GitHubSyncErrorClass::Transient);
    assert_eq!(error.status, Some(503));
}

fn write_request(mutation: GitHubMutation) -> GitHubWriteRequest {
    let operation_id = uuid::Uuid::new_v4();
    GitHubWriteRequest {
        operation_id,
        full_name: "wyz541/Kshift".to_owned(),
        repository_id: 42,
        repository_node_id: "R_1".to_owned(),
        target: None,
        mutation,
        operation_marker: format!("<!-- kshift-operation-id:{operation_id} -->"),
    }
}

fn issue_mutation() -> GitHubMutation {
    GitHubMutation::CreateIssue {
        title: "Write through Kshift".to_owned(),
        body_markdown: "fixture body".to_owned(),
        labels: vec!["type:task".to_owned()],
        assignee_logins: vec!["octocat".to_owned()],
        milestone_number: None,
    }
}

#[tokio::test]
async fn reqwest_write_create_issue_uses_user_token_and_operation_marker() {
    let (base, request) = serve_once(
        "201 Created",
        &[("Content-Type", "application/json")],
        r#"{"id":101,"node_id":"I_101","number":7,"html_url":"https://github.com/wyz541/Kshift/issues/7","title":"Write through Kshift","updated_at":"2026-12-01T00:00:00Z"}"#,
    )
    .await;
    let source = kshift_server::github::ReqwestGitHubSource::new(
        Duration::from_secs(5),
        1,
        "Kshift-Test/1.0",
    )
    .unwrap();
    let outcome = source
        .execute_write(
            &config(base),
            &credentials(),
            write_request(issue_mutation()),
        )
        .await;
    let GitHubWriteOutcome::Confirmed(result) = outcome else {
        panic!("expected confirmed write");
    };
    assert_eq!(result.external_object_id, "I_101");
    assert_eq!(result.external_number, Some(7));
    let request = request.await.unwrap();
    assert!(request.starts_with("POST /repos/wyz541/Kshift/issues HTTP/1.1"));
    assert!(request
        .to_ascii_lowercase()
        .contains("authorization: bearer user-token"));
    assert!(!request
        .to_ascii_lowercase()
        .contains("authorization: bearer installation-token"));
    assert!(request.contains("kshift-operation-id"));
}

#[tokio::test]
async fn reqwest_write_classifies_403_429_and_5xx_without_retrying_unknown_creates() {
    let source = kshift_server::github::ReqwestGitHubSource::new(
        Duration::from_secs(5),
        1,
        "Kshift-Test/1.0",
    )
    .unwrap();

    let (base, _request) = serve_once(
        "403 Forbidden",
        &[("X-GitHub-Request-Id", "req-403")],
        r#"{"message":"forbidden"}"#,
    )
    .await;
    let outcome = source
        .execute_write(
            &config(base),
            &credentials(),
            write_request(issue_mutation()),
        )
        .await;
    let GitHubWriteOutcome::Rejected(failure) = outcome else {
        panic!("403 should be a definite rejection");
    };
    assert_eq!(failure.class, GitHubOperationErrorClass::PermissionDenied);
    assert!(!failure.retryable);

    let (base, _request) = serve_once(
        "429 Too Many Requests",
        &[("Retry-After", "11"), ("X-GitHub-Request-Id", "req-429")],
        r#"{"message":"rate limited"}"#,
    )
    .await;
    let outcome = source
        .execute_write(
            &config(base),
            &credentials(),
            write_request(issue_mutation()),
        )
        .await;
    let GitHubWriteOutcome::Rejected(failure) = outcome else {
        panic!("429 should be a retryable rejection");
    };
    assert_eq!(failure.class, GitHubOperationErrorClass::RateLimited);
    assert!(failure.retryable);
    assert_eq!(failure.retry_after_seconds, Some(11));

    let (base, _request) = serve_once(
        "503 Service Unavailable",
        &[("X-GitHub-Request-Id", "req-503")],
        r#"{"message":"temporarily unavailable"}"#,
    )
    .await;
    let outcome = source
        .execute_write(
            &config(base),
            &credentials(),
            write_request(issue_mutation()),
        )
        .await;
    let GitHubWriteOutcome::Unknown(failure) = outcome else {
        panic!("5xx after a possible send must be unknown");
    };
    assert_eq!(failure.class, GitHubOperationErrorClass::Ambiguous);
    assert!(!failure.retryable);
}

#[tokio::test]
async fn reqwest_write_timeout_is_unknown_and_create_pr_only_posts_existing_refs() {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = listener.local_addr().unwrap();
    let delayed = tokio::spawn(async move {
        let (mut socket, _) = listener.accept().await.unwrap();
        let mut request = vec![0_u8; 8192];
        let _ = socket.read(&mut request).await.unwrap();
        tokio::time::sleep(Duration::from_millis(400)).await;
        let body = r#"{"message":"late"}"#;
        let response = format!(
            "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
            body.len(),
            body
        );
        socket.write_all(response.as_bytes()).await.unwrap();
    });
    let source = kshift_server::github::ReqwestGitHubSource::new(
        Duration::from_millis(40),
        1,
        "Kshift-Test/1.0",
    )
    .unwrap();
    let outcome = source
        .execute_write(
            &config(format!("http://{address}")),
            &credentials(),
            write_request(issue_mutation()),
        )
        .await;
    let GitHubWriteOutcome::Unknown(failure) = outcome else {
        panic!("timeout must remain unknown");
    };
    assert_eq!(failure.class, GitHubOperationErrorClass::Ambiguous);
    delayed.await.unwrap();

    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = listener.local_addr().unwrap();
    let request = tokio::spawn(async move {
        let (mut socket, _) = listener.accept().await.unwrap();
        let mut request = vec![0_u8; 8192];
        let count = socket.read(&mut request).await.unwrap();
        let body = r#"{"id":202,"node_id":"PR_202","number":8,"html_url":"https://github.com/wyz541/Kshift/pull/8","updated_at":"2026-12-01T00:00:00Z"}"#;
        let response = format!(
            "HTTP/1.1 201 Created\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
            body.len(),
            body
        );
        socket.write_all(response.as_bytes()).await.unwrap();
        String::from_utf8_lossy(&request[..count]).to_string()
    });
    let source = kshift_server::github::ReqwestGitHubSource::new(
        Duration::from_secs(5),
        1,
        "Kshift-Test/1.0",
    )
    .unwrap();
    let pr = GitHubMutation::CreatePullRequest {
        title: "Review ready".to_owned(),
        body_markdown: String::new(),
        head_ref: "feature/github-write".to_owned(),
        base_ref: "main".to_owned(),
        draft: true,
    };
    let outcome = source
        .execute_write(
            &config(format!("http://{address}")),
            &credentials(),
            write_request(pr),
        )
        .await;
    assert!(matches!(outcome, GitHubWriteOutcome::Confirmed(_)));
    let request = request.await.unwrap();
    assert!(request.starts_with("POST /repos/wyz541/Kshift/pulls HTTP/1.1"));
    assert!(request.contains("feature/github-write"));
    assert!(request.contains("main"));
    assert!(!request.contains("/git/refs"));
}

#[tokio::test]
async fn reqwest_write_patch_reads_back_and_never_claims_unverified_success() {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = listener.local_addr().unwrap();
    let server = tokio::spawn(async move {
        let (mut patch_socket, _) = listener.accept().await.unwrap();
        let mut patch = vec![0_u8; 8192];
        let count = patch_socket.read(&mut patch).await.unwrap();
        let patch = String::from_utf8_lossy(&patch[..count]).to_string();
        let patch_body = r#"{"id":101,"node_id":"I_101","number":7,"state":"closed","updated_at":"2026-12-01T00:00:00Z"}"#;
        let patch_response = format!(
            "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
            patch_body.len(),
            patch_body
        );
        patch_socket
            .write_all(patch_response.as_bytes())
            .await
            .unwrap();

        let (mut get_socket, _) = listener.accept().await.unwrap();
        let mut get = vec![0_u8; 8192];
        let count = get_socket.read(&mut get).await.unwrap();
        let get = String::from_utf8_lossy(&get[..count]).to_string();
        let get_body = r#"{"id":101,"node_id":"I_101","number":7,"state":"closed","updated_at":"2026-12-01T00:00:01Z"}"#;
        let get_response = format!(
            "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
            get_body.len(),
            get_body
        );
        get_socket.write_all(get_response.as_bytes()).await.unwrap();
        (patch, get)
    });
    let source = kshift_server::github::ReqwestGitHubSource::new(
        Duration::from_secs(5),
        1,
        "Kshift-Test/1.0",
    )
    .unwrap();
    let operation_id = uuid::Uuid::new_v4();
    let request = GitHubWriteRequest {
        operation_id,
        full_name: "wyz541/Kshift".to_owned(),
        repository_id: 42,
        repository_node_id: "R_1".to_owned(),
        target: Some(GitHubWriteTarget {
            object_id: uuid::Uuid::new_v4(),
            kind: GitHubObjectKind::Issue,
            external_object_id: "I_101".to_owned(),
            number: Some(7),
            source_version: "2026-12-01T00:00:00Z".to_owned(),
            source_url: "https://github.com/wyz541/Kshift/issues/7".to_owned(),
        }),
        mutation: GitHubMutation::SetState {
            target_object_id: uuid::Uuid::new_v4(),
            expected_source_version: "2026-12-01T00:00:00Z".to_owned(),
            state: domain::github_write::GitHubIssueState::Closed,
        },
        operation_marker: format!("<!-- kshift-operation-id:{operation_id} -->"),
    };
    let outcome = source
        .execute_write(
            &config(format!("http://{address}")),
            &credentials(),
            request,
        )
        .await;
    assert!(matches!(outcome, GitHubWriteOutcome::Confirmed(_)));
    let (patch, get) = server.await.unwrap();
    assert!(patch.starts_with("PATCH /repos/wyz541/Kshift/issues/7 HTTP/1.1"));
    assert!(patch.contains("\"state\":\"closed\""));
    assert!(get.starts_with("GET /repos/wyz541/Kshift/issues/7 HTTP/1.1"));
}

#[tokio::test]
async fn lifecycle_projection_distinguishes_test_merge_sha_from_a_confirmed_merge() {
    let (base, request) = serve_once("200 OK", &[("Content-Type", "application/json")], r#"[
      {"number":5,"state":"open","draft":true,"merged_at":null,"merge_commit_sha":"test-only","updated_at":"2026-12-01T00:00:00Z","html_url":"https://github.com/o/r/pull/5","head":{"sha":"head5"}},
      {"number":6,"state":"closed","merged_at":"2026-12-02T00:00:00Z","merge_commit_sha":"confirmed","updated_at":"2026-12-02T00:00:00Z","html_url":"https://github.com/o/r/pull/6","head":{"sha":"head6"}}
    ]"#).await;
    let source =
        kshift_server::github::ReqwestGitHubSource::new(Duration::from_secs(5), 1, "test").unwrap();
    let GitHubFetchResponse::Objects(page) = source
        .fetch(
            &config(base),
            &credentials(),
            GitHubFetchRequest::PullRequests {
                full_name: "o/r".to_owned(),
                cursor: None,
                limit: 50,
            },
        )
        .await
        .unwrap()
    else {
        panic!("expected pull requests")
    };
    assert!(request
        .await
        .unwrap()
        .contains("/repos/o/r/pulls?state=all"));
    assert_eq!(page.objects[0].metadata["draft"], true);
    assert_eq!(page.objects[0].metadata["merged"], false);
    assert!(page.objects[0].metadata["merge_commit_sha"].is_null());
    assert_eq!(page.objects[1].metadata["merged"], true);
    assert_eq!(page.objects[1].metadata["merge_commit_sha"], "confirmed");
    assert_eq!(page.objects[1].metadata["head_sha"], "head6");
}

#[tokio::test]
async fn discussion_source_pages_preserve_reply_order_positions_and_deep_links() {
    let source =
        kshift_server::github::ReqwestGitHubSource::new(Duration::from_secs(5), 1, "test").unwrap();
    let fetch = |cursor| GitHubFetchRequest::SourceDocument {
        full_name: "o/r".to_owned(),
        kind: GitHubObjectKind::Discussion,
        external_object_id: "D_1".to_owned(),
        object_number: Some(1),
        cursor,
        limit: 1,
    };
    let (base, _) = serve_once("200 OK", &[("Content-Type", "application/json")], r##"{"data":{"node":{
      "id":"D_1","number":1,"title":"Design discussion","url":"https://github.com/o/r/discussions/1","closed":false,"updatedAt":"2026-12-01T00:00:00Z","body":"**raw**","repository":{"nameWithOwner":"o/r"},
      "comments":{"pageInfo":{"hasNextPage":true,"endCursor":"provider-cursor"},"nodes":[{"id":"z","body":"first","author":{"login":"mia"},"url":"https://github.com/o/r/discussions/1#discussioncomment-7","createdAt":"2026-12-01T00:00:00Z","replies":{"pageInfo":{"hasNextPage":true},"nodes":[{"id":"a","body":"reply"}]}}]}
    }}}"##).await;
    let GitHubFetchResponse::SourceDocument(first) = source
        .fetch(&config(base), &credentials(), fetch(None))
        .await
        .unwrap()
    else {
        panic!("expected document")
    };
    assert_eq!(first.body_markdown, "**raw**");
    assert_eq!(first.object.workflow_state.as_deref(), Some("open"));
    assert!(first.comments_are_truncated);
    assert_eq!(first.comments[0].external_comment_id, "z");
    assert_eq!(first.comments[0].author_login.as_deref(), Some("mia"));
    assert!(first.comments[0].source_created_at.is_some());
    assert!(first.comments[0]
        .source_url
        .as_deref()
        .unwrap()
        .ends_with("#discussioncomment-7"));
    assert_eq!(
        first.comments[1].parent_external_comment_id.as_deref(),
        Some("z")
    );
    assert_eq!(first.comments[1].provider_position, 1);

    let (base, _) = serve_once("200 OK", &[("Content-Type", "application/json")], r#"{"data":{"node":{
      "id":"D_1","number":1,"url":"https://github.com/o/r/discussions/1","updatedAt":"2026-12-01T00:00:00Z","repository":{"nameWithOwner":"o/r"},
      "comments":{"pageInfo":{"hasNextPage":false},"nodes":[{"id":"b","body":"second"}]}
    }}}"#).await;
    let GitHubFetchResponse::SourceDocument(second) = source
        .fetch(&config(base), &credentials(), fetch(first.next_cursor))
        .await
        .unwrap()
    else {
        panic!("expected document")
    };
    assert_eq!(second.comments[0].external_comment_id, "b");
    assert_eq!(second.comments[0].provider_position, 2);
    assert!(second.exhausted);
}
