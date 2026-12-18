use std::{
    cmp::max,
    str::FromStr,
    time::{Duration, Instant},
};

use prost::Message;
use sqlx::{
    postgres::{PgConnectOptions, PgPoolOptions},
    ConnectOptions, PgPool,
};

use super::*;
use crate::{auth::TokenAuthenticator, config::DatabaseConfig, db, migration};

const W64_ATTESTATIONS: usize = 64;
const W64_SOURCE_FACTS_PER_ATTESTATION: usize = 8;
const W64_SOURCE_FACTS: usize = W64_ATTESTATIONS * W64_SOURCE_FACTS_PER_ATTESTATION;
const FRESHNESS_SECONDS: i64 = 600;

struct Fixture {
    db: FixtureDatabase,
    api: WorkflowApi,
    key: Key,
    state: WorkflowState,
    references: Vec<WorkflowSourceFactRef>,
}

struct FixtureDatabase {
    pool: PgPool,
    admin_url: String,
    database_name: String,
}

impl FixtureDatabase {
    async fn create() -> Option<Self> {
        let admin_url = std::env::var("TEST_DATABASE_URL").ok()?;
        let database_name = format!("kshift_w64_{}", Uuid::new_v4().simple());
        let maintenance = maintenance_pool(&admin_url).await;
        sqlx::query(&format!("CREATE DATABASE \"{database_name}\""))
            .execute(&maintenance)
            .await
            .expect("W64 database should be created");
        maintenance.close().await;

        let options = PgConnectOptions::from_str(&admin_url)
            .expect("TEST_DATABASE_URL should parse")
            .database(&database_name);
        let pool = db::connect(&DatabaseConfig {
            url: options.to_url_lossy().to_string(),
            min_connections: 1,
            max_connections: 4,
            acquire_timeout: Duration::from_secs(5),
            statement_timeout: Duration::from_secs(15),
            lock_timeout: Duration::from_secs(5),
            idle_in_transaction_timeout: Duration::from_secs(30),
        })
        .await
        .expect("W64 database should connect");
        migration::run(&pool)
            .await
            .expect("W64 migrations should pass");
        Some(Self {
            pool,
            admin_url,
            database_name,
        })
    }

    async fn cleanup(self) {
        self.pool.close().await;
        let maintenance = maintenance_pool(&self.admin_url).await;
        sqlx::query(
            "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname=$1 AND pid<>pg_backend_pid()",
        )
        .bind(&self.database_name)
        .execute(&maintenance)
        .await
        .expect("W64 database sessions should terminate");
        sqlx::query(&format!("DROP DATABASE \"{}\"", self.database_name))
            .execute(&maintenance)
            .await
            .expect("W64 database should be dropped");
        maintenance.close().await;
    }
}

async fn maintenance_pool(admin_url: &str) -> PgPool {
    let options = PgConnectOptions::from_str(admin_url)
        .expect("TEST_DATABASE_URL should parse")
        .database("postgres");
    PgPoolOptions::new()
        .max_connections(1)
        .connect_with(options)
        .await
        .expect("PostgreSQL maintenance connection should open")
}

async fn fixture() -> Option<Fixture> {
    let database = FixtureDatabase::create().await?;
    let project = Uuid::from_u128(0x39400000000040008000000000000001);
    let owner = Uuid::from_u128(0x39400000000040008000000000000002);
    let workspace = Uuid::from_u128(0x39400000000040008000000000000007);
    let connection = Uuid::from_u128(0x39400000000040008000000000000003);
    let repository = Uuid::from_u128(0x39400000000040008000000000000004);
    let binding = Uuid::from_u128(0x39400000000040008000000000000005);
    let workflow = Uuid::from_u128(0x39400000000040008000000000000006);
    let discussion_external_id = "D_w64_performance";

    sqlx::query(
        "INSERT INTO kshift.app_user(id,display_name,is_admin,is_active) VALUES($1,'W64 Owner',false,true)",
    )
    .bind(owner)
    .execute(&database.pool)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO kshift.workspace(id,name,kind,color_hex,version,personal_owner_id,created_by,created_at,updated_at) VALUES($1,'W64 Test','team','#5E5CE6',1,NULL,$2,now(),now())",
    )
    .bind(workspace)
    .bind(owner)
    .execute(&database.pool)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO kshift.workspace_member(workspace_id,user_id,role,created_at,updated_at) VALUES($1,$2,'owner',now(),now())",
    )
    .bind(workspace)
    .bind(owner)
    .execute(&database.pool)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO kshift.project(id,workspace_id,name,time_zone,current_revision,created_by,created_at,updated_at) VALUES($1,$2,'W64','UTC',1,$3,now(),now())",
    )
    .bind(project)
    .bind(workspace)
    .bind(owner)
    .execute(&database.pool)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO kshift.project_member(project_id,user_id,role,created_at,updated_at) VALUES($1,$2,'admin',now(),now())",
    )
    .bind(project)
    .bind(owner)
    .execute(&database.pool)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO kshift.github_connection(id,host,web_base,rest_base,graphql_url,provider_version,capability_profile,app_id,client_id,installation_id,app_private_key_ref,client_secret_ref,state,created_by,created_at,updated_at) VALUES($1,'github.com','https://github.com','https://api.github.com','https://api.github.com/graphql','v1','test',1,'w64',1,'ref','ref','active',$2,now(),now())",
    )
    .bind(connection)
    .bind(owner)
    .execute(&database.pool)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO kshift.github_repository(id,connection_id,repository_id,full_name,visibility,default_branch,archived,allowlisted,source_url,last_synced_at,created_at,updated_at) VALUES($1,$2,394,'Nea541/Kshift','private','main',false,true,'https://github.com/Nea541/Kshift',now(),now(),now())",
    )
    .bind(repository)
    .bind(connection)
    .execute(&database.pool)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO kshift.github_project_binding(id,project_id,connection_id,repository_uuid,role,is_primary,state,freshness,projection_revision,last_success_at,version,created_by,created_at,updated_at) VALUES($1,$2,$3,$4,'read',true,'enabled','fresh',1,now(),1,$5,now(),now())",
    )
    .bind(binding)
    .bind(project)
    .bind(connection)
    .bind(repository)
    .bind(owner)
    .execute(&database.pool)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO kshift.github_sync_state(binding_id,backfill_complete,last_full_scan_at,last_success_at,last_attempt_at,updated_at) VALUES($1,true,now(),now(),now(),now())",
    )
    .bind(binding)
    .execute(&database.pool)
    .await
    .unwrap();

    let state = WorkflowState {
        workflow_id: workflow.to_string(),
        discussion: Some(WorkflowDiscussionRef {
            binding_id: binding.to_string(),
            external_object_id: discussion_external_id.into(),
        }),
        active_attempts: vec![WorkflowNodeAttempt {
            attempt: Some(WorkflowAttemptRef {
                stage: WorkflowStage::RequirementsIntake.into(),
                attempt: 1,
            }),
            ..Default::default()
        }],
        ..Default::default()
    };
    sqlx::query(
        "INSERT INTO kshift.workflow_instance(id,project_id,binding_id,discussion_external_id,revision,snapshot) VALUES($1,$2,$3,$4,0,$5)",
    )
    .bind(workflow)
    .bind(project)
    .bind(binding)
    .bind(discussion_external_id)
    .bind(state.encode_to_vec())
    .execute(&database.pool)
    .await
    .unwrap();

    let mut object_ids = Vec::with_capacity(W64_SOURCE_FACTS);
    let mut external_ids = Vec::with_capacity(W64_SOURCE_FACTS);
    for index in 0..W64_SOURCE_FACTS {
        object_ids.push(Uuid::from_u128(
            0x39410000000040008000000000000000 + index as u128,
        ));
        external_ids.push(format!("w64-issue-{index:03}"));
    }
    sqlx::query(
        r#"
        INSERT INTO kshift.github_external_object(
            id,binding_id,kind,external_object_id,source_version,payload_digest,
            title,workflow_state,author_login,source_url,last_synced_at,freshness,
            metadata,is_truncated,visibility,created_at,updated_at
        )
        SELECT object_id,$1,'issue',external_id,'provider-v1',decode(repeat('00',32),'hex'),
               external_id,'open','w64','https://github.com/Nea541/Kshift/issues/1',
               now(),'fresh','{"body":"W64 provider fact"}',false,'visible',now(),now()
        FROM unnest($2::uuid[],$3::text[]) AS input(object_id,external_id)
        "#,
    )
    .bind(binding)
    .bind(&object_ids)
    .bind(&external_ids)
    .execute(&database.pool)
    .await
    .unwrap();

    let mut references = Vec::with_capacity(W64_SOURCE_FACTS);
    for external_id in &external_ids {
        references.push(WorkflowSourceFactRef {
            binding_id: binding.to_string(),
            kind: GitHubObjectKind::Issue as i32,
            external_object_id: external_id.clone(),
            source_version: "provider-v1".into(),
        });
    }

    for attestation_index in 0..W64_ATTESTATIONS {
        let source_facts = references[attestation_index * W64_SOURCE_FACTS_PER_ATTESTATION
            ..(attestation_index + 1) * W64_SOURCE_FACTS_PER_ATTESTATION]
            .to_vec();
        let input = RecordWorkflowEvidenceRequest {
            selector: Some(WorkflowSelector {
                project_id: project.to_string(),
                workflow_id: workflow.to_string(),
            }),
            expected_revision: 0,
            attempt: Some(WorkflowAttemptRef {
                stage: WorkflowStage::RequirementsIntake.into(),
                attempt: 1,
            }),
            gate_key: "issue_admission".into(),
            platform_key: Some(format!("platform-{attestation_index:02}")),
            conclusion: "W64 deterministic provider fact attestation".into(),
            source_facts,
            ..Default::default()
        };
        sqlx::query(
            "INSERT INTO kshift.workflow_attestation(workflow_id,stage,attempt,gate_key,platform_key,id,actor_id,input) VALUES($1,$2,1,'issue_admission',$3,$4,$5,$6)",
        )
        .bind(workflow)
        .bind(WorkflowStage::RequirementsIntake as i32)
        .bind(format!("platform-{attestation_index:02}"))
        .bind(Uuid::from_u128(
            0x39420000000040008000000000000000 + attestation_index as u128,
        ))
        .bind(owner)
        .bind(input.encode_to_vec())
        .execute(&database.pool)
        .await
        .unwrap();
    }

    let auth = TokenAuthenticator::from_entries([("w64-owner".into(), owner)]).unwrap();
    let api = WorkflowApi::new(database.pool.clone(), auth, Duration::from_secs(600));
    Some(Fixture {
        db: database,
        api,
        key: Key { project, workflow },
        state,
        references,
    })
}

async fn legacy_load_provider_facts(
    tx: &mut Tx<'_>,
    project: Uuid,
    references: &[&WorkflowSourceFactRef],
) -> Result<(BTreeMap<ProviderFactKey, ProviderFact>, usize)> {
    let mut facts = BTreeMap::new();
    let mut statements = 0;
    for reference in references {
        let Some(key) = provider_fact_key(reference)? else {
            continue;
        };
        statements += 1;
        let fact = sqlx::query_as::<_, ProviderFact>(
            "SELECT o.source_version,o.parent_external_object_id,o.workflow_state,o.metadata, (o.freshness IN ('fresh','stale') AND o.last_synced_at >= now() - make_interval(secs => $5::double precision) AND b.freshness IN ('fresh','stale') AND b.last_success_at >= now() - make_interval(secs => $5::double precision)) IS TRUE AS synchronized_recently FROM kshift.github_external_object o JOIN kshift.github_project_binding b ON o.binding_id=b.id JOIN kshift.github_connection c ON b.connection_id=c.id WHERE c.state='active' AND b.id=$1 AND b.project_id=$2 AND o.kind=$3 AND o.external_object_id=$4 AND b.state='enabled' AND o.visibility='visible' AND NOT o.is_truncated FOR SHARE OF o,b,c",
        )
        .bind(key.binding_id)
        .bind(project)
        .bind(&key.kind)
        .bind(&key.external_object_id)
        .bind(FRESHNESS_SECONDS as f64)
        .fetch_optional(&mut **tx)
        .await
        .map_err(db)?;
        if let Some(fact) = fact {
            facts.insert(key, fact);
        }
    }
    Ok((facts, statements))
}

async fn batch_sample(
    pool: &PgPool,
    project: Uuid,
    references: &[&WorkflowSourceFactRef],
) -> Result<(BTreeMap<ProviderFactKey, ProviderFact>, usize)> {
    let mut tx = pool.begin().await.map_err(db)?;
    let facts = load_provider_facts(&mut tx, project, FRESHNESS_SECONDS, references).await?;
    tx.commit().await.map_err(db)?;
    let statements = usize::from(!references.is_empty());
    Ok((facts, statements))
}

async fn legacy_sample(
    pool: &PgPool,
    project: Uuid,
    references: &[&WorkflowSourceFactRef],
) -> Result<(BTreeMap<ProviderFactKey, ProviderFact>, usize)> {
    let mut tx = pool.begin().await.map_err(db)?;
    let result = legacy_load_provider_facts(&mut tx, project, references).await?;
    tx.commit().await.map_err(db)?;
    Ok(result)
}

fn percentile(samples: &[u128], percentile: f64) -> u128 {
    let mut ordered = samples.to_vec();
    ordered.sort_unstable();
    let index = max(
        0,
        ((percentile * ordered.len() as f64).ceil() as usize)
            .saturating_sub(1)
            .min(ordered.len() - 1),
    );
    ordered[index]
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn w64_batch_preserves_provider_fact_verdicts() {
    let Some(fixture) = fixture().await else {
        return;
    };
    let refs = fixture.references.iter().collect::<Vec<_>>();

    let mut tx = fixture.db.pool.begin().await.unwrap();
    let attestations = fixture
        .api
        .attestations(&mut tx, fixture.key, &fixture.state)
        .await
        .unwrap();
    tx.commit().await.unwrap();
    assert_eq!(attestations.len(), W64_ATTESTATIONS);
    assert!(attestations
        .iter()
        .all(|attestation| attestation.provider == WorkflowGateVerdict::Passed));

    let (legacy, legacy_statements) = legacy_sample(&fixture.db.pool, fixture.key.project, &refs)
        .await
        .unwrap();
    let (batch, batch_statements) = batch_sample(&fixture.db.pool, fixture.key.project, &refs)
        .await
        .unwrap();
    assert_eq!(legacy_statements, W64_SOURCE_FACTS);
    assert_eq!(batch_statements, 1);
    assert_eq!(batch, legacy);
    assert_eq!(batch.len(), W64_SOURCE_FACTS);

    fixture.db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
#[ignore = "run in release mode with TEST_DATABASE_URL to collect the W64 PostgreSQL benchmark"]
async fn w64_workflow_fact_batch_benchmark() {
    let Some(fixture) = fixture().await else {
        return;
    };
    let samples = std::env::var("KSHIFT_W64_PERF_SAMPLES")
        .ok()
        .and_then(|value| value.parse::<usize>().ok())
        .unwrap_or(30);
    assert!(samples >= 3, "KSHIFT_W64_PERF_SAMPLES must be >= 3");
    let refs = fixture.references.iter().collect::<Vec<_>>();

    for _ in 0..5 {
        let _ = legacy_sample(&fixture.db.pool, fixture.key.project, &refs)
            .await
            .unwrap();
        let _ = batch_sample(&fixture.db.pool, fixture.key.project, &refs)
            .await
            .unwrap();
    }

    let mut legacy_ns = Vec::with_capacity(samples);
    let mut batch_ns = Vec::with_capacity(samples);
    let mut legacy_statements = 0;
    let mut batch_statements = 0;
    for _ in 0..samples {
        let started = Instant::now();
        let (_, statements) = legacy_sample(&fixture.db.pool, fixture.key.project, &refs)
            .await
            .unwrap();
        legacy_ns.push(started.elapsed().as_nanos());
        legacy_statements = statements;

        let started = Instant::now();
        let (_, statements) = batch_sample(&fixture.db.pool, fixture.key.project, &refs)
            .await
            .unwrap();
        batch_ns.push(started.elapsed().as_nanos());
        batch_statements = statements;
    }

    let legacy_p50 = percentile(&legacy_ns, 0.50);
    let legacy_p95 = percentile(&legacy_ns, 0.95);
    let batch_p50 = percentile(&batch_ns, 0.50);
    let batch_p95 = percentile(&batch_ns, 0.95);
    println!(
        "KSHIFT_W64_WORKFLOW_FACTS attestations={} refs_per_attestation={} refs={} samples={} legacy_fact_statements={} batch_fact_statements={} legacy_p50_ns={} legacy_p95_ns={} batch_p50_ns={} batch_p95_ns={} p50_speedup={:.2} p95_speedup={:.2}",
        W64_ATTESTATIONS,
        W64_SOURCE_FACTS_PER_ATTESTATION,
        W64_SOURCE_FACTS,
        samples,
        legacy_statements,
        batch_statements,
        legacy_p50,
        legacy_p95,
        batch_p50,
        batch_p95,
        legacy_p50 as f64 / batch_p50 as f64,
        legacy_p95 as f64 / batch_p95 as f64,
    );

    fixture.db.cleanup().await;
}
