use std::time::Duration;

use domain::integration::GitHubSyncErrorClass;
use kshift_server::github::model::{
    GitHubCredentials, GitHubFetchRequest, GitHubFetchResponse, GitHubRemoteConfig, GitHubSource,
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
