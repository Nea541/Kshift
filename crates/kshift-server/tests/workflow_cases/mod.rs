mod automation;
mod s3;
use std::time::Duration;

use contract::v1::{workflow_service_server::WorkflowService, *};
use kshift_server::{
    auth::TokenAuthenticator,
    github::{secret::InMemorySecretResolver, GitHubApi},
    workflow::{writeback::dispatch_once, WorkflowApi},
};
use prost::Message;
use tokio_util::sync::CancellationToken;
use tonic::Code;
use uuid::Uuid;

use super::{
    confirmed, confirmed_by, request, setup, unknown, write_repository, Arc, ChronoDuration,
    FixtureSource, FixtureTokenSource, GitHubIntegrationConfig, GitHubWriteWorker, Ordering,
    TestDatabase,
};
use domain::{github_write::GitHubOperationErrorClass, integration::GitHubEffectiveAccess};

const OWNER: &str = "workflow-owner";
const DESIGN: &str = "workflow-design";
const UNASSIGNED: &str = "workflow-unassigned";
const AUTOMATION: &str = "workflow-automation";
const FRESHNESS: Duration = Duration::from_secs(600);

struct Harness {
    api: WorkflowApi,
    app: GitHubApi,
    worker: GitHubWriteWorker,
    source: Arc<FixtureSource>,
    secrets: Arc<InMemorySecretResolver>,
    owner: Uuid,
    binding: Uuid,
    discussion_id: Uuid,
    selector: WorkflowSelector,
    state: WorkflowState,
    client_id: String,
}

impl Harness {
    async fn new(db: &TestDatabase) -> Self {
        let (project, owner, binding, secrets, source, worker) = setup(db).await;
        let design = Uuid::new_v4();
        let unassigned = Uuid::new_v4();
        let system = Uuid::new_v4();
        for actor in [design, unassigned, system] {
            db.seed_user(actor, "Workflow contributor", false).await;
            sqlx::query("INSERT INTO kshift.project_member (project_id,user_id,role,created_at,updated_at) VALUES ($1,$2,'editor',now(),now())").bind(project).bind(actor).execute(&db.pool).await.unwrap();
        }
        for (role, actor, human) in [
            (WorkflowRole::Owner, owner, true),
            (WorkflowRole::Product, owner, true),
            (WorkflowRole::Design, design, true),
            (WorkflowRole::Engineering, owner, true),
            (WorkflowRole::Qa, owner, true),
            (WorkflowRole::Release, owner, true),
            (WorkflowRole::System, system, false),
        ] {
            sqlx::query("INSERT INTO kshift.workflow_principal (project_id,role,actor_id,human) VALUES ($1,$2,$3,$4)").bind(project).bind(role as i32).bind(actor).bind(human).execute(&db.pool).await.unwrap();
        }
        sqlx::query("UPDATE kshift.github_project_binding SET freshness='fresh',last_success_at=now() WHERE id=$1").bind(binding).execute(&db.pool).await.unwrap();
        let discussion_id = Uuid::new_v4();
        sqlx::query("INSERT INTO kshift.github_external_object (id,binding_id,kind,external_object_id,source_version,payload_digest,source_url,last_synced_at,freshness,visibility,metadata,created_at,updated_at) VALUES ($1,$2,'discussion','D_test','source-v1',decode(repeat('00',32),'hex'),'https://github.com/wyz541/Kshift/discussions/1',now(),'fresh','visible','{\"number\":1}',now(),now())").bind(discussion_id).bind(binding).execute(&db.pool).await.unwrap();
        let auth = TokenAuthenticator::from_entries([
            (OWNER.to_owned(), owner),
            (DESIGN.to_owned(), design),
            (UNASSIGNED.to_owned(), unassigned),
            (AUTOMATION.to_owned(), system),
        ])
        .unwrap();
        let api = WorkflowApi::new(db.pool.clone(), auth.clone(), FRESHNESS);
        let app = GitHubApi::new(
            db.pool.clone(),
            auth,
            source.clone(),
            secrets.clone(),
            Arc::new(FixtureTokenSource),
            GitHubIntegrationConfig {
                enabled: true,
                writes_enabled: true,
                ..Default::default()
            },
            CancellationToken::new(),
        );
        let selector = WorkflowSelector {
            project_id: project.to_string(),
            workflow_id: Uuid::new_v4().to_string(),
        };
        let create = CreateWorkflowRequest {
            selector: Some(selector.clone()),
            discussion: Some(WorkflowDiscussionRef {
                binding_id: binding.to_string(),
                external_object_id: "D_test".into(),
            }),
        };
        assert_eq!(
            api.create_workflow(request(create.clone(), UNASSIGNED))
                .await
                .unwrap_err()
                .code(),
            Code::PermissionDenied
        );
        let state = api
            .create_workflow(request(create, OWNER))
            .await
            .unwrap()
            .into_inner()
            .state
            .unwrap();
        Self {
            api,
            app,
            worker,
            source,
            secrets,
            owner,
            binding,
            discussion_id,
            selector,
            state,
            client_id: Uuid::new_v4().to_string(),
        }
    }

    fn command(&self, action: WorkflowAction) -> ExecuteWorkflowTransitionRequest {
        ExecuteWorkflowTransitionRequest {
            selector: Some(self.selector.clone()),
            transition: Some(WorkflowTransitionRequest {
                client_id: self.client_id.clone(),
                command_id: Uuid::new_v4().to_string(),
                expected_revision: self.state.revision,
                source: self.state.active_attempts.last().unwrap().attempt,
                action: action.into(),
                ..Default::default()
            }),
        }
    }

    async fn execute(
        &self,
        input: ExecuteWorkflowTransitionRequest,
        token: &str,
    ) -> ExecuteWorkflowTransitionResponse {
        self.api
            .execute_workflow_transition(request(input, token))
            .await
            .unwrap()
            .into_inner()
    }

    async fn accept(
        &mut self,
        input: ExecuteWorkflowTransitionRequest,
        token: &str,
    ) -> ExecuteWorkflowTransitionResponse {
        let outcome = self.execute(input, token).await;
        assert!(
            outcome.decision.as_ref().unwrap().allowed,
            "{:?}",
            outcome.decision
        );
        self.state = outcome.state.clone().unwrap();
        outcome
    }

    async fn step(&mut self, action: WorkflowAction) {
        self.accept(self.command(action), OWNER).await;
    }

    async fn get(&self, event: Option<String>) -> GetWorkflowResponse {
        self.api
            .get_workflow(request(
                GetWorkflowRequest {
                    selector: Some(self.selector.clone()),
                    writeback_event_id: event,
                    include_recent_history: false,
                },
                OWNER,
            ))
            .await
            .unwrap()
            .into_inner()
    }

    async fn gates(&self) -> ExplainWorkflowGatesResponse {
        self.api
            .explain_workflow_gates(request(
                ExplainWorkflowGatesRequest {
                    selector: Some(self.selector.clone()),
                },
                OWNER,
            ))
            .await
            .unwrap()
            .into_inner()
    }

    fn evidence(&self, gate: &str) -> RecordWorkflowEvidenceRequest {
        RecordWorkflowEvidenceRequest {
            selector: Some(self.selector.clone()),
            expected_revision: self.state.revision,
            attempt: self.state.active_attempts.last().unwrap().attempt,
            gate_key: gate.into(),
            conclusion: "DRI explicitly attests to the requirement".into(),
            ..Default::default()
        }
    }

    async fn attest(&self, input: RecordWorkflowEvidenceRequest, actor: &str) {
        self.api
            .record_workflow_evidence(request(input, actor))
            .await
            .unwrap();
    }

    async fn intake(
        &self,
        tier: WorkflowTier,
        high_risk: bool,
        platforms: &[&str],
        approve_change: bool,
    ) {
        for gate in self.gates().await.requirements {
            let mut input = self.evidence(&gate.gate_key);
            match gate.gate_key.as_str() {
                "tier_routing" => {
                    input.tier = Some(WorkflowIntakeAttestation {
                        requested_tier: tier.into(),
                        high_risk,
                        upgrade_reason: high_risk.then(|| "Cross-platform rollout risk".into()),
                    })
                }
                "target_platforms" => {
                    input.platforms = Some(WorkflowPlatformAttestation {
                        target_platforms: platforms.iter().map(|s| s.to_string()).collect(),
                        change_approval_reason: approve_change
                            .then(|| "Approved expanded scope".into()),
                    })
                }
                _ => input
                    .artifact_refs
                    .push(format!("artifact:intake/{}", gate.gate_key)),
            };
            self.attest(
                input,
                if gate.gate_key == "reference_material" {
                    DESIGN
                } else {
                    OWNER
                },
            )
            .await;
        }
    }

    async fn review(&self, version: &str) {
        for effective in self.gates().await.requirements {
            let requirement = effective.requirement.unwrap();
            if requirement.mode() == WorkflowGateMode::Omitted {
                continue;
            }
            let gate = effective.gate_key.as_str();
            let mut input = self.evidence(gate);
            if requirement
                .required_evidence_kinds
                .contains(&(WorkflowEvidenceKind::Artifact as i32))
                || gate == "demo"
            {
                input.artifact_refs.push(format!("artifact:review/{gate}"));
            }
            if gate == "expected_effect_baseline" {
                input.baseline = Some(WorkflowBaselineContent {
                    target_metrics: format!("p95 for {version} below target"),
                    experience_boundaries: "desktop keyboard path".into(),
                    acceptance_criteria: "replay recorded scenario".into(),
                });
            }
            self.attest(
                input,
                if matches!(gate, "demo" | "experience_goals") {
                    DESIGN
                } else {
                    OWNER
                },
            )
            .await;
        }
    }

    async fn rollback(&mut self, stage: WorkflowStage) -> ExecuteWorkflowTransitionResponse {
        let mut input = self.command(WorkflowAction::Rollback);
        let transition = input.transition.as_mut().unwrap();
        transition.reason = Some("Explicit scope correction".into());
        transition.rollback_target = Some(stage.into());
        let preview = self
            .api
            .preview_workflow_transition(request(
                PreviewWorkflowTransitionRequest {
                    selector: input.selector.clone(),
                    transition: input.transition.clone(),
                },
                OWNER,
            ))
            .await
            .unwrap()
            .into_inner()
            .decision
            .unwrap();
        let executed = self.accept(input, OWNER).await;
        assert_eq!(executed.decision.as_ref(), Some(&preview));
        executed
    }
}

#[tokio::test]
async fn revision_guards_dri_tiers_platforms_baseline_and_atomic_outbox() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let mut h = Harness::new(&db).await;
    assert_eq!(h.get(None).await.locked_stages.len(), 10);
    let illegal = h.execute(h.command(WorkflowAction::Complete), OWNER).await;
    assert_eq!(illegal.decision.unwrap().reasons, ["illegal_transition"]);
    let start = h.command(WorkflowAction::Start);
    let denied = h.execute(start.clone(), UNASSIGNED).await;
    assert_eq!(denied.decision.unwrap().reasons, ["role_denied"]);
    let (one, two) = tokio::join!(
        h.execute(start.clone(), OWNER),
        h.execute(start.clone(), OWNER)
    );
    assert_eq!(one, two);
    assert_eq!(h.execute(start.clone(), OWNER).await, one);
    let mut clash = start.clone();
    clash.transition.as_mut().unwrap().action = WorkflowAction::Submit.into();
    assert_eq!(
        h.api
            .execute_workflow_transition(request(clash, OWNER))
            .await
            .unwrap_err()
            .code(),
        Code::AlreadyExists
    );
    assert_eq!(
        h.api
            .execute_workflow_transition(request(start.clone(), UNASSIGNED))
            .await
            .unwrap_err()
            .code(),
        Code::PermissionDenied
    );
    let mut stale = start;
    stale.transition.as_mut().unwrap().command_id = Uuid::new_v4().to_string();
    assert_eq!(
        h.execute(stale, OWNER).await.decision.unwrap().reasons,
        ["revision_conflict"]
    );
    h.state = one.state.unwrap();
    let mut disguised = h.evidence("reference_material");
    disguised.artifact_refs.push("artifact:unauthorized".into());
    assert_eq!(
        h.api
            .record_workflow_evidence(request(disguised, OWNER))
            .await
            .unwrap_err()
            .code(),
        Code::PermissionDenied
    );
    h.step(WorkflowAction::Submit).await;
    assert!(h
        .execute(h.command(WorkflowAction::Complete), OWNER)
        .await
        .decision
        .unwrap()
        .reasons
        .contains(&"gates_not_passed".to_string()));
    h.intake(WorkflowTier::L3, false, &["macos", "ios"], false)
        .await;
    h.step(WorkflowAction::Complete).await;
    assert_eq!(h.get(None).await.locked_stages.len(), 9);
    let platforms = h.get(None).await.inherited_platforms.unwrap();
    assert_eq!(platforms.platform_keys, ["ios", "macos"]);
    assert_eq!(h.state.active_attempts[1].intake_revision, Some(1));
    assert!(h
        .gates()
        .await
        .requirements
        .iter()
        .any(|g| g.gate_key == "market_and_competition"
            && g.requirement.as_ref().unwrap().mode() == WorkflowGateMode::Omitted));
    h.step(WorkflowAction::Start).await;
    h.review("v1").await;
    h.step(WorkflowAction::Submit).await;
    h.step(WorkflowAction::Complete).await;
    let v1 = h.state.baseline.as_ref().unwrap().locked_versions[0].clone();
    let rollback = h.rollback(WorkflowStage::RequirementsReview).await;
    assert!(rollback.record.unwrap().rollback.unwrap().unfreeze_baseline);
    assert_eq!(h.get(None).await.locked_stages.len(), 9);
    assert_eq!(
        h.state.baseline.as_ref().unwrap().status(),
        WorkflowBaselineStatus::Unfrozen
    );
    // Attestations from the invalidated review cannot satisfy the new attempt.
    assert!(h
        .gates()
        .await
        .gates
        .iter()
        .all(|g| g.verdict() == WorkflowGateVerdict::Unknown));
    h.review("v2").await;
    h.step(WorkflowAction::Submit).await;
    h.step(WorkflowAction::Complete).await;
    let versions = &h.state.baseline.as_ref().unwrap().locked_versions;
    assert_eq!(versions.len(), 2);
    assert_eq!(versions[0], v1);
    assert_eq!(versions[1].version, 2);
    h.step(WorkflowAction::Start).await;
    let mut drift = h.evidence("platform_strategy");
    drift.platform_key = Some("windows".into());
    drift.artifact_refs.push("artifact:windows".into());
    assert_eq!(
        h.api
            .record_workflow_evidence(request(drift, OWNER))
            .await
            .unwrap_err()
            .code(),
        Code::InvalidArgument
    );
    let mut macos = h.evidence("platform_strategy");
    macos.platform_key = Some("macos".into());
    macos.artifact_refs.push("artifact:macos".into());
    h.attest(macos, OWNER).await;
    let fork = h
        .gates()
        .await
        .gates
        .into_iter()
        .find(|g| g.gate_key == "platform_strategy")
        .unwrap();
    assert_eq!(fork.verdict(), WorkflowGateVerdict::Unknown);
    assert_eq!(fork.branch_results.len(), 2);
    let mut ios = h.evidence("platform_strategy");
    ios.platform_key = Some("ios".into());
    ios.artifact_refs.push("artifact:ios".into());
    h.attest(ios, OWNER).await;
    assert_eq!(
        h.gates()
            .await
            .gates
            .into_iter()
            .find(|g| g.gate_key == "platform_strategy")
            .unwrap()
            .verdict(),
        WorkflowGateVerdict::Passed
    );
    h.rollback(WorkflowStage::RequirementsIntake).await;
    assert!(h.state.locked_intake.is_none());
    h.intake(WorkflowTier::L3, true, &["macos", "windows"], false)
        .await;
    h.step(WorkflowAction::Submit).await;
    assert!(h
        .execute(h.command(WorkflowAction::Complete), OWNER)
        .await
        .decision
        .unwrap()
        .reasons
        .contains(&"intake_lock_required".to_string()));
    h.rollback(WorkflowStage::RequirementsIntake).await;
    h.intake(WorkflowTier::L3, true, &["macos", "windows"], true)
        .await;
    h.step(WorkflowAction::Submit).await;
    h.step(WorkflowAction::Complete).await;
    let intake = h.state.locked_intake.as_ref().unwrap();
    assert_eq!(intake.revision, 2);
    assert_eq!(intake.target_platforms, ["macos", "windows"]);
    assert_eq!(
        intake.gate_profile.as_ref().unwrap().effective_tier(),
        WorkflowTier::L1
    );
    assert!(intake
        .gate_profile
        .as_ref()
        .unwrap()
        .upgrade_reason
        .is_some());
    assert!(intake.platform_change_approval.is_some());
    // If the intent cannot be inserted, neither its audit event nor the
    // resulting snapshot is visible, and the exact command can be retried.
    let start = h.command(WorkflowAction::Start);
    sqlx::query("ALTER TABLE kshift.workflow_writeback ADD CONSTRAINT fixture_reject_intent CHECK (false) NOT VALID").execute(&db.pool).await.unwrap();
    assert_eq!(
        h.api
            .execute_workflow_transition(request(start.clone(), OWNER))
            .await
            .unwrap_err()
            .code(),
        Code::Internal
    );
    assert_eq!(h.get(None).await.state.unwrap(), h.state);
    sqlx::query("ALTER TABLE kshift.workflow_writeback DROP CONSTRAINT fixture_reject_intent")
        .execute(&db.pool)
        .await
        .unwrap();
    h.accept(start, OWNER).await;
    let events: (i64, i64) = sqlx::query_as("SELECT count(*),count(w.event_id) FROM kshift.workflow_event e LEFT JOIN kshift.workflow_writeback w ON e.event_id=w.event_id WHERE e.workflow_id=$1").bind(Uuid::parse_str(&h.selector.workflow_id).unwrap()).fetch_one(&db.pool).await.unwrap();
    assert_eq!(events, (h.state.revision as i64, h.state.revision as i64));
    let old: Vec<u8> = sqlx::query_scalar(
        "SELECT response FROM kshift.workflow_event WHERE workflow_id=$1 AND revision=1",
    )
    .bind(Uuid::parse_str(&h.selector.workflow_id).unwrap())
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(
        ExecuteWorkflowTransitionResponse::decode(old.as_slice())
            .unwrap()
            .state
            .unwrap()
            .revision,
        1
    );
    db.cleanup().await;
}

#[tokio::test]
async fn discussion_handoff_replays_after_lost_ack_and_reconciles_unknown() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let mut h = Harness::new(&db).await;
    let start = h.command(WorkflowAction::Start);
    let event = h
        .accept(start.clone(), OWNER)
        .await
        .record
        .unwrap()
        .event_id;
    let id = Uuid::parse_str(&event).unwrap();
    let project = Uuid::parse_str(&h.selector.project_id).unwrap();
    let before = h.get(Some(event.clone())).await.writeback_delivery.unwrap();
    assert!(before.operation_id.is_none());

    // Authorization failure blocks delivery without undoing the transition.
    *h.source.permission.lock().unwrap() = GitHubEffectiveAccess::Read;
    assert!(dispatch_once(&db.pool, &h.app, FRESHNESS).await.unwrap());
    let denied = h.get(Some(event.clone())).await.writeback_delivery.unwrap();
    assert!(denied.operation_id.is_none() && denied.handoff_error.is_some());
    assert_eq!(h.get(None).await.state.unwrap().revision, 1);
    *h.source.permission.lock().unwrap() = GitHubEffectiveAccess::Write;
    sqlx::query("UPDATE kshift.github_repository_access SET checked_at=now()-interval '1 hour'")
        .execute(&db.pool)
        .await
        .unwrap();
    sqlx::query("UPDATE kshift.workflow_writeback SET next_attempt_at=now() WHERE event_id=$1")
        .bind(id)
        .execute(&db.pool)
        .await
        .unwrap();
    assert!(dispatch_once(&db.pool, &h.app, FRESHNESS).await.unwrap());
    let pending = h.get(Some(event.clone())).await.writeback_delivery.unwrap();
    assert_eq!(
        pending.operation_state(),
        contract::v1::GitHubOperationState::Pending
    );
    let operation = Uuid::parse_str(pending.operation_id.as_ref().unwrap()).unwrap();
    h.source.execute_outcomes.lock().unwrap().push_back(unknown(
        GitHubOperationErrorClass::Ambiguous,
        "remote may have applied comment",
    ));
    assert!(h.worker.run_once().await.unwrap());
    assert_eq!(
        h.get(Some(event.clone()))
            .await
            .writeback_delivery
            .unwrap()
            .operation_state(),
        contract::v1::GitHubOperationState::Unknown
    );
    assert!(!h.worker.run_once().await.unwrap());
    assert_eq!(h.source.execute_count.load(Ordering::SeqCst), 1);

    // Simulate a lost handoff acknowledgement and a provider advance caused by
    // the ambiguous send. The exact frozen command must recover the same ID.
    sqlx::query("UPDATE kshift.workflow_writeback SET next_attempt_at=now(),operation_id=NULL WHERE event_id=$1").bind(id).execute(&db.pool).await.unwrap();
    sqlx::query("UPDATE kshift.github_external_object SET source_version='source-v2' WHERE id=$1")
        .bind(h.discussion_id)
        .execute(&db.pool)
        .await
        .unwrap();
    assert!(dispatch_once(&db.pool, &h.app, FRESHNESS).await.unwrap());
    let recovered = h.get(Some(event.clone())).await.writeback_delivery.unwrap();
    assert_eq!(pending.operation_id, recovered.operation_id);
    assert_eq!(
        recovered.operation_state(),
        contract::v1::GitHubOperationState::Unknown
    );
    assert!(
        write_repository::retry_operation(&db.pool, project, operation, 7)
            .await
            .is_err()
    );
    h.source
        .reconcile_outcomes
        .lock()
        .unwrap()
        .push_back(confirmed("DC_reconciled", None));
    write_repository::request_reconcile(&db.pool, project, operation, 7)
        .await
        .unwrap();
    assert!(h.worker.run_once().await.unwrap());
    assert_eq!(h.source.execute_count.load(Ordering::SeqCst), 1);
    assert_eq!(h.source.reconcile_count.load(Ordering::SeqCst), 1);
    assert_eq!(
        h.get(Some(event.clone()))
            .await
            .writeback_delivery
            .unwrap()
            .operation_state(),
        contract::v1::GitHubOperationState::Confirmed
    );
    assert_eq!(
        h.execute(start, OWNER).await.record.unwrap().event_id,
        event
    );
    let commands: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM kshift.github_outbound_operation WHERE command_id=$1",
    )
    .bind(id)
    .fetch_one(&db.pool)
    .await
    .unwrap();
    assert_eq!(commands, 1);
    db.cleanup().await;
}

#[tokio::test]
async fn expired_send_fence_is_ambiguous_not_a_second_post() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let mut h = Harness::new(&db).await;
    let event = h
        .accept(h.command(WorkflowAction::Start), OWNER)
        .await
        .record
        .unwrap()
        .event_id;
    assert!(dispatch_once(&db.pool, &h.app, FRESHNESS).await.unwrap());
    let lease_owner = Uuid::new_v4();
    let claimed =
        write_repository::claim_due_operation(&db.pool, lease_owner, ChronoDuration::seconds(30))
            .await
            .unwrap()
            .unwrap();
    write_repository::start_attempt(
        &db.pool,
        claimed.operation.id,
        1,
        9001,
        "octocat",
        lease_owner,
    )
    .await
    .unwrap();
    sqlx::query("UPDATE kshift.github_outbound_operation SET lease_expires_at=now()-interval '1 second' WHERE id=$1").bind(claimed.operation.id).execute(&db.pool).await.unwrap();
    assert!(h.worker.run_once().await.unwrap());
    assert_eq!(h.source.execute_count.load(Ordering::SeqCst), 0);
    assert_eq!(
        h.get(Some(event))
            .await
            .writeback_delivery
            .unwrap()
            .operation_state(),
        contract::v1::GitHubOperationState::Unknown
    );
    assert!(!h.worker.run_once().await.unwrap());
    db.cleanup().await;
}

#[tokio::test]
async fn provider_gates_fail_closed_and_verified_path_reaches_archive() {
    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let mut h = Harness::new(&db).await;
    h.step(WorkflowAction::Start).await;
    h.intake(WorkflowTier::L2, false, &["macos"], false).await;
    h.step(WorkflowAction::Submit).await;
    h.step(WorkflowAction::Complete).await;
    assert!(h
        .gates()
        .await
        .requirements
        .iter()
        .any(|g| g.gate_key == "market_and_competition"
            && g.requirement.as_ref().unwrap().mode() == WorkflowGateMode::Condensed));
    h.step(WorkflowAction::Start).await;
    h.review("v1").await;
    h.step(WorkflowAction::Submit).await;
    h.step(WorkflowAction::Complete).await;

    for (kind, external, parent, version, status, metadata) in [
        (
            "issue",
            "291",
            None,
            "v1",
            "open",
            r#"{"body":"Accepted issue template"}"#,
        ),
        (
            "pull_request",
            "501",
            None,
            "open-v1",
            "open",
            r#"{"body":"Accepted PR template","draft":false,"head_sha":"head"}"#,
        ),
        (
            "review",
            "900",
            Some("501"),
            "v1",
            "APPROVED",
            r#"{"commit_sha":"head"}"#,
        ),
        ("check_run", "901", Some("head"), "v0", "success", "{}"),
        ("check_run", "902", Some("merge"), "v1", "success", "{}"),
    ] {
        sqlx::query("INSERT INTO kshift.github_external_object (id,binding_id,kind,external_object_id,parent_external_object_id,source_version,payload_digest,source_url,workflow_state,last_synced_at,freshness,visibility,metadata,created_at,updated_at) VALUES ($1,$2,$3,$4,$5,$6,decode(repeat('00',32),'hex'),'https://github.com/wyz541/Kshift',$7,now(),'fresh','visible',$8::jsonb,now(),now())")
            .bind(Uuid::new_v4()).bind(h.binding).bind(kind).bind(external).bind(parent).bind(version).bind(status).bind(metadata).execute(&db.pool).await.unwrap();
    }
    for stage in [
        WorkflowStage::DevelopmentPlan,
        WorkflowStage::IssueWork,
        WorkflowStage::PrAcceptance,
        WorkflowStage::Merge,
        WorkflowStage::Build,
        WorkflowStage::BuildAcceptance,
        WorkflowStage::Delivery,
        WorkflowStage::ConsistencyReview,
        WorkflowStage::Archive,
    ] {
        let actor = if stage == WorkflowStage::Build {
            AUTOMATION
        } else {
            OWNER
        };
        if stage == WorkflowStage::Merge {
            sqlx::query("UPDATE kshift.github_external_object SET source_version='merged-v1',workflow_state='closed',metadata='{\"merged\":true,\"base_ref\":\"main\",\"head_sha\":\"head\",\"merge_commit_sha\":\"merge\"}' WHERE binding_id=$1 AND external_object_id='501'").bind(h.binding).execute(&db.pool).await.unwrap();
        }
        h.accept(h.command(WorkflowAction::Start), actor).await;
        for effective in h.gates().await.requirements {
            let gate = effective.gate_key.as_str();
            let mut input = h.evidence(gate);
            let definition = contract::workflow::delivery_template()
                .stages
                .iter()
                .find(|d| d.stage() == stage)
                .unwrap()
                .gates
                .iter()
                .find(|d| d.key == gate)
                .unwrap();
            if definition.all_target_platforms {
                input.platform_key = Some("macos".into());
            }
            if effective
                .requirement
                .unwrap()
                .required_evidence_kinds
                .contains(&(WorkflowEvidenceKind::Artifact as i32))
            {
                input.artifact_refs.push(format!("artifact:{gate}"));
            }
            if let Some((kind, external, version)) = match gate {
                "issue_admission" => Some((GitHubObjectKind::Issue, "291", "v1")),
                "pr_template" => Some((GitHubObjectKind::PullRequest, "501", "open-v1")),
                "code_review" => Some((GitHubObjectKind::Review, "900", "v1")),
                "ci_checks" => Some((GitHubObjectKind::CheckRun, "901", "v1")),
                "merge_receipt" => Some((GitHubObjectKind::PullRequest, "501", "merged-v1")),
                "build_receipts" => Some((GitHubObjectKind::CheckRun, "902", "v1")),
                _ => None,
            } {
                input.source_facts.push(WorkflowSourceFactRef {
                    binding_id: h.binding.to_string(),
                    kind: kind.into(),
                    external_object_id: external.into(),
                    source_version: version.into(),
                });
            }
            h.attest(
                input,
                if gate == "visual_acceptance" {
                    DESIGN
                } else {
                    OWNER
                },
            )
            .await;
        }
        h.accept(h.command(WorkflowAction::Submit), actor).await;
        if stage == WorkflowStage::PrAcceptance {
            let deny = h
                .execute(h.command(WorkflowAction::Complete), OWNER)
                .await
                .decision
                .unwrap();
            assert!(!deny.allowed);
            assert_eq!(
                deny.gates
                    .iter()
                    .find(|g| g.gate_key == "ci_checks")
                    .unwrap()
                    .verdict(),
                WorkflowGateVerdict::Stale
            );
            sqlx::query("UPDATE kshift.github_external_object SET source_version='v1',workflow_state='failure' WHERE binding_id=$1 AND external_object_id='901'").bind(h.binding).execute(&db.pool).await.unwrap();
            assert_eq!(
                h.gates()
                    .await
                    .gates
                    .iter()
                    .find(|g| g.gate_key == "ci_checks")
                    .unwrap()
                    .verdict(),
                WorkflowGateVerdict::Failed
            );
            sqlx::query("UPDATE kshift.github_external_object SET workflow_state='success' WHERE binding_id=$1 AND external_object_id='901'").bind(h.binding).execute(&db.pool).await.unwrap();
        }
        if stage == WorkflowStage::Build {
            assert_eq!(
                h.execute(h.command(WorkflowAction::Complete), OWNER)
                    .await
                    .decision
                    .unwrap()
                    .reasons,
                ["role_denied"]
            );
        }
        h.accept(h.command(WorkflowAction::Complete), actor).await;
    }
    assert_eq!(
        h.state.active_attempts.last().unwrap().status(),
        WorkflowNodeStatus::Completed
    );
    let cockpit = h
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
        .into_inner();
    assert_eq!(cockpit.recent_history.len(), 12);
    assert!(cockpit
        .recent_history
        .windows(2)
        .all(|pair| pair[0].revision > pair[1].revision));
    for (stage, external) in [
        (WorkflowStage::IssueWork, "291"),
        (WorkflowStage::PrAcceptance, "501"),
    ] {
        assert!(
            cockpit.active_sources.iter().any(|entry| {
                entry
                    .attempt
                    .is_some_and(|attempt| attempt.stage() == stage)
                    && entry
                        .source_facts
                        .iter()
                        .any(|fact| fact.external_object_id == external)
            }),
            "previous active stage source linked: {stage:?}"
        );
    }
    let reopen = h.rollback(WorkflowStage::Delivery).await;
    assert!(!reopen.decision.unwrap().rollback.unwrap().unfreeze_baseline);
    assert_eq!(
        h.state.baseline.as_ref().unwrap().status(),
        WorkflowBaselineStatus::Locked
    );
    assert_eq!(h.get(None).await.locked_stages.len(), 2);
    db.cleanup().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn tls_rust_client_and_ffi_share_one_committed_workflow() {
    use kshift_ffi::{KshiftBuffer, KshiftSlice};
    use std::{ffi::c_void, path::PathBuf, ptr};
    use tonic::transport::{Identity, Server, ServerTlsConfig};

    let Some(db) = TestDatabase::create().await else {
        return;
    };
    let h = Harness::new(&db).await;
    let auth = TokenAuthenticator::from_entries([(OWNER.to_owned(), h.owner)]).unwrap();
    let api = WorkflowApi::new(db.pool.clone(), auth, FRESHNESS);
    let fixtures = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/tls");
    let cert = std::fs::read(fixtures.join("server.pem")).unwrap();
    let key = std::fs::read(fixtures.join("server-key.pem")).unwrap();
    let ca = std::fs::read(fixtures.join("ca.pem")).unwrap();
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let endpoint = format!("https://{}", listener.local_addr().unwrap());
    let shutdown = CancellationToken::new();
    let server = tokio::spawn(
        Server::builder()
            .tls_config(ServerTlsConfig::new().identity(Identity::from_pem(cert, key)))
            .unwrap()
            .add_service(workflow_service_server::WorkflowServiceServer::new(api))
            .serve_with_incoming_shutdown(
                tokio_stream::wrappers::TcpListenerStream::new(listener),
                shutdown.clone().cancelled_owned(),
            ),
    );

    let config = kshift_client::ClientConfig::new(
        &endpoint,
        ca.clone(),
        Some("localhost".into()),
        Duration::from_secs(5),
        contract::MAX_UNARY_RESPONSE_BYTES,
    )
    .unwrap();
    let client = kshift_client::KshiftClient::new(config).unwrap();
    client
        .set_token(kshift_client::AuthToken::new(OWNER.to_owned()).unwrap())
        .await;
    let template = client
        .get_workflow_template(GetWorkflowTemplateRequest {}, None)
        .await
        .unwrap();
    assert_eq!(
        template.pin.as_ref(),
        Some(contract::workflow::delivery_template_pin())
    );
    let command = h.command(WorkflowAction::Start);
    let result = client
        .execute_workflow_transition(command.clone(), None)
        .await
        .unwrap();
    assert!(result.decision.as_ref().unwrap().allowed);

    let history = client
        .get_workflow(
            GetWorkflowRequest {
                selector: Some(h.selector.clone()),
                include_recent_history: true,
                ..Default::default()
            },
            None,
        )
        .await
        .unwrap();
    let record = result.record.as_ref().unwrap();
    assert_eq!(history.recent_history.len(), 1);
    assert_eq!(history.recent_history[0].event_id, record.event_id);
    assert_eq!(history.recent_history[0].occurred_at, record.occurred_at);
    assert_eq!(
        history.writeback_delivery.unwrap().event_id,
        record.event_id
    );
    let legacy = h.get(None).await;
    assert!(legacy.recent_history.is_empty());
    assert!(legacy.writeback_delivery.is_none());

    // Exercise the same C memory layout the cockpit will use, not a second
    // in-process business implementation.
    let json = serde_json::to_vec(&command).unwrap();
    let ffi_outcome = tokio::task::spawn_blocking(move || {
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
            ca: slice(&ca),
            domain: slice(b"localhost"),
            deadline: 5000,
            max: contract::MAX_UNARY_RESPONSE_BYTES,
        };
        let mut handle: *mut c_void = ptr::null_mut();
        assert_eq!(
            kshift_ffi::kshift_client_create(ptr::from_ref(&config).cast(), &mut handle) as i32,
            0
        );
        assert_eq!(
            kshift_ffi::kshift_client_update_token(handle, slice(OWNER.as_bytes())) as i32,
            0
        );
        let mut output = KshiftBuffer::EMPTY;
        assert_eq!(
            unsafe {
                kshift_ffi::kshift_client_execute_workflow_transition(
                    handle,
                    slice(&json),
                    5000,
                    ptr::null_mut(),
                    &mut output,
                )
            } as i32,
            0
        );
        let parsed = serde_json::from_slice::<ExecuteWorkflowTransitionResponse>(unsafe {
            std::slice::from_raw_parts(output.data, output.len)
        })
        .unwrap();
        assert_eq!(
            unsafe { kshift_ffi::kshift_buffer_free(&mut output) } as i32,
            0
        );
        assert_eq!(kshift_ffi::kshift_client_destroy(handle) as i32, 0);
        parsed
    })
    .await
    .unwrap();
    assert_eq!(ffi_outcome, result);
    drop(client);
    shutdown.cancel();
    server.await.unwrap().unwrap();
    db.cleanup().await;
}

/// Starts real services only on loopback and only on explicit invocation. The GUI/Swift
/// probe supplies a temporary rendezvous path (never a production credential).
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
#[ignore = "interactive SwiftUI / cross-adapter TLS fixture"]
async fn macos_cockpit_tls_fixture() {
    use contract::v1::{
        git_hub_service_server::GitHubServiceServer, kshift_service_server::KshiftServiceServer,
        workflow_service_server::WorkflowServiceServer,
    };
    use kshift_server::github::model::{
        GitHubObjectData, GitHubSourceCommentData, GitHubSourceDocumentData,
    };
    use std::{collections::HashMap, path::PathBuf};
    use tonic::transport::{Identity, Server, ServerTlsConfig};

    let ready = PathBuf::from(std::env::var_os("KSHIFT_WORKFLOW_FIXTURE_PATH").unwrap());
    let stopped = ready.with_extension("stop");
    let db = TestDatabase::create().await.expect("set TEST_DATABASE_URL");
    let mut h = Harness::new(&db).await;
    h.step(WorkflowAction::Start).await;
    h.intake(WorkflowTier::L1, false, &["macos", "ios"], false)
        .await;
    h.step(WorkflowAction::Submit).await;
    h.step(WorkflowAction::Complete).await;
    h.step(WorkflowAction::Start).await;
    h.review("cockpit").await;
    h.step(WorkflowAction::Submit).await;
    assert_eq!(h.state.revision, 5);
    sqlx::query("UPDATE kshift.github_external_object SET title='Local TLS Discussion',author_login='fixture-author',external_updated_at=now() WHERE id=$1")
        .bind(h.discussion_id).execute(&db.pool).await.unwrap();
    *h.source.workflow_document.lock().unwrap() = Some(GitHubSourceDocumentData {
        object: GitHubObjectData {
            kind: domain::integration::GitHubObjectKind::Discussion,
            external_object_id: "D_test".into(),
            parent_external_object_id: None,
            source_version: "source-v1".into(),
            title: Some("Local TLS Discussion".into()),
            workflow_state: Some("open".into()),
            author_login: Some("fixture-author".into()),
            source_url: "https://github.com/wyz541/Kshift/discussions/1".into(),
            external_updated_at: Some(chrono::Utc::now()),
            metadata: serde_json::json!({"number": 1}),
            is_truncated: false,
        },
        body_markdown: "This Discussion body came from the local WorkflowService fixture.".into(),
        body_is_truncated: false,
        comments_are_truncated: false,
        provider_comment_count: Some(1),
        comments: vec![GitHubSourceCommentData {
            external_comment_id: "fixture-comment".into(),
            parent_external_comment_id: None,
            author_login: Some("fixture-reviewer".into()),
            body_markdown: "Provider comment in stored order.".into(),
            is_truncated: false,
            source_created_at: Some(chrono::Utc::now()),
            source_updated_at: None,
            provider_position: 0,
            source_url: Some(
                "https://github.com/wyz541/Kshift/discussions/1#fixture-comment".into(),
            ),
        }],
        next_cursor: None,
        exhausted: true,
    });

    // A visible project without a Workflow verifies that changing the host's
    // selected project doesn't reuse the previous project's instance or ID.
    let empty_project = Uuid::new_v4();
    sqlx::query("INSERT INTO kshift.project (id,workspace_id,name,time_zone,current_revision,created_by,created_at,updated_at) VALUES ($1,$2,'Workflow empty','UTC',1,$3,now(),now())")
        .bind(empty_project).bind(crate::common::test_workspace_id()).bind(h.owner).execute(&db.pool).await.unwrap();
    sqlx::query("INSERT INTO kshift.project_member (project_id,user_id,role,created_at,updated_at) VALUES ($1,$2,'admin',now(),now())")
        .bind(empty_project).bind(h.owner).execute(&db.pool).await.unwrap();

    let plan = super::TestApi::create(
        db.pool.clone(),
        HashMap::from([(h.owner, OWNER.to_owned())]),
    );
    let tls = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/tls");
    let cert = std::fs::read(tls.join("server.pem")).unwrap();
    let key = std::fs::read(tls.join("server-key.pem")).unwrap();
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let endpoint = format!("https://{}", listener.local_addr().unwrap());
    let shutdown = CancellationToken::new();
    let server = tokio::spawn(
        Server::builder()
            .tls_config(ServerTlsConfig::new().identity(Identity::from_pem(cert, key)))
            .unwrap()
            .add_service(WorkflowServiceServer::new(h.api.clone()))
            .add_service(GitHubServiceServer::new(h.app.clone()))
            .add_service(KshiftServiceServer::new(plan.api))
            .serve_with_incoming_shutdown(
                tokio_stream::wrappers::TcpListenerStream::new(listener),
                shutdown.clone().cancelled_owned(),
            ),
    );
    let rendezvous = serde_json::json!({"endpoint": endpoint, "projectID": h.selector.project_id, "workflowID": h.selector.workflow_id, "emptyProjectID": empty_project});
    let tmp = ready.with_extension("tmp");
    std::fs::write(&tmp, rendezvous.to_string()).unwrap();
    std::fs::rename(tmp, ready).unwrap();
    println!(
        "WorkflowService TLS/PostgreSQL fixture ready (registered workflow r5, plus empty project)"
    );
    for _ in 0..1_800 {
        if stopped.exists() {
            break;
        }
        tokio::time::sleep(Duration::from_millis(200)).await;
    }
    shutdown.cancel();
    server.await.unwrap().unwrap();
    db.cleanup().await;
}

mod repo_binding;
