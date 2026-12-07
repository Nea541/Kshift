use std::{collections::HashMap, fs, net::TcpListener, path::PathBuf, time::Duration};

use contract::{v1, KshiftService, KshiftServiceClient};
use kshift_server::{
    auth::TokenAuthenticator,
    config::{ApiLimits, ApiTimeouts, DatabaseConfig, ServerConfig, TlsConfig},
    notifications::NotificationHub,
    server,
};
use tokio_util::sync::CancellationToken;
use tonic::{
    transport::{Certificate, ClientTlsConfig, Endpoint},
    Request,
};
use uuid::Uuid;

mod common;

use common::{create_project, create_task, request, TestApi, TestDatabase};

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn tls_grpc_event_watch_emits_change_and_reset_from_core_port() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let admin_id = Uuid::new_v4();
    db.seed_user(admin_id, "Admin", true).await;
    let token = "watch-tls-token".to_owned();
    let test_api = TestApi::create(db.pool.clone(), HashMap::from([(admin_id, token.clone())]));
    let project_id = Uuid::new_v4();
    test_api
        .api
        .execute_command(request(
            create_project(project_id, Uuid::new_v4(), "TLS Watch"),
            &token,
        ))
        .await
        .expect("project should be created");

    let port = TcpListener::bind("127.0.0.1:0")
        .expect("ephemeral listener should bind")
        .local_addr()
        .expect("listener address should exist")
        .port();
    let address = format!("127.0.0.1:{port}");
    let fixture_root = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/tls");
    let config = ServerConfig {
        bind_address: address.clone(),
        database: DatabaseConfig {
            url: "postgres://redacted@127.0.0.1/unused".to_owned(),
            min_connections: 1,
            max_connections: 4,
            acquire_timeout: Duration::from_secs(5),
            statement_timeout: Duration::from_secs(15),
            lock_timeout: Duration::from_secs(5),
            idle_in_transaction_timeout: Duration::from_secs(30),
        },
        auth_file: PathBuf::from("/unused"),
        workflow_automation_enabled: false,
        workflow_automation_auth_file: None,
        workflow_automation_bot_write_enabled: false,
        tls: Some(TlsConfig {
            certificate_path: fixture_root.join("server.pem"),
            private_key_path: fixture_root.join("server-key.pem"),
        }),
        allow_insecure: false,
        limits: ApiLimits {
            unary_rpc: 100,
            write_transactions: 8,
            event_streams: 32,
            streams_per_user: 2,
        },
        timeouts: ApiTimeouts {
            unary_request: Duration::from_secs(15),
            write_transaction: Duration::from_secs(10),
        },
        heartbeat_interval: Duration::from_millis(100),
        event_batch_size: 128,
        event_channel_capacity: 8,
        notification_channel_capacity: 64,
        retention_days: 7,
        github: Default::default(),
        log_filter: "kshift_server=info".to_owned(),
    };
    let authenticator =
        TokenAuthenticator::from_entries([(token.clone(), admin_id)]).expect("auth should build");
    let shutdown = CancellationToken::new();
    let server_task = tokio::spawn(server::serve(
        config,
        db.pool.clone(),
        authenticator,
        None,
        NotificationHub::new(64),
        shutdown.clone(),
    ));

    let mut client = connect_tls(&address, &fixture_root).await;
    let mut watch = client
        .watch_project_changes(request(
            v1::WatchProjectChangesRequest {
                project_id: project_id.to_string(),
                since_revision: 1,
            },
            &token,
        ))
        .await
        .expect("TLS watch should open")
        .into_inner();

    let mut execute = Request::new(create_task(
        project_id,
        Uuid::new_v4(),
        Uuid::new_v4(),
        "TLS event",
        "appears through CoreWatchApi",
        1,
    ));
    execute
        .metadata_mut()
        .insert("authorization", format!("Bearer {token}").parse().unwrap());
    client
        .execute_command(execute)
        .await
        .expect("command should commit");

    let event = timeout_next_event(&mut watch, 2).await;
    match event.payload {
        Some(v1::watch_project_changes_response::Payload::Event(event)) => {
            assert_eq!(event.revision, 2);
        }
        other => panic!("expected change event, got {other:?}"),
    }

    let mut reset_stream = client
        .watch_project_changes(request(
            v1::WatchProjectChangesRequest {
                project_id: project_id.to_string(),
                since_revision: 999,
            },
            &token,
        ))
        .await
        .expect("TLS watch should open for reset")
        .into_inner();
    let reset = timeout_next_event(&mut reset_stream, 2).await;
    match reset.payload {
        Some(v1::watch_project_changes_response::Payload::ResetRequired(reset)) => {
            assert_eq!(reset.current_revision, 2);
            assert!(!reset.reason.is_empty());
        }
        other => panic!("expected reset, got {other:?}"),
    }

    drop(watch);
    drop(reset_stream);
    shutdown.cancel();
    tokio::time::timeout(Duration::from_secs(5), server_task)
        .await
        .expect("server should stop")
        .expect("server task should join")
        .expect("server should exit cleanly");
    db.cleanup().await;
}

async fn connect_tls(
    address: &str,
    fixture_root: &std::path::Path,
) -> KshiftServiceClient<tonic::transport::Channel> {
    let ca = fs::read(fixture_root.join("ca.pem")).expect("CA fixture should read");
    let endpoint = Endpoint::from_shared(format!("https://{address}"))
        .expect("endpoint should parse")
        .connect_timeout(Duration::from_secs(1))
        .tls_config(
            ClientTlsConfig::new()
                .domain_name("localhost")
                .ca_certificate(Certificate::from_pem(ca)),
        )
        .expect("TLS client should configure");
    let channel = tokio::time::timeout(Duration::from_secs(10), async {
        loop {
            match endpoint.clone().connect().await {
                Ok(channel) => return channel,
                Err(_) => tokio::time::sleep(Duration::from_millis(50)).await,
            }
        }
    })
    .await
    .expect("TLS endpoint should become reachable");
    KshiftServiceClient::new(channel)
}

async fn timeout_next_event(
    stream: &mut tonic::Streaming<v1::WatchProjectChangesResponse>,
    seconds: u64,
) -> v1::WatchProjectChangesResponse {
    tokio::time::timeout(Duration::from_secs(seconds), async {
        loop {
            if let Some(event) = stream
                .message()
                .await
                .expect("stream should remain healthy")
            {
                return event;
            }
        }
    })
    .await
    .expect("stream event should arrive before timeout")
}
