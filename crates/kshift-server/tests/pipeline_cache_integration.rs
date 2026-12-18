use std::{env, time::Duration};

use contract::pipeline::validate_delivery_pipeline_snapshot;
use contract::v1::{
    GitHubFreshness, PipelineCompliance, WorkflowBaseline, WorkflowBaselineContent,
    WorkflowBaselineStatus, WorkflowBaselineVersion, WorkflowDiscussionRef, WorkflowEvidenceKind,
    WorkflowEvidenceRef, WorkflowState,
};
use kshift_server::{
    auth::TokenAuthenticator,
    core_api::{CoreError, ExecutionContext},
    core_pipeline_api::{CorePipelineApi, PipelineCoreRequest},
    workflow::pipeline::PipelineApi,
};
use prost::Message;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use uuid::Uuid;

mod common;

use common::TestDatabase;

const PROJECT_ID: u128 = 0x394_000;
const ACTOR_ID: u128 = 0x394_001;
const APPROVER_ID: u128 = 0x394_002;
const CONNECTION_ID: u128 = 0x394_010;
const REPOSITORY_ID: u128 = 0x394_011;
const BINDING_ID: u128 = 0x394_012;
const DISCUSSION_ID: u128 = 0x394_100;
const MAIN_ISSUE_ID: u128 = 0x394_101;
const WORKFLOW_ID: u128 = 0x394_200;

struct Fixture {
    discussion: Uuid,
    workflow: Uuid,
    object_count: usize,
    relation_count: usize,
    source_document_count: usize,
    source_comment_count: usize,
    source_body_bytes: usize,
    workflow_attestation_count: usize,
    workflow_evidence_refs: usize,
}

fn fixed(value: u128) -> Uuid {
    Uuid::from_u128(value)
}

fn object_id(index: usize) -> Uuid {
    if index == 0 {
        fixed(DISCUSSION_ID)
    } else if index == 1 {
        fixed(MAIN_ISSUE_ID)
    } else {
        Uuid::from_u128(0x400_000 + index as u128)
    }
}

async fn seed_fixture(
    db: &TestDatabase,
    object_count: usize,
    workflow_attestation_count: usize,
) -> Fixture {
    assert!(object_count >= 3);
    assert!(workflow_attestation_count > 0);
    let project = fixed(PROJECT_ID);
    let actor = fixed(ACTOR_ID);
    let approver = fixed(APPROVER_ID);
    let connection = fixed(CONNECTION_ID);
    let repository = fixed(REPOSITORY_ID);
    let binding = fixed(BINDING_ID);
    let discussion = fixed(DISCUSSION_ID);
    let main_issue = fixed(MAIN_ISSUE_ID);
    let workflow = fixed(WORKFLOW_ID);

    db.seed_user(actor, "Pipeline Cache Owner", false).await;
    db.seed_user(approver, "Pipeline Cache Approver", false)
        .await;
    sqlx::query(
        "INSERT INTO kshift.project(id,workspace_id,name,time_zone,current_revision,created_by,created_at,updated_at) VALUES($1,$2,'Pipeline Cache','UTC',1,$3,now(),now())",
    )
    .bind(project)
    .bind(common::test_workspace_id())
    .bind(actor)
    .execute(&db.pool)
    .await
    .unwrap();
    for (user, role) in [(actor, "editor"), (approver, "viewer")] {
        sqlx::query(
            "INSERT INTO kshift.project_member(project_id,user_id,role,created_at,updated_at) VALUES($1,$2,$3,now(),now())",
        )
        .bind(project)
        .bind(user)
        .bind(role)
        .execute(&db.pool)
        .await
        .unwrap();
    }
    sqlx::query(
        "INSERT INTO kshift.github_connection(id,host,web_base,rest_base,graphql_url,provider_version,capability_profile,app_id,client_id,installation_id,app_private_key_ref,client_secret_ref,state,created_by,created_at,updated_at) VALUES($1,'github.com','https://github.com','https://api.github.com','https://api.github.com/graphql','v1','test',1,'client',1,'ref','ref','active',$2,now(),now())",
    )
    .bind(connection)
    .bind(actor)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO kshift.github_repository(id,connection_id,repository_id,full_name,visibility,default_branch,archived,allowlisted,source_url,last_synced_at,created_at,updated_at) VALUES($1,$2,394,'Nea541/Kshift','private','main',false,true,'https://github.com/Nea541/Kshift',now(),now(),now())",
    )
    .bind(repository)
    .bind(connection)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO kshift.github_project_binding(id,project_id,connection_id,repository_uuid,role,is_primary,state,freshness,projection_revision,last_success_at,version,created_by,created_at,updated_at) VALUES($1,$2,$3,$4,'read',true,'enabled','fresh',1,now(),1,$5,now(),now())",
    )
    .bind(binding)
    .bind(project)
    .bind(connection)
    .bind(repository)
    .bind(actor)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        "INSERT INTO kshift.github_sync_state(binding_id,scan_generation,backfill_complete,last_full_scan_at,last_success_at,last_attempt_at,updated_at) VALUES($1,1,true,now(),now(),now(),now())",
    )
    .bind(binding)
    .execute(&db.pool)
    .await
    .unwrap();

    let mut source_body_bytes = 0;
    for index in 0..object_count {
        let id = object_id(index);
        let (kind, external, body, title, workflow_state) = match index {
            0 => (
                "discussion",
                "D_P256".to_owned(),
                format!(
                    "现象 触发条件 影响范围 环境 复现步骤 需求目标 {}",
                    "discussion-evidence ".repeat(220)
                ),
                "P256 delivery request",
                "open",
            ),
            1 => (
                "issue",
                "1".to_owned(),
                format!(
                    "目标 Goal 验收 acceptance Given When Then 权限 permission 最小权限 {}",
                    "main-issue-context ".repeat(220)
                ),
                "P256 main issue",
                "open",
            ),
            _ => (
                "issue",
                format!("{index}"),
                format!(
                    "目标 验收 Given When Then {}",
                    "child-issue-context ".repeat(180)
                ),
                "P256 child issue",
                "open",
            ),
        };
        source_body_bytes += body.len();
        let body_sha256 = Sha256::digest(body.as_bytes()).to_vec();
        let comment = format!(
            "验证记录 verification evidence {}",
            "comment-context ".repeat(45)
        );
        let comment_sha256 = Sha256::digest(comment.as_bytes()).to_vec();
        sqlx::query(
            "INSERT INTO kshift.github_external_object(id,binding_id,kind,external_object_id,source_version,payload_digest,title,workflow_state,author_login,source_url,external_updated_at,last_synced_at,freshness,metadata,is_truncated,visibility,created_at,updated_at) VALUES($1,$2,$3,$4,'source-v1',decode(repeat('00',32),'hex'),$5,$6,'fixture-author',$7,now(),now(),'fresh',$8,false,'visible',now(),now())",
        )
        .bind(id)
        .bind(binding)
        .bind(kind)
        .bind(&external)
        .bind(title)
        .bind(workflow_state)
        .bind(format!("https://github.com/Nea541/Kshift/{kind}/{external}"))
        .bind(json!({"body": body, "fixture_index": index}))
        .execute(&db.pool)
        .await
        .unwrap();
        if index > 1 {
            sqlx::query(
                "UPDATE kshift.github_external_object SET parent_external_object_id='1' WHERE id=$1",
            )
            .bind(id)
            .execute(&db.pool)
            .await
            .unwrap();
        }
        sqlx::query(
            "INSERT INTO kshift.github_source_document(object_id,body_markdown,body_sha256,is_truncated,fetched_at,comments_are_truncated,comments_complete,comments_sync_id,comments_snapshot_version,comments_pages_fetched,comments_page_size,comments_provider_count) VALUES($1,$2,$3,false,now(),false,true,$4,'v1',1,1,1)",
        )
        .bind(id)
        .bind(&body)
        .bind(body_sha256)
        .bind(Uuid::from_u128(0x500_000 + index as u128))
        .execute(&db.pool)
        .await
        .unwrap();
        sqlx::query(
            "INSERT INTO kshift.github_source_comment(id,binding_id,object_id,external_comment_id,author_login,body_markdown,body_sha256,is_truncated,provider_position,fetched_at,comments_sync_id) VALUES($1,$2,$3,$4,'fixture-reviewer',$5,$6,false,0,now(),$7)",
        )
        .bind(Uuid::from_u128(0x600_000 + index as u128))
        .bind(binding)
        .bind(id)
        .bind(format!("comment-{index}"))
        .bind(comment)
        .bind(comment_sha256)
        .bind(Uuid::from_u128(0x500_000 + index as u128))
        .execute(&db.pool)
        .await
        .unwrap();
    }

    sqlx::query(
        "INSERT INTO kshift.github_object_relation(id,binding_id,source_object_id,target_external_object_id,target_object_id,relation_kind,authority,created_at) VALUES($1,$2,$3,'1',$4,'linked_issue','github_native',now())",
    )
    .bind(fixed(0x700_001))
    .bind(binding)
    .bind(discussion)
    .bind(main_issue)
    .execute(&db.pool)
    .await
    .unwrap();
    for index in 2..object_count {
        let id = object_id(index);
        sqlx::query(
            "INSERT INTO kshift.github_object_relation(id,binding_id,source_object_id,target_external_object_id,target_object_id,relation_kind,authority,created_at) VALUES($1,$2,$3,$4,$5,'parent_of','github_native',now())",
        )
        .bind(Uuid::from_u128(0x700_000 + index as u128))
        .bind(binding)
        .bind(main_issue)
        .bind(format!("{index}"))
        .bind(id)
        .execute(&db.pool)
        .await
        .unwrap();
    }
    sqlx::query("UPDATE kshift.github_project_binding SET projection_revision=$2 WHERE id=$1")
        .bind(binding)
        .bind((object_count + object_count - 1) as i64)
        .execute(&db.pool)
        .await
        .unwrap();

    let workflow_evidence_refs = 8;
    let baseline = WorkflowBaseline {
        status: WorkflowBaselineStatus::Locked as i32,
        locked_versions: vec![WorkflowBaselineVersion {
            version: 1,
            content: Some(WorkflowBaselineContent {
                target_metrics: "pipeline cache benchmark".into(),
                experience_boundaries: "bounded read-only adjudication".into(),
                acceptance_criteria: "cold and warm outputs match exactly".into(),
            }),
            review_attempt: None,
            evidence: (0..workflow_evidence_refs)
                .map(|index| WorkflowEvidenceRef {
                    evidence_id: format!("workflow-evidence-{index}"),
                    kind: WorkflowEvidenceKind::Artifact as i32,
                    source_version: Some(format!("workflow-source-{index}")),
                })
                .collect(),
            demo_not_applicable_reason: None,
        }],
        draft_content: None,
    };
    let state = WorkflowState {
        workflow_id: workflow.to_string(),
        discussion: Some(WorkflowDiscussionRef {
            binding_id: binding.to_string(),
            external_object_id: "D_P256".into(),
        }),
        revision: workflow_attestation_count as u64,
        baseline: Some(baseline),
        ..Default::default()
    };
    sqlx::query(
        "INSERT INTO kshift.workflow_instance(id,project_id,binding_id,discussion_external_id,revision,snapshot) VALUES($1,$2,$3,'D_P256',$4,$5)",
    )
    .bind(workflow)
    .bind(project)
    .bind(binding)
    .bind(workflow_attestation_count as i64)
    .bind(state.encode_to_vec())
    .execute(&db.pool)
    .await
    .unwrap();
    for index in 0..workflow_attestation_count {
        sqlx::query(
            "INSERT INTO kshift.workflow_attestation(workflow_id,stage,attempt,gate_key,platform_key,id,actor_id,input,recorded_at) VALUES($1,1,$2,$3,'',$4,$5,$6,now())",
        )
        .bind(workflow)
        .bind((index + 1) as i64)
        .bind(format!("pipeline-cache-gate-{index}"))
        .bind(Uuid::from_u128(0x800_000 + index as u128))
        .bind(actor)
        .bind(Vec::<u8>::new())
        .execute(&db.pool)
        .await
        .unwrap();
    }
    sqlx::query(
        "INSERT INTO kshift.workflow_principal(project_id,role,actor_id,human) VALUES($1,1,$2,true),($1,6,$3,true)",
    )
    .bind(project)
    .bind(actor)
    .bind(approver)
    .execute(&db.pool)
    .await
    .unwrap();

    for table in [
        "kshift.project",
        "kshift.project_member",
        "kshift.github_project_binding",
        "kshift.github_external_object",
        "kshift.github_object_relation",
        "kshift.github_source_document",
        "kshift.github_source_comment",
        "kshift.workflow_principal",
        "kshift.pipeline_cache_revision",
    ] {
        sqlx::query(&format!("ANALYZE {table}"))
            .execute(&db.pool)
            .await
            .unwrap();
    }

    Fixture {
        discussion,
        workflow,
        object_count,
        relation_count: object_count - 1,
        source_document_count: object_count,
        source_comment_count: object_count,
        source_body_bytes,
        workflow_attestation_count,
        workflow_evidence_refs,
    }
}

async fn cache_revision(pool: &sqlx::PgPool, project: Uuid) -> i64 {
    sqlx::query_scalar("SELECT revision FROM kshift.pipeline_cache_revision WHERE project_id=$1")
        .bind(project)
        .fetch_one(pool)
        .await
        .unwrap()
}

fn make_api(pool: sqlx::PgPool, actor: Uuid, freshness: Duration) -> PipelineApi {
    let auth =
        TokenAuthenticator::from_entries(vec![("pipeline-cache-benchmark".into(), actor)]).unwrap();
    PipelineApi::new(pool, auth, freshness)
}

async fn get_pipeline_result(
    api: &PipelineApi,
    actor: Uuid,
    project: Uuid,
    anchor: Uuid,
) -> Result<contract::v1::DeliveryPipelineSnapshot, CoreError> {
    let context = ExecutionContext::new(actor, false, Uuid::new_v4())
        .with_deadline(tokio::time::Instant::now() + Duration::from_secs(60));
    api.get_delivery_pipeline(
        &context,
        PipelineCoreRequest {
            project_id: project,
            anchor_object_id: anchor,
            ruleset_version: Some("1".into()),
        },
    )
    .await
}

async fn get_pipeline(
    api: &PipelineApi,
    actor: Uuid,
    project: Uuid,
    anchor: Uuid,
) -> contract::v1::DeliveryPipelineSnapshot {
    get_pipeline_result(api, actor, project, anchor)
        .await
        .unwrap()
}

fn exact_bytes(snapshot: &contract::v1::DeliveryPipelineSnapshot) -> Vec<u8> {
    serde_json::to_vec(snapshot).unwrap()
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
        "samples_ns": samples,
        "sample_count": samples.len(),
        "min_ns": ordered[0],
        "p50_ns": p50,
        "p95_ns": p95,
        "max_ns": ordered[ordered.len() - 1],
        "mean_ns": mean.round() as u64,
        "throughput_per_second": 1_000_000_000.0 / p50 as f64,
    })
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn pipeline_snapshot_cache_invalidates_on_source_workflow_project_and_scope_changes() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let fixture = seed_fixture(&db, 8, 3).await;
    let project = fixed(PROJECT_ID);
    let actor = fixed(ACTOR_ID);
    let binding = fixed(BINDING_ID);
    let connection = fixed(CONNECTION_ID);
    let api = make_api(db.pool.clone(), actor, Duration::from_secs(60));

    let cold = get_pipeline(&api, actor, project, fixture.discussion).await;
    let warm = get_pipeline(&api, actor, project, fixture.discussion).await;
    assert_eq!(exact_bytes(&cold), exact_bytes(&warm));

    sqlx::query(
        "UPDATE kshift.github_connection SET state='disabled',updated_at=now() WHERE id=$1",
    )
    .bind(connection)
    .execute(&db.pool)
    .await
    .unwrap();
    let disabled = get_pipeline_result(&api, actor, project, fixture.discussion).await;
    assert!(matches!(disabled, Err(CoreError::NotFound(_))));
    sqlx::query("UPDATE kshift.github_connection SET state='active',updated_at=now() WHERE id=$1")
        .bind(connection)
        .execute(&db.pool)
        .await
        .unwrap();
    assert_eq!(
        exact_bytes(&get_pipeline(&api, actor, project, fixture.discussion).await),
        exact_bytes(&cold)
    );

    tokio::time::sleep(Duration::from_millis(2)).await;
    sqlx::query("UPDATE kshift.github_source_document SET body_markdown=body_markdown || ' cache-source-trigger',fetched_at=now() WHERE object_id=$1")
        .bind(fixture.discussion)
        .execute(&db.pool)
        .await
        .unwrap();
    let after_document = get_pipeline(&api, actor, project, fixture.discussion).await;
    assert_ne!(cold.evaluated_at, after_document.evaluated_at);

    tokio::time::sleep(Duration::from_millis(2)).await;
    sqlx::query("UPDATE kshift.github_project_binding SET projection_revision=projection_revision+1,updated_at=now() WHERE id=$1")
        .bind(binding)
        .execute(&db.pool)
        .await
        .unwrap();
    sqlx::query("UPDATE kshift.github_external_object SET source_version='source-v2',updated_at=now(),last_synced_at=now() WHERE id=$1")
        .bind(fixture.discussion)
        .execute(&db.pool)
        .await
        .unwrap();
    let after_source = get_pipeline(&api, actor, project, fixture.discussion).await;
    assert_ne!(after_document.evaluated_at, after_source.evaluated_at);

    tokio::time::sleep(Duration::from_millis(2)).await;
    sqlx::query(
        "INSERT INTO kshift.workflow_attestation(workflow_id,stage,attempt,gate_key,platform_key,id,actor_id,input,recorded_at) VALUES($1,1,999,'post-cache-gate','',$2,$3,$4,now())",
    )
    .bind(fixture.workflow)
    .bind(fixed(0x999_999))
    .bind(actor)
    .bind(Vec::<u8>::new())
    .execute(&db.pool)
    .await
    .unwrap();
    let after_workflow = get_pipeline(&api, actor, project, fixture.discussion).await;
    assert_ne!(after_source.evaluated_at, after_workflow.evaluated_at);

    tokio::time::sleep(Duration::from_millis(2)).await;
    sqlx::query("UPDATE kshift.project SET current_revision=current_revision+1,updated_at=now() WHERE id=$1")
        .bind(project)
        .execute(&db.pool)
        .await
        .unwrap();
    let after_project = get_pipeline(&api, actor, project, fixture.discussion).await;
    assert_ne!(after_workflow.evaluated_at, after_project.evaluated_at);

    tokio::time::sleep(Duration::from_millis(2)).await;
    sqlx::query("UPDATE kshift.project_member SET role='viewer',updated_at=now() WHERE project_id=$1 AND user_id=$2")
        .bind(project)
        .bind(actor)
        .execute(&db.pool)
        .await
        .unwrap();
    let after_scope = get_pipeline(&api, actor, project, fixture.discussion).await;
    assert_ne!(after_project.evaluated_at, after_scope.evaluated_at);
    validate_delivery_pipeline_snapshot(&after_scope).unwrap();
    assert_eq!(after_scope.compliance(), after_project.compliance());

    sqlx::query("UPDATE kshift.github_project_binding SET freshness='fresh',last_success_at=now(),updated_at=now() WHERE id=$1")
        .bind(binding)
        .execute(&db.pool)
        .await
        .unwrap();
    sqlx::query("UPDATE kshift.github_sync_state SET last_success_at=now(),updated_at=now() WHERE binding_id=$1")
        .bind(binding)
        .execute(&db.pool)
        .await
        .unwrap();
    sqlx::query("UPDATE kshift.github_external_object SET freshness='fresh',last_synced_at=now(),updated_at=now() WHERE binding_id=$1")
        .bind(binding)
        .execute(&db.pool)
        .await
        .unwrap();
    let freshness_api = make_api(db.pool.clone(), actor, Duration::from_secs(1));
    let fresh = get_pipeline(&freshness_api, actor, project, fixture.discussion).await;
    tokio::time::sleep(Duration::from_millis(1_100)).await;
    let stale = get_pipeline(&freshness_api, actor, project, fixture.discussion).await;
    assert_ne!(fresh.evaluated_at, stale.evaluated_at);
    assert!(stale
        .facts_sources
        .iter()
        .all(|source| source.freshness() == GitHubFreshness::Stale));
    assert_ne!(stale.compliance(), PipelineCompliance::Compliant);

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn pipeline_cache_deadline_uses_source_fetched_at() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let fixture = seed_fixture(&db, 8, 3).await;
    let project = fixed(PROJECT_ID);
    let actor = fixed(ACTOR_ID);
    let binding = fixed(BINDING_ID);
    let api = make_api(db.pool.clone(), actor, Duration::from_secs(2));

    sqlx::query("UPDATE kshift.github_project_binding SET freshness='fresh',last_success_at=now(),updated_at=now() WHERE id=$1")
        .bind(binding)
        .execute(&db.pool)
        .await
        .unwrap();
    sqlx::query("UPDATE kshift.github_sync_state SET last_success_at=now(),updated_at=now() WHERE binding_id=$1")
        .bind(binding)
        .execute(&db.pool)
        .await
        .unwrap();
    sqlx::query("UPDATE kshift.github_external_object SET freshness='fresh',last_synced_at=now(),updated_at=now() WHERE binding_id=$1")
        .bind(binding)
        .execute(&db.pool)
        .await
        .unwrap();
    sqlx::query("UPDATE kshift.github_source_document SET fetched_at=clock_timestamp()-interval '1500 milliseconds' WHERE object_id=$1")
        .bind(fixture.discussion)
        .execute(&db.pool)
        .await
        .unwrap();

    let fresh = get_pipeline(&api, actor, project, fixture.discussion).await;
    let fresh_anchor = fresh
        .graph
        .as_ref()
        .unwrap()
        .objects
        .iter()
        .find(|object| object.object_id == fixture.discussion.to_string())
        .unwrap();
    assert_eq!(fresh_anchor.freshness(), GitHubFreshness::Fresh);

    tokio::time::sleep(Duration::from_millis(700)).await;
    let stale = get_pipeline(&api, actor, project, fixture.discussion).await;
    assert_ne!(fresh.evaluated_at, stale.evaluated_at);
    let stale_anchor = stale
        .graph
        .as_ref()
        .unwrap()
        .objects
        .iter()
        .find(|object| object.object_id == fixture.discussion.to_string())
        .unwrap();
    assert_eq!(stale_anchor.freshness(), GitHubFreshness::Stale);

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn pipeline_cache_revision_triggers_cover_all_fact_tables() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let fixture = seed_fixture(&db, 8, 3).await;
    let project = fixed(PROJECT_ID);
    let actor = fixed(ACTOR_ID);
    let binding = fixed(BINDING_ID);

    macro_rules! assert_bump {
        ($label:expr, $query:expr $(, $bind:expr)* $(,)?) => {{
            let before = cache_revision(&db.pool, project).await;
            let mut statement = sqlx::query($query);
            $(statement = statement.bind($bind);)*
            statement.execute(&db.pool).await.unwrap();
            let after = cache_revision(&db.pool, project).await;
            assert!(
                after > before,
                "{} did not advance pipeline cache revision: {} -> {}",
                $label,
                before,
                after
            );
        }};
    }

    assert_bump!(
        "project",
        "UPDATE kshift.project SET updated_at=now() WHERE id=$1",
        project,
    );
    assert_bump!(
        "project_member",
        "UPDATE kshift.project_member SET updated_at=now() WHERE project_id=$1 AND user_id=$2",
        project,
        actor,
    );
    assert_bump!(
        "github_project_binding",
        "UPDATE kshift.github_project_binding SET updated_at=now() WHERE id=$1",
        binding,
    );
    assert_bump!(
        "github_external_object",
        "UPDATE kshift.github_external_object SET updated_at=now() WHERE id=$1",
        fixture.discussion,
    );
    assert_bump!(
        "github_object_relation",
        "UPDATE kshift.github_object_relation SET created_at=created_at WHERE id=$1",
        fixed(0x700_001),
    );
    assert_bump!(
        "github_source_document",
        "UPDATE kshift.github_source_document SET fetched_at=now() WHERE object_id=$1",
        fixture.discussion,
    );
    assert_bump!(
        "github_source_comment",
        "UPDATE kshift.github_source_comment SET fetched_at=now() WHERE id=$1",
        fixed(0x600_000),
    );
    assert_bump!(
        "github_sync_state",
        "UPDATE kshift.github_sync_state SET updated_at=now() WHERE binding_id=$1",
        binding,
    );
    assert_bump!(
        "workflow_instance",
        "UPDATE kshift.workflow_instance SET revision=revision WHERE id=$1",
        fixture.workflow,
    );
    assert_bump!(
        "workflow_attestation",
        "UPDATE kshift.workflow_attestation SET recorded_at=recorded_at WHERE id=$1",
        fixed(0x800_000),
    );
    assert_bump!(
        "workflow_principal",
        "UPDATE kshift.workflow_principal SET human=human WHERE project_id=$1 AND role=1",
        project,
    );

    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
#[ignore = "deterministic P256/W64 release benchmark; run through scripts/benchmark-pipeline-cache.sh"]
async fn pipeline_p256_w64_immutable_cache_benchmark() {
    let Some(db) = TestDatabase::create_with_max_connections(1).await else {
        return;
    };
    let fixture = seed_fixture(&db, 256, 64).await;
    let project = fixed(PROJECT_ID);
    let actor = fixed(ACTOR_ID);
    let warm_api = make_api(db.pool.clone(), actor, Duration::from_secs(60));
    let cold = get_pipeline(&warm_api, actor, project, fixture.discussion).await;
    let cold_bytes = exact_bytes(&cold);

    for _ in 0..5 {
        let warm = get_pipeline(&warm_api, actor, project, fixture.discussion).await;
        assert_eq!(&*exact_bytes(&warm), &*cold_bytes);
        std::hint::black_box(warm);
    }
    let mut warm_samples = Vec::with_capacity(30);
    for _ in 0..30 {
        let started = std::time::Instant::now();
        let warm = get_pipeline(&warm_api, actor, project, fixture.discussion).await;
        warm_samples.push(started.elapsed().as_nanos() as u64);
        assert_eq!(&*exact_bytes(&warm), &*cold_bytes);
        std::hint::black_box(warm);
    }

    for _ in 0..5 {
        let cold_api = make_api(db.pool.clone(), actor, Duration::from_secs(60));
        std::hint::black_box(get_pipeline(&cold_api, actor, project, fixture.discussion).await);
    }
    let mut cold_samples = Vec::with_capacity(30);
    for _ in 0..30 {
        let cold_api = make_api(db.pool.clone(), actor, Duration::from_secs(60));
        let started = std::time::Instant::now();
        let snapshot = get_pipeline(&cold_api, actor, project, fixture.discussion).await;
        cold_samples.push(started.elapsed().as_nanos() as u64);
        std::hint::black_box(snapshot);
    }

    let cold_summary = summarize("immutable_cache_miss", &cold_samples);
    let warm_summary = summarize("immutable_cache_hit", &warm_samples);
    let p50_speedup = cold_summary["p50_ns"].as_u64().unwrap() as f64
        / warm_summary["p50_ns"].as_u64().unwrap() as f64;
    let p95_speedup = cold_summary["p95_ns"].as_u64().unwrap() as f64
        / warm_summary["p95_ns"].as_u64().unwrap() as f64;
    let output = json!({
        "schema_version": 1,
        "suite_id": "issue-394-pipeline-immutable-cache-p256-w64-v1",
        "capability_id": "workflow.pipeline.get",
        "classification": "narrow_server_core",
        "path_classification": "narrow_path",
        "measurement_surface": "warm_server_core_only",
        "capability_level_100x": false,
        "surface": "server_core_api_local_postgresql",
        "cache_policy": "entries<=128; estimated_serialized_bytes<=64MiB; TTL<=5s; LRU",
        "fixture": {
            "name": "P256+W64",
            "object_count": fixture.object_count,
            "relation_count": fixture.relation_count,
            "source_document_count": fixture.source_document_count,
            "source_comment_count": fixture.source_comment_count,
            "source_body_bytes": fixture.source_body_bytes,
            "workflow_attestation_count": fixture.workflow_attestation_count,
            "workflow_evidence_refs": fixture.workflow_evidence_refs,
            "graph_truncated": cold.graph.as_ref().is_some_and(|graph| graph.truncated),
            "quarantined_count": cold.graph.as_ref().map_or(0, |graph| graph.quarantined.len()),
        },
        "warmup_samples": 5,
        "measured_samples": 30,
        "same_cold_and_warm_output_exact": true,
        "cold_build": cold_summary,
        "warm_cache_path": warm_summary,
        "p50_speedup": p50_speedup,
        "p95_speedup": p95_speedup,
        "target_factor": 100,
        "status": if p50_speedup >= 100.0 && p95_speedup >= 100.0 {
            "narrow_path_achieved"
        } else {
            "narrow_path_missed"
        },
    });
    let rendered = serde_json::to_string_pretty(&output).unwrap();
    if let Ok(path) = env::var("KSHIFT_PIPELINE_CACHE_BENCHMARK_OUTPUT") {
        std::fs::write(path, format!("{rendered}\n")).unwrap();
    }
    println!("{rendered}");
    db.cleanup().await;
}
