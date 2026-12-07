use std::{
    sync::{atomic::Ordering, Arc},
    time::Duration,
};

use chrono::Duration as ChronoDuration;
use contract::v1::{workflow_service_server::WorkflowService, *};
use kshift_server::{
    auth::AutomationAuthenticator,
    github::{
        model::{GitHubFetchError, GitHubRemoteConfig},
        secret::{SecretResolver, SecretValue},
        sync_worker::InstallationTokenSource,
        write_repository,
        write_worker::GitHubWriteWorker,
    },
    workflow::WorkflowAutomationApi,
};
use tokio_util::sync::CancellationToken;
use tonic::Code;
use uuid::Uuid;

use super::{
    confirmed_by, request, FixtureTokenSource, GitHubIntegrationConfig, Harness, TestDatabase,
    OWNER,
};

const TOKEN: &str = "workflow-automation-token";
const FRESHNESS: Duration = Duration::from_secs(600);
const SOURCE_VERSION: &str = "source-v1";
type AuditRow = (
    String,
    String,
    Option<Uuid>,
    Option<Uuid>,
    Option<Uuid>,
    Option<Uuid>,
);
type MalformedAuditRow = (
    Uuid,
    Option<Uuid>,
    Option<Uuid>,
    Option<Uuid>,
    Option<Vec<u8>>,
    String,
);

struct AutomationHarness {
    automation: WorkflowAutomationApi,
    principal: Uuid,
    policy: Uuid,
    identity: Uuid,
    command: WorkflowAutomationCommand,
}

impl AutomationHarness {
    async fn new(db: &TestDatabase, h: &Harness, mode: &str, max_pending: i32) -> Self {
        Self::new_with_installation_ref(db, h, mode, max_pending, None).await
    }

    async fn new_with_installation_ref(
        db: &TestDatabase,
        h: &Harness,
        mode: &str,
        max_pending: i32,
        app_installation_ref: Option<String>,
    ) -> Self {
        let principal = Uuid::new_v4();
        let identity = Uuid::new_v4();
        let policy = Uuid::new_v4();
        let service_actor = Uuid::new_v4();
        let project = h.selector.project_id.parse::<Uuid>().unwrap();
        db.seed_user(service_actor, "Workflow automation service", false)
            .await;
        sqlx::query("INSERT INTO kshift.audit_log(id,project_id,actor_id,client_id,command_id,command_name,entity_type,entity_id,occurred_at) VALUES($1,$2,$3,$4,$5,'import_github_repository','github_binding',$6,now())")
            .bind(Uuid::new_v4()).bind(project).bind(h.owner).bind(Uuid::new_v4()).bind(Uuid::new_v4()).bind(h.binding).execute(&db.pool).await.unwrap();
        sqlx::query("INSERT INTO kshift.workflow_automation_principal(id,project_id,service_actor_id,workflow_role,credential_ref,credential_version,active) VALUES($1,$2,$3,2,'test',1,true)")
            .bind(principal).bind(project).bind(service_actor).execute(&db.pool).await.unwrap();
        let installation_id: i64 = sqlx::query_scalar(
            "SELECT installation_id FROM kshift.github_connection WHERE id=(SELECT connection_id FROM kshift.github_project_binding WHERE id=$1)",
        )
        .bind(h.binding)
        .fetch_one(&db.pool)
        .await
        .unwrap();
        let app_installation_ref =
            app_installation_ref.unwrap_or_else(|| format!("installation:{installation_id}"));
        sqlx::query("INSERT INTO kshift.workflow_automation_github_identity(id,project_id,principal_id,github_identity,app_installation_ref) VALUES($1,$2,$3,'kshift-automation-bot',$4)")
            .bind(identity).bind(project).bind(principal).bind(app_installation_ref).execute(&db.pool).await.unwrap();
        sqlx::query("INSERT INTO kshift.workflow_automation_binding_grant(principal_id,binding_id,project_id) VALUES($1,$2,$3)")
            .bind(principal).bind(h.binding).bind(project).execute(&db.pool).await.unwrap();
        let pin = contract::workflow::delivery_template_pin();
        sqlx::query("INSERT INTO kshift.workflow_automation_policy(id,project_id,principal_id,binding_id,github_identity_id,template_key,template_version,template_sha256,mode,max_executions,max_pending_intents,max_per_minute,max_intent_ttl_seconds,acceptance_ref) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,10,$10,10,300,'test')")
            .bind(policy).bind(project).bind(principal).bind(h.binding).bind(identity)
            .bind(&pin.key).bind(pin.version as i32).bind(&pin.content_sha256).bind(mode).bind(max_pending).execute(&db.pool).await.unwrap();
        let auth = AutomationAuthenticator::from_entries([(TOKEN.to_owned(), principal)]).unwrap();
        let automation = WorkflowAutomationApi::new(db.pool.clone(), auth, FRESHNESS).with_tls();
        let command = WorkflowAutomationCommand {
            project_id: h.selector.project_id.clone(),
            workflow_id: h.selector.workflow_id.clone(),
            binding_id: h.binding.to_string(),
            intent_id: Uuid::new_v4().to_string(),
            client_id: Uuid::new_v4().to_string(),
            command_id: Uuid::new_v4().to_string(),
            expected_revision: h.state.revision,
            source: h.state.active_attempts.last().and_then(|node| node.attempt),
            action: WorkflowAction::Start.into(),
            expected_source_version: SOURCE_VERSION.into(),
            expected_policy_id: policy.to_string(),
            expected_policy_epoch: 1,
            intent_ttl_seconds: 120,
        };
        Self {
            automation,
            principal,
            policy,
            identity,
            command,
        }
    }
}

struct FailingTokenSource;

#[async_trait::async_trait]
impl InstallationTokenSource for FailingTokenSource {
    async fn installation_token(
        &self,
        _config: &GitHubRemoteConfig,
        _secrets: Arc<dyn SecretResolver>,
    ) -> Result<SecretValue, GitHubFetchError> {
        Err(GitHubFetchError {
            class: domain::integration::GitHubSyncErrorClass::Unauthorized,
            status: None,
            retry_after_seconds: None,
            rate_limit_reset_at: None,
            rate_limit_remaining: None,
            request_id: None,
            message: "fixture installation credential revoked".into(),
        })
    }
}

struct TransientTokenSource;

#[async_trait::async_trait]
impl InstallationTokenSource for TransientTokenSource {
    async fn installation_token(
        &self,
        _config: &GitHubRemoteConfig,
        _secrets: Arc<dyn SecretResolver>,
    ) -> Result<SecretValue, GitHubFetchError> {
        Err(GitHubFetchError {
            class: domain::integration::GitHubSyncErrorClass::Transient,
            status: Some(503),
            retry_after_seconds: Some(1),
            rate_limit_reset_at: None,
            rate_limit_remaining: None,
            request_id: None,
            message: "fixture installation token exchange temporarily unavailable".into(),
        })
    }
}

#[tokio::test]
async fn enforce_prepare_execute_and_bot_attribution_are_atomic() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let automation = AutomationHarness::new(&db, &h, "enforce", 4).await;
    let prepared = automation
        .automation
        .prepare(
            automation.principal,
            PrepareAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
            },
        )
        .await
        .unwrap();
    assert!(prepared.intent.is_some());
    let impact = prepared.impact_sha256.clone();
    let executed = automation
        .automation
        .execute(
            automation.principal,
            ExecuteAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
                impact_sha256: impact.clone(),
            },
        )
        .await
        .unwrap();
    assert!(executed.receipt.is_some());
    let replay = automation
        .automation
        .execute(
            automation.principal,
            ExecuteAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
                impact_sha256: impact,
            },
        )
        .await
        .unwrap();
    assert_eq!(replay.receipt, executed.receipt);
    let counts: (i64, i64, i64, i64) = sqlx::query_as("SELECT (SELECT count(*) FROM kshift.workflow_automation_intent), (SELECT count(*) FROM kshift.workflow_event WHERE authorization_basis=2 AND actor_id IS NULL), (SELECT count(*) FROM kshift.workflow_writeback WHERE github_bot_identity_id IS NOT NULL), (SELECT count(*) FROM kshift.workflow_automation_receipt)")
        .fetch_one(&db.pool).await.unwrap();
    assert_eq!(counts, (1, 1, 1, 1));
    let bot: Option<String> = sqlx::query_scalar(
        "SELECT github_bot_identity FROM kshift.workflow_event WHERE authorization_basis=2",
    )
    .fetch_optional(&db.pool)
    .await
    .unwrap();
    assert_eq!(bot.as_deref(), Some("kshift-automation-bot"));
    let history = h
        .api
        .get_workflow(request(
            GetWorkflowRequest {
                selector: Some(h.selector.clone()),
                include_recent_history: true,
                ..Default::default()
            },
            OWNER,
        ))
        .await
        .unwrap()
        .into_inner()
        .recent_history;
    assert_eq!(history.len(), 1);
    assert_eq!(
        history[0].authorization_basis,
        WorkflowAuthorizationBasis::AutomationPolicy as i32
    );
    let audits: Vec<AuditRow> =
        sqlx::query_as("SELECT operation,outcome,intent_id,event_id,receipt_id,outbox_event_id FROM kshift.workflow_automation_audit WHERE operation IN ('prepare','execute') ORDER BY occurred_at")
            .fetch_all(&db.pool)
            .await
            .unwrap();
    assert_eq!(audits.len(), 3);
    assert_eq!(audits[0].0, "prepare");
    assert_eq!(audits[0].1, "prepared");
    assert_eq!(
        audits[0].2,
        Some(Uuid::parse_str(&automation.command.intent_id).unwrap())
    );
    assert_eq!(audits[1].0, "execute");
    assert_eq!(audits[1].1, "committed");
    assert!(audits[1].3.is_some());
    assert!(audits[1].4.is_some());
    assert!(audits[1].5.is_some());
    assert_eq!(audits[2].0, "execute");
    assert_eq!(audits[2].1, "receipt_replay");
    assert!(
        !kshift_server::workflow::writeback::dispatch_once(&db.pool, &h.app, FRESHNESS)
            .await
            .unwrap()
    );
    db.cleanup().await;
}

#[tokio::test]
async fn observe_suspend_revoke_and_wrong_principal_fail_closed() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let mut automation = AutomationHarness::new(&db, &h, "observe", 4).await;
    let observed = automation
        .automation
        .prepare(
            automation.principal,
            PrepareAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
            },
        )
        .await
        .unwrap();
    assert!(observed.intent.is_none());
    assert_eq!(
        sqlx::query_scalar::<_, i64>("SELECT count(*) FROM kshift.workflow_automation_intent")
            .fetch_one(&db.pool)
            .await
            .unwrap(),
        0
    );
    sqlx::query("UPDATE kshift.workflow_automation_policy SET mode='suspended' WHERE id=$1")
        .bind(automation.policy)
        .execute(&db.pool)
        .await
        .unwrap();
    automation.command.expected_policy_epoch = 2;
    assert_eq!(
        automation
            .automation
            .prepare(
                automation.principal,
                PrepareAutomatedWorkflowTransitionRequest {
                    command: Some(automation.command.clone())
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .code(),
        Code::FailedPrecondition
    );
    sqlx::query("UPDATE kshift.workflow_automation_policy SET mode='enforce' WHERE id=$1")
        .bind(automation.policy)
        .execute(&db.pool)
        .await
        .unwrap();
    automation.command.expected_policy_epoch = 3;
    let mut mismatch = automation.command.clone();
    mismatch.binding_id = Uuid::new_v4().to_string();
    assert_eq!(
        automation
            .automation
            .execute(
                automation.principal,
                ExecuteAutomatedWorkflowTransitionRequest {
                    command: Some(mismatch.clone()),
                    impact_sha256: vec![0; 32]
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .message(),
        "automation_binding_mismatch"
    );
    assert_eq!(
        automation
            .automation
            .recover(
                automation.principal,
                RecoverAutomatedWorkflowTransitionRequest {
                    command: Some(mismatch)
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .message(),
        "automation_binding_mismatch"
    );
    let other = Uuid::new_v4();
    assert_eq!(
        automation
            .automation
            .prepare(
                other,
                PrepareAutomatedWorkflowTransitionRequest {
                    command: Some(automation.command.clone())
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .code(),
        Code::PermissionDenied
    );
    sqlx::query(
        "UPDATE kshift.workflow_automation_principal SET active=false,revoked_at=now() WHERE id=$1",
    )
    .bind(automation.principal)
    .execute(&db.pool)
    .await
    .unwrap();
    let history: Vec<(i64, String)> = sqlx::query_as("SELECT epoch,mode FROM kshift.workflow_automation_policy_history WHERE policy_id=$1 ORDER BY epoch").bind(automation.policy).fetch_all(&db.pool).await.unwrap();
    assert_eq!(
        history,
        vec![
            (1, "observe".into()),
            (2, "suspended".into()),
            (3, "enforce".into())
        ]
    );
    db.cleanup().await;
}

#[tokio::test]
async fn recover_observation_is_stable_and_then_terminal() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let automation = AutomationHarness::new(&db, &h, "enforce", 4).await;
    let one = automation
        .automation
        .recover(
            automation.principal,
            RecoverAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
            },
        )
        .await
        .unwrap();
    let two = automation
        .automation
        .recover(
            automation.principal,
            RecoverAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
            },
        )
        .await
        .unwrap();
    assert_eq!(one, two);
    assert_eq!(
        one.recovery_state,
        WorkflowAutomationRecoveryState::Pending as i32
    );
    sqlx::query("UPDATE kshift.workflow_automation_recovery_observation SET first_seen_at=clock_timestamp()-interval '1 hour',expires_at=clock_timestamp()-interval '1 minute' WHERE principal_id=$1").bind(automation.principal).execute(&db.pool).await.unwrap();
    let closed = automation
        .automation
        .recover(
            automation.principal,
            RecoverAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
            },
        )
        .await
        .unwrap();
    let closed_again = automation
        .automation
        .recover(
            automation.principal,
            RecoverAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
            },
        )
        .await
        .unwrap();
    assert_eq!(
        closed.recovery_state,
        WorkflowAutomationRecoveryState::NotCommittedExpired as i32
    );
    assert_eq!(closed.closed_uncommitted, closed_again.closed_uncommitted);
    assert_eq!(
        automation
            .automation
            .prepare(
                automation.principal,
                PrepareAutomatedWorkflowTransitionRequest {
                    command: Some(automation.command.clone())
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .code(),
        Code::FailedPrecondition
    );
    assert_eq!(
        automation
            .automation
            .execute(
                automation.principal,
                ExecuteAutomatedWorkflowTransitionRequest {
                    command: Some(automation.command),
                    impact_sha256: vec![0; 32]
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .code(),
        Code::FailedPrecondition
    );
    db.cleanup().await;
}

#[tokio::test]
async fn revoked_bot_identity_and_binding_grant_fail_closed() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let automation = AutomationHarness::new(&db, &h, "enforce", 4).await;
    sqlx::query("UPDATE kshift.workflow_automation_binding_grant SET revoked_at=now() WHERE principal_id=$1").bind(automation.principal).execute(&db.pool).await.unwrap();
    assert_eq!(
        automation
            .automation
            .prepare(
                automation.principal,
                PrepareAutomatedWorkflowTransitionRequest {
                    command: Some(automation.command)
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .code(),
        Code::FailedPrecondition
    );
    db.cleanup().await;
}

#[tokio::test]
async fn limits_stale_source_revision_and_invalid_edge_fail_closed() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let automation = AutomationHarness::new(&db, &h, "enforce", 1).await;
    let mut wrong_revision = automation.command.clone();
    wrong_revision.expected_revision = 1;
    assert_eq!(
        automation
            .automation
            .prepare(
                automation.principal,
                PrepareAutomatedWorkflowTransitionRequest {
                    command: Some(wrong_revision)
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .code(),
        Code::InvalidArgument
    );
    let mut wrong_edge = automation.command.clone();
    wrong_edge.action = WorkflowAction::Complete.into();
    assert_eq!(
        automation
            .automation
            .prepare(
                automation.principal,
                PrepareAutomatedWorkflowTransitionRequest {
                    command: Some(wrong_edge)
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .code(),
        Code::InvalidArgument
    );
    let first = automation
        .automation
        .prepare(
            automation.principal,
            PrepareAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
            },
        )
        .await
        .unwrap();
    assert!(first.intent.is_some());
    let mut second = automation.command.clone();
    second.intent_id = Uuid::new_v4().to_string();
    second.client_id = Uuid::new_v4().to_string();
    second.command_id = Uuid::new_v4().to_string();
    assert_eq!(
        automation
            .automation
            .prepare(
                automation.principal,
                PrepareAutomatedWorkflowTransitionRequest {
                    command: Some(second)
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .code(),
        Code::ResourceExhausted
    );
    db.cleanup().await;
}

#[tokio::test]
async fn stale_discussion_fails_before_intent_creation() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let automation = AutomationHarness::new(&db, &h, "enforce", 4).await;
    sqlx::query("UPDATE kshift.github_external_object SET freshness='stale' WHERE binding_id=$1")
        .bind(h.binding)
        .execute(&db.pool)
        .await
        .unwrap();
    assert_eq!(
        automation
            .automation
            .prepare(
                automation.principal,
                PrepareAutomatedWorkflowTransitionRequest {
                    command: Some(automation.command)
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .code(),
        Code::FailedPrecondition
    );
    assert_eq!(
        sqlx::query_scalar::<_, i64>("SELECT count(*) FROM kshift.workflow_automation_intent")
            .fetch_one(&db.pool)
            .await
            .unwrap(),
        0
    );
    db.cleanup().await;
}

#[tokio::test]
async fn sync_state_lock_serializes_before_automation_state() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let automation = AutomationHarness::new(&db, &h, "enforce", 4).await;
    let mut tx = db.pool.begin().await.unwrap();
    sqlx::query("SELECT binding_id FROM kshift.github_sync_state WHERE binding_id=$1 FOR UPDATE")
        .bind(h.binding)
        .execute(&mut *tx)
        .await
        .unwrap();
    let api = automation.automation.clone();
    let principal = automation.principal;
    let command = automation.command.clone();
    let task = tokio::spawn(async move {
        api.prepare(
            principal,
            PrepareAutomatedWorkflowTransitionRequest {
                command: Some(command),
            },
        )
        .await
    });
    let deadline = tokio::time::Instant::now() + Duration::from_secs(5);
    loop {
        let waiting: bool = sqlx::query_scalar(
            "SELECT EXISTS(SELECT 1 FROM pg_stat_activity WHERE datname=current_database() AND wait_event_type='Lock' AND query ILIKE '%github_sync_state%')",
        )
        .fetch_one(&db.pool)
        .await
        .unwrap();
        if waiting {
            break;
        }
        assert!(
            tokio::time::Instant::now() < deadline,
            "Prepare should be observed waiting on the sync-state lock"
        );
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
    assert!(!task.is_finished());
    tx.commit().await.unwrap();
    let response = task.await.unwrap().unwrap();
    assert!(response.intent.is_some());
    db.cleanup().await;
}

#[tokio::test]
async fn automation_policy_lock_blocks_sync_state_in_reverse_direction() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let project = Uuid::parse_str(&h.selector.project_id).unwrap();

    // Hold the automation policy prefix and its sync-state row lock first, then
    // prove the sync projection barrier waits. The existing test above covers the
    // opposite interleaving where sync-state is held first.
    let mut automation_tx = db.pool.begin().await.unwrap();
    sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended('workflow-automation-policy:' || $1::uuid::text, 0))")
        .bind(project)
        .execute(&mut *automation_tx)
        .await
        .unwrap();
    sqlx::query("SELECT binding_id FROM kshift.github_sync_state WHERE binding_id=$1 FOR UPDATE")
        .bind(h.binding)
        .execute(&mut *automation_tx)
        .await
        .unwrap();
    let pool = db.pool.clone();
    let binding = h.binding;
    let sync_task = tokio::spawn(async move {
        let mut tx = pool.begin().await.unwrap();
        sqlx::query("SET LOCAL application_name = 'kshift-reverse-lock-test'")
            .execute(&mut *tx)
            .await
            .unwrap();
        sqlx::query(
            "SELECT binding_id FROM kshift.github_sync_state WHERE binding_id=$1 FOR UPDATE",
        )
        .bind(binding)
        .execute(&mut *tx)
        .await
        .unwrap();
        tx.commit().await.unwrap();
    });
    let deadline = tokio::time::Instant::now() + Duration::from_secs(5);
    loop {
        let waiting: bool = sqlx::query_scalar(
            "SELECT EXISTS(SELECT 1 FROM pg_stat_activity WHERE application_name='kshift-reverse-lock-test' AND wait_event_type='Lock')",
        )
        .fetch_one(&db.pool)
        .await
        .unwrap();
        if waiting {
            break;
        }
        assert!(
            tokio::time::Instant::now() < deadline,
            "sync projection should be observed waiting behind the automation lock prefix"
        );
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
    assert!(!sync_task.is_finished());
    automation_tx.commit().await.unwrap();
    sync_task.await.unwrap();
    db.cleanup().await;
}

#[tokio::test]
async fn revoked_bot_identity_fails_closed() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let automation = AutomationHarness::new(&db, &h, "enforce", 4).await;
    sqlx::query("UPDATE kshift.workflow_automation_github_identity SET active=false,revoked_at=now() WHERE id=$1").bind(automation.identity).execute(&db.pool).await.unwrap();
    assert_eq!(
        automation
            .automation
            .prepare(
                automation.principal,
                PrepareAutomatedWorkflowTransitionRequest {
                    command: Some(automation.command)
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .code(),
        Code::FailedPrecondition
    );
    db.cleanup().await;
}

#[tokio::test]
async fn legacy_execute_and_s3_cannot_bypass_any_automation_policy_row() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let mut h = Harness::new(&db).await;
    let automation = AutomationHarness::new(&db, &h, "observe", 4).await;
    h.api = h.api.clone().with_s3_tls();

    for mode in ["observe", "enforce", "suspended"] {
        sqlx::query("UPDATE kshift.workflow_automation_policy SET mode=$2 WHERE id=$1")
            .bind(automation.policy)
            .bind(mode)
            .execute(&db.pool)
            .await
            .unwrap();
        let start = h.command(WorkflowAction::Start);
        let legacy = h
            .api
            .execute_workflow_transition(request(start.clone(), OWNER))
            .await
            .unwrap_err();
        assert_eq!(legacy.message(), "automation_policy_requires_workload");

        let preview = PreviewS3WorkflowTransitionRequest {
            selector: start.selector.clone(),
            transition: start.transition.clone(),
            session: Some(WorkflowS3Session {
                credential_id: Uuid::new_v4().to_string(),
                session_id: Uuid::new_v4().to_string(),
            }),
        };
        let commit = CommitS3WorkflowTransitionRequest {
            preview: Some(preview),
            challenge_id: Uuid::new_v4().to_string(),
            signature_der: vec![0; 8],
            recover_only: false,
            confirmation_ticket: Vec::new(),
            impact_sha256: vec![0; 32],
        };
        let s3 = h
            .api
            .commit_s3_workflow_transition(request(commit, OWNER))
            .await
            .unwrap_err();
        assert_eq!(s3.message(), "automation_policy_requires_workload");
    }
    db.cleanup().await;
}

#[tokio::test]
async fn exact_replay_rejects_changed_command_and_impact() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let automation = AutomationHarness::new(&db, &h, "enforce", 4).await;
    let prepared = automation
        .automation
        .prepare(
            automation.principal,
            PrepareAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
            },
        )
        .await
        .unwrap();
    let mut changed = automation.command.clone();
    changed.intent_id = Uuid::new_v4().to_string();
    assert_eq!(
        automation
            .automation
            .prepare(
                automation.principal,
                PrepareAutomatedWorkflowTransitionRequest {
                    command: Some(changed)
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .message(),
        "automation_command_collision"
    );
    let impact = prepared.impact_sha256.clone();
    automation
        .automation
        .execute(
            automation.principal,
            ExecuteAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
                impact_sha256: impact,
            },
        )
        .await
        .unwrap();
    assert_eq!(
        automation
            .automation
            .execute(
                automation.principal,
                ExecuteAutomatedWorkflowTransitionRequest {
                    command: Some(automation.command.clone()),
                    impact_sha256: vec![9; 32]
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .message(),
        "automation_command_collision"
    );
    let mut changed = automation.command.clone();
    changed.intent_id = Uuid::new_v4().to_string();
    assert_eq!(
        automation
            .automation
            .execute(
                automation.principal,
                ExecuteAutomatedWorkflowTransitionRequest {
                    command: Some(changed),
                    impact_sha256: vec![0; 32]
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .message(),
        "automation_command_collision"
    );
    db.cleanup().await;
}

#[tokio::test]
async fn prepare_intent_replay_survives_revision_and_source_change() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let automation = AutomationHarness::new(&db, &h, "enforce", 4).await;
    let first = automation
        .automation
        .prepare(
            automation.principal,
            PrepareAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
            },
        )
        .await
        .unwrap();
    let first_impact = first.impact_sha256.clone();
    let first_intent = first.intent.clone().unwrap();
    automation
        .automation
        .execute(
            automation.principal,
            ExecuteAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
                impact_sha256: first_impact.clone(),
            },
        )
        .await
        .unwrap();
    sqlx::query(
        "UPDATE kshift.github_external_object SET source_version='source-v2' WHERE binding_id=$1",
    )
    .bind(h.binding)
    .execute(&db.pool)
    .await
    .unwrap();
    let replay = automation
        .automation
        .prepare(
            automation.principal,
            PrepareAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
            },
        )
        .await
        .unwrap();
    assert_eq!(replay.impact_sha256, first_impact);
    let replay_intent = replay.intent.unwrap();
    assert_eq!(replay_intent.intent_id, first_intent.intent_id);
    assert_eq!(
        replay_intent.prepared_at_unix_seconds,
        first_intent.prepared_at_unix_seconds
    );
    assert_eq!(
        replay_intent.expires_at_unix_seconds,
        first_intent.expires_at_unix_seconds
    );
    assert_eq!(replay_intent.command_sha256, first_intent.command_sha256);
    let mut changed = automation.command.clone();
    changed.intent_id = Uuid::new_v4().to_string();
    assert_eq!(
        automation
            .automation
            .prepare(
                automation.principal,
                PrepareAutomatedWorkflowTransitionRequest {
                    command: Some(changed)
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .message(),
        "automation_command_collision"
    );
    db.cleanup().await;
}

#[tokio::test]
async fn recovery_uses_intent_ttl_and_rejects_changed_observation_or_tombstone() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let automation = AutomationHarness::new(&db, &h, "enforce", 4).await;
    automation
        .automation
        .prepare(
            automation.principal,
            PrepareAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
            },
        )
        .await
        .unwrap();
    let intent_times: (chrono::DateTime<chrono::Utc>, chrono::DateTime<chrono::Utc>) =
        sqlx::query_as("SELECT prepared_at,expires_at FROM kshift.workflow_automation_intent WHERE intent_id=$1")
            .bind(Uuid::parse_str(&automation.command.intent_id).unwrap())
            .fetch_one(&db.pool)
            .await
            .unwrap();
    let pending = automation
        .automation
        .recover(
            automation.principal,
            RecoverAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
            },
        )
        .await
        .unwrap();
    assert_eq!(
        pending.recovery_state,
        WorkflowAutomationRecoveryState::Pending as i32
    );
    let observation = pending.observation.unwrap();
    assert_eq!(
        observation.first_seen_at_unix_seconds,
        intent_times.0.timestamp()
    );
    assert_eq!(
        observation.expires_at_unix_seconds,
        intent_times.1.timestamp()
    );
    let mut changed = automation.command.clone();
    changed.intent_id = Uuid::new_v4().to_string();
    assert_eq!(
        automation
            .automation
            .recover(
                automation.principal,
                RecoverAutomatedWorkflowTransitionRequest {
                    command: Some(changed)
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .message(),
        "automation_command_collision"
    );
    sqlx::query("UPDATE kshift.workflow_automation_intent SET prepared_at=clock_timestamp()-interval '1 hour',expires_at=clock_timestamp()-interval '1 minute' WHERE intent_id=$1")
        .bind(Uuid::parse_str(&automation.command.intent_id).unwrap())
        .execute(&db.pool)
        .await
        .unwrap();
    let closed = automation
        .automation
        .recover(
            automation.principal,
            RecoverAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
            },
        )
        .await
        .unwrap();
    assert_eq!(
        closed.recovery_state,
        WorkflowAutomationRecoveryState::NotCommittedExpired as i32
    );
    let mut changed = automation.command.clone();
    changed.intent_id = Uuid::new_v4().to_string();
    assert_eq!(
        automation
            .automation
            .recover(
                automation.principal,
                RecoverAutomatedWorkflowTransitionRequest {
                    command: Some(changed)
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .message(),
        "automation_command_collision"
    );
    assert_eq!(
        automation
            .automation
            .prepare(
                automation.principal,
                PrepareAutomatedWorkflowTransitionRequest {
                    command: Some(automation.command.clone())
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .message(),
        "automation_command_closed_uncommitted"
    );
    assert_eq!(
        automation
            .automation
            .execute(
                automation.principal,
                ExecuteAutomatedWorkflowTransitionRequest {
                    command: Some(automation.command),
                    impact_sha256: vec![0; 32]
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .message(),
        "automation_command_closed_uncommitted"
    );
    db.cleanup().await;
}

#[tokio::test]
async fn prepare_and_execute_collide_before_pending_or_closed_observation() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let automation = AutomationHarness::new(&db, &h, "enforce", 4).await;
    automation
        .automation
        .recover(
            automation.principal,
            RecoverAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
            },
        )
        .await
        .unwrap();
    let mut changed = automation.command.clone();
    changed.intent_id = Uuid::new_v4().to_string();
    assert_eq!(
        automation
            .automation
            .prepare(
                automation.principal,
                PrepareAutomatedWorkflowTransitionRequest {
                    command: Some(changed.clone())
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .message(),
        "automation_command_collision"
    );
    assert_eq!(
        automation
            .automation
            .execute(
                automation.principal,
                ExecuteAutomatedWorkflowTransitionRequest {
                    command: Some(changed.clone()),
                    impact_sha256: vec![0; 32]
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .message(),
        "automation_command_collision"
    );
    sqlx::query("UPDATE kshift.workflow_automation_recovery_observation SET first_seen_at=clock_timestamp()-interval '1 hour',expires_at=clock_timestamp()-interval '1 minute' WHERE principal_id=$1")
        .bind(automation.principal)
        .execute(&db.pool)
        .await
        .unwrap();
    automation
        .automation
        .recover(
            automation.principal,
            RecoverAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
            },
        )
        .await
        .unwrap();
    assert_eq!(
        automation
            .automation
            .prepare(
                automation.principal,
                PrepareAutomatedWorkflowTransitionRequest {
                    command: Some(changed.clone())
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .message(),
        "automation_command_collision"
    );
    assert_eq!(
        automation
            .automation
            .execute(
                automation.principal,
                ExecuteAutomatedWorkflowTransitionRequest {
                    command: Some(changed),
                    impact_sha256: vec![0; 32]
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .message(),
        "automation_command_collision"
    );
    db.cleanup().await;
}

#[tokio::test]
async fn concurrent_recover_returns_one_observation() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let automation = AutomationHarness::new(&db, &h, "enforce", 4).await;
    let api1 = automation.automation.clone();
    let api2 = automation.automation.clone();
    let principal = automation.principal;
    let command1 = automation.command.clone();
    let command2 = automation.command.clone();
    let (one, two) = tokio::join!(
        api1.recover(
            principal,
            RecoverAutomatedWorkflowTransitionRequest {
                command: Some(command1)
            }
        ),
        api2.recover(
            principal,
            RecoverAutomatedWorkflowTransitionRequest {
                command: Some(command2)
            }
        ),
    );
    assert_eq!(one.unwrap(), two.unwrap());
    assert_eq!(
        sqlx::query_scalar::<_, i64>(
            "SELECT count(*) FROM kshift.workflow_automation_recovery_observation"
        )
        .fetch_one(&db.pool)
        .await
        .unwrap(),
        1
    );
    db.cleanup().await;
}

#[tokio::test]
async fn binding_mismatch_and_audit_projection_fail_closed() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let automation = AutomationHarness::new(&db, &h, "enforce", 4).await;
    let mut mismatch = automation.command.clone();
    mismatch.binding_id = Uuid::new_v4().to_string();
    assert_eq!(
        automation
            .automation
            .prepare(
                automation.principal,
                PrepareAutomatedWorkflowTransitionRequest {
                    command: Some(mismatch)
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .message(),
        "automation_binding_mismatch"
    );
    let other = Uuid::new_v4();
    assert_eq!(
        automation
            .automation
            .prepare(
                other,
                PrepareAutomatedWorkflowTransitionRequest {
                    command: Some(automation.command.clone())
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .code(),
        Code::PermissionDenied
    );
    let audit: (String, String, Option<Uuid>, Option<Vec<u8>>) = sqlx::query_as(
        "SELECT operation,outcome,intent_id,impact_sha256 FROM kshift.workflow_automation_audit ORDER BY occurred_at DESC LIMIT 1",
    )
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(audit.0, "prepare");
    assert_eq!(audit.1, "rejected");
    assert_eq!(
        audit.2,
        Some(Uuid::parse_str(&automation.command.intent_id).unwrap())
    );
    assert!(audit.3.is_none());
    assert!(sqlx::query(
        "UPDATE kshift.workflow_automation_audit SET outcome='rewritten' WHERE operation='prepare'"
    )
    .execute(&db.pool)
    .await
    .is_err());
    let mut malformed = automation.command.clone();
    malformed.client_id = "not-a-uuid".into();
    assert_eq!(
        automation
            .automation
            .prepare(
                automation.principal,
                PrepareAutomatedWorkflowTransitionRequest {
                    command: Some(malformed)
                }
            )
            .await
            .unwrap_err()
            .to_status()
            .code(),
        Code::InvalidArgument
    );
    let malformed_audit: MalformedAuditRow = sqlx::query_as(
        "SELECT principal_id,project_id,workflow_id,client_id,command_sha256,error_code FROM kshift.workflow_automation_audit WHERE operation='prepare' AND outcome='rejected' ORDER BY occurred_at DESC LIMIT 1",
    )
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(malformed_audit.0, automation.principal);
    assert!(malformed_audit.1.is_some());
    assert!(malformed_audit.2.is_some());
    assert!(malformed_audit.3.is_none());
    assert!(malformed_audit
        .4
        .as_ref()
        .is_some_and(|value| value.len() == 32));
    assert_eq!(malformed_audit.5, "invalid_argument");
    db.cleanup().await;
}

#[tokio::test]
async fn bot_worker_handoff_isolated_and_unknown_reconcile_is_read_only() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let automation = AutomationHarness::new(&db, &h, "enforce", 4).await;
    let prepared = automation
        .automation
        .prepare(
            automation.principal,
            PrepareAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
            },
        )
        .await
        .unwrap();
    automation
        .automation
        .execute(
            automation.principal,
            ExecuteAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
                impact_sha256: prepared.impact_sha256,
            },
        )
        .await
        .unwrap();

    let config = GitHubIntegrationConfig {
        enabled: true,
        writes_enabled: true,
        ..Default::default()
    };
    let bot_worker = GitHubWriteWorker::new_automation(
        db.pool.clone(),
        h.source.clone(),
        h.source.clone(),
        h.secrets.clone(),
        Arc::new(FixtureTokenSource),
        config,
        CancellationToken::new(),
    );
    // Human worker never claims the bot-attributed operation.
    assert!(!h.worker.run_once().await.unwrap());
    assert_eq!(
        sqlx::query_scalar::<_, i64>(
            "SELECT count(*) FROM kshift.github_outbound_operation WHERE requester_kind='automation_principal'"
        )
        .fetch_one(&db.pool)
        .await
        .unwrap(),
        0
    );
    sqlx::query(
        "UPDATE kshift.workflow_writeback SET lease_owner=$1,lease_expires_at=now()+interval '1 minute' WHERE github_bot_identity_id IS NOT NULL",
    )
    .bind(Uuid::new_v4())
    .execute(&db.pool)
    .await
    .unwrap();
    assert!(
        !kshift_server::workflow::writeback::dispatch_bot_once(&db.pool, FRESHNESS)
            .await
            .unwrap()
    );
    sqlx::query(
        "UPDATE kshift.workflow_writeback SET lease_expires_at=now()-interval '1 second' WHERE github_bot_identity_id IS NOT NULL",
    )
    .execute(&db.pool)
    .await
    .unwrap();
    assert!(
        kshift_server::workflow::writeback::dispatch_bot_once(&db.pool, FRESHNESS)
            .await
            .unwrap()
    );
    assert!(
        !kshift_server::workflow::writeback::dispatch_bot_once(&db.pool, FRESHNESS)
            .await
            .unwrap()
    );
    let operation_id: Uuid = sqlx::query_scalar(
        "SELECT operation_id FROM kshift.workflow_writeback WHERE github_bot_identity_id IS NOT NULL",
    )
    .fetch_one(&db.pool)
    .await
    .unwrap();
    let operation_kind: String = sqlx::query_scalar(
        "SELECT requester_kind FROM kshift.github_outbound_operation WHERE id=$1",
    )
    .bind(operation_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(operation_kind, "automation_principal");
    let queued_audit: (String, Option<Uuid>, Option<String>) = sqlx::query_as(
        "SELECT outcome,operation_id,github_bot_identity FROM kshift.workflow_automation_audit WHERE operation='bot_delivery' AND outcome='bot_operation_queued' ORDER BY occurred_at DESC LIMIT 1",
    )
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(queued_audit.0, "bot_operation_queued");
    assert_eq!(queued_audit.1, Some(operation_id));
    assert_eq!(queued_audit.2.as_deref(), Some("kshift-automation-bot"));
    assert!(!h.worker.run_once().await.unwrap());
    assert!(bot_worker.run_once().await.unwrap());
    assert_eq!(h.source.execute_count.load(Ordering::SeqCst), 1);

    sqlx::query(
        "UPDATE kshift.github_external_object SET source_version='source-v2',freshness='stale',last_synced_at=now()-interval '1 hour' WHERE binding_id=$1",
    )
    .bind(h.binding)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        "UPDATE kshift.github_project_binding SET freshness='stale',last_success_at=now()-interval '1 hour' WHERE id=$1",
    )
    .bind(h.binding)
    .execute(&db.pool)
    .await
    .unwrap();
    sqlx::query(
        "UPDATE kshift.github_outbound_operation SET state='unknown',reconcile_requested=true,lease_owner=NULL,lease_expires_at=NULL WHERE id=$1",
    )
    .bind(operation_id)
    .execute(&db.pool)
    .await
    .unwrap();
    let crash_claim = write_repository::claim_due_operation_for_kind(
        &db.pool,
        Uuid::new_v4(),
        ChronoDuration::minutes(1),
        "automation_principal",
    )
    .await
    .unwrap();
    assert!(crash_claim.is_some());
    let still_requested: bool = sqlx::query_scalar(
        "SELECT reconcile_requested FROM kshift.github_outbound_operation WHERE id=$1",
    )
    .bind(operation_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert!(still_requested);
    sqlx::query(
        "UPDATE kshift.github_outbound_operation SET lease_expires_at=now()-interval '1 second' WHERE id=$1",
    )
    .bind(operation_id)
    .execute(&db.pool)
    .await
    .unwrap();
    assert!(bot_worker.run_once().await.unwrap());
    assert_eq!(h.source.execute_count.load(Ordering::SeqCst), 1);
    assert_eq!(h.source.reconcile_count.load(Ordering::SeqCst), 1);
    let repeat_requested: bool = sqlx::query_scalar(
        "SELECT reconcile_requested FROM kshift.github_outbound_operation WHERE id=$1",
    )
    .bind(operation_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert!(repeat_requested);
    sqlx::query(
        "UPDATE kshift.github_outbound_operation SET lease_expires_at=now()-interval '1 second' WHERE id=$1",
    )
    .bind(operation_id)
    .execute(&db.pool)
    .await
    .unwrap();
    assert!(bot_worker.run_once().await.unwrap());
    assert_eq!(h.source.execute_count.load(Ordering::SeqCst), 1);
    assert_eq!(h.source.reconcile_count.load(Ordering::SeqCst), 2);
    db.cleanup().await;
}

#[tokio::test]
async fn bot_handoff_fails_closed_on_policy_principal_identity_and_installation_revocation() {
    for case in ["policy", "principal", "identity", "installation", "source"] {
        let Some(db) = TestDatabase::create().await else {
            return;
        };
        let h = Harness::new(&db).await;
        let automation = AutomationHarness::new(&db, &h, "enforce", 4).await;
        let prepared = automation
            .automation
            .prepare(
                automation.principal,
                PrepareAutomatedWorkflowTransitionRequest {
                    command: Some(automation.command.clone()),
                },
            )
            .await
            .unwrap();
        automation
            .automation
            .execute(
                automation.principal,
                ExecuteAutomatedWorkflowTransitionRequest {
                    command: Some(automation.command.clone()),
                    impact_sha256: prepared.impact_sha256,
                },
            )
            .await
            .unwrap();
        match case {
            "policy" => {
                sqlx::query(
                    "UPDATE kshift.workflow_automation_policy SET mode='suspended' WHERE id=$1",
                )
                .bind(automation.policy)
                .execute(&db.pool)
                .await
                .unwrap();
            }
            "principal" => {
                sqlx::query("UPDATE kshift.workflow_automation_principal SET active=false,revoked_at=now() WHERE id=$1")
                    .bind(automation.principal)
                    .execute(&db.pool)
                    .await
                    .unwrap();
            }
            "identity" => {
                sqlx::query("UPDATE kshift.workflow_automation_github_identity SET active=false,revoked_at=now() WHERE id=$1")
                    .bind(automation.identity)
                    .execute(&db.pool)
                    .await
                    .unwrap();
            }
            "installation" => {
                sqlx::query("UPDATE kshift.github_connection SET state='disabled' WHERE id=(SELECT connection_id FROM kshift.github_project_binding WHERE id=$1)")
                    .bind(h.binding)
                    .execute(&db.pool)
                    .await
                    .unwrap();
            }
            "source" => {
                sqlx::query("UPDATE kshift.github_external_object SET freshness='stale' WHERE binding_id=$1")
                    .bind(h.binding)
                    .execute(&db.pool)
                    .await
                    .unwrap();
            }
            _ => unreachable!(),
        }
        assert!(
            kshift_server::workflow::writeback::dispatch_bot_once(&db.pool, FRESHNESS)
                .await
                .unwrap()
        );
        assert_eq!(
            sqlx::query_scalar::<_, i64>(
                "SELECT count(*) FROM kshift.github_outbound_operation WHERE requester_kind='automation_principal'"
            )
            .fetch_one(&db.pool)
            .await
            .unwrap(),
            0,
            "case {case} must fail closed before queuing"
        );
        db.cleanup().await;
    }
}

#[tokio::test]
async fn bot_worker_fails_closed_when_bot_policy_or_allowlist_revoked() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let automation = AutomationHarness::new(&db, &h, "enforce", 4).await;
    let prepared = automation
        .automation
        .prepare(
            automation.principal,
            PrepareAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
            },
        )
        .await
        .unwrap();
    automation
        .automation
        .execute(
            automation.principal,
            ExecuteAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
                impact_sha256: prepared.impact_sha256,
            },
        )
        .await
        .unwrap();
    assert!(
        kshift_server::workflow::writeback::dispatch_bot_once(&db.pool, FRESHNESS)
            .await
            .unwrap()
    );
    let operation_id: Uuid = sqlx::query_scalar(
        "SELECT operation_id FROM kshift.workflow_writeback WHERE github_bot_identity_id IS NOT NULL",
    )
    .fetch_one(&db.pool)
    .await
    .unwrap();
    sqlx::query("UPDATE kshift.github_repository SET allowlisted=false WHERE id=(SELECT repository_uuid FROM kshift.github_project_binding WHERE id=$1)")
        .bind(h.binding)
        .execute(&db.pool)
        .await
        .unwrap();
    let config = GitHubIntegrationConfig {
        enabled: true,
        writes_enabled: true,
        ..Default::default()
    };
    let bot_worker = GitHubWriteWorker::new_automation(
        db.pool.clone(),
        h.source.clone(),
        h.source.clone(),
        h.secrets.clone(),
        Arc::new(FixtureTokenSource),
        config,
        CancellationToken::new(),
    );
    assert!(bot_worker.run_once().await.unwrap());
    assert_eq!(h.source.execute_count.load(Ordering::SeqCst), 0);
    let state: String =
        sqlx::query_scalar("SELECT state FROM kshift.github_outbound_operation WHERE id=$1")
            .bind(operation_id)
            .fetch_one(&db.pool)
            .await
            .unwrap();
    assert_eq!(state, "failed");
    let rejected: (String, String) = sqlx::query_as(
        "SELECT outcome,error_code FROM kshift.workflow_automation_audit WHERE operation='bot_delivery' AND outcome='bot_operation_failed' ORDER BY occurred_at DESC LIMIT 1",
    )
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(rejected.0, "bot_operation_failed");
    assert_eq!(rejected.1, "permission_denied");
    db.cleanup().await;
}

#[tokio::test]
async fn bot_worker_fails_closed_when_installation_credential_is_unavailable() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let automation = AutomationHarness::new(&db, &h, "enforce", 4).await;
    let prepared = automation
        .automation
        .prepare(
            automation.principal,
            PrepareAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
            },
        )
        .await
        .unwrap();
    automation
        .automation
        .execute(
            automation.principal,
            ExecuteAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
                impact_sha256: prepared.impact_sha256,
            },
        )
        .await
        .unwrap();
    assert!(
        kshift_server::workflow::writeback::dispatch_bot_once(&db.pool, FRESHNESS)
            .await
            .unwrap()
    );
    let operation_id: Uuid = sqlx::query_scalar(
        "SELECT operation_id FROM kshift.workflow_writeback WHERE github_bot_identity_id IS NOT NULL",
    )
    .fetch_one(&db.pool)
    .await
    .unwrap();
    let bot_worker = GitHubWriteWorker::new_automation(
        db.pool.clone(),
        h.source.clone(),
        h.source.clone(),
        h.secrets.clone(),
        Arc::new(FailingTokenSource),
        GitHubIntegrationConfig {
            enabled: true,
            writes_enabled: true,
            ..Default::default()
        },
        CancellationToken::new(),
    );
    assert!(bot_worker.run_once().await.unwrap());
    assert_eq!(h.source.execute_count.load(Ordering::SeqCst), 0);
    let state: String =
        sqlx::query_scalar("SELECT state FROM kshift.github_outbound_operation WHERE id=$1")
            .bind(operation_id)
            .fetch_one(&db.pool)
            .await
            .unwrap();
    assert_eq!(state, "failed");
    db.cleanup().await;
}

#[tokio::test]
async fn bot_worker_rejects_installation_ref_mismatch() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let automation = AutomationHarness::new_with_installation_ref(
        &db,
        &h,
        "enforce",
        4,
        Some("installation:999999".into()),
    )
    .await;
    let prepared = automation
        .automation
        .prepare(
            automation.principal,
            PrepareAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
            },
        )
        .await
        .unwrap();
    automation
        .automation
        .execute(
            automation.principal,
            ExecuteAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
                impact_sha256: prepared.impact_sha256,
            },
        )
        .await
        .unwrap();
    assert!(
        kshift_server::workflow::writeback::dispatch_bot_once(&db.pool, FRESHNESS)
            .await
            .unwrap()
    );
    let operation_id: Uuid = sqlx::query_scalar(
        "SELECT operation_id FROM kshift.workflow_writeback WHERE github_bot_identity_id IS NOT NULL",
    )
    .fetch_one(&db.pool)
    .await
    .unwrap();
    let bot_worker = GitHubWriteWorker::new_automation(
        db.pool.clone(),
        h.source.clone(),
        h.source.clone(),
        h.secrets.clone(),
        Arc::new(FixtureTokenSource),
        GitHubIntegrationConfig {
            enabled: true,
            writes_enabled: true,
            ..Default::default()
        },
        CancellationToken::new(),
    );
    assert!(bot_worker.run_once().await.unwrap());
    assert_eq!(h.source.execute_count.load(Ordering::SeqCst), 0);
    let state: String =
        sqlx::query_scalar("SELECT state FROM kshift.github_outbound_operation WHERE id=$1")
            .bind(operation_id)
            .fetch_one(&db.pool)
            .await
            .unwrap();
    assert_eq!(state, "failed");
    db.cleanup().await;
}

#[tokio::test]
async fn bot_worker_rejects_provider_author_identity_mismatch() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let automation = AutomationHarness::new(&db, &h, "enforce", 4).await;
    let prepared = automation
        .automation
        .prepare(
            automation.principal,
            PrepareAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
            },
        )
        .await
        .unwrap();
    automation
        .automation
        .execute(
            automation.principal,
            ExecuteAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
                impact_sha256: prepared.impact_sha256,
            },
        )
        .await
        .unwrap();
    assert!(
        kshift_server::workflow::writeback::dispatch_bot_once(&db.pool, FRESHNESS)
            .await
            .unwrap()
    );
    let operation_id: Uuid = sqlx::query_scalar(
        "SELECT operation_id FROM kshift.workflow_writeback WHERE github_bot_identity_id IS NOT NULL",
    )
    .fetch_one(&db.pool)
    .await
    .unwrap();
    h.source
        .execute_outcomes
        .lock()
        .unwrap()
        .push_back(confirmed_by(
            "comment-from-human-oauth",
            Some(1),
            "human-oauth-user",
        ));
    let bot_worker = GitHubWriteWorker::new_automation(
        db.pool.clone(),
        h.source.clone(),
        h.source.clone(),
        h.secrets.clone(),
        Arc::new(FixtureTokenSource),
        GitHubIntegrationConfig {
            enabled: true,
            writes_enabled: true,
            ..Default::default()
        },
        CancellationToken::new(),
    );
    assert!(bot_worker.run_once().await.unwrap());
    assert_eq!(h.source.execute_count.load(Ordering::SeqCst), 1);
    let state: (String, Option<String>) = sqlx::query_as(
        "SELECT state,error_class FROM kshift.github_outbound_operation WHERE id=$1",
    )
    .bind(operation_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(state.0, "failed");
    assert_eq!(state.1.as_deref(), Some("authorization_required"));
    db.cleanup().await;
}

#[tokio::test]
async fn bot_worker_classifies_transient_installation_exchange_as_retryable() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let automation = AutomationHarness::new(&db, &h, "enforce", 4).await;
    let prepared = automation
        .automation
        .prepare(
            automation.principal,
            PrepareAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
            },
        )
        .await
        .unwrap();
    automation
        .automation
        .execute(
            automation.principal,
            ExecuteAutomatedWorkflowTransitionRequest {
                command: Some(automation.command.clone()),
                impact_sha256: prepared.impact_sha256,
            },
        )
        .await
        .unwrap();
    assert!(
        kshift_server::workflow::writeback::dispatch_bot_once(&db.pool, FRESHNESS)
            .await
            .unwrap()
    );
    let operation_id: Uuid = sqlx::query_scalar(
        "SELECT operation_id FROM kshift.workflow_writeback WHERE github_bot_identity_id IS NOT NULL",
    )
    .fetch_one(&db.pool)
    .await
    .unwrap();
    let bot_worker = GitHubWriteWorker::new_automation(
        db.pool.clone(),
        h.source.clone(),
        h.source.clone(),
        h.secrets.clone(),
        Arc::new(TransientTokenSource),
        GitHubIntegrationConfig {
            enabled: true,
            writes_enabled: true,
            ..Default::default()
        },
        CancellationToken::new(),
    );
    assert!(bot_worker.run_once().await.unwrap());
    assert_eq!(h.source.execute_count.load(Ordering::SeqCst), 0);
    let state: (String, bool, Option<String>) = sqlx::query_as(
        "SELECT state,retryable,error_class FROM kshift.github_outbound_operation WHERE id=$1",
    )
    .bind(operation_id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(state.0, "pending");
    assert!(state.1);
    assert_eq!(state.2.as_deref(), Some("transient"));
    db.cleanup().await;
}

#[tokio::test]
async fn queued_bot_operation_rechecks_policy_principal_and_bot_revocation() {
    for case in ["policy", "principal", "identity"] {
        let Some(db) = TestDatabase::create().await else {
            return;
        };
        let h = Harness::new(&db).await;
        let automation = AutomationHarness::new(&db, &h, "enforce", 4).await;
        let prepared = automation
            .automation
            .prepare(
                automation.principal,
                PrepareAutomatedWorkflowTransitionRequest {
                    command: Some(automation.command.clone()),
                },
            )
            .await
            .unwrap();
        automation
            .automation
            .execute(
                automation.principal,
                ExecuteAutomatedWorkflowTransitionRequest {
                    command: Some(automation.command.clone()),
                    impact_sha256: prepared.impact_sha256,
                },
            )
            .await
            .unwrap();
        assert!(
            kshift_server::workflow::writeback::dispatch_bot_once(&db.pool, FRESHNESS)
                .await
                .unwrap()
        );
        let operation_id: Uuid = sqlx::query_scalar(
            "SELECT operation_id FROM kshift.workflow_writeback WHERE github_bot_identity_id IS NOT NULL",
        )
        .fetch_one(&db.pool)
        .await
        .unwrap();
        match case {
            "policy" => {
                sqlx::query(
                    "UPDATE kshift.workflow_automation_policy SET mode='suspended' WHERE id=$1",
                )
                .bind(automation.policy)
                .execute(&db.pool)
                .await
                .unwrap();
            }
            "principal" => {
                sqlx::query("UPDATE kshift.workflow_automation_principal SET active=false,revoked_at=now() WHERE id=$1")
                    .bind(automation.principal)
                    .execute(&db.pool)
                    .await
                    .unwrap();
            }
            "identity" => {
                sqlx::query("UPDATE kshift.workflow_automation_github_identity SET active=false,revoked_at=now() WHERE id=$1")
                    .bind(automation.identity)
                    .execute(&db.pool)
                    .await
                    .unwrap();
            }
            _ => unreachable!(),
        }
        let bot_worker = GitHubWriteWorker::new_automation(
            db.pool.clone(),
            h.source.clone(),
            h.source.clone(),
            h.secrets.clone(),
            Arc::new(FixtureTokenSource),
            GitHubIntegrationConfig {
                enabled: true,
                writes_enabled: true,
                ..Default::default()
            },
            CancellationToken::new(),
        );
        assert!(bot_worker.run_once().await.unwrap());
        assert_eq!(h.source.execute_count.load(Ordering::SeqCst), 0);
        let state: String =
            sqlx::query_scalar("SELECT state FROM kshift.github_outbound_operation WHERE id=$1")
                .bind(operation_id)
                .fetch_one(&db.pool)
                .await
                .unwrap();
        assert_eq!(state, "failed", "case {case}");
        db.cleanup().await;
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn tls_grpc_automation_service_authenticates_workload_bearer() {
    use kshift_server::{
        auth::TokenAuthenticator,
        config::{ApiLimits, ApiTimeouts, DatabaseConfig, ServerConfig, TlsConfig},
        notifications::NotificationHub,
        server,
    };
    use std::{net::TcpListener, path::PathBuf};
    use tonic::transport::{Certificate, ClientTlsConfig, Endpoint};

    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let harness = AutomationHarness::new(&db, &h, "enforce", 4).await;
    let port = TcpListener::bind("127.0.0.1:0")
        .unwrap()
        .local_addr()
        .unwrap()
        .port();
    let fixture_root = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/tls");
    let config = ServerConfig {
        bind_address: format!("127.0.0.1:{port}"),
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
        workflow_automation_enabled: true,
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
            streams_per_user: 1,
        },
        timeouts: ApiTimeouts {
            unary_request: Duration::from_secs(15),
            write_transaction: Duration::from_secs(10),
        },
        heartbeat_interval: Duration::from_secs(1),
        event_batch_size: 128,
        event_channel_capacity: 8,
        notification_channel_capacity: 256,
        retention_days: 7,
        github: Default::default(),
        log_filter: "kshift_server=warn".into(),
    };
    let shutdown = CancellationToken::new();
    let server_task = tokio::spawn(server::serve(
        config,
        db.pool.clone(),
        TokenAuthenticator::from_entries([("owner".to_owned(), h.owner)]).unwrap(),
        Some(
            AutomationAuthenticator::from_entries([(TOKEN.to_owned(), harness.principal)]).unwrap(),
        ),
        NotificationHub::new(256),
        shutdown.clone(),
    ));
    let endpoint = Endpoint::from_shared(format!("https://localhost:{port}"))
        .unwrap()
        .connect_timeout(Duration::from_secs(1))
        .tls_config(
            ClientTlsConfig::new()
                .domain_name("localhost")
                .ca_certificate(Certificate::from_pem(
                    std::fs::read(fixture_root.join("ca.pem")).unwrap(),
                )),
        )
        .unwrap();
    let channel = tokio::time::timeout(Duration::from_secs(10), async {
        loop {
            match endpoint.clone().connect().await {
                Ok(channel) => return channel,
                Err(_) => tokio::time::sleep(Duration::from_millis(50)).await,
            }
        }
    })
    .await
    .expect("TLS server should start");
    let mut client =
        workflow_automation_service_client::WorkflowAutomationServiceClient::new(channel);
    let mut request = tonic::Request::new(PrepareAutomatedWorkflowTransitionRequest {
        command: Some(harness.command),
    });
    request
        .metadata_mut()
        .insert("authorization", format!("Bearer {TOKEN}").parse().unwrap());
    let response = tokio::time::timeout(
        Duration::from_secs(10),
        client.prepare_automated_workflow_transition(request),
    )
    .await
    .expect("automation Prepare RPC must finish within its deadline")
    .unwrap()
    .into_inner();
    assert!(response.intent.is_some());
    // Drop the HTTP/2 client before asking the server to stop so graceful
    // shutdown does not wait indefinitely for an idle connection.
    drop(client);
    shutdown.cancel();
    tokio::time::timeout(Duration::from_secs(10), server_task)
        .await
        .expect("automation TLS server must stop within its deadline")
        .expect("automation TLS server task should not panic")
        .expect("automation TLS server should shut down cleanly");
    db.cleanup().await;
}

#[tokio::test]
async fn concurrent_prepare_and_execute_reuse_one_intent_and_receipt() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let automation = AutomationHarness::new(&db, &h, "enforce", 4).await;
    let api1 = automation.automation.clone();
    let api2 = automation.automation.clone();
    let command1 = automation.command.clone();
    let command2 = automation.command.clone();
    let principal = automation.principal;
    let (one, two) = tokio::join!(
        api1.prepare(
            principal,
            PrepareAutomatedWorkflowTransitionRequest {
                command: Some(command1)
            }
        ),
        api2.prepare(
            principal,
            PrepareAutomatedWorkflowTransitionRequest {
                command: Some(command2)
            }
        ),
    );
    let one = one.unwrap();
    let two = two.unwrap();
    assert_eq!(one.intent, two.intent);
    assert_eq!(
        sqlx::query_scalar::<_, i64>("SELECT count(*) FROM kshift.workflow_automation_intent")
            .fetch_one(&db.pool)
            .await
            .unwrap(),
        1
    );
    let impact = one.impact_sha256;
    let api1 = automation.automation.clone();
    let api2 = automation.automation.clone();
    let command1 = automation.command.clone();
    let command2 = automation.command;
    let impact1 = impact.clone();
    let impact2 = impact;
    let (one, two) = tokio::join!(
        api1.execute(
            principal,
            ExecuteAutomatedWorkflowTransitionRequest {
                command: Some(command1),
                impact_sha256: impact1
            }
        ),
        api2.execute(
            principal,
            ExecuteAutomatedWorkflowTransitionRequest {
                command: Some(command2),
                impact_sha256: impact2
            }
        ),
    );
    let one = one.unwrap();
    let two = two.unwrap();
    assert_eq!(one.receipt, two.receipt);
    assert_eq!(
        sqlx::query_scalar::<_, i64>("SELECT count(*) FROM kshift.workflow_automation_receipt")
            .fetch_one(&db.pool)
            .await
            .unwrap(),
        1
    );
    db.cleanup().await;
}
