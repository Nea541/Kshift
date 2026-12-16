//! Deterministic P5K benchmark for the compact `project.overview` read path.
//!
//! The script-owned fixture must already be migrated and seeded. The before
//! path loads the full project snapshot and projects it in memory; the after
//! path calls the server-side compact count projection.

use std::{env, time::Duration};

use kshift_core::project_overview;
use kshift_server::{
    auth::TokenAuthenticator,
    config::{ApiLimits, ApiTimeouts, DatabaseConfig},
    core_api::{CoreApi, ExecutionContext},
    db,
    notifications::NotificationHub,
    service::{ApiSettings, KshiftApi},
};
use serde_json::{json, Value};
use tokio_util::sync::CancellationToken;
use uuid::Uuid;

fn required(name: &str) -> Result<String, Box<dyn std::error::Error>> {
    env::var(name).map_err(|_| format!("{name} is required").into())
}

fn parse_uuid(name: &str) -> Result<Uuid, Box<dyn std::error::Error>> {
    Uuid::parse_str(&required(name)?).map_err(|error| format!("{name} is invalid: {error}").into())
}

fn percentile_ns(samples: &[u64], percentile: f64) -> u64 {
    let mut ordered = samples.to_vec();
    ordered.sort_unstable();
    let index = ((percentile * ordered.len() as f64).ceil() as usize)
        .saturating_sub(1)
        .min(ordered.len() - 1);
    ordered[index]
}

fn summarize(label: &str, samples: &[u64]) -> Value {
    let mut ordered = samples.to_vec();
    ordered.sort_unstable();
    let p50 = percentile_ns(samples, 0.50);
    let p95 = percentile_ns(samples, 0.95);
    let mean = samples.iter().map(|value| *value as f64).sum::<f64>() / samples.len() as f64;
    json!({
        "label": label,
        "samples": samples,
        "sample_count": samples.len(),
        "min_ns": ordered[0],
        "p50_ns": p50,
        "p95_ns": p95,
        "max_ns": ordered[ordered.len() - 1],
        "mean_ns": mean.round() as u64,
        "throughput_per_second": 1_000_000_000.0 / p50 as f64,
    })
}

fn fresh_context(actor_id: Uuid) -> ExecutionContext {
    ExecutionContext::new(actor_id, false, Uuid::new_v4())
        .with_deadline(tokio::time::Instant::now() + Duration::from_secs(30))
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let database_url = required("KSHIFT_BENCH_DATABASE_URL")?;
    let project_id = parse_uuid("KSHIFT_BENCH_PROJECT_ID")?;
    let actor_id = parse_uuid("KSHIFT_BENCH_ACTOR_ID")?;
    let samples = env::var("KSHIFT_BENCH_SAMPLES")
        .ok()
        .map(|value| value.parse::<usize>())
        .transpose()?
        .unwrap_or(30);
    let warmup = env::var("KSHIFT_BENCH_WARMUP")
        .ok()
        .map(|value| value.parse::<usize>())
        .transpose()?
        .unwrap_or(5);
    if samples < 3 || warmup < 1 {
        return Err("samples must be >= 3 and warmup must be >= 1".into());
    }

    let pool = db::connect(&DatabaseConfig {
        url: database_url,
        min_connections: 1,
        max_connections: 8,
        acquire_timeout: Duration::from_secs(5),
        statement_timeout: Duration::from_secs(30),
        lock_timeout: Duration::from_secs(5),
        idle_in_transaction_timeout: Duration::from_secs(30),
    })
    .await?;
    let auth = TokenAuthenticator::from_entries(vec![(
        "project-overview-benchmark".to_owned(),
        actor_id,
    )])?;
    let api = KshiftApi::new(
        pool.clone(),
        auth,
        NotificationHub::new(1),
        ApiSettings {
            limits: ApiLimits {
                unary_rpc: 64,
                write_transactions: 1,
                event_streams: 1,
                streams_per_user: 1,
            },
            timeouts: ApiTimeouts {
                unary_request: Duration::from_secs(30),
                write_transaction: Duration::from_secs(30),
            },
            heartbeat_interval: Duration::from_secs(30),
            event_batch_size: 1,
            event_channel_capacity: 1,
            retention_days: 7,
        },
        CancellationToken::new(),
    );
    let before_snapshot = api
        .project_snapshot(&fresh_context(actor_id), project_id)
        .await?;
    let before_projection = project_overview(&before_snapshot);
    let after_projection = api
        .project_overview(&fresh_context(actor_id), project_id)
        .await?;
    let correctness_passed = before_projection.project == after_projection.project
        && before_projection.revision == after_projection.revision
        && before_projection.member_count == after_projection.member_count
        && before_projection.task_count == after_projection.task_count
        && before_projection.status_counts == after_projection.status_counts
        && before_projection.priority_counts == after_projection.priority_counts;
    if !correctness_passed {
        return Err("compact project overview differs from the snapshot projection".into());
    }
    if before_projection.task_count != 5_000 || before_projection.member_count != 100 {
        return Err(format!(
            "unexpected P5K shape: tasks={}, members={}",
            before_projection.task_count, before_projection.member_count
        )
        .into());
    }

    for _ in 0..warmup {
        let before = api
            .project_snapshot(&fresh_context(actor_id), project_id)
            .await?;
        std::hint::black_box(project_overview(&before));
        std::hint::black_box(
            api.project_overview(&fresh_context(actor_id), project_id)
                .await?,
        );
    }

    let mut before_samples = Vec::with_capacity(samples);
    let mut after_samples = Vec::with_capacity(samples);
    for index in 0..samples {
        if index % 2 == 0 {
            let started = std::time::Instant::now();
            let snapshot = api
                .project_snapshot(&fresh_context(actor_id), project_id)
                .await?;
            std::hint::black_box(project_overview(&snapshot));
            before_samples.push(started.elapsed().as_nanos() as u64);

            let started = std::time::Instant::now();
            std::hint::black_box(
                api.project_overview(&fresh_context(actor_id), project_id)
                    .await?,
            );
            after_samples.push(started.elapsed().as_nanos() as u64);
        } else {
            let started = std::time::Instant::now();
            std::hint::black_box(
                api.project_overview(&fresh_context(actor_id), project_id)
                    .await?,
            );
            after_samples.push(started.elapsed().as_nanos() as u64);

            let started = std::time::Instant::now();
            let snapshot = api
                .project_snapshot(&fresh_context(actor_id), project_id)
                .await?;
            std::hint::black_box(project_overview(&snapshot));
            before_samples.push(started.elapsed().as_nanos() as u64);
        }
    }

    let before = summarize("snapshot_then_projection", &before_samples);
    let after = summarize("direct_compact_projection", &after_samples);
    let p50_speedup =
        before["p50_ns"].as_u64().unwrap() as f64 / after["p50_ns"].as_u64().unwrap() as f64;
    let p95_speedup =
        before["p95_ns"].as_u64().unwrap() as f64 / after["p95_ns"].as_u64().unwrap() as f64;
    let output = json!({
        "schema_version": 1,
        "suite_id": "issue-391-project-overview-p5k-v1",
        "capability_id": "project.overview",
        "surface": "core_api_postgresql",
        "fixture": {
            "name": "P5K",
            "project_count": 1,
            "member_count": before_projection.member_count,
            "task_count": before_projection.task_count,
            "task_assignee_count": 5_000,
            "task_dependency_count": 4_999,
            "audit_count": 100,
        },
        "samples": samples,
        "warmup_samples": warmup,
        "correctness_passed": correctness_passed,
        "before": before,
        "after": after,
        "p50_speedup": p50_speedup,
        "p95_speedup": p95_speedup,
        "target_factor": 100,
        "status": if p50_speedup >= 100.0 && p95_speedup >= 100.0 { "achieved" } else { "missed" },
    });
    println!("{}", serde_json::to_string_pretty(&output)?);
    pool.close().await;
    Ok(())
}
