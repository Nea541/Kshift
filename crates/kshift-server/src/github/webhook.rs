//! GitHub App webhook receiver for low-latency, read-only provider facts.
//!
//! The receiver authenticates with GitHub's HMAC signature, persists the
//! delivery ledger, normalizes supported repository events into the existing
//! `github_external_object` store, and advances the same projection revision
//! consumed by polling and the read-only pipeline APIs. It never performs a
//! GitHub write.

use std::{net::SocketAddr, str::FromStr, sync::Arc, time::Instant};

use anyhow::{Context, Result};
use axum::{
    body::Bytes,
    extract::{DefaultBodyLimit, Path, State},
    http::{HeaderMap, StatusCode},
    response::{IntoResponse, Response},
    routing::post,
    Json, Router,
};
use chrono::{DateTime, Utc};
use contract::{v1, ApiError};
use domain::integration::GitHubObjectKind;
use hmac::{Hmac, Mac};
use prost::Message;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use sqlx::{PgPool, Postgres, Transaction};
use tokio_util::sync::CancellationToken;
use tower::limit::ConcurrencyLimitLayer;
use uuid::Uuid;

use crate::config::{GitHubIntegrationConfig, TlsConfig};

use super::{
    fact::{self, FactError},
    model::{object_id, GitHubObjectData},
    repository::{self, ConnectionRecord},
    secret::SecretResolver,
};

const MAX_HEADER_VALUE_BYTES: usize = 512;
const MAX_JSON_DEPTH: usize = 64;
const MAX_EVENT_STRING_BYTES: usize = 256;

#[derive(Clone)]
struct WebhookState {
    pool: PgPool,
    secrets: Arc<dyn SecretResolver>,
}

/// Build the bounded webhook HTTP router. This is public so integration tests
/// can exercise the exact route without inventing a second handler.
pub fn router(pool: PgPool, secrets: Arc<dyn SecretResolver>, max_payload_bytes: usize) -> Router {
    Router::new()
        .route("/webhooks/github/{connection_id}", post(receive_webhook))
        .layer(DefaultBodyLimit::max(max_payload_bytes))
        .layer(ConcurrencyLimitLayer::new(64))
        .with_state(WebhookState { pool, secrets })
}

/// Serve the webhook listener over the same TLS material as the gRPC service.
pub async fn serve(
    pool: PgPool,
    secrets: Arc<dyn SecretResolver>,
    config: GitHubIntegrationConfig,
    tls: Option<TlsConfig>,
    shutdown: CancellationToken,
) -> Result<()> {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let address = SocketAddr::from_str(&config.webhook_bind_address)
        .context("KSHIFT_GITHUB_WEBHOOK_BIND_ADDR must be an IP address and port")?;
    let app = router(pool, secrets, config.webhook_max_payload_bytes);
    let handle = axum_server::Handle::new();
    let shutdown_handle = handle.clone();
    tokio::spawn(async move {
        shutdown.cancelled().await;
        shutdown_handle.shutdown();
    });

    tracing::info!(
        bind_address = %address,
        tls = tls.is_some(),
        max_payload_bytes = config.webhook_max_payload_bytes,
        "GitHub webhook listener started"
    );

    if let Some(tls) = tls {
        let rustls = axum_server::tls_rustls::RustlsConfig::from_pem_file(
            tls.certificate_path,
            tls.private_key_path,
        )
        .await
        .context("failed to load webhook TLS certificate")?;
        axum_server::bind_rustls(address, rustls)
            .handle(handle)
            .serve(app.into_make_service())
            .await
            .context("GitHub webhook TLS server stopped unexpectedly")?;
    } else {
        axum_server::bind(address)
            .handle(handle)
            .serve(app.into_make_service())
            .await
            .context("GitHub webhook server stopped unexpectedly")?;
    }
    Ok(())
}

async fn receive_webhook(
    State(state): State<WebhookState>,
    Path(connection_id): Path<Uuid>,
    headers: HeaderMap,
    body: Bytes,
) -> Response {
    let started = Instant::now();
    match receive_webhook_inner(&state, connection_id, &headers, &body, started).await {
        Ok(result) => (
            StatusCode::ACCEPTED,
            Json(json!({
                "delivery_id": result.delivery_id,
                "disposition": result.disposition,
                "projection_revision": result.projection_revision,
                "reconcile_requested": result.reconcile_requested,
            })),
        )
            .into_response(),
        Err(failure) => failure.into_response(),
    }
}

async fn receive_webhook_inner(
    state: &WebhookState,
    connection_id: Uuid,
    headers: &HeaderMap,
    body: &[u8],
    started: Instant,
) -> std::result::Result<DeliveryResult, WebhookFailure> {
    if body.is_empty() {
        return Err(WebhookFailure::BadRequest("empty payload"));
    }
    require_json_content_type(headers)?;
    let delivery_id = header(headers, "x-github-delivery")?;
    let event_name = header(headers, "x-github-event")?;
    let signature = header(headers, "x-hub-signature-256")?;
    let target_type = header(headers, "x-github-hook-installation-target-type")?;
    let target_id = header(headers, "x-github-hook-installation-target-id")?;
    let received_at = Utc::now();

    let connection = repository::load_connection(&state.pool, connection_id)
        .await
        .map_err(map_api_error)?;
    if connection.state != "active" {
        return Err(WebhookFailure::Unavailable(
            "GitHub connection is not active",
        ));
    }
    let secret_ref =
        connection
            .webhook_secret_ref
            .as_deref()
            .ok_or(WebhookFailure::Unavailable(
                "GitHub webhook secret is not configured",
            ))?;
    let secret = state.secrets.resolve(secret_ref).await.map_err(|error| {
        tracing::warn!(%error, connection_id = %connection_id, "failed to resolve webhook secret");
        WebhookFailure::Unavailable("GitHub webhook secret is unavailable")
    })?;
    if secret.is_empty() || secret.len() > 4096 {
        return Err(WebhookFailure::Unavailable(
            "GitHub webhook secret is invalid",
        ));
    }
    if !verify_signature(secret.as_str(), body, signature) {
        return Err(WebhookFailure::Unauthorized);
    }

    let payload: Value = serde_json::from_slice(body).map_err(|error| {
        tracing::warn!(%error, connection_id = %connection_id, delivery_id, "invalid webhook JSON");
        WebhookFailure::BadRequest("invalid JSON payload")
    })?;
    validate_target_header(&connection, target_type, target_id, &payload)?;
    if json_depth(&payload) > MAX_JSON_DEPTH {
        return Err(WebhookFailure::BadRequest("JSON nesting limit exceeded"));
    }
    validate_payload_installation(&connection, &payload)?;

    let repository_id = payload.pointer("/repository/id").and_then(Value::as_i64);
    let provider_identity = provider_identity(&connection, repository_id);
    let payload_digest: [u8; 32] = Sha256::digest(body).into();
    let parsed = parse_webhook(event_name, &payload)?;
    let action = parsed.action.clone();
    let object_kind = parsed.object_kind.clone();
    let object_external_id = parsed.object_external_id.clone();
    let provider_version = parsed.provider_version.clone();
    let occurred_at = parsed.occurred_at;
    let provider_event_key = Some(provider_event_key(ProviderEventKey {
        event_name,
        action: parsed.action.as_deref(),
        repository_id,
        object_kind: parsed.object_kind.as_deref(),
        object_external_id: parsed.object_external_id.as_deref(),
        provider_version: parsed.provider_version.as_deref(),
        occurred_at: parsed.occurred_at,
        payload_digest: &payload_digest,
    }));

    let binding_id = match repository_id {
        Some(repository_id) => {
            repository::binding_for_provider_repository(&state.pool, connection_id, repository_id)
                .await
                .map_err(map_api_error)?
        }
        None => None,
    };

    let delivery = DeliveryRecord {
        connection_id,
        delivery_id: delivery_id.to_owned(),
        event_name: event_name.to_owned(),
        action,
        provider_identity,
        provider_version,
        occurred_at,
        provider_event_key,
        object_kind,
        object_external_id,
        payload_sha256: payload_digest,
        payload_bytes: body.len(),
        received_at,
    };
    process_delivery(&state.pool, delivery, binding_id, parsed, started).await
}

fn header<'a>(
    headers: &'a HeaderMap,
    name: &'static str,
) -> std::result::Result<&'a str, WebhookFailure> {
    let value = headers
        .get(name)
        .ok_or(WebhookFailure::BadRequest(
            "required GitHub webhook header is missing",
        ))?
        .to_str()
        .map_err(|_| WebhookFailure::BadRequest("GitHub webhook header is not ASCII"))?;
    if value.is_empty() || value.len() > MAX_HEADER_VALUE_BYTES {
        return Err(WebhookFailure::BadRequest(
            "GitHub webhook header length is invalid",
        ));
    }
    Ok(value)
}

fn require_json_content_type(headers: &HeaderMap) -> std::result::Result<(), WebhookFailure> {
    let content_type = header(headers, "content-type")?;
    if !content_type
        .split(';')
        .next()
        .is_some_and(|value| value.trim().eq_ignore_ascii_case("application/json"))
    {
        return Err(WebhookFailure::BadRequest(
            "Content-Type must be application/json",
        ));
    }
    Ok(())
}

fn validate_target_header(
    connection: &ConnectionRecord,
    target_type: &str,
    target_id: &str,
    payload: &Value,
) -> std::result::Result<(), WebhookFailure> {
    match target_type {
        "integration" => {
            if target_id != connection.app_id.to_string() {
                return Err(WebhookFailure::BadRequest(
                    "webhook target does not match the configured GitHub App",
                ));
            }
        }
        "repository" => {
            let repository_id = payload.pointer("/repository/id").and_then(Value::as_i64);
            if repository_id.is_none()
                || repository_id.map(|id| id.to_string()).as_deref() != Some(target_id)
            {
                return Err(WebhookFailure::BadRequest(
                    "webhook target does not match the payload repository",
                ));
            }
        }
        "organization" => {}
        _ => {
            return Err(WebhookFailure::BadRequest(
                "unsupported webhook installation target type",
            ))
        }
    }
    Ok(())
}

fn validate_payload_installation(
    connection: &ConnectionRecord,
    payload: &Value,
) -> std::result::Result<(), WebhookFailure> {
    let installation_id = payload
        .pointer("/installation/id")
        .and_then(Value::as_i64)
        .ok_or(WebhookFailure::BadRequest(
            "webhook payload is missing installation identity",
        ))?;
    if installation_id != connection.installation_id {
        return Err(WebhookFailure::BadRequest(
            "webhook installation does not match the configured connection",
        ));
    }
    Ok(())
}

fn verify_signature(secret: &str, body: &[u8], signature: &str) -> bool {
    let Some(encoded) = signature.strip_prefix("sha256=") else {
        return false;
    };
    let Ok(expected) = hex::decode(encoded) else {
        return false;
    };
    if expected.len() != 32 {
        return false;
    }
    let mut mac = Hmac::<Sha256>::new_from_slice(secret.as_bytes()).expect("HMAC accepts any key");
    mac.update(body);
    mac.verify_slice(&expected).is_ok()
}

fn provider_identity(connection: &ConnectionRecord, repository_id: Option<i64>) -> String {
    format!(
        "{}:app={}:installation={}:repository={}",
        connection.host,
        connection.app_id,
        connection.installation_id,
        repository_id
            .map(|value| value.to_string())
            .unwrap_or_else(|| "none".to_owned())
    )
}

struct ProviderEventKey<'a> {
    event_name: &'a str,
    action: Option<&'a str>,
    repository_id: Option<i64>,
    object_kind: Option<&'a str>,
    object_external_id: Option<&'a str>,
    provider_version: Option<&'a str>,
    occurred_at: Option<DateTime<Utc>>,
    payload_digest: &'a [u8; 32],
}

fn provider_event_key(event: ProviderEventKey<'_>) -> String {
    let occurred_at = event
        .occurred_at
        .map(|value| value.to_rfc3339_opts(chrono::SecondsFormat::Nanos, true))
        .unwrap_or_default();
    let repository_id = event
        .repository_id
        .map(|value| value.to_string())
        .unwrap_or_default();
    let payload_digest = hex::encode(event.payload_digest);
    let material = [
        event.event_name,
        event.action.unwrap_or_default(),
        &repository_id,
        event.object_kind.unwrap_or_default(),
        event.object_external_id.unwrap_or_default(),
        event.provider_version.unwrap_or_default(),
        &occurred_at,
        &payload_digest,
    ]
    .join("\u{1f}");
    hex::encode(Sha256::digest(material.as_bytes()))
}

fn elapsed_millis(started: Instant) -> i32 {
    i32::try_from(started.elapsed().as_millis()).unwrap_or(i32::MAX)
}

#[derive(Clone, Debug)]
struct DeliveryRecord {
    connection_id: Uuid,
    delivery_id: String,
    event_name: String,
    action: Option<String>,
    provider_identity: String,
    provider_version: Option<String>,
    occurred_at: Option<DateTime<Utc>>,
    provider_event_key: Option<String>,
    object_kind: Option<String>,
    object_external_id: Option<String>,
    payload_sha256: [u8; 32],
    payload_bytes: usize,
    received_at: DateTime<Utc>,
}

#[derive(Clone, Debug, Default)]
struct DeliveryResult {
    delivery_id: String,
    disposition: String,
    projection_revision: Option<u64>,
    reconcile_requested: bool,
    fact_object_id: Option<Uuid>,
    degradation: Option<String>,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum ReplayGuardResult {
    New,
    Duplicate,
    Conflict,
}

#[derive(Clone, Debug)]
struct ParsedWebhook {
    action: Option<String>,
    object_kind: Option<String>,
    object_external_id: Option<String>,
    provider_version: Option<String>,
    occurred_at: Option<DateTime<Utc>>,
    fact: Option<WebhookFact>,
    invalidation: Option<Invalidation>,
    reconciliation_reason: Option<String>,
}

#[derive(Clone, Debug)]
struct WebhookFact {
    object: GitHubObjectData,
    visibility: &'static str,
}

#[derive(Clone, Debug)]
enum Invalidation {
    Object {
        kind: String,
        external_object_id: String,
    },
    Binding,
}

async fn process_delivery(
    pool: &PgPool,
    delivery: DeliveryRecord,
    binding_id: Option<Uuid>,
    parsed: ParsedWebhook,
    started: Instant,
) -> std::result::Result<DeliveryResult, WebhookFailure> {
    let mut tx = pool.begin().await.map_err(database_unavailable)?;
    match claim_replay_guard_tx(&mut tx, &delivery).await? {
        ReplayGuardResult::New => {}
        ReplayGuardResult::Duplicate => {
            sqlx::query(
                "UPDATE kshift.github_delivery SET attempts = attempts + 1, processed_at = now(), latency_ms = $3 WHERE connection_id = $1 AND delivery_id = $2",
            )
            .bind(delivery.connection_id)
            .bind(&delivery.delivery_id)
            .bind(elapsed_millis(started))
            .execute(&mut *tx)
            .await
            .map_err(database_unavailable)?;
            tx.commit().await.map_err(database_unavailable)?;
            return Ok(DeliveryResult {
                delivery_id: delivery.delivery_id.clone(),
                disposition: "duplicate".to_owned(),
                projection_revision: None,
                reconcile_requested: false,
                fact_object_id: None,
                degradation: None,
            });
        }
        ReplayGuardResult::Conflict => {
            sqlx::query(
                "UPDATE kshift.github_delivery SET attempts = attempts + 1, error_class = 'replay_conflict', processed_at = now(), latency_ms = $3 WHERE connection_id = $1 AND delivery_id = $2",
            )
            .bind(delivery.connection_id)
            .bind(&delivery.delivery_id)
            .bind(elapsed_millis(started))
            .execute(&mut *tx)
            .await
            .map_err(database_unavailable)?;
            tx.commit().await.map_err(database_unavailable)?;
            return Err(WebhookFailure::Conflict("delivery replay digest mismatch"));
        }
    }
    let inserted = sqlx::query_scalar::<_, String>(
        r#"
        INSERT INTO kshift.github_delivery (
            connection_id, delivery_id, event_name, action, object_kind,
            object_external_id, payload_sha256, state, received_at, attempts,
            provider_identity, provider_version, occurred_at, provider_event_key,
            payload_bytes, signature_verified
        )
        VALUES ($1,$2,$3,$4,$5,$6,$7,'received',$8,0,$9,$10,$11,$12,$13,true)
        ON CONFLICT DO NOTHING
        RETURNING delivery_id
        "#,
    )
    .bind(delivery.connection_id)
    .bind(&delivery.delivery_id)
    .bind(&delivery.event_name)
    .bind(&delivery.action)
    .bind(&delivery.object_kind)
    .bind(&delivery.object_external_id)
    .bind(delivery.payload_sha256.to_vec())
    .bind(delivery.received_at)
    .bind(&delivery.provider_identity)
    .bind(&delivery.provider_version)
    .bind(delivery.occurred_at)
    .bind(&delivery.provider_event_key)
    .bind(i32::try_from(delivery.payload_bytes).unwrap_or(i32::MAX))
    .fetch_optional(&mut *tx)
    .await
    .map_err(database_unavailable)?;

    if inserted.is_none() {
        return settle_existing_delivery(tx, &delivery, started).await;
    }

    let result = match binding_id {
        None => DeliveryResult {
            delivery_id: delivery.delivery_id.clone(),
            disposition: "ignored".to_owned(),
            projection_revision: None,
            reconcile_requested: false,
            fact_object_id: None,
            degradation: None,
        },
        Some(binding_id) => {
            if let Some(reason) = parsed.reconciliation_reason.as_deref() {
                let (projection_revision, fact_object_id) = invalidate_tx(
                    &mut tx,
                    binding_id,
                    parsed.invalidation.as_ref(),
                    &delivery,
                    reason,
                )
                .await?;
                queue_reconcile_tx(&mut tx, binding_id, reason).await?;
                DeliveryResult {
                    delivery_id: delivery.delivery_id.clone(),
                    disposition: "reconcile_required".to_owned(),
                    projection_revision,
                    reconcile_requested: true,
                    fact_object_id,
                    degradation: None,
                }
            } else if let Some(fact) = parsed.fact.as_ref() {
                apply_fact_tx(&mut tx, binding_id, fact, &delivery).await?
            } else {
                DeliveryResult {
                    delivery_id: delivery.delivery_id.clone(),
                    disposition: "ignored".to_owned(),
                    projection_revision: None,
                    reconcile_requested: false,
                    fact_object_id: None,
                    degradation: None,
                }
            }
        }
    };

    record_result_tx(
        &mut tx,
        &delivery,
        &result,
        parsed.reconciliation_reason.as_deref(),
        elapsed_millis(started),
    )
    .await?;
    tx.commit().await.map_err(database_unavailable)?;
    tracing::info!(
        connection_id = %delivery.connection_id,
        delivery_id = %delivery.delivery_id,
        event_name = %delivery.event_name,
        disposition = %result.disposition,
        latency_ms = elapsed_millis(started),
        projection_revision = ?result.projection_revision,
        reconcile_requested = result.reconcile_requested,
        "GitHub webhook delivery processed"
    );
    Ok(result)
}

async fn claim_replay_guard_tx(
    tx: &mut Transaction<'_, Postgres>,
    delivery: &DeliveryRecord,
) -> std::result::Result<ReplayGuardResult, WebhookFailure> {
    let inserted = sqlx::query_scalar::<_, bool>(
        r#"
        INSERT INTO kshift.github_delivery_replay_guard (
            connection_id, delivery_id, payload_sha256, first_seen_at, last_seen_at
        )
        VALUES ($1,$2,$3,$4,$4)
        ON CONFLICT DO NOTHING
        RETURNING true
        "#,
    )
    .bind(delivery.connection_id)
    .bind(&delivery.delivery_id)
    .bind(delivery.payload_sha256.to_vec())
    .bind(delivery.received_at)
    .fetch_optional(&mut **tx)
    .await
    .map_err(database_unavailable)?;
    if inserted == Some(true) {
        return Ok(ReplayGuardResult::New);
    }

    let digest = sqlx::query_scalar::<_, Vec<u8>>(
        "SELECT payload_sha256 FROM kshift.github_delivery_replay_guard WHERE connection_id=$1 AND delivery_id=$2 FOR UPDATE",
    )
    .bind(delivery.connection_id)
    .bind(&delivery.delivery_id)
    .fetch_one(&mut **tx)
    .await
    .map_err(database_unavailable)?;
    if digest.as_slice() == delivery.payload_sha256 {
        sqlx::query(
            "UPDATE kshift.github_delivery_replay_guard SET attempts=attempts+1, replay_attempts=replay_attempts+1, last_seen_at=now() WHERE connection_id=$1 AND delivery_id=$2",
        )
        .bind(delivery.connection_id)
        .bind(&delivery.delivery_id)
        .execute(&mut **tx)
        .await
        .map_err(database_unavailable)?;
        Ok(ReplayGuardResult::Duplicate)
    } else {
        sqlx::query(
            "UPDATE kshift.github_delivery_replay_guard SET attempts=attempts+1, conflict_attempts=conflict_attempts+1, last_seen_at=now() WHERE connection_id=$1 AND delivery_id=$2",
        )
        .bind(delivery.connection_id)
        .bind(&delivery.delivery_id)
        .execute(&mut **tx)
        .await
        .map_err(database_unavailable)?;
        Ok(ReplayGuardResult::Conflict)
    }
}

async fn settle_existing_delivery(
    mut tx: Transaction<'_, Postgres>,
    delivery: &DeliveryRecord,
    started: Instant,
) -> std::result::Result<DeliveryResult, WebhookFailure> {
    let existing = sqlx::query_as::<_, (Vec<u8>, Option<String>)>(
        "SELECT payload_sha256, duplicate_of_delivery_id FROM kshift.github_delivery WHERE connection_id = $1 AND delivery_id = $2",
    )
    .bind(delivery.connection_id)
    .bind(&delivery.delivery_id)
    .fetch_optional(&mut *tx)
    .await
    .map_err(database_unavailable)?;
    if let Some((digest, _)) = existing {
        if digest.as_slice() != delivery.payload_sha256 {
            sqlx::query(
                "UPDATE kshift.github_delivery SET attempts = attempts + 1, error_class = 'replay_conflict', processed_at = now(), latency_ms = $3 WHERE connection_id = $1 AND delivery_id = $2",
            )
            .bind(delivery.connection_id)
            .bind(&delivery.delivery_id)
            .bind(elapsed_millis(started))
            .execute(&mut *tx)
            .await
            .map_err(database_unavailable)?;
            tx.commit().await.map_err(database_unavailable)?;
            return Err(WebhookFailure::Conflict("delivery replay digest mismatch"));
        }
        sqlx::query(
            "UPDATE kshift.github_delivery SET attempts = attempts + 1, processed_at = now(), latency_ms = $3 WHERE connection_id = $1 AND delivery_id = $2",
        )
        .bind(delivery.connection_id)
        .bind(&delivery.delivery_id)
        .bind(elapsed_millis(started))
        .execute(&mut *tx)
        .await
        .map_err(database_unavailable)?;
        tx.commit().await.map_err(database_unavailable)?;
        return Ok(DeliveryResult {
            delivery_id: delivery.delivery_id.clone(),
            disposition: "duplicate".to_owned(),
            projection_revision: None,
            reconcile_requested: false,
            fact_object_id: None,
            degradation: None,
        });
    }

    let duplicate_of = sqlx::query_scalar::<_, String>(
        "SELECT delivery_id FROM kshift.github_delivery WHERE connection_id = $1 AND provider_event_key = $2 LIMIT 1",
    )
    .bind(delivery.connection_id)
    .bind(delivery.provider_event_key.as_deref())
    .fetch_optional(&mut *tx)
    .await
    .map_err(database_unavailable)?;

    let Some(duplicate_of) = duplicate_of else {
        return Err(WebhookFailure::Unavailable(
            "webhook delivery ledger conflict",
        ));
    };
    sqlx::query(
        r#"
        INSERT INTO kshift.github_delivery (
            connection_id, delivery_id, event_name, action, object_kind,
            object_external_id, payload_sha256, state, received_at, processed_at,
            attempts, provider_identity, provider_version, occurred_at,
            provider_event_key, duplicate_of_delivery_id, disposition,
            latency_ms, payload_bytes, signature_verified
        )
        VALUES ($1,$2,$3,$4,$5,$6,$7,'duplicate',$8,now(),1,$9,$10,$11,NULL,$12,'duplicate',$13,$14,true)
        "#,
    )
    .bind(delivery.connection_id)
    .bind(&delivery.delivery_id)
    .bind(&delivery.event_name)
    .bind(&delivery.action)
    .bind(&delivery.object_kind)
    .bind(&delivery.object_external_id)
    .bind(delivery.payload_sha256.to_vec())
    .bind(delivery.received_at)
    .bind(&delivery.provider_identity)
    .bind(&delivery.provider_version)
    .bind(delivery.occurred_at)
    .bind(&duplicate_of)
    .bind(elapsed_millis(started))
    .bind(i32::try_from(delivery.payload_bytes).unwrap_or(i32::MAX))
    .execute(&mut *tx)
    .await
    .map_err(database_unavailable)?;
    tx.commit().await.map_err(database_unavailable)?;
    Ok(DeliveryResult {
        delivery_id: delivery.delivery_id.clone(),
        disposition: "duplicate".to_owned(),
        projection_revision: None,
        reconcile_requested: false,
        fact_object_id: None,
        degradation: None,
    })
}

async fn lock_projection_state_tx(
    tx: &mut Transaction<'_, Postgres>,
    binding_id: Uuid,
) -> std::result::Result<i64, WebhookFailure> {
    let scan_generation = sqlx::query_scalar::<_, i64>(
        "SELECT scan_generation FROM kshift.github_sync_state WHERE binding_id = $1 FOR UPDATE",
    )
    .bind(binding_id)
    .fetch_optional(&mut **tx)
    .await
    .map_err(database_unavailable)?
    .ok_or(WebhookFailure::Unavailable("GitHub sync state is missing"))?;
    let state = sqlx::query_scalar::<_, String>(
        "SELECT state FROM kshift.github_project_binding WHERE id = $1 FOR NO KEY UPDATE",
    )
    .bind(binding_id)
    .fetch_optional(&mut **tx)
    .await
    .map_err(database_unavailable)?
    .ok_or(WebhookFailure::Unavailable("GitHub binding is missing"))?;
    if state != "enabled" {
        return Err(WebhookFailure::Unavailable("GitHub binding is not enabled"));
    }
    Ok(scan_generation)
}

async fn invalidate_tx(
    tx: &mut Transaction<'_, Postgres>,
    binding_id: Uuid,
    invalidation: Option<&Invalidation>,
    delivery: &DeliveryRecord,
    reason: &str,
) -> std::result::Result<(Option<u64>, Option<Uuid>), WebhookFailure> {
    let Some(invalidation) = invalidation else {
        return Ok((None, None));
    };
    lock_projection_state_tx(tx, binding_id).await?;
    let now = Utc::now();
    match invalidation {
        Invalidation::Object {
            kind,
            external_object_id,
        } => {
            let object_id = sqlx::query_scalar::<_, Uuid>(
                r#"
                UPDATE kshift.github_external_object
                SET freshness = 'stale',
                    source_document_dirty = true,
                    source_document_generation = source_document_generation + 1,
                    updated_at = $4
                WHERE binding_id = $1 AND kind = $2 AND external_object_id = $3
                  AND visibility = 'visible'
                  AND EXISTS (
                      SELECT 1 FROM kshift.github_project_binding b
                      WHERE b.id = $1 AND b.state = 'enabled'
                  )
                RETURNING id
                "#,
            )
            .bind(binding_id)
            .bind(kind)
            .bind(external_object_id)
            .bind(now)
            .fetch_optional(&mut **tx)
            .await
            .map_err(database_unavailable)?;
            let Some(object_id) = object_id else {
                sqlx::query(
                    r#"
                    INSERT INTO kshift.github_fact_invalidation (
                        binding_id, kind, external_object_id, invalidated_at, delivery_id, reason
                    )
                    VALUES ($1,$2,$3,$4,$5,$6)
                    ON CONFLICT (binding_id, kind, external_object_id) DO UPDATE SET
                        invalidated_at = EXCLUDED.invalidated_at,
                        delivery_id = EXCLUDED.delivery_id,
                        reason = EXCLUDED.reason
                    "#,
                )
                .bind(binding_id)
                .bind(kind)
                .bind(external_object_id)
                .bind(now)
                .bind(&delivery.delivery_id)
                .bind(reason)
                .execute(&mut **tx)
                .await
                .map_err(database_unavailable)?;
                return Ok((None, None));
            };
            let revision = bump_revision_tx(
                tx,
                binding_id,
                now,
                "webhook_source_invalidated",
                v1::GitHubProjectionChange {
                    change: Some(v1::git_hub_projection_change::Change::ObjectId(
                        object_id.to_string(),
                    )),
                },
            )
            .await?;
            Ok((Some(revision), Some(object_id)))
        }
        Invalidation::Binding => {
            let revision = sqlx::query_scalar::<_, i64>(
                r#"
                UPDATE kshift.github_project_binding
                SET freshness = 'stale', projection_revision = projection_revision + 1, updated_at = $2
                WHERE id = $1 AND state = 'enabled'
                RETURNING projection_revision
                "#,
            )
            .bind(binding_id)
            .bind(now)
            .fetch_optional(&mut **tx)
            .await
            .map_err(database_unavailable)?;
            let Some(revision) = revision else {
                return Ok((None, None));
            };
            let revision = u64::try_from(revision)
                .map_err(|_| WebhookFailure::Unavailable("projection revision is invalid"))?;
            insert_projection_event_tx(
                tx,
                binding_id,
                revision,
                now,
                "webhook_binding_invalidated",
                v1::GitHubProjectionChange {
                    change: Some(v1::git_hub_projection_change::Change::RepositoryUpdated(
                        true,
                    )),
                },
            )
            .await?;
            Ok((Some(revision), None))
        }
    }
}

async fn bump_revision_tx(
    tx: &mut Transaction<'_, Postgres>,
    binding_id: Uuid,
    now: DateTime<Utc>,
    event_kind: &str,
    change: v1::GitHubProjectionChange,
) -> std::result::Result<u64, WebhookFailure> {
    let revision = sqlx::query_scalar::<_, i64>(
        "UPDATE kshift.github_project_binding SET projection_revision = projection_revision + 1, updated_at = $2 WHERE id = $1 AND state = 'enabled' RETURNING projection_revision",
    )
    .bind(binding_id)
    .bind(now)
    .fetch_optional(&mut **tx)
    .await
    .map_err(database_unavailable)?
    .ok_or(WebhookFailure::Unavailable("GitHub binding is not enabled"))?;
    let revision = u64::try_from(revision)
        .map_err(|_| WebhookFailure::Unavailable("projection revision is invalid"))?;
    insert_projection_event_tx(tx, binding_id, revision, now, event_kind, change).await?;
    Ok(revision)
}

async fn insert_projection_event_tx(
    tx: &mut Transaction<'_, Postgres>,
    binding_id: Uuid,
    revision: u64,
    now: DateTime<Utc>,
    event_kind: &str,
    change: v1::GitHubProjectionChange,
) -> std::result::Result<(), WebhookFailure> {
    let event = v1::GitHubProjectionEvent {
        binding_id: binding_id.to_string(),
        revision,
        changes: vec![change],
        occurred_at: Some(prost_types::Timestamp {
            seconds: now.timestamp(),
            nanos: now.timestamp_subsec_nanos() as i32,
        }),
    };
    sqlx::query(
        r#"
        INSERT INTO kshift.github_projection_event (
            binding_id, revision, event_kind, payload, created_at, expires_at
        )
        VALUES ($1,$2,$3,$4,$5,$5 + make_interval(days => 30))
        "#,
    )
    .bind(binding_id)
    .bind(i64::try_from(revision).map_err(|_| WebhookFailure::Unavailable("revision overflow"))?)
    .bind(event_kind)
    .bind(event.encode_to_vec())
    .bind(now)
    .execute(&mut **tx)
    .await
    .map_err(database_unavailable)?;
    Ok(())
}

async fn queue_reconcile_tx(
    tx: &mut Transaction<'_, Postgres>,
    binding_id: Uuid,
    reason: &str,
) -> std::result::Result<(), WebhookFailure> {
    sqlx::query(
        "UPDATE kshift.github_sync_state s SET next_poll_at = now(), reconcile_requested = true, reconcile_reason = $2, reconcile_requested_at = now(), updated_at = now() FROM kshift.github_project_binding b WHERE s.binding_id = $1 AND b.id = s.binding_id AND b.state = 'enabled'",
    )
    .bind(binding_id)
    .bind(reason)
    .execute(&mut **tx)
    .await
    .map_err(database_unavailable)?;
    tracing::warn!(
        %binding_id,
        reason,
        "GitHub webhook deferred to reconcile"
    );
    Ok(())
}

async fn apply_fact_tx(
    tx: &mut Transaction<'_, Postgres>,
    binding_id: Uuid,
    fact: &WebhookFact,
    delivery: &DeliveryRecord,
) -> std::result::Result<DeliveryResult, WebhookFailure> {
    let scan_generation = lock_projection_state_tx(tx, binding_id).await?;

    let id = object_id(
        binding_id,
        fact.object.kind,
        &fact.object.external_object_id,
    );
    let payload_digest = Sha256::digest(
        serde_json::to_vec(&fact.object)
            .map_err(|_| WebhookFailure::Unavailable("fact encoding failed"))?,
    )
    .to_vec();
    let event_time = fact.object.external_updated_at.or(delivery.occurred_at);
    let existing = sqlx::query_as::<_, (Option<DateTime<Utc>>, String, Vec<u8>, String, bool)>(
        "SELECT external_updated_at, source_version, payload_digest, visibility, source_conflict_pending FROM kshift.github_external_object WHERE binding_id=$1 AND kind=$2 AND external_object_id=$3 FOR UPDATE",
    )
    .bind(binding_id)
    .bind(fact.object.kind.as_str())
    .bind(&fact.object.external_object_id)
    .fetch_optional(&mut **tx)
    .await
    .map_err(database_unavailable)?;
    let now = Utc::now();
    if let Some((existing_time, existing_version, existing_digest, existing_visibility, pending)) =
        existing.as_ref()
    {
        let incoming_key = (
            event_time.unwrap_or_else(|| DateTime::<Utc>::from_timestamp(0, 0).unwrap()),
            fact.object.source_version.as_str(),
        );
        let existing_key = (
            existing_time.unwrap_or_else(|| DateTime::<Utc>::from_timestamp(0, 0).unwrap()),
            existing_version.as_str(),
        );
        if incoming_key == existing_key {
            let conflict =
                existing_digest != &payload_digest || existing_visibility != fact.visibility;
            if conflict || *pending {
                let mut projection_revision = None;
                if !*pending {
                    let source_document_conflict = matches!(
                        fact.object.kind,
                        GitHubObjectKind::Issue
                            | GitHubObjectKind::Discussion
                            | GitHubObjectKind::PullRequest
                    );
                    sqlx::query(
                        r#"
                        UPDATE kshift.github_external_object
                        SET freshness='stale',
                            source_conflict_pending=true,
                            source_document_dirty = source_document_dirty OR $2,
                            source_document_generation = source_document_generation + 1,
                            updated_at=$3
                        WHERE id=$1
                        "#,
                    )
                    .bind(id)
                    .bind(source_document_conflict)
                    .bind(now)
                    .execute(&mut **tx)
                    .await
                    .map_err(database_unavailable)?;
                    projection_revision = Some(
                        bump_revision_tx(
                            tx,
                            binding_id,
                            now,
                            "webhook_fact_conflict",
                            v1::GitHubProjectionChange {
                                change: Some(v1::git_hub_projection_change::Change::ObjectId(
                                    id.to_string(),
                                )),
                            },
                        )
                        .await?,
                    );
                }
                queue_reconcile_tx(&mut *tx, binding_id, "webhook_same_provider_conflict").await?;
                return Ok(DeliveryResult {
                    delivery_id: delivery.delivery_id.clone(),
                    disposition: "reconcile_required".to_owned(),
                    projection_revision,
                    reconcile_requested: true,
                    fact_object_id: Some(id),
                    degradation: Some("webhook_same_provider_conflict".to_owned()),
                });
            }
            return Ok(DeliveryResult {
                delivery_id: delivery.delivery_id.clone(),
                disposition: "duplicate".to_owned(),
                projection_revision: None,
                reconcile_requested: false,
                fact_object_id: Some(id),
                degradation: None,
            });
        }
        if incoming_key < existing_key {
            return Ok(DeliveryResult {
                delivery_id: delivery.delivery_id.clone(),
                disposition: "stale".to_owned(),
                projection_revision: None,
                reconcile_requested: false,
                fact_object_id: None,
                degradation: None,
            });
        }
    }

    let pending_invalidation = sqlx::query_scalar::<_, bool>(
        "DELETE FROM kshift.github_fact_invalidation WHERE binding_id=$1 AND kind=$2 AND external_object_id=$3 RETURNING true",
    )
    .bind(binding_id)
    .bind(fact.object.kind.as_str())
    .bind(&fact.object.external_object_id)
    .fetch_optional(&mut **tx)
    .await
    .map_err(database_unavailable)?
    .unwrap_or(false);
    let tombstones_at =
        (fact.visibility == "deleted").then_some(delivery.occurred_at.unwrap_or(now));
    let changed = sqlx::query_scalar::<_, Uuid>(
        r#"
        INSERT INTO kshift.github_external_object (
            id, binding_id, kind, external_object_id, parent_external_object_id,
            source_version, payload_digest, title, workflow_state, author_login,
            source_url, external_updated_at, last_synced_at, freshness, metadata,
            is_truncated, visibility, tombstoned_at, last_seen_generation,
            created_at, updated_at, fact_source, source_document_dirty,
            source_document_generation
        )
        VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,
            CASE WHEN $19 THEN 'stale' ELSE 'fresh' END,$14,$15,$16,$17,$18,$13,$13,'webhook',$19,$20)
        ON CONFLICT (binding_id, kind, external_object_id) DO UPDATE SET
            parent_external_object_id = COALESCE(EXCLUDED.parent_external_object_id,
                kshift.github_external_object.parent_external_object_id),
            source_version = EXCLUDED.source_version,
            payload_digest = EXCLUDED.payload_digest,
            title = COALESCE(EXCLUDED.title, kshift.github_external_object.title),
            workflow_state = COALESCE(EXCLUDED.workflow_state,
                kshift.github_external_object.workflow_state),
            author_login = COALESCE(EXCLUDED.author_login,
                kshift.github_external_object.author_login),
            source_url = EXCLUDED.source_url,
            external_updated_at = COALESCE(EXCLUDED.external_updated_at,
                kshift.github_external_object.external_updated_at),
            last_synced_at = EXCLUDED.last_synced_at,
            freshness = CASE WHEN kshift.github_external_object.source_document_dirty
                                  OR EXCLUDED.source_document_dirty
                             THEN 'stale' ELSE 'fresh' END,
            source_document_dirty = kshift.github_external_object.source_document_dirty
                                  OR EXCLUDED.source_document_dirty,
            source_document_generation = kshift.github_external_object.source_document_generation
                + 1 + CASE WHEN EXCLUDED.source_document_generation > 0 THEN 1 ELSE 0 END,
            source_conflict_pending = false,
            fact_source = 'webhook',
            metadata = kshift.github_external_object.metadata || EXCLUDED.metadata,
            is_truncated = EXCLUDED.is_truncated,
            visibility = EXCLUDED.visibility,
            tombstoned_at = EXCLUDED.tombstoned_at,
            updated_at = EXCLUDED.updated_at
        WHERE (
            COALESCE(EXCLUDED.external_updated_at, 'epoch'::timestamptz),
            EXCLUDED.source_version
        ) > (
            COALESCE(kshift.github_external_object.external_updated_at, 'epoch'::timestamptz),
            kshift.github_external_object.source_version
        )
        RETURNING id
        "#,
    )
    .bind(id)
    .bind(binding_id)
    .bind(fact.object.kind.as_str())
    .bind(&fact.object.external_object_id)
    .bind(&fact.object.parent_external_object_id)
    .bind(&fact.object.source_version)
    .bind(&payload_digest)
    .bind(&fact.object.title)
    .bind(&fact.object.workflow_state)
    .bind(&fact.object.author_login)
    .bind(&fact.object.source_url)
    .bind(event_time)
    .bind(now)
    .bind(&fact.object.metadata)
    .bind(fact.object.is_truncated)
    .bind(fact.visibility)
    .bind(tombstones_at)
    .bind(scan_generation)
    .bind(pending_invalidation)
    .bind(i64::from(pending_invalidation))
    .fetch_optional(&mut **tx)
    .await
    .map_err(database_unavailable)?;

    let Some(fact_object_id) = changed else {
        let existing = sqlx::query_as::<_, (Vec<u8>, Option<DateTime<Utc>>)>(
            "SELECT payload_digest, external_updated_at FROM kshift.github_external_object WHERE binding_id = $1 AND kind = $2 AND external_object_id = $3",
        )
        .bind(binding_id)
        .bind(fact.object.kind.as_str())
        .bind(&fact.object.external_object_id)
        .fetch_optional(&mut **tx)
        .await
        .map_err(database_unavailable)?;
        let disposition = if existing
            .as_ref()
            .is_some_and(|(digest, _)| digest == &payload_digest)
        {
            "duplicate"
        } else {
            "stale"
        };
        return Ok(DeliveryResult {
            delivery_id: delivery.delivery_id.clone(),
            disposition: disposition.to_owned(),
            projection_revision: None,
            reconcile_requested: false,
            fact_object_id: None,
            degradation: None,
        });
    };

    if matches!(
        fact.object.kind,
        GitHubObjectKind::Issue | GitHubObjectKind::Discussion | GitHubObjectKind::PullRequest
    ) {
        if let Some(body) = fact.object.metadata.get("body").and_then(Value::as_str) {
            let body_is_truncated = fact
                .object
                .metadata
                .get("body_is_truncated")
                .and_then(Value::as_bool)
                .unwrap_or(false);
            sqlx::query(
                r#"
                INSERT INTO kshift.github_source_document (
                    object_id, body_markdown, body_sha256, is_truncated, fetched_at
                )
                VALUES ($1,$2,$3,$4,$5)
                ON CONFLICT (object_id) DO UPDATE SET
                    body_markdown = EXCLUDED.body_markdown,
                    body_sha256 = EXCLUDED.body_sha256,
                    is_truncated = EXCLUDED.is_truncated,
                    fetched_at = EXCLUDED.fetched_at
                "#,
            )
            .bind(fact_object_id)
            .bind(body)
            .bind(Sha256::digest(body.as_bytes()).to_vec())
            .bind(body_is_truncated)
            .bind(now)
            .execute(&mut **tx)
            .await
            .map_err(database_unavailable)?;
        }
    }

    let revision = bump_revision_tx(
        tx,
        binding_id,
        now,
        "webhook_fact",
        v1::GitHubProjectionChange {
            change: Some(v1::git_hub_projection_change::Change::ObjectId(
                fact_object_id.to_string(),
            )),
        },
    )
    .await?;

    Ok(DeliveryResult {
        delivery_id: delivery.delivery_id.clone(),
        disposition: "applied".to_owned(),
        projection_revision: Some(revision),
        reconcile_requested: false,
        fact_object_id: Some(fact_object_id),
        degradation: None,
    })
}

async fn record_result_tx(
    tx: &mut Transaction<'_, Postgres>,
    delivery: &DeliveryRecord,
    result: &DeliveryResult,
    degradation: Option<&str>,
    latency_ms: i32,
) -> std::result::Result<(), WebhookFailure> {
    let state = match result.disposition.as_str() {
        "ignored" => "ignored",
        "failed" => "failed",
        _ => "processed",
    };
    sqlx::query(
        r#"
        UPDATE kshift.github_delivery
        SET state = $3,
            processed_at = now(),
            latency_ms = $4,
            disposition = $5,
            projection_revision = $6,
            reconcile_requested = $7,
            degradation = $8,
            fact_object_id = $9
        WHERE connection_id = $1 AND delivery_id = $2
        "#,
    )
    .bind(delivery.connection_id)
    .bind(&delivery.delivery_id)
    .bind(state)
    .bind(latency_ms)
    .bind(&result.disposition)
    .bind(
        result
            .projection_revision
            .map(i64::try_from)
            .transpose()
            .map_err(|_| WebhookFailure::Unavailable("revision overflow"))?,
    )
    .bind(result.reconcile_requested)
    .bind(result.degradation.as_deref().or(degradation))
    .bind(result.fact_object_id)
    .execute(&mut **tx)
    .await
    .map_err(database_unavailable)?;
    Ok(())
}

fn parse_webhook(
    event_name: &str,
    payload: &Value,
) -> std::result::Result<ParsedWebhook, WebhookFailure> {
    let _repository_id = payload
        .pointer("/repository/id")
        .and_then(Value::as_i64)
        .ok_or(WebhookFailure::BadRequest(
            "webhook payload is missing repository identity",
        ))?;
    let _repository_full_name = payload
        .pointer("/repository/full_name")
        .and_then(Value::as_str)
        .ok_or(WebhookFailure::BadRequest(
            "webhook payload is missing repository name",
        ))?;
    let action = payload
        .get("action")
        .and_then(Value::as_str)
        .filter(|value| value.len() <= MAX_EVENT_STRING_BYTES)
        .map(str::to_owned);

    match event_name {
        "issues" => {
            let issue = payload
                .get("issue")
                .ok_or(WebhookFailure::BadRequest("issues event is missing issue"))?;
            let object = issue_fact(issue)?;
            let deleted = action.as_deref() == Some("deleted");
            fact_event(action, object, deleted)
        }
        "discussion" => {
            let discussion = payload.get("discussion").ok_or(WebhookFailure::BadRequest(
                "discussion event is missing discussion",
            ))?;
            let object = discussion_fact(discussion)?;
            let deleted = action.as_deref() == Some("deleted");
            fact_event(action, object, deleted)
        }
        "pull_request" => {
            let pull_request = payload
                .get("pull_request")
                .ok_or(WebhookFailure::BadRequest(
                    "pull_request event is missing pull_request",
                ))?;
            let object = pull_request_fact(pull_request)?;
            let deleted = action.as_deref() == Some("deleted");
            fact_event(action, object, deleted)
        }
        "pull_request_review" => {
            let review = payload.get("review").ok_or(WebhookFailure::BadRequest(
                "pull_request_review event is missing review",
            ))?;
            let pull_request = payload
                .get("pull_request")
                .ok_or(WebhookFailure::BadRequest(
                    "pull_request_review event is missing pull request",
                ))?;
            let object = review_fact(review, pull_request)?;
            fact_event(action, object, false)
        }
        "check_run" => {
            let check_run = payload.get("check_run").ok_or(WebhookFailure::BadRequest(
                "check_run event is missing check_run",
            ))?;
            let object = check_run_fact(check_run)?;
            fact_event(action, object, false)
        }
        "push" => {
            let head = payload.get("head_commit").filter(|value| !value.is_null());
            let observation = head.and_then(|head| timestamp_observation(head, "timestamp"));
            Ok(ParsedWebhook {
                action,
                object_kind: Some("commit".to_owned()),
                object_external_id: head
                    .and_then(|head| head.get("id"))
                    .and_then(Value::as_str)
                    .filter(|value| nonempty_bounded(value, MAX_EVENT_STRING_BYTES))
                    .map(str::to_owned),
                provider_version: observation.map(|(value, _)| value.to_owned()),
                occurred_at: observation.map(|(_, value)| value),
                fact: None,
                invalidation: Some(Invalidation::Binding),
                reconciliation_reason: Some("push_reconcile".to_owned()),
            })
        }
        "issue_comment" | "discussion_comment" | "pull_request_review_comment" => {
            let (kind, object_external_id) = match event_name {
                "issue_comment" => (
                    "issue",
                    payload
                        .pointer("/issue/number")
                        .and_then(Value::as_u64)
                        .map(|value| value.to_string()),
                ),
                "discussion_comment" => (
                    "discussion",
                    payload
                        .pointer("/discussion/id")
                        .and_then(Value::as_str)
                        .map(str::to_owned),
                ),
                _ => (
                    "pull_request",
                    payload
                        .pointer("/pull_request/number")
                        .and_then(Value::as_u64)
                        .map(|value| value.to_string()),
                ),
            };
            let observation = payload.get("comment").and_then(|comment| {
                timestamp_observation(comment, "updated_at")
                    .or_else(|| timestamp_observation(comment, "created_at"))
            });
            let invalid =
                object_external_id
                    .as_ref()
                    .map(|external_object_id| Invalidation::Object {
                        kind: kind.to_owned(),
                        external_object_id: external_object_id.clone(),
                    });
            Ok(ParsedWebhook {
                action,
                object_kind: Some(kind.to_owned()),
                object_external_id,
                provider_version: observation.map(|(value, _)| value.to_owned()),
                occurred_at: observation.map(|(_, value)| value),
                fact: None,
                invalidation: invalid,
                reconciliation_reason: Some(format!("{event_name}_reconcile")),
            })
        }
        "repository"
        | "label"
        | "milestone"
        | "status"
        | "pull_request_review_thread"
        | "merge_group" => Ok(ParsedWebhook {
            action,
            object_kind: None,
            object_external_id: None,
            provider_version: None,
            occurred_at: None,
            fact: None,
            invalidation: Some(Invalidation::Binding),
            reconciliation_reason: Some(format!("{event_name}_reconcile")),
        }),
        _ => Ok(ParsedWebhook {
            action,
            object_kind: None,
            object_external_id: None,
            provider_version: None,
            occurred_at: None,
            fact: None,
            invalidation: Some(Invalidation::Binding),
            reconciliation_reason: Some("unsupported_event_reconcile".to_owned()),
        }),
    }
}

fn fact_event(
    action: Option<String>,
    object: GitHubObjectData,
    deleted: bool,
) -> std::result::Result<ParsedWebhook, WebhookFailure> {
    let provider_version = Some(object.source_version.clone());
    let occurred_at = object.external_updated_at;
    Ok(ParsedWebhook {
        action,
        object_kind: Some(object.kind.as_str().to_owned()),
        object_external_id: Some(object.external_object_id.clone()),
        provider_version,
        occurred_at,
        fact: Some(WebhookFact {
            object,
            visibility: if deleted { "deleted" } else { "visible" },
        }),
        invalidation: None,
        reconciliation_reason: None,
    })
}

fn issue_fact(issue: &Value) -> std::result::Result<GitHubObjectData, WebhookFailure> {
    fact::issue_fact(issue).map_err(fact_failure)
}

fn discussion_fact(discussion: &Value) -> std::result::Result<GitHubObjectData, WebhookFailure> {
    fact::discussion_fact(discussion).map_err(fact_failure)
}

fn pull_request_fact(
    pull_request: &Value,
) -> std::result::Result<GitHubObjectData, WebhookFailure> {
    fact::pull_request_fact(pull_request).map_err(fact_failure)
}

fn review_fact(
    review: &Value,
    pull_request: &Value,
) -> std::result::Result<GitHubObjectData, WebhookFailure> {
    let number =
        pull_request
            .get("number")
            .and_then(Value::as_u64)
            .ok_or(WebhookFailure::BadRequest(
                "pull_request_review event is missing pull request number",
            ))?;
    fact::review_fact(number, review).map_err(fact_failure)
}

fn check_run_fact(check_run: &Value) -> std::result::Result<GitHubObjectData, WebhookFailure> {
    let head_sha = check_run
        .pointer("/head_sha")
        .or_else(|| check_run.pointer("/check_suite/head_sha"))
        .and_then(Value::as_str)
        .ok_or(WebhookFailure::BadRequest(
            "check_run event is missing head SHA",
        ))?;
    fact::check_run_fact(head_sha, check_run).map_err(fact_failure)
}

fn fact_failure(error: FactError) -> WebhookFailure {
    WebhookFailure::BadRequest(error.0)
}

fn timestamp_observation<'a>(value: &'a Value, field: &str) -> Option<(&'a str, DateTime<Utc>)> {
    let text = value.get(field).and_then(Value::as_str)?;
    let timestamp = DateTime::parse_from_rfc3339(text).ok()?.with_timezone(&Utc);
    Some((text, timestamp))
}

fn nonempty_bounded(value: &str, max: usize) -> bool {
    !value.trim().is_empty() && value.len() <= max
}

fn json_depth(value: &Value) -> usize {
    match value {
        Value::Array(values) => 1 + values.iter().map(json_depth).max().unwrap_or(0),
        Value::Object(values) => 1 + values.values().map(json_depth).max().unwrap_or(0),
        _ => 1,
    }
}

fn map_api_error(error: ApiError) -> WebhookFailure {
    match error {
        ApiError::NotFound(_) => WebhookFailure::NotFound,
        ApiError::PermissionDenied => WebhookFailure::NotFound,
        ApiError::FailedPrecondition(_) => {
            WebhookFailure::Unavailable("GitHub integration is unavailable")
        }
        ApiError::Unavailable(_) => {
            WebhookFailure::Unavailable("GitHub integration is unavailable")
        }
        _ => {
            tracing::warn!(?error, "GitHub webhook database lookup failed");
            WebhookFailure::Unavailable("webhook persistence is unavailable")
        }
    }
}

fn database_unavailable(error: sqlx::Error) -> WebhookFailure {
    tracing::warn!(%error, "GitHub webhook persistence failed");
    WebhookFailure::Unavailable("webhook persistence is unavailable")
}

#[derive(Debug)]
enum WebhookFailure {
    BadRequest(&'static str),
    Unauthorized,
    NotFound,
    Conflict(&'static str),
    Unavailable(&'static str),
}

impl IntoResponse for WebhookFailure {
    fn into_response(self) -> Response {
        let (status, message) = match self {
            Self::BadRequest(message) => (StatusCode::BAD_REQUEST, message),
            Self::Unauthorized => (StatusCode::UNAUTHORIZED, "invalid webhook signature"),
            Self::NotFound => (StatusCode::NOT_FOUND, "webhook connection not found"),
            Self::Conflict(message) => (StatusCode::CONFLICT, message),
            Self::Unavailable(message) => (StatusCode::SERVICE_UNAVAILABLE, message),
        };
        (status, Json(json!({ "error": message }))).into_response()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::body::Body;
    use axum::http::Request;
    use tower::ServiceExt;

    fn signature(secret: &str, body: &[u8]) -> String {
        let mut mac = Hmac::<Sha256>::new_from_slice(secret.as_bytes()).unwrap();
        mac.update(body);
        format!("sha256={}", hex::encode(mac.finalize().into_bytes()))
    }

    #[test]
    fn signature_rejects_tampering_and_non_hex_values() {
        let body = br#"{"action":"opened"}"#;
        let valid = signature("secret", body);
        assert!(verify_signature("secret", body, &valid));
        assert!(!verify_signature("secret", b"tampered", &valid));
        assert!(!verify_signature("other", body, &valid));
        assert!(!verify_signature("secret", body, "sha256=not-hex"));
    }

    #[test]
    fn event_key_is_stable_and_changes_with_version() {
        let digest = [7_u8; 32];
        let event = |provider_version| ProviderEventKey {
            event_name: "issues",
            action: Some("edited"),
            repository_id: Some(42),
            object_kind: Some("issue"),
            object_external_id: Some("7"),
            provider_version: Some(provider_version),
            occurred_at: None,
            payload_digest: &digest,
        };
        let left = provider_event_key(event("v1"));
        let same = provider_event_key(event("v1"));
        let changed = provider_event_key(event("v2"));
        assert_eq!(left, same);
        assert_ne!(left, changed);
    }

    #[test]
    fn provider_event_shapes_normalize_to_existing_object_kinds() {
        let base = json!({
            "action": "edited",
            "installation": {"id": 456},
            "repository": {"id": 42, "full_name": "wyz541/Kshift"}
        });
        let mut discussion_payload = base.clone();
        discussion_payload["discussion"] = json!({
            "id": "D_1", "number": 1, "title": "Discuss", "body": "body",
            "updated_at": "2026-12-08T09:00:00Z", "html_url": "https://github.com/wyz541/Kshift/discussions/1"
        });
        let discussion = parse_webhook("discussion", &discussion_payload).unwrap();
        assert_eq!(discussion.object_kind.as_deref(), Some("discussion"));
        assert_eq!(discussion.object_external_id.as_deref(), Some("D_1"));

        let graphql_discussion = json!({
            "id": "D_1", "number": 1, "title": "Discuss", "body": "body",
            "updatedAt": "2026-12-08T09:00:00Z", "createdAt": "2026-12-08T08:00:00Z",
            "closedAt": null, "closed": false, "url": "https://github.com/wyz541/Kshift/discussions/1",
            "author": {"login": "octocat"}, "category": {"name": "Ideas"},
            "isAnswered": true, "answerChosenAt": "2026-12-08T08:30:00Z",
            "answer": {"url": "https://github.com/wyz541/Kshift/discussions/1#answer"}
        });
        let rest_discussion = json!({
            "id": "D_1", "number": 1, "title": "Discuss", "body": "body",
            "updated_at": "2026-12-08T09:00:00Z", "created_at": "2026-12-08T08:00:00Z",
            "closed_at": null, "state": "open", "html_url": "https://github.com/wyz541/Kshift/discussions/1",
            "user": {"login": "octocat"}, "category": {"name": "Ideas"},
            "answer_chosen_at": "2026-12-08T08:30:00Z",
            "answer_url": "https://github.com/wyz541/Kshift/discussions/1#answer"
        });
        assert_eq!(
            discussion_fact(&graphql_discussion).unwrap(),
            discussion_fact(&rest_discussion).unwrap()
        );

        let mut pull_payload = base.clone();
        pull_payload["action"] = json!("closed");
        pull_payload["pull_request"] = json!({
            "id": 10, "number": 2, "title": "Merged", "body": "body", "state": "closed",
            "updated_at": "2026-12-08T09:01:00Z", "merged": true,
            "merged_at": "2026-12-08T09:01:00Z", "merge_commit_sha": "abc",
            "html_url": "https://github.com/wyz541/Kshift/pull/2"
        });
        let pull = parse_webhook("pull_request", &pull_payload).unwrap();
        assert_eq!(pull.object_kind.as_deref(), Some("pull_request"));
        assert_eq!(pull.fact.unwrap().object.metadata["merged"], true);

        let mut review_payload = base.clone();
        review_payload["action"] = json!("submitted");
        review_payload["pull_request"] = json!({"number": 2});
        review_payload["review"] = json!({
            "id": 11, "state": "approved", "submitted_at": "2026-12-08T09:02:00Z",
            "commit_id": "abc", "html_url": "https://github.com/wyz541/Kshift/pull/2#pullrequestreview-11",
            "user": {"login": "reviewer"}
        });
        let review = parse_webhook("pull_request_review", &review_payload).unwrap();
        assert_eq!(review.object_kind.as_deref(), Some("review"));
        assert_eq!(
            review
                .fact
                .unwrap()
                .object
                .parent_external_object_id
                .as_deref(),
            Some("2")
        );

        let mut check_payload = base.clone();
        check_payload["action"] = json!("completed");
        check_payload["check_run"] = json!({
            "id": 12, "name": "ci", "status": "completed", "conclusion": "success",
            "started_at": "2026-12-08T09:03:00Z", "completed_at": "2026-12-08T09:04:00Z",
            "head_sha": "abc", "html_url": "https://github.com/wyz541/Kshift/runs/12"
        });
        let check = parse_webhook("check_run", &check_payload).unwrap();
        assert_eq!(check.object_kind.as_deref(), Some("check_run"));
        assert_eq!(
            check.fact.unwrap().object.workflow_state.as_deref(),
            Some("success")
        );

        let mut push_payload = base;
        push_payload["ref"] = json!("refs/heads/main");
        push_payload["after"] = json!("abc");
        push_payload["head_commit"] = json!({
            "id": "abc", "message": "Merge change", "timestamp": "2026-12-08T09:05:00Z",
            "author": {"name": "octocat", "email": "octocat@example.com"}
        });
        let push = parse_webhook("push", &push_payload).unwrap();
        assert_eq!(push.object_kind.as_deref(), Some("commit"));
        assert_eq!(push.object_external_id.as_deref(), Some("abc"));
    }

    #[test]
    fn discussion_repository_webhook_uses_node_id_and_matches_graphql_fact() {
        let payload: Value = serde_json::from_str(include_str!(
            "../../../../fixtures/github/discussion-edited-repository-webhook.json"
        ))
        .unwrap();
        let parsed = parse_webhook("discussion", &payload).unwrap();
        assert_eq!(parsed.object_kind.as_deref(), Some("discussion"));
        assert_eq!(
            parsed.object_external_id.as_deref(),
            Some("D_kwDOWK5mHc4Ar5RW")
        );

        let discussion = payload.get("discussion").unwrap();
        let webhook_fact = parsed.fact.unwrap().object;
        assert_eq!(
            webhook_fact.source_url,
            "https://github.com/wyz541/Kshift-288-sandbox/discussions/30"
        );
        let graphql_discussion = json!({
            "id": discussion["node_id"],
            "number": discussion["number"],
            "title": discussion["title"],
            "body": discussion["body"],
            "url": discussion["html_url"],
            "closed": false,
            "closedAt": null,
            "isAnswered": false,
            "answerChosenAt": null,
            "answer": null,
            "updatedAt": discussion["updated_at"],
            "createdAt": discussion["created_at"],
            "category": discussion["category"],
            "author": discussion["user"],
        });
        let polling_fact = discussion_fact(&graphql_discussion).unwrap();
        assert_eq!(webhook_fact, polling_fact);
        assert_eq!(
            Sha256::digest(serde_json::to_vec(&webhook_fact).unwrap()),
            Sha256::digest(serde_json::to_vec(&polling_fact).unwrap())
        );
    }

    #[test]
    fn discussion_identity_prefers_strings_then_uses_numeric_id() {
        let required = json!({
            "updatedAt": "2026-12-08T09:00:00Z",
            "url": "https://github.com/wyz541/Kshift/discussions/1"
        });
        let string_id = json!({
            "id": "D_string", "node_id": "D_node",
            "body": "", "updatedAt": required["updatedAt"], "url": required["url"]
        });
        assert_eq!(
            discussion_fact(&string_id).unwrap().external_object_id,
            "D_string"
        );

        let node_id = json!({
            "id": 11506774_u64, "node_id": "D_node",
            "body": "", "updatedAt": required["updatedAt"], "url": required["url"]
        });
        assert_eq!(
            discussion_fact(&node_id).unwrap().external_object_id,
            "D_node"
        );

        let numeric_id = json!({
            "id": 11506774_u64,
            "body": "", "updatedAt": required["updatedAt"], "url": required["url"]
        });
        assert_eq!(
            discussion_fact(&numeric_id).unwrap().external_object_id,
            "11506774"
        );
    }

    #[test]
    fn webhook_normalization_matches_polling_for_shared_rest_shapes() {
        let issue = json!({
            "id": 9001,
            "number": 7,
            "title": "Issue",
            "body": "body",
            "state": "open",
            "html_url": "https://github.com/wyz541/Kshift/issues/7",
            "updated_at": "2026-12-08T09:00:00Z",
            "created_at": "2026-12-08T08:00:00Z",
            "closed_at": null,
            "comments": 2,
            "user": {"login": "octocat"},
            "labels": [{"name": "type:task"}],
            "assignees": [{"login": "octocat"}],
            "milestone": {"title": "R0"},
            "type": {"name": "Task"},
            "state_reason": null,
            "sub_issues_summary": {"total": 1},
            "issue_dependencies_summary": {"blocked_by": 1}
        });
        assert_eq!(
            issue_fact(&issue).unwrap(),
            super::super::client::issue_from_json(&issue).unwrap()
        );
        let mut unicode_issue = issue.clone();
        unicode_issue["title"] = json!("中文标题".repeat(80));
        unicode_issue["body"] = json!("长正文".repeat(60_000));
        assert_eq!(
            issue_fact(&unicode_issue).unwrap(),
            super::super::client::issue_from_json(&unicode_issue).unwrap()
        );

        let pull = json!({
            "id": 10,
            "number": 2,
            "title": "Merged",
            "body": "body",
            "state": "closed",
            "updated_at": "2026-12-08T09:01:00Z",
            "merged_at": "2026-12-08T09:01:00Z",
            "merge_commit_sha": "abc",
            "html_url": "https://github.com/wyz541/Kshift/pull/2",
            "created_at": "2026-12-08T08:00:00Z",
            "closed_at": "2026-12-08T09:01:00Z",
            "user": {"login": "octocat"},
            "draft": false,
            "head": {"ref": "issue/333", "sha": "abc"},
            "base": {"ref": "main"},
            "labels": [{"name": "type:task"}],
            "assignees": [{"login": "octocat"}]
        });
        assert_eq!(
            pull_request_fact(&pull).unwrap(),
            super::super::client::pull_request_from_json(&pull).unwrap()
        );

        let review = json!({
            "id": 11,
            "state": "approved",
            "submitted_at": "2026-12-08T09:02:00Z",
            "commit_id": "abc",
            "html_url": "https://github.com/wyz541/Kshift/pull/2#pullrequestreview-11",
            "user": {"login": "reviewer"}
        });
        assert_eq!(
            review_fact(&review, &json!({"number": 2})).unwrap(),
            super::super::client::review_from_json(2, &review).unwrap()
        );

        let check = json!({
            "id": 12,
            "name": "ci",
            "status": "completed",
            "conclusion": "success",
            "started_at": "2026-12-08T09:03:00Z",
            "completed_at": "2026-12-08T09:04:00Z",
            "head_sha": "abc",
            "html_url": "https://github.com/wyz541/Kshift/runs/12"
        });
        assert_eq!(
            check_run_fact(&check).unwrap(),
            super::super::client::check_run_from_json("abc", &check).unwrap()
        );
        let queued_check = json!({
            "id": 13,
            "name": "queued ci",
            "status": "queued",
            "conclusion": null,
            "head_sha": "abc",
            "html_url": "https://github.com/wyz541/Kshift/runs/13"
        });
        assert_eq!(
            check_run_fact(&queued_check).unwrap(),
            super::super::client::check_run_from_json("abc", &queued_check).unwrap()
        );
    }

    #[tokio::test]
    async fn payload_size_limit_returns_413_before_handler() {
        let pool = PgPool::connect_lazy("postgresql://localhost/unused").unwrap();
        let app = router(
            pool,
            Arc::new(super::super::secret::InMemorySecretResolver::default()),
            64,
        );
        let request = Request::builder()
            .method("POST")
            .uri("/webhooks/github/00000000-0000-0000-0000-000000000000")
            .header("content-type", "application/json")
            .body(Body::from(vec![b'x'; 65]))
            .unwrap();
        let response = app.oneshot(request).await.unwrap();
        assert_eq!(response.status(), StatusCode::PAYLOAD_TOO_LARGE);
    }
}
