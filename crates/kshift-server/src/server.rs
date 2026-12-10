use std::{fs, str::FromStr, time::Duration};

use anyhow::{bail, Context};
use contract::{
    v1::{
        delivery_pipeline_service_server::DeliveryPipelineServiceServer,
        git_hub_service_server::GitHubServiceServer, kshift_service_server::KshiftServiceServer,
        workflow_automation_service_server::WorkflowAutomationServiceServer,
        workflow_service_server::WorkflowServiceServer,
    },
    MAX_UNARY_REQUEST_BYTES, MAX_UNARY_RESPONSE_BYTES,
};
use sqlx::PgPool;
use tokio_util::sync::CancellationToken;
use tonic::transport::{Identity, Server, ServerTlsConfig};
use tonic_health::{server::health_reporter, ServingStatus};
use tower::limit::ConcurrencyLimitLayer;
use tower_http::trace::{DefaultMakeSpan, TraceLayer};
use tracing::Level;

use crate::{
    auth::{AutomationAuthenticator, TokenAuthenticator},
    config::ServerConfig,
    db,
    github::{self, GitHubApi},
    notifications::NotificationHub,
    service::{ApiSettings, KshiftApi},
};

pub const SERVICE_NAME: &str = "kshift.v1.KshiftService";

pub async fn serve(
    config: ServerConfig,
    pool: PgPool,
    auth: TokenAuthenticator,
    automation_auth: Option<AutomationAuthenticator>,
    notifications: NotificationHub,
    shutdown: CancellationToken,
) -> anyhow::Result<()> {
    let (health_reporter, health_service) = health_reporter();
    health_reporter
        .set_service_status("", ServingStatus::NotServing)
        .await;
    health_reporter
        .set_service_status(SERVICE_NAME, ServingStatus::NotServing)
        .await;

    let probe_reporter = health_reporter.clone();
    let probe_pool = pool.clone();
    let probe_shutdown = shutdown.clone();
    let probe_task = tokio::spawn(async move {
        let mut interval = tokio::time::interval(Duration::from_secs(5));
        interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
        loop {
            tokio::select! {
                _ = probe_shutdown.cancelled() => return,
                _ = interval.tick() => {
                    let status = if db::ping(&probe_pool, Duration::from_secs(2)).await {
                        ServingStatus::Serving
                    } else {
                        ServingStatus::NotServing
                    };
                    probe_reporter.set_service_status("", status).await;
                    probe_reporter.set_service_status(SERVICE_NAME, status).await;
                }
            }
        }
    });

    health_reporter
        .set_service_status("", ServingStatus::Serving)
        .await;
    health_reporter
        .set_service_status(SERVICE_NAME, ServingStatus::Serving)
        .await;

    let settings = ApiSettings {
        limits: config.limits.clone(),
        timeouts: config.timeouts.clone(),
        heartbeat_interval: config.heartbeat_interval,
        event_batch_size: config.event_batch_size,
        event_channel_capacity: config.event_channel_capacity,
        retention_days: config.retention_days,
    };
    let api = KshiftApi::new(
        pool.clone(),
        auth.clone(),
        notifications,
        settings,
        shutdown.clone(),
    );
    let service = KshiftServiceServer::new(api)
        .max_decoding_message_size(MAX_UNARY_REQUEST_BYTES)
        .max_encoding_message_size(MAX_UNARY_RESPONSE_BYTES);
    let github_source = std::sync::Arc::new(github::ReqwestGitHubSource::new(
        config.github.request_timeout,
        config.github.max_concurrent_requests,
        &config.github.user_agent,
    )?);
    let github_secrets = github::secret::server_secret_resolver()?;
    let webhook_task = config.github.webhook_relay_enabled.then(|| {
        tokio::spawn(github::webhook::serve(
            pool.clone(),
            github_secrets.clone(),
            config.github.clone(),
            config.tls.clone(),
            shutdown.clone(),
        ))
    });
    let github_api = GitHubApi::new(
        pool.clone(),
        auth.clone(),
        github_source.clone(),
        github_secrets.clone(),
        std::sync::Arc::new(github::AppInstallationTokenSource),
        config.github.clone(),
        shutdown.clone(),
    )
    .with_retention_days(config.retention_days);
    let pipeline_service =
        DeliveryPipelineServiceServer::new(crate::workflow::pipeline::PipelineApi::new(
            pool.clone(),
            auth.clone(),
            config.github.freshness_budget,
        ))
        .max_decoding_message_size(MAX_UNARY_REQUEST_BYTES)
        .max_encoding_message_size(MAX_UNARY_RESPONSE_BYTES);
    let workflow_api =
        crate::workflow::WorkflowApi::new(pool.clone(), auth, config.github.freshness_budget);
    // Never accept the separate binding credential over a plaintext listener.
    let workflow_api = if config.tls.is_some() {
        workflow_api.with_github(github_api.clone()).with_s3_tls()
    } else {
        workflow_api
    };
    let workflow_service = WorkflowServiceServer::new(workflow_api)
        .max_decoding_message_size(MAX_UNARY_REQUEST_BYTES)
        .max_encoding_message_size(MAX_UNARY_RESPONSE_BYTES);
    let automation_service = if config.workflow_automation_enabled {
        let automation_auth = automation_auth.ok_or_else(|| {
            anyhow::anyhow!("automation auth file was not loaded while automation is enabled")
        })?;
        Some(
            WorkflowAutomationServiceServer::new(
                crate::workflow::WorkflowAutomationApi::new(
                    pool.clone(),
                    automation_auth,
                    config.github.freshness_budget,
                )
                .with_tls(),
            )
            .max_decoding_message_size(MAX_UNARY_REQUEST_BYTES)
            .max_encoding_message_size(MAX_UNARY_RESPONSE_BYTES),
        )
    } else {
        None
    };
    let workflow_worker = (config.github.enabled && config.github.writes_enabled).then(|| {
        crate::workflow::writeback::spawn(
            pool.clone(),
            github_api.clone(),
            config.github.freshness_budget,
            shutdown.clone(),
        )
    });
    let automation_handoff_worker = config.workflow_automation_bot_write_enabled.then(|| {
        crate::workflow::writeback::spawn_bot(
            pool.clone(),
            config.github.freshness_budget,
            shutdown.clone(),
        )
    });
    let automation_write_worker = config.workflow_automation_bot_write_enabled.then(|| {
        crate::github::write_worker::spawn_automation(
            pool.clone(),
            github_source.clone(),
            github_source,
            github_secrets,
            config.github.clone(),
            shutdown.clone(),
        )
    });
    let github_service = GitHubServiceServer::new(github_api)
        .max_decoding_message_size(MAX_UNARY_REQUEST_BYTES)
        .max_encoding_message_size(MAX_UNARY_RESPONSE_BYTES);

    let mut builder = Server::builder();
    if let Some(tls) = &config.tls {
        let cert = fs::read(&tls.certificate_path).with_context(|| {
            format!(
                "failed to read TLS certificate {}",
                tls.certificate_path.display()
            )
        })?;
        let key = fs::read(&tls.private_key_path).with_context(|| {
            format!(
                "failed to read TLS private key {}",
                tls.private_key_path.display()
            )
        })?;
        builder = builder
            .tls_config(ServerTlsConfig::new().identity(Identity::from_pem(cert, key)))
            .context("failed to configure TLS")?;
    } else if !config.allow_insecure {
        bail!("TLS is required for Kshift server");
    }

    let shutdown_for_serve = shutdown.clone();
    let mut router = builder
        .layer(ConcurrencyLimitLayer::new(config.limits.unary_rpc))
        .layer(TraceLayer::new_for_grpc().make_span_with(DefaultMakeSpan::new().level(Level::INFO)))
        .add_service(health_service)
        .add_service(github_service)
        .add_service(workflow_service)
        .add_service(pipeline_service)
        .add_service(service);
    if let Some(automation_service) = automation_service {
        router = router.add_service(automation_service);
    }

    let address = std::net::SocketAddr::from_str(&config.bind_address)
        .context("KSHIFT_BIND_ADDR must be an IP address and port")?;
    tracing::info!(
        bind_address = %address,
        tls = config.tls.is_some(),
        schema_version = domain::SCHEMA_VERSION,
        "Kshift server is listening"
    );

    let grpc_result = async move {
        router
            .serve_with_shutdown(address, async move {
                shutdown_for_serve.cancelled().await;
            })
            .await
            .map_err(|error| anyhow::anyhow!("gRPC server stopped unexpectedly: {error}"))
    };
    tokio::pin!(grpc_result);

    if let Some(task) = webhook_task {
        tokio::pin!(task);
        tokio::select! {
            biased;
            result = &mut grpc_result => {
                shutdown.cancel();
                result?;
                let webhook_result = task.await;
                match webhook_result {
                    Ok(Ok(())) => {}
                    Ok(Err(error)) => return Err(anyhow::anyhow!("GitHub webhook listener stopped unexpectedly: {error:#}")),
                    Err(error) => return Err(anyhow::anyhow!("GitHub webhook task join failed: {error}")),
                }
            }
            webhook_result = &mut task => {
                let graceful = shutdown.is_cancelled();
                shutdown.cancel();
                match webhook_result {
                    Ok(Ok(())) => {}
                    Ok(Err(error)) => return Err(anyhow::anyhow!("GitHub webhook listener stopped unexpectedly: {error:#}")),
                    Err(error) => return Err(anyhow::anyhow!("GitHub webhook task join failed: {error}")),
                }
                let grpc_result = grpc_result.await;
                if !graceful {
                    bail!("GitHub webhook listener stopped while gRPC was running");
                }
                grpc_result?;
            }
        }
    } else {
        grpc_result.await?;
    }

    shutdown.cancel();
    let _ = probe_task.await;
    if let Some(worker) = workflow_worker {
        let _ = worker.await;
    }
    if let Some(worker) = automation_handoff_worker {
        let _ = worker.await;
    }
    if let Some(worker) = automation_write_worker {
        let _ = worker.await;
    }
    Ok(())
}
