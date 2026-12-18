use std::{
    path::{Path, PathBuf},
    ptr,
    time::Duration,
};

use contract::{
    pipeline::validate_delivery_pipeline_snapshot, v1, v1::*, MAX_UNARY_RESPONSE_BYTES,
};
use kshift_client::{AuthToken, ClientConfig, KshiftClient, MAX_RESPONSE_BYTES};
use kshift_mcp::{KshiftBackend, McpServer};
use kshift_server::{
    auth::TokenAuthenticator,
    config::{ApiLimits, ApiTimeouts, DatabaseConfig, ServerConfig, TlsConfig},
    notifications::NotificationHub,
    server,
};
use prost::Message;
use prost_types::Timestamp;
use serde_json::{json, Value};
use tokio::net::TcpListener;
use tokio_util::sync::CancellationToken;
use tonic::{
    transport::{Certificate, ClientTlsConfig, Endpoint},
    Request,
};
use uuid::Uuid;

mod common;

use common::TestDatabase;

const OWNER_TOKEN: &str = "pipeline-owner";
const VIEWER_TOKEN: &str = "pipeline-viewer";
const OUTSIDER_TOKEN: &str = "pipeline-outsider";
const NORMALIZED_EVALUATED_AT_SECONDS: i64 = 1_800_000_000;

fn fixed(value: u128) -> Uuid {
    Uuid::from_u128(value)
}

fn assert_same_json_bytes(actual: &[u8], expected: &[u8]) {
    if actual == expected {
        return;
    }
    let first_byte = actual
        .iter()
        .zip(expected)
        .position(|(left, right)| left != right)
        .unwrap_or(actual.len().min(expected.len()));
    let actual_json: Value = serde_json::from_slice(actual).unwrap();
    let expected_json: Value = serde_json::from_slice(expected).unwrap();
    let mut path = "$".to_owned();
    let difference = first_json_difference(&actual_json, &expected_json, &mut path)
        .unwrap_or_else(|| "byte encoding differs without a JSON value difference".into());
    panic!(
        "pipeline fixture mismatch: actual_bytes={}, expected_bytes={}, first_byte={}, path={}",
        actual.len(),
        expected.len(),
        first_byte,
        difference
    );
}

fn first_json_difference(actual: &Value, expected: &Value, path: &mut String) -> Option<String> {
    if std::mem::discriminant(actual) != std::mem::discriminant(expected) {
        return Some(path.clone());
    }
    match (actual, expected) {
        (Value::Object(actual), Value::Object(expected)) => {
            let keys = actual
                .keys()
                .chain(expected.keys())
                .collect::<std::collections::BTreeSet<_>>();
            for key in keys {
                let saved = path.len();
                path.push('.');
                path.push_str(key);
                match (actual.get(key), expected.get(key)) {
                    (Some(left), Some(right)) => {
                        if let Some(difference) = first_json_difference(left, right, path) {
                            return Some(difference);
                        }
                    }
                    _ => return Some(path.clone()),
                }
                path.truncate(saved);
            }
            None
        }
        (Value::Array(actual), Value::Array(expected)) => {
            let length = actual.len().max(expected.len());
            for index in 0..length {
                let saved = path.len();
                path.push_str(&format!("[{index}]"));
                match (actual.get(index), expected.get(index)) {
                    (Some(left), Some(right)) => {
                        if let Some(difference) = first_json_difference(left, right, path) {
                            return Some(difference);
                        }
                    }
                    _ => return Some(path.clone()),
                }
                path.truncate(saved);
            }
            None
        }
        (left, right) if left == right => None,
        _ => Some(path.clone()),
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn pipeline_runtime_is_same_over_grpc_client_ffi_and_mcp_on_postgres_tls() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let owner = fixed(1);
    let viewer = fixed(2);
    let outsider = fixed(3);
    db.seed_user(owner, "Pipeline Owner", false).await;
    db.seed_user(viewer, "Pipeline Viewer", false).await;
    db.seed_user(outsider, "Pipeline Outsider", false).await;
    let project = fixed(10);
    sqlx::query("INSERT INTO kshift.project(id,workspace_id,name,time_zone,current_revision,created_by,created_at,updated_at) VALUES($1,$2,'Pipeline','UTC',1,$3,to_timestamp(1767225600),to_timestamp(1767225600))")
        .bind(project).bind(common::test_workspace_id()).bind(owner).execute(&db.pool).await.unwrap();
    for (actor, role) in [(owner, "admin"), (viewer, "viewer")] {
        sqlx::query("INSERT INTO kshift.project_member(project_id,user_id,role,created_at,updated_at) VALUES($1,$2,$3,to_timestamp(1767225600),to_timestamp(1767225600))")
            .bind(project).bind(actor).bind(role).execute(&db.pool).await.unwrap();
    }

    let connection = fixed(11);
    let repository = fixed(12);
    let binding = fixed(13);
    let discussion = Uuid::parse_str("ffffffff-ffff-4fff-8fff-ffffffffffff").unwrap();
    let main_issue = fixed(20);
    let child_issue = fixed(21);
    let pull_request = fixed(22);
    let review = fixed(23);
    let check = fixed(24);
    let cross_probe = fixed(25);
    let second_project = fixed(30);
    let second_repository = fixed(31);
    let second_binding = fixed(32);
    let foreign_secret = fixed(33);
    let unsupported_repository = fixed(34);
    let unsupported_commit = fixed(35);
    let hidden_discussion = fixed(36);
    let workflow_id = fixed(0xffff);

    sqlx::query("INSERT INTO kshift.github_connection(id,host,web_base,rest_base,graphql_url,provider_version,capability_profile,app_id,client_id,installation_id,app_private_key_ref,client_secret_ref,state,created_by,created_at,updated_at) VALUES($1,'github.com','https://github.com','https://api.github.com','https://api.github.com/graphql','v1','test',1,'client',1,'ref','ref','active',$2,to_timestamp(1767225600),to_timestamp(1767225600))")
        .bind(connection).bind(owner).execute(&db.pool).await.unwrap();
    sqlx::query("INSERT INTO kshift.github_repository(id,connection_id,repository_id,full_name,visibility,default_branch,archived,allowlisted,source_url,last_synced_at,created_at,updated_at) VALUES($1,$2,42,'wyz541/Kshift','private','main',false,true,'https://github.com/wyz541/Kshift',to_timestamp(1767225600),to_timestamp(1767225600),to_timestamp(1767225600))")
        .bind(repository).bind(connection).execute(&db.pool).await.unwrap();
    sqlx::query("INSERT INTO kshift.github_project_binding(id,project_id,connection_id,repository_uuid,role,is_primary,state,freshness,projection_revision,last_success_at,version,created_by,created_at,updated_at) VALUES($1,$2,$3,$4,'read',true,'enabled','fresh',7,to_timestamp(1767225600),1,$5,to_timestamp(1767225600),to_timestamp(1767225600))")
        .bind(binding).bind(project).bind(connection).bind(repository).bind(owner).execute(&db.pool).await.unwrap();
    sqlx::query("INSERT INTO kshift.github_sync_state(binding_id,backfill_complete,last_full_scan_at,last_success_at,last_attempt_at,updated_at) VALUES($1,true,to_timestamp(1767225600),to_timestamp(1767225600),to_timestamp(1767225600),to_timestamp(1767225600))")
        .bind(binding).execute(&db.pool).await.unwrap();

    seed_object(
        &db,
        discussion,
        binding,
        "discussion",
        "D_1",
        Some("Fixture author"),
        "open",
        json!({"body":"现象 触发条件 影响范围 环境 复现步骤"}),
    )
    .await;
    seed_object(&db, main_issue, binding, "issue", "1", Some("Fixture author"), "open", json!({"body":"目标 Goal\n非目标 non-goal\n验收 acceptance Given When Then\n权限 permission 最小权限"})).await;
    seed_object(
        &db,
        child_issue,
        binding,
        "issue",
        "2",
        Some("Fixture author"),
        "open",
        json!({"body":"目标 执行\n验收 acceptance Given When Then"}),
    )
    .await;
    seed_object(&db, pull_request, binding, "pull_request", "10", Some("Fixture author"), "open", json!({"body":"Summary 摘要\nChanges 变更\nVerification 验证\nRisk 风险\nPart of #2","head_ref":"issue/2-pipeline","head_sha":"sha-1","base_ref":"main","reviews_complete":true,"checks_complete":true,"merged":false,"merge_commit_sha":null,"merged_at":null})).await;
    seed_object(
        &db,
        review,
        binding,
        "review",
        "100",
        Some("Reviewer"),
        "APPROVED",
        json!({"pull_request_number":"10","parent_external_object_id":"10"}),
    )
    .await;
    seed_object(
        &db,
        check,
        binding,
        "check_run",
        "200",
        None,
        "success",
        json!({"git_ref":"sha-1","parent_external_object_id":"sha-1"}),
    )
    .await;
    seed_object(
        &db,
        unsupported_repository,
        binding,
        "repository",
        "repo-anchor",
        None,
        "open",
        json!({}),
    )
    .await;
    seed_object(
        &db,
        unsupported_commit,
        binding,
        "commit",
        "commit-anchor",
        None,
        "open",
        json!({}),
    )
    .await;
    seed_object(
        &db,
        hidden_discussion,
        binding,
        "discussion",
        "D_hidden",
        Some("Hidden"),
        "open",
        json!({"body":"hidden"}),
    )
    .await;
    sqlx::query("UPDATE kshift.github_external_object SET visibility='inaccessible' WHERE id=$1")
        .bind(hidden_discussion)
        .execute(&db.pool)
        .await
        .unwrap();
    seed_object(
        &db,
        cross_probe,
        binding,
        "issue",
        "90",
        Some("Cross binding probe"),
        "open",
        json!({"body":"cross binding probe"}),
    )
    .await;

    // The anchor must not disappear when a large binding has >256 objects whose
    // UUIDs sort before the anchor. These are unrelated and must never be read
    // into the pipeline projection.
    for index in 0_u128..300 {
        let id = Uuid::from_u128(0x1000 + index);
        sqlx::query("INSERT INTO kshift.github_external_object(id,binding_id,kind,external_object_id,source_version,payload_digest,title,workflow_state,source_url,last_synced_at,freshness,metadata,is_truncated,visibility,created_at,updated_at) VALUES($1,$2,'issue',$3,'v1',decode(repeat('00',32),'hex'),$3,'open','https://github.com/wyz541/Kshift/issues/0',to_timestamp(1767225600),'fresh','{}',false,'visible',to_timestamp(1767225600),to_timestamp(1767225600))")
            .bind(id).bind(binding).bind(format!("bulk-{index}")).execute(&db.pool).await.unwrap();
    }

    sqlx::query("INSERT INTO kshift.project(id,workspace_id,name,time_zone,current_revision,created_by,created_at,updated_at) VALUES($1,$2,'Foreign project','UTC',0,$3,to_timestamp(1767225600),to_timestamp(1767225600))")
        .bind(second_project).bind(common::test_workspace_id()).bind(owner).execute(&db.pool).await.unwrap();
    sqlx::query("INSERT INTO kshift.github_repository(id,connection_id,repository_id,full_name,visibility,default_branch,archived,allowlisted,source_url,last_synced_at,created_at,updated_at) VALUES($1,$2,43,'wyz541/Foreign-Secret','private','main',false,true,'https://github.com/wyz541/Foreign-Secret',to_timestamp(1767225600),to_timestamp(1767225600),to_timestamp(1767225600))")
        .bind(second_repository).bind(connection).execute(&db.pool).await.unwrap();
    sqlx::query("INSERT INTO kshift.github_project_binding(id,project_id,connection_id,repository_uuid,role,is_primary,state,freshness,projection_revision,last_success_at,version,created_by,created_at,updated_at) VALUES($1,$2,$3,$4,'read',true,'enabled','fresh',2,to_timestamp(1767225600),1,$5,to_timestamp(1767225600),to_timestamp(1767225600))")
        .bind(second_binding).bind(second_project).bind(connection).bind(second_repository).bind(owner).execute(&db.pool).await.unwrap();
    sqlx::query("INSERT INTO kshift.github_sync_state(binding_id,backfill_complete,last_full_scan_at,last_success_at,last_attempt_at,updated_at) VALUES($1,true,to_timestamp(1767225600),to_timestamp(1767225600),to_timestamp(1767225600),to_timestamp(1767225600))")
        .bind(second_binding).execute(&db.pool).await.unwrap();
    seed_object(
        &db,
        foreign_secret,
        second_binding,
        "issue",
        "FOREIGN-SECRET-42",
        Some("Foreign author"),
        "open",
        json!({"body":"CROSS_PROJECT_SECRET_BODY"}),
    )
    .await;
    sqlx::query(
        "UPDATE kshift.github_external_object SET title='CROSS_PROJECT_SECRET_TITLE' WHERE id=$1",
    )
    .bind(foreign_secret)
    .execute(&db.pool)
    .await
    .unwrap();

    sqlx::query("INSERT INTO kshift.github_source_document(object_id,body_markdown,body_sha256,is_truncated,fetched_at,comments_are_truncated,comments_complete) VALUES($1,$2,decode(repeat('11',32),'hex'),false,to_timestamp(1767225600),false,true)")
        .bind(main_issue).bind("目标 Goal\n非目标 non-goal\n验收 acceptance Given When Then\n权限 permission 最小权限").execute(&db.pool).await.unwrap();
    sqlx::query("INSERT INTO kshift.github_source_document(object_id,body_markdown,body_sha256,is_truncated,fetched_at,comments_are_truncated,comments_complete) VALUES($1,$2,decode(repeat('12',32),'hex'),false,to_timestamp(1767225600),false,true)")
        .bind(discussion)
        .bind("现象 触发条件 影响范围 环境 复现步骤")
        .execute(&db.pool)
        .await
        .unwrap();
    sqlx::query("INSERT INTO kshift.github_source_comment(id,binding_id,object_id,external_comment_id,author_login,body_markdown,body_sha256,is_truncated,provider_position,fetched_at) VALUES($1,$2,$3,'C1','Fixture author','技术方案 design；风险 risk；监控 monitor；回滚 rollback',decode(repeat('22',32),'hex'),false,0,to_timestamp(1767225600))")
        .bind(fixed(0x5000)).bind(binding).bind(main_issue).execute(&db.pool).await.unwrap();

    for (index, (source, target, kind)) in [
        (discussion, main_issue, "linked_issue"),
        (main_issue, child_issue, "parent_of"),
        (pull_request, child_issue, "linked_issue"),
        (pull_request, review, "reviewed_by"),
        (pull_request, check, "check_run"),
        (main_issue, cross_probe, "parent_of"),
        (cross_probe, foreign_secret, "linked_issue"),
    ]
    .into_iter()
    .enumerate()
    {
        sqlx::query("INSERT INTO kshift.github_object_relation(id,binding_id,source_object_id,target_external_object_id,target_object_id,relation_kind,authority,created_at) VALUES($1,$2,$3,$4,$5,$6,'kshift_local',to_timestamp(1767225600))")
            .bind(fixed(0x4000 + index as u128)).bind(binding).bind(source).bind(object_number(&db, target).await).bind(target).bind(kind).execute(&db.pool).await.unwrap();
    }

    for (role, actor) in [
        (WorkflowRole::Owner, owner),
        (WorkflowRole::Release, viewer),
    ] {
        sqlx::query("INSERT INTO kshift.workflow_principal(project_id,role,actor_id,human) VALUES($1,$2,$3,true)")
            .bind(project).bind(role as i32).bind(actor).execute(&db.pool).await.unwrap();
    }
    for index in 0_u128..10 {
        sqlx::query("INSERT INTO kshift.workflow_instance(id,project_id,binding_id,discussion_external_id,revision,snapshot) VALUES($1,$2,$3,$4,1,$5)")
            .bind(fixed(0x8000 + index))
            .bind(project)
            .bind(binding)
            .bind(format!("UNRELATED-{index}"))
            .bind(vec![0_u8])
            .execute(&db.pool)
            .await
            .unwrap();
    }
    let workflow_state = WorkflowState {
        workflow_id: workflow_id.to_string(),
        discussion: Some(WorkflowDiscussionRef {
            binding_id: binding.to_string(),
            external_object_id: "D_1".into(),
        }),
        baseline: Some(WorkflowBaseline {
            status: WorkflowBaselineStatus::Locked as i32,
            locked_versions: vec![WorkflowBaselineVersion {
                version: 1,
                content: Some(WorkflowBaselineContent {
                    target_metrics: "latency".into(),
                    experience_boundaries: "no layout break".into(),
                    acceptance_criteria: "Given When Then".into(),
                }),
                evidence: vec![WorkflowEvidenceRef {
                    evidence_id: "ux:before-after".into(),
                    kind: WorkflowEvidenceKind::Artifact as i32,
                    source_version: Some("v1".into()),
                }],
                ..Default::default()
            }],
            ..Default::default()
        }),
        active_attempts: vec![WorkflowNodeAttempt {
            attempt: Some(WorkflowAttemptRef {
                stage: WorkflowStage::RequirementsIntake as i32,
                attempt: 1,
            }),
            status: WorkflowNodeStatus::InProgress as i32,
            matrix_items: vec![WorkflowMatrixItem {
                gate_key: "demo".into(),
                status: WorkflowMatrixStatus::Locked as i32,
                evidence: vec![WorkflowEvidenceRef {
                    evidence_id: "artifact:demo".into(),
                    kind: WorkflowEvidenceKind::Artifact as i32,
                    source_version: Some("v1".into()),
                }],
                ..Default::default()
            }],
            ..Default::default()
        }],
        ..Default::default()
    };
    sqlx::query("INSERT INTO kshift.workflow_instance(id,project_id,binding_id,discussion_external_id,revision,snapshot) VALUES($1,$2,$3,'D_1',3,$4)")
        .bind(workflow_id).bind(project).bind(binding).bind(workflow_state.encode_to_vec()).execute(&db.pool).await.unwrap();
    sqlx::query("INSERT INTO kshift.workflow_attestation(workflow_id,stage,attempt,gate_key,platform_key,id,actor_id,input,recorded_at) VALUES($1,$2,1,'demo','integration',$3,$4,$5,to_timestamp(1767225600))")
        .bind(workflow_id)
        .bind(WorkflowStage::RequirementsIntake as i32)
        .bind(fixed(0x9000))
        .bind(owner)
        .bind(b"{}".to_vec())
        .execute(&db.pool)
        .await
        .unwrap();

    let fixture_root = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/tls");
    let ca = std::fs::read(fixture_root.join("ca.pem")).unwrap();
    let port = TcpListener::bind("127.0.0.1:0")
        .await
        .unwrap()
        .local_addr()
        .unwrap()
        .port();
    let address = format!("127.0.0.1:{port}");
    let config = ServerConfig {
        bind_address: address.clone(),
        database: DatabaseConfig {
            url: "postgres://redacted@127.0.0.1/unused".into(),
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
            event_streams: 16,
            streams_per_user: 2,
        },
        timeouts: ApiTimeouts {
            unary_request: Duration::from_secs(15),
            write_transaction: Duration::from_secs(10),
        },
        heartbeat_interval: Duration::from_secs(1),
        event_batch_size: 128,
        event_channel_capacity: 8,
        notification_channel_capacity: 64,
        retention_days: 7,
        github: kshift_server::config::GitHubIntegrationConfig {
            freshness_budget: Duration::from_secs(10 * 365 * 24 * 60 * 60),
            ..Default::default()
        },
        log_filter: "kshift_server=warn".into(),
    };
    let authenticator = TokenAuthenticator::from_entries([
        (OWNER_TOKEN.into(), owner),
        (VIEWER_TOKEN.into(), viewer),
        (OUTSIDER_TOKEN.into(), outsider),
    ])
    .unwrap();
    let shutdown = CancellationToken::new();
    let task = tokio::spawn(server::serve(
        config,
        db.pool.clone(),
        authenticator,
        None,
        NotificationHub::new(64),
        shutdown.clone(),
    ));
    wait_ready(&address, &fixture_root).await;

    let mut grpc = pipeline_client(&address, &fixture_root, VIEWER_TOKEN).await;
    let request = || {
        let mut request = Request::new(GetDeliveryPipelineRequest {
            project_id: project.to_string(),
            anchor_object_id: discussion.to_string(),
            ruleset_version: Some("1".into()),
        });
        request.metadata_mut().insert(
            "authorization",
            format!("Bearer {VIEWER_TOKEN}").parse().unwrap(),
        );
        request
    };
    let first = grpc
        .get_delivery_pipeline(request())
        .await
        .unwrap()
        .into_inner();
    let second = grpc
        .get_delivery_pipeline(request())
        .await
        .unwrap()
        .into_inner();
    let snapshot = first.snapshot.clone().unwrap();
    let mut normalized_first = snapshot.clone();
    normalized_first.evaluated_at = None;
    validate_delivery_pipeline_snapshot(&snapshot).unwrap();
    let mut fixture_snapshot = snapshot.clone();
    fixture_snapshot.evaluated_at = Some(Timestamp {
        seconds: NORMALIZED_EVALUATED_AT_SECONDS,
        nanos: 0,
    });
    let runtime_fixture = GetDeliveryPipelineResponse {
        snapshot: Some(fixture_snapshot),
    };
    let runtime_fixture_bytes = serde_json::to_vec(&runtime_fixture).unwrap();
    if let Ok(path) = std::env::var("KSHIFT_PIPELINE_FIXTURE_OUT") {
        std::fs::write(path, &runtime_fixture_bytes).unwrap();
    }
    assert_same_json_bytes(
        runtime_fixture_bytes.as_slice(),
        include_bytes!("../../../capabilities/fixtures/workflow.pipeline.get.mcp.output.json"),
    );
    assert_same_json_bytes(
        runtime_fixture_bytes.as_slice(),
        include_bytes!("../../../capabilities/fixtures/workflow.pipeline.get.ffi.output.json"),
    );
    assert_eq!(snapshot.inferred_node_id, "pr_review");
    assert_eq!(snapshot.effective_node_id, "permission_plan");
    assert_eq!(
        snapshot.blocked_transition_id,
        "T-permission_plan-TO-issue_ticket"
    );
    assert_eq!(snapshot.compliance(), PipelineCompliance::Unknown);
    let github_evidence = snapshot
        .nodes
        .iter()
        .flat_map(|node| &node.rules)
        .find(|rule| rule.rule_code == "FIELD-001")
        .unwrap()
        .evidence
        .first()
        .unwrap();
    assert_eq!(
        github_evidence.source_authority(),
        PipelineSourceAuthority::GithubFact
    );
    let kshift_evidence = snapshot
        .nodes
        .iter()
        .flat_map(|node| &node.rules)
        .find(|rule| rule.rule_code == "FIELD-040")
        .unwrap()
        .evidence
        .first()
        .unwrap();
    assert_eq!(
        kshift_evidence.source_authority(),
        PipelineSourceAuthority::KshiftFact
    );
    assert_eq!(
        snapshot
            .nodes
            .iter()
            .flat_map(|node| &node.rules)
            .find(|rule| rule.rule_code == "FIELD-040")
            .unwrap()
            .result(),
        PipelineRuleResult::Pass
    );
    assert!(snapshot
        .nodes
        .iter()
        .flat_map(|node| &node.rules)
        .all(|rule| rule.waiver.is_none()));
    assert_eq!(
        snapshot.result_version,
        second.snapshot.as_ref().unwrap().result_version
    );
    let graph = snapshot.graph.as_ref().unwrap();
    assert!(graph
        .quarantined
        .iter()
        .any(|item| item.object_id == cross_probe.to_string()));
    assert_eq!(graph.anchor_object_id, discussion.to_string());
    assert!(!serde_json::to_string(&snapshot)
        .unwrap()
        .contains("CROSS_PROJECT_SECRET_TITLE"));
    assert!(!serde_json::to_string(&snapshot)
        .unwrap()
        .contains("CROSS_PROJECT_SECRET_BODY"));
    assert!(snapshot
        .nodes
        .iter()
        .filter(|node| node.ordinal > 6)
        .flat_map(|node| &node.rules)
        .all(|rule| rule.result() == PipelineRuleResult::Waiting));
    assert!(snapshot.template.as_ref().unwrap().stages.len() == 11);
    assert_eq!(snapshot.template.as_ref().unwrap().transitions.len(), 24);

    sqlx::query(
        "UPDATE kshift.github_external_object SET is_truncated=true,freshness='stale',metadata=metadata || '{\"reviews_complete\":false,\"checks_complete\":false}'::jsonb WHERE id=$1",
    )
    .bind(pull_request)
    .execute(&db.pool)
    .await
    .unwrap();
    let incomplete_pull_request = grpc
        .get_delivery_pipeline(request())
        .await
        .unwrap()
        .into_inner()
        .snapshot
        .unwrap();
    for rule_code in ["CROSS-071", "CROSS-083", "FRESH-082"] {
        let rule = incomplete_pull_request
            .nodes
            .iter()
            .flat_map(|node| &node.rules)
            .find(|rule| rule.rule_code == rule_code)
            .unwrap();
        // FIELD-051 remains an explicit external capability gap, so downstream
        // node rules are presented as WAITING. Direct rule tests above prove the
        // same incomplete parent produces UNKNOWN when the node is evaluated.
        assert_eq!(rule.result(), PipelineRuleResult::Waiting, "{rule_code}");
        assert_ne!(rule.result(), PipelineRuleResult::Pass, "{rule_code}");
        assert_ne!(rule.result(), PipelineRuleResult::Fail, "{rule_code}");
    }
    assert_ne!(
        incomplete_pull_request.compliance(),
        PipelineCompliance::Compliant
    );
    sqlx::query(
        "UPDATE kshift.github_external_object SET is_truncated=false,freshness='fresh',metadata=metadata || '{\"reviews_complete\":true,\"checks_complete\":true}'::jsonb WHERE id=$1",
    )
    .bind(pull_request)
    .execute(&db.pool)
    .await
    .unwrap();

    sqlx::query(
        "UPDATE kshift.github_external_object SET freshness='stale',source_conflict_pending=true,last_synced_at=now() WHERE id=$1",
    )
    .bind(discussion)
    .execute(&db.pool)
    .await
    .unwrap();
    let conflicting_discussion = grpc
        .get_delivery_pipeline(request())
        .await
        .unwrap()
        .into_inner()
        .snapshot
        .unwrap();
    let conflicting_rule = conflicting_discussion
        .nodes
        .iter()
        .flat_map(|node| &node.rules)
        .find(|rule| rule.rule_code == "FIELD-001")
        .unwrap();
    assert_eq!(conflicting_rule.result(), PipelineRuleResult::Stale);
    assert!(conflicting_rule
        .evidence
        .iter()
        .all(|evidence| evidence.freshness() == GitHubFreshness::Stale));
    assert_ne!(
        conflicting_discussion.compliance(),
        PipelineCompliance::Compliant
    );
    sqlx::query(
        "UPDATE kshift.github_external_object SET freshness='fresh',source_conflict_pending=false,last_synced_at=to_timestamp(1767225600) WHERE id=$1",
    )
    .bind(discussion)
    .execute(&db.pool)
    .await
    .unwrap();

    // Reproduce the live #334 gap: Source Reader body exists, but comments were
    // never persisted. The text rules must stay UNKNOWN while the comment source
    // is incomplete; persisted provider comments must then become adjudicable.
    sqlx::query(
        "UPDATE kshift.github_source_comment SET deleted_at=to_timestamp(1767225601) WHERE object_id=$1",
    )
    .bind(main_issue)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        "UPDATE kshift.github_source_document SET comments_are_truncated=true,comments_complete=false WHERE object_id=$1",
    )
    .bind(main_issue)
    .execute(&db.pool)
    .await
    .unwrap();
    let missing_comments = grpc
        .get_delivery_pipeline(request())
        .await
        .unwrap()
        .into_inner()
        .snapshot
        .unwrap();
    for rule_code in ["TEXT-030", "TEXT-031"] {
        let rule = missing_comments
            .nodes
            .iter()
            .flat_map(|node| &node.rules)
            .find(|rule| rule.rule_code == rule_code)
            .unwrap();
        assert_eq!(rule.result(), PipelineRuleResult::Unknown);
    }

    sqlx::query("UPDATE kshift.github_source_comment SET deleted_at=NULL WHERE object_id=$1")
        .bind(main_issue)
        .execute(&db.pool)
        .await
        .unwrap();
    sqlx::query(
        "UPDATE kshift.github_source_document SET comments_are_truncated=false,comments_complete=true WHERE object_id=$1",
    )
    .bind(main_issue)
    .execute(&db.pool)
    .await
    .unwrap();
    let persisted_comments = grpc
        .get_delivery_pipeline(request())
        .await
        .unwrap()
        .into_inner()
        .snapshot
        .unwrap();
    for rule_code in ["TEXT-030", "TEXT-031"] {
        let rule = persisted_comments
            .nodes
            .iter()
            .flat_map(|node| &node.rules)
            .find(|rule| rule.rule_code == rule_code)
            .unwrap();
        assert_eq!(rule.result(), PipelineRuleResult::Pass);
    }
    // Restore the fixture's migration-default incomplete marker so this targeted
    // regression does not alter unrelated fixture-identity assertions below.
    sqlx::query(
        "UPDATE kshift.github_source_document SET comments_are_truncated=false,comments_complete=true WHERE object_id=$1",
    )
    .bind(main_issue)
    .execute(&db.pool)
    .await
    .unwrap();

    let mut child_anchor_request = Request::new(GetDeliveryPipelineRequest {
        project_id: project.to_string(),
        anchor_object_id: child_issue.to_string(),
        ruleset_version: Some("1".into()),
    });
    child_anchor_request.metadata_mut().insert(
        "authorization",
        format!("Bearer {VIEWER_TOKEN}").parse().unwrap(),
    );
    let child_anchor_snapshot = grpc
        .get_delivery_pipeline(child_anchor_request)
        .await
        .unwrap()
        .into_inner()
        .snapshot
        .unwrap();
    validate_delivery_pipeline_snapshot(&child_anchor_snapshot).unwrap();
    assert_eq!(
        child_anchor_snapshot
            .nodes
            .iter()
            .flat_map(|node| &node.rules)
            .find(|rule| rule.rule_code == "FIELD-021")
            .unwrap()
            .result(),
        PipelineRuleResult::Pass
    );

    sqlx::query("UPDATE kshift.workflow_instance SET snapshot=decode('ff','hex') WHERE id=$1")
        .bind(fixed(0x8000))
        .execute(&db.pool)
        .await
        .unwrap();
    let unrelated_workflow_changed = grpc
        .get_delivery_pipeline(request())
        .await
        .unwrap()
        .into_inner()
        .snapshot
        .unwrap();
    assert_eq!(
        unrelated_workflow_changed.result_version,
        snapshot.result_version
    );

    let mut denied = pipeline_client(&address, &fixture_root, OUTSIDER_TOKEN).await;
    let mut denied_request = Request::new(GetDeliveryPipelineRequest {
        project_id: project.to_string(),
        anchor_object_id: discussion.to_string(),
        ruleset_version: Some("1".into()),
    });
    denied_request.metadata_mut().insert(
        "authorization",
        format!("Bearer {OUTSIDER_TOKEN}").parse().unwrap(),
    );
    let status = denied
        .get_delivery_pipeline(denied_request)
        .await
        .unwrap_err();
    assert_eq!(status.code(), tonic::Code::PermissionDenied);

    let mut unsupported_request = Request::new(GetDeliveryPipelineRequest {
        project_id: project.to_string(),
        anchor_object_id: discussion.to_string(),
        ruleset_version: Some("999".into()),
    });
    unsupported_request.metadata_mut().insert(
        "authorization",
        format!("Bearer {VIEWER_TOKEN}").parse().unwrap(),
    );
    let status = grpc
        .get_delivery_pipeline(unsupported_request)
        .await
        .unwrap_err();
    assert_eq!(status.code(), tonic::Code::FailedPrecondition);

    for unsupported_anchor in [
        unsupported_repository,
        unsupported_commit,
        hidden_discussion,
    ] {
        let mut unsupported_anchor_request = Request::new(GetDeliveryPipelineRequest {
            project_id: project.to_string(),
            anchor_object_id: unsupported_anchor.to_string(),
            ruleset_version: Some("1".into()),
        });
        unsupported_anchor_request.metadata_mut().insert(
            "authorization",
            format!("Bearer {VIEWER_TOKEN}").parse().unwrap(),
        );
        let status = grpc
            .get_delivery_pipeline(unsupported_anchor_request)
            .await
            .unwrap_err();
        assert_eq!(status.code(), tonic::Code::NotFound);
    }

    let client = tls_client(&address, &fixture_root).await;
    client
        .set_token(AuthToken::new(VIEWER_TOKEN).unwrap())
        .await;
    let via_client = client
        .get_delivery_pipeline(
            GetDeliveryPipelineRequest {
                project_id: project.to_string(),
                anchor_object_id: discussion.to_string(),
                ruleset_version: Some("1".into()),
            },
            None,
        )
        .await
        .unwrap();
    let mut via_client_snapshot = via_client.snapshot.unwrap();
    via_client_snapshot.evaluated_at = None;
    assert_eq!(via_client_snapshot, normalized_first);

    let ffi_endpoint = format!("https://{address}");
    let ffi_ca = ca.clone();
    let request_json = serde_json::to_vec(&GetDeliveryPipelineRequest {
        project_id: project.to_string(),
        anchor_object_id: discussion.to_string(),
        ruleset_version: Some("1".into()),
    })
    .unwrap();
    let ffi_response = {
        let endpoint = ffi_endpoint.clone();
        let ca = ffi_ca.clone();
        let request = request_json.clone();
        tokio::task::spawn_blocking(move || call_ffi(&endpoint, &ca, VIEWER_TOKEN, &request))
            .await
            .unwrap()
    };
    assert_eq!(ffi_response.0, 0);
    let ffi_response: GetDeliveryPipelineResponse =
        serde_json::from_value(ffi_response.1.unwrap()).unwrap();
    let mut ffi_snapshot = ffi_response.snapshot.unwrap();
    ffi_snapshot.evaluated_at = None;
    assert_eq!(ffi_snapshot, normalized_first);
    let ffi_permission = {
        let endpoint = ffi_endpoint.clone();
        let ca = ffi_ca.clone();
        let request = request_json.clone();
        tokio::task::spawn_blocking(move || call_ffi(&endpoint, &ca, OUTSIDER_TOKEN, &request))
            .await
            .unwrap()
    };
    assert_eq!(ffi_permission.0, 9);
    assert_eq!(ffi_permission.1.unwrap()["code"], "permission_denied");

    let mcp_client = tls_client(&address, &fixture_root).await;
    mcp_client
        .set_token(AuthToken::new(VIEWER_TOKEN).unwrap())
        .await;
    assert_eq!(
        include_bytes!("../../../capabilities/fixtures/workflow.pipeline.get.mcp.output.json"),
        include_bytes!("../../../capabilities/fixtures/workflow.pipeline.get.ffi.output.json")
    );
    let mcp = McpServer::new(KshiftBackend::new(mcp_client));
    let list: Value = serde_json::from_str(
        &mcp.handle_line(r#"{"jsonrpc":"2.0","id":8,"method":"tools/list","params":{}}"#)
            .await
            .unwrap(),
    )
    .unwrap();
    let tool = list["result"]["tools"]
        .as_array()
        .unwrap()
        .iter()
        .find(|tool| tool["name"] == "get_delivery_pipeline")
        .expect("pipeline tool must be listed");
    assert_eq!(tool["annotations"]["readOnlyHint"], true);
    let line = json!({"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"get_delivery_pipeline","arguments":{"project_id":project,"anchor_object_id":discussion,"ruleset_version":"1"}}}).to_string();
    let response: Value = serde_json::from_str(&mcp.handle_line(&line).await.unwrap()).unwrap();
    assert_eq!(response["result"]["isError"], false);
    let mut mcp_response: GetDeliveryPipelineResponse =
        serde_json::from_value(response["result"]["structuredContent"].clone()).unwrap();
    mcp_response.snapshot.as_mut().unwrap().evaluated_at = None;
    assert_eq!(mcp_response.snapshot.unwrap(), normalized_first);

    sqlx::query(
        "UPDATE kshift.github_source_document SET fetched_at=to_timestamp(946684800) WHERE object_id=$1",
    )
    .bind(discussion)
    .execute(&db.pool)
    .await
    .unwrap();
    let stale_document = grpc
        .get_delivery_pipeline(request())
        .await
        .unwrap()
        .into_inner()
        .snapshot
        .unwrap();
    validate_delivery_pipeline_snapshot(&stale_document).unwrap();
    assert_eq!(stale_document.compliance(), PipelineCompliance::Stale);
    assert_ne!(stale_document.compliance(), PipelineCompliance::Compliant);
    let stale_document_rule = stale_document
        .nodes
        .iter()
        .flat_map(|node| &node.rules)
        .find(|rule| rule.rule_code == "FIELD-001")
        .unwrap();
    assert_eq!(stale_document_rule.result(), PipelineRuleResult::Stale);
    assert!(!stale_document_rule.evidence.is_empty());
    assert!(stale_document_rule
        .evidence
        .iter()
        .all(|evidence| evidence.freshness() == GitHubFreshness::Stale));
    sqlx::query("UPDATE kshift.github_source_document SET fetched_at=to_timestamp(1767225600) WHERE object_id=$1")
        .bind(discussion)
        .execute(&db.pool)
        .await
        .unwrap();

    sqlx::query(
        "UPDATE kshift.github_source_comment SET fetched_at=to_timestamp(946684800) WHERE object_id=$1",
    )
    .bind(main_issue)
    .execute(&db.pool)
    .await
    .unwrap();
    let stale_comments = grpc
        .get_delivery_pipeline(request())
        .await
        .unwrap()
        .into_inner()
        .snapshot
        .unwrap();
    validate_delivery_pipeline_snapshot(&stale_comments).unwrap();
    assert_eq!(stale_comments.compliance(), PipelineCompliance::Stale);
    assert_ne!(stale_comments.compliance(), PipelineCompliance::Compliant);
    let stale_comment_rule = stale_comments
        .nodes
        .iter()
        .flat_map(|node| &node.rules)
        .find(|rule| rule.rule_code == "FIELD-020")
        .unwrap();
    assert_eq!(stale_comment_rule.result(), PipelineRuleResult::Stale);
    assert!(!stale_comment_rule.evidence.is_empty());
    sqlx::query("UPDATE kshift.github_source_comment SET fetched_at=to_timestamp(1767225600) WHERE object_id=$1")
        .bind(main_issue)
        .execute(&db.pool)
        .await
        .unwrap();

    sqlx::query("UPDATE kshift.workflow_attestation SET recorded_at=to_timestamp(946684800) WHERE workflow_id=$1")
        .bind(workflow_id)
        .execute(&db.pool)
        .await
        .unwrap();
    let stale_workflow_evidence = grpc
        .get_delivery_pipeline(request())
        .await
        .unwrap()
        .into_inner()
        .snapshot
        .unwrap();
    validate_delivery_pipeline_snapshot(&stale_workflow_evidence).unwrap();
    assert_ne!(
        stale_workflow_evidence.compliance(),
        PipelineCompliance::Compliant
    );
    assert_ne!(
        stale_workflow_evidence.result_version,
        snapshot.result_version
    );
    let workflow_rule = stale_workflow_evidence
        .nodes
        .iter()
        .flat_map(|node| &node.rules)
        .find(|rule| rule.rule_code == "FIELD-040")
        .unwrap();
    assert_ne!(workflow_rule.result(), PipelineRuleResult::Pass);
    assert!(!workflow_rule.evidence.is_empty());
    assert!(workflow_rule
        .evidence
        .iter()
        .all(|evidence| evidence.freshness() == GitHubFreshness::Stale));
    sqlx::query("UPDATE kshift.workflow_attestation SET recorded_at=to_timestamp(1767225600) WHERE workflow_id=$1")
        .bind(workflow_id)
        .execute(&db.pool)
        .await
        .unwrap();
    let restored_workflow = grpc
        .get_delivery_pipeline(request())
        .await
        .unwrap()
        .into_inner()
        .snapshot
        .unwrap();
    assert_eq!(restored_workflow.result_version, snapshot.result_version);

    sqlx::query("UPDATE kshift.github_project_binding SET freshness='stale',last_success_at=to_timestamp(946684800) WHERE id=$1")
        .bind(binding).execute(&db.pool).await.unwrap();
    sqlx::query("UPDATE kshift.github_sync_state SET last_success_at=to_timestamp(946684800) WHERE binding_id=$1")
        .bind(binding).execute(&db.pool).await.unwrap();
    let stale = grpc
        .get_delivery_pipeline(request())
        .await
        .unwrap()
        .into_inner()
        .snapshot
        .unwrap();
    validate_delivery_pipeline_snapshot(&stale).unwrap();
    assert_eq!(stale.compliance(), PipelineCompliance::Stale);
    assert_ne!(stale.compliance(), PipelineCompliance::Compliant);
    let mcp_stale_value: Value =
        serde_json::from_str(&mcp.handle_line(&line).await.unwrap()).unwrap();
    assert_eq!(mcp_stale_value["result"]["isError"], false);
    let mut mcp_stale: GetDeliveryPipelineResponse =
        serde_json::from_value(mcp_stale_value["result"]["structuredContent"].clone()).unwrap();
    let mut stale_normalized = stale.clone();
    stale_normalized.evaluated_at = None;
    mcp_stale.snapshot.as_mut().unwrap().evaluated_at = None;
    assert_eq!(mcp_stale.snapshot.unwrap(), stale_normalized);
    assert!(
        mcp_stale_value["result"]["structuredContent"]["snapshot"]["graph"]["truncated"]
            .as_bool()
            .unwrap()
    );
    assert!(
        !mcp_stale_value["result"]["structuredContent"]["snapshot"]["graph"]["quarantined"]
            .as_array()
            .unwrap()
            .is_empty()
    );
    assert!(
        !mcp_stale_value["result"]["structuredContent"]["snapshot"]["blockers"]
            .as_array()
            .unwrap()
            .is_empty()
    );
    assert!(serde_json::to_vec(&mcp_stale_value).unwrap().len() <= MAX_UNARY_RESPONSE_BYTES);

    sqlx::query("UPDATE kshift.github_project_binding SET freshness='fresh',last_success_at=to_timestamp(1767225600) WHERE id=$1")
        .bind(binding)
        .execute(&db.pool)
        .await
        .unwrap();
    sqlx::query("UPDATE kshift.github_sync_state SET last_success_at=to_timestamp(1767225600) WHERE binding_id=$1")
        .bind(binding)
        .execute(&db.pool)
        .await
        .unwrap();

    sqlx::query("UPDATE kshift.github_external_object SET title=repeat('t',5000),source_url='https://github.com/wyz541/Kshift/discussion/'||repeat('u',9000),metadata=jsonb_build_object('body','现象 触发 影响 环境 复现步骤','blob',repeat('z',70000)) WHERE id=$1")
        .bind(discussion)
        .execute(&db.pool)
        .await
        .unwrap();
    let field_budget = grpc
        .get_delivery_pipeline(request())
        .await
        .unwrap()
        .into_inner()
        .snapshot
        .unwrap();
    validate_delivery_pipeline_snapshot(&field_budget).unwrap();
    assert!(field_budget.facts_sources[0].truncated);
    assert_ne!(field_budget.compliance(), PipelineCompliance::Compliant);
    assert!(field_budget
        .nodes
        .iter()
        .filter(|node| {
            matches!(
                node.state(),
                PipelineNodeState::Completed
                    | PipelineNodeState::Current
                    | PipelineNodeState::Blocked
            )
        })
        .flat_map(|node| &node.rules)
        .all(|rule| rule.result() != PipelineRuleResult::Pass));
    sqlx::query("UPDATE kshift.github_external_object SET title='D_1',source_url='https://github.com/wyz541/Kshift/discussion/D_1',metadata=jsonb_build_object('body','现象 触发条件 影响范围 环境 复现步骤') WHERE id=$1")
        .bind(discussion)
        .execute(&db.pool)
        .await
        .unwrap();

    sqlx::query("UPDATE kshift.workflow_instance SET snapshot=decode(repeat('00',2097153),'hex') WHERE id=$1")
        .bind(workflow_id)
        .execute(&db.pool)
        .await
        .unwrap();
    let workflow_budget = grpc
        .get_delivery_pipeline(request())
        .await
        .unwrap()
        .into_inner()
        .snapshot
        .unwrap();
    validate_delivery_pipeline_snapshot(&workflow_budget).unwrap();
    assert_eq!(
        workflow_budget
            .nodes
            .iter()
            .flat_map(|node| &node.rules)
            .find(|rule| rule.rule_code == "FIELD-040")
            .unwrap()
            .result(),
        PipelineRuleResult::Unknown
    );
    assert!(serde_json::to_vec(&workflow_budget).unwrap().len() < MAX_UNARY_RESPONSE_BYTES);
    sqlx::query("UPDATE kshift.workflow_instance SET snapshot=$2 WHERE id=$1")
        .bind(workflow_id)
        .bind(workflow_state.encode_to_vec())
        .execute(&db.pool)
        .await
        .unwrap();
    sqlx::query(
        "UPDATE kshift.github_source_document SET body_markdown=repeat('x',$2) WHERE object_id=$1",
    )
    .bind(main_issue)
    .bind(300 * 1024_i32)
    .execute(&db.pool)
    .await
    .unwrap();
    for index in 0..100_i64 {
        sqlx::query("INSERT INTO kshift.github_source_comment(id,binding_id,object_id,external_comment_id,author_login,body_markdown,body_sha256,is_truncated,provider_position,fetched_at) VALUES($1,$2,$3,$4,'Bulk author',repeat('y',$5),decode(repeat('33',32),'hex'),false,$6,to_timestamp(1767225600))")
            .bind(fixed(0x6000 + index as u128))
            .bind(binding)
            .bind(main_issue)
            .bind(format!("bulk-comment-{index}"))
            .bind(16 * 1024_i32)
            .bind(index + 10)
            .execute(&db.pool)
            .await
            .unwrap();
    }
    let bounded = grpc
        .get_delivery_pipeline(request())
        .await
        .unwrap()
        .into_inner()
        .snapshot
        .unwrap();
    validate_delivery_pipeline_snapshot(&bounded).unwrap();
    assert!(bounded.facts_sources[0].truncated);
    assert_ne!(bounded.compliance(), PipelineCompliance::Compliant);
    assert!(bounded
        .nodes
        .iter()
        .filter(|node| {
            matches!(
                node.state(),
                PipelineNodeState::Completed
                    | PipelineNodeState::Current
                    | PipelineNodeState::Blocked
            )
        })
        .flat_map(|node| &node.rules)
        .all(|rule| rule.result() != PipelineRuleResult::Pass));
    assert!(serde_json::to_vec(&bounded).unwrap().len() < MAX_UNARY_RESPONSE_BYTES);
    let mcp_bounded: Value = serde_json::from_str(&mcp.handle_line(&line).await.unwrap()).unwrap();
    assert_eq!(mcp_bounded["result"]["isError"], false);
    assert!(serde_json::to_vec(&mcp_bounded).unwrap().len() < MAX_UNARY_RESPONSE_BYTES);

    let mut previous = cross_probe;
    for index in 0..20_u128 {
        let id = Uuid::from_u128(0x2000 + index);
        seed_object(
            &db,
            id,
            binding,
            "issue",
            &format!("depth-{index}"),
            Some("Depth fixture"),
            "open",
            json!({"body":"目标 验收"}),
        )
        .await;
        sqlx::query("INSERT INTO kshift.github_object_relation(id,binding_id,source_object_id,target_external_object_id,target_object_id,relation_kind,authority,created_at) VALUES($1,$2,$3,$4,$5,'parent_of','kshift_local',to_timestamp(1767225600))")
            .bind(fixed(0x7000 + index))
            .bind(binding)
            .bind(previous)
            .bind(format!("depth-{index}"))
            .bind(id)
            .execute(&db.pool)
            .await
            .unwrap();
        previous = id;
    }
    let depth = grpc
        .get_delivery_pipeline(request())
        .await
        .unwrap()
        .into_inner()
        .snapshot
        .unwrap();
    validate_delivery_pipeline_snapshot(&depth).unwrap();
    assert!(depth.graph.as_ref().unwrap().truncated);
    assert!(depth
        .nodes
        .iter()
        .flat_map(|node| &node.rules)
        .filter(|rule| matches!(
            rule.kind(),
            PipelineRuleKind::Graph | PipelineRuleKind::CrossEntity
        ))
        .all(|rule| rule.result() != PipelineRuleResult::Pass));

    for index in 0..250_u128 {
        let id = Uuid::from_u128(0x3000 + index);
        seed_object(
            &db,
            id,
            binding,
            "issue",
            &format!("fanout-{index}"),
            Some("Node limit fixture"),
            "open",
            json!({"body":"目标 验收"}),
        )
        .await;
        sqlx::query("INSERT INTO kshift.github_object_relation(id,binding_id,source_object_id,target_external_object_id,target_object_id,relation_kind,authority,created_at) VALUES($1,$2,$3,$4,$5,'parent_of','kshift_local',to_timestamp(1767225600))")
            .bind(Uuid::new_v4())
            .bind(binding)
            .bind(cross_probe)
            .bind(format!("fanout-{index}"))
            .bind(id)
            .execute(&db.pool)
            .await
            .unwrap();
    }
    let node_limited = grpc
        .get_delivery_pipeline(request())
        .await
        .unwrap()
        .into_inner()
        .snapshot
        .unwrap();
    validate_delivery_pipeline_snapshot(&node_limited).unwrap();
    assert!(node_limited.graph.as_ref().unwrap().truncated);
    assert!(node_limited
        .nodes
        .iter()
        .flat_map(|node| &node.rules)
        .filter(|rule| matches!(
            rule.kind(),
            PipelineRuleKind::Graph | PipelineRuleKind::CrossEntity
        ))
        .all(|rule| rule.result() != PipelineRuleResult::Pass));

    shutdown.cancel();
    tokio::time::timeout(Duration::from_secs(10), task)
        .await
        .unwrap()
        .unwrap()
        .unwrap();
    db.cleanup().await;
}

#[allow(clippy::too_many_arguments)]
async fn seed_object(
    db: &TestDatabase,
    id: Uuid,
    binding: Uuid,
    kind: &str,
    external: &str,
    author: Option<&str>,
    state: &str,
    metadata: Value,
) {
    sqlx::query("INSERT INTO kshift.github_external_object(id,binding_id,kind,external_object_id,source_version,payload_digest,title,workflow_state,author_login,source_url,last_synced_at,freshness,metadata,is_truncated,visibility,created_at,updated_at) VALUES($1,$2,$3,$4,'v1',decode(repeat('00',32),'hex'),$4,$5,$6,$7,to_timestamp(1767225600),'fresh',$8,false,'visible',to_timestamp(1767225600),to_timestamp(1767225600))")
        .bind(id).bind(binding).bind(kind).bind(external).bind(state).bind(author).bind(format!("https://github.com/wyz541/Kshift/{kind}/{external}")).bind(metadata).execute(&db.pool).await.unwrap();
}

async fn object_number(db: &TestDatabase, id: Uuid) -> String {
    sqlx::query_scalar("SELECT external_object_id FROM kshift.github_external_object WHERE id=$1")
        .bind(id)
        .fetch_one(&db.pool)
        .await
        .unwrap()
}

async fn pipeline_client(
    address: &str,
    root: &Path,
    token: &str,
) -> v1::delivery_pipeline_service_client::DeliveryPipelineServiceClient<tonic::transport::Channel>
{
    let tls = ClientTlsConfig::new()
        .domain_name("localhost")
        .ca_certificate(Certificate::from_pem(
            std::fs::read(root.join("ca.pem")).unwrap(),
        ));
    let channel = Endpoint::from_shared(format!("https://{address}"))
        .unwrap()
        .tls_config(tls)
        .unwrap()
        .connect()
        .await
        .unwrap();
    let client = v1::delivery_pipeline_service_client::DeliveryPipelineServiceClient::new(channel);
    let _ = token;
    client
}

async fn tls_client(address: &str, root: &Path) -> KshiftClient {
    let ca = std::fs::read(root.join("ca.pem")).unwrap();
    KshiftClient::new(
        ClientConfig::new(
            format!("https://{address}"),
            ca,
            Some("localhost".into()),
            Duration::from_secs(5),
            MAX_RESPONSE_BYTES,
        )
        .unwrap(),
    )
    .unwrap()
}

async fn wait_ready(address: &str, root: &Path) {
    let tls = ClientTlsConfig::new()
        .domain_name("localhost")
        .ca_certificate(Certificate::from_pem(
            std::fs::read(root.join("ca.pem")).unwrap(),
        ));
    for _ in 0..50 {
        if let Ok(channel) = Endpoint::from_shared(format!("https://{address}"))
            .unwrap()
            .tls_config(tls.clone())
            .unwrap()
            .connect()
            .await
        {
            drop(channel);
            return;
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    panic!("TLS server did not become ready");
}

fn call_ffi(endpoint: &str, ca: &[u8], token: &str, request: &[u8]) -> (i32, Option<Value>) {
    use kshift_ffi::{KshiftBuffer, KshiftSlice};
    #[repr(C)]
    struct CConfig {
        endpoint: KshiftSlice,
        ca: KshiftSlice,
        domain: KshiftSlice,
        deadline: u64,
        max: usize,
    }
    fn slice(bytes: &[u8]) -> KshiftSlice {
        KshiftSlice {
            data: bytes.as_ptr(),
            len: bytes.len(),
        }
    }
    let config = CConfig {
        endpoint: slice(endpoint.as_bytes()),
        ca: slice(ca),
        domain: slice(b"localhost"),
        deadline: 5000,
        max: MAX_RESPONSE_BYTES,
    };
    let mut handle: *mut std::ffi::c_void = ptr::null_mut();
    assert_eq!(
        kshift_ffi::kshift_client_create(ptr::from_ref(&config).cast(), &mut handle) as i32,
        0
    );
    assert_eq!(
        kshift_ffi::kshift_client_update_token(handle, slice(token.as_bytes())) as i32,
        0
    );
    let mut output = KshiftBuffer::EMPTY;
    let status = unsafe {
        kshift_ffi::kshift_client_get_delivery_pipeline(
            handle,
            slice(request),
            5000,
            ptr::null_mut(),
            &mut output,
        )
    } as i32;
    let value = if status == 0 {
        Some(
            serde_json::from_slice(unsafe { std::slice::from_raw_parts(output.data, output.len) })
                .unwrap(),
        )
    } else {
        let mut error = KshiftBuffer::EMPTY;
        assert_eq!(
            unsafe { kshift_ffi::kshift_last_error_json(&mut error) } as i32,
            0
        );
        let value = Some(
            serde_json::from_slice(unsafe { std::slice::from_raw_parts(error.data, error.len) })
                .unwrap(),
        );
        assert_eq!(
            unsafe { kshift_ffi::kshift_buffer_free(&mut error) } as i32,
            0
        );
        value
    };
    if status == 0 {
        assert_eq!(
            unsafe { kshift_ffi::kshift_buffer_free(&mut output) } as i32,
            0
        );
    }
    assert_eq!(kshift_ffi::kshift_client_destroy(handle) as i32, 0);
    (status, value)
}
