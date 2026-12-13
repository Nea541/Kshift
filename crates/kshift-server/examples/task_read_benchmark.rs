//! Deterministic P5K benchmark for compact `task.get` and `task.history` reads.
//!
//! The script-owned fixture must already be migrated and seeded. Each before
//! sample loads the full project snapshot and applies the legacy in-memory
//! projection; each after sample calls the dedicated server projection.

use std::{env, time::Duration};

use kshift_core::{task_history, task_summary};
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

fn capability_result(capability_id: &str, before: Value, after: Value) -> Value {
    let p50_speedup =
        before["p50_ns"].as_u64().unwrap() as f64 / after["p50_ns"].as_u64().unwrap() as f64;
    let p95_speedup =
        before["p95_ns"].as_u64().unwrap() as f64 / after["p95_ns"].as_u64().unwrap() as f64;
    json!({
        "capability_id": capability_id,
        "before": before,
        "after": after,
        "p50_speedup": p50_speedup,
        "p95_speedup": p95_speedup,
        "target_factor": 100,
        "status": if p50_speedup >= 100.0 && p95_speedup >= 100.0 {
            "achieved"
        } else {
            "missed"
        },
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
    let task_id = parse_uuid("KSHIFT_BENCH_TASK_ID")?;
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
    let auth =
        TokenAuthenticator::from_entries(vec![("task-read-benchmark".to_owned(), actor_id)])?;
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

    let snapshot = api
        .project_snapshot(&fresh_context(actor_id), project_id)
        .await?;
    let task = snapshot
        .tasks
        .iter()
        .find(|task| task.id == task_id)
        .ok_or("benchmark task is absent from the P5K snapshot")?;
    if snapshot.tasks.len() != 5_000 || snapshot.members.len() != 100 || snapshot.audit.len() != 100
    {
        return Err(format!(
            "unexpected P5K shape: tasks={}, members={}, audit={}",
            snapshot.tasks.len(),
            snapshot.members.len(),
            snapshot.audit.len()
        )
        .into());
    }
    if task.assignee_ids.is_empty() || task.dependency_task_ids.is_empty() {
        return Err("benchmark task must have an assignee and dependency".into());
    }

    let legacy_task = task_summary(task);
    let task_cold_started = std::time::Instant::now();
    let direct_task = api
        .task_summary(&fresh_context(actor_id), project_id, task_id)
        .await?;
    let task_cold_ns = task_cold_started.elapsed().as_nanos() as u64;
    let task_equal = direct_task.revision == snapshot.project.current_revision
        && direct_task.task == legacy_task;

    let legacy_history = task_history(&snapshot, task_id)?;
    let history_cold_started = std::time::Instant::now();
    let direct_history = api
        .task_history(&fresh_context(actor_id), project_id, task_id)
        .await?;
    let history_cold_ns = history_cold_started.elapsed().as_nanos() as u64;
    let history_equal = direct_history == legacy_history;
    if !task_equal || !history_equal {
        return Err(format!(
            "compact task reads differ from legacy snapshot projection: task_equal={task_equal}, history_equal={history_equal}"
        )
        .into());
    }
    if direct_history.entries.is_empty() {
        return Err(format!(
            "benchmark task must have at least one bounded history entry, got {}",
            direct_history.entries.len()
        )
        .into());
    }

    for _ in 0..warmup {
        let before_snapshot = api
            .project_snapshot(&fresh_context(actor_id), project_id)
            .await?;
        std::hint::black_box(task_summary(
            before_snapshot
                .tasks
                .iter()
                .find(|task| task.id == task_id)
                .ok_or("benchmark task is absent during warmup")?,
        ));
        std::hint::black_box(
            api.task_summary(&fresh_context(actor_id), project_id, task_id)
                .await?,
        );

        let before_snapshot = api
            .project_snapshot(&fresh_context(actor_id), project_id)
            .await?;
        std::hint::black_box(task_history(&before_snapshot, task_id)?);
        std::hint::black_box(
            api.task_history(&fresh_context(actor_id), project_id, task_id)
                .await?,
        );
    }

    let mut task_before_samples = Vec::with_capacity(samples);
    let mut task_after_samples = Vec::with_capacity(samples);
    let mut history_before_samples = Vec::with_capacity(samples);
    let mut history_after_samples = Vec::with_capacity(samples);
    // Measure each implementation in a contiguous block so the 20+ ms snapshot
    // workload cannot inject its scheduler tail directly into a sub-millisecond
    // compact read sample. Fixture, revision, process and cache state stay the same.
    for _ in 0..samples {
        measure_task_before(
            &api,
            actor_id,
            project_id,
            task_id,
            &mut task_before_samples,
        )
        .await?;
    }
    tokio::task::yield_now().await;
    for _ in 0..samples {
        measure_async(
            &api,
            actor_id,
            project_id,
            task_id,
            false,
            &mut task_after_samples,
        )
        .await?;
    }
    for _ in 0..samples {
        measure_history_before(
            &api,
            actor_id,
            project_id,
            task_id,
            &mut history_before_samples,
        )
        .await?;
    }
    tokio::task::yield_now().await;
    for _ in 0..samples {
        measure_async(
            &api,
            actor_id,
            project_id,
            task_id,
            true,
            &mut history_after_samples,
        )
        .await?;
    }

    let task_result = capability_result(
        "task.get",
        summarize("snapshot_then_task_summary", &task_before_samples),
        summarize("direct_task_summary_revision_cache", &task_after_samples),
    );
    let history_result = capability_result(
        "task.history",
        summarize("snapshot_then_task_history", &history_before_samples),
        summarize("direct_task_history_revision_cache", &history_after_samples),
    );
    let output = json!({
        "schema_version": 1,
        "suite_id": "issue-391-task-reads-p5k-v1",
        "surface": "core_api_postgresql",
        "fixture": {
            "name": "P5K",
            "project_count": 1,
            "member_count": snapshot.members.len(),
            "task_count": snapshot.tasks.len(),
            "task_assignee_count": 5_000,
            "task_dependency_count": 4_999,
            "audit_count": snapshot.audit.len(),
            "selected_task_assignee_count": task.assignee_ids.len(),
            "selected_task_dependency_count": task.dependency_task_ids.len(),
            "selected_task_history_entry_count": direct_history.entries.len(),
            "task_description_bytes": 2_048,
        },
        "samples": samples,
        "warmup_samples": warmup,
        "correctness": {
            "task_summary_exact_equal": task_equal,
            "task_history_exact_equal": history_equal,
        },
        "cold_first_call_ns": {
            "task.get": task_cold_ns,
            "task.history": history_cold_ns,
        },
        "after_cache": {
            "policy": "revision_pinned_bounded_lru",
            "task_summary_capacity": 4096,
            "task_summary_max_bytes": 16 * 1024 * 1024,
            "task_history_capacity": 4096,
            "task_history_max_bytes": 32 * 1024 * 1024,
            "accounting": "estimated retained key/value/allocation bytes",
            "invalidation": "authorization is rechecked on every hit; an exact project revision is required",
        },
        "capabilities": [task_result, history_result],
    });
    println!("{}", serde_json::to_string_pretty(&output)?);
    pool.close().await;
    Ok(())
}

async fn measure_task_before(
    api: &KshiftApi,
    actor_id: Uuid,
    project_id: Uuid,
    task_id: Uuid,
    samples: &mut Vec<u64>,
) -> Result<(), Box<dyn std::error::Error>> {
    let started = std::time::Instant::now();
    let snapshot = api
        .project_snapshot(&fresh_context(actor_id), project_id)
        .await?;
    let task = snapshot
        .tasks
        .iter()
        .find(|task| task.id == task_id)
        .ok_or("benchmark task is absent from a measured snapshot")?;
    std::hint::black_box(task_summary(task));
    samples.push(started.elapsed().as_nanos() as u64);
    Ok(())
}

async fn measure_history_before(
    api: &KshiftApi,
    actor_id: Uuid,
    project_id: Uuid,
    task_id: Uuid,
    samples: &mut Vec<u64>,
) -> Result<(), Box<dyn std::error::Error>> {
    let started = std::time::Instant::now();
    let snapshot = api
        .project_snapshot(&fresh_context(actor_id), project_id)
        .await?;
    std::hint::black_box(task_history(&snapshot, task_id)?);
    samples.push(started.elapsed().as_nanos() as u64);
    Ok(())
}

async fn measure_async(
    api: &KshiftApi,
    actor_id: Uuid,
    project_id: Uuid,
    task_id: Uuid,
    history: bool,
    samples: &mut Vec<u64>,
) -> Result<(), Box<dyn std::error::Error>> {
    let started = std::time::Instant::now();
    if history {
        std::hint::black_box(
            api.task_history(&fresh_context(actor_id), project_id, task_id)
                .await?,
        );
    } else {
        std::hint::black_box(
            api.task_summary(&fresh_context(actor_id), project_id, task_id)
                .await?,
        );
    }
    samples.push(started.elapsed().as_nanos() as u64);
    Ok(())
}
