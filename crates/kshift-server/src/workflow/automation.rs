//! Policy-authorized, non-interactive Workflow Automation runtime.
use super::*;
use crate::{auth::AutomationAuthenticator, core_workflow_api as core, github::repository};
use chrono::{DateTime, Utc};
use contract::{
    v1::workflow_automation_service_server::WorkflowAutomationService,
    workflow::{delivery_template_pin, discussion_writeback},
};
use prost::Message;
use sha2::{Digest, Sha256};
use sqlx::FromRow;
use tonic::{Request, Response, Status};

const COMMAND_DOMAIN: &[u8] = b"kshift.workflow.automation.command.v1\0";
const IMPACT_DOMAIN: &[u8] = b"kshift.workflow.automation.impact.v1\0";
const ROLE_PRODUCT: i32 = WorkflowRole::Product as i32;

#[derive(Clone)]
pub struct WorkflowAutomationApi {
    pool: PgPool,
    auth: AutomationAuthenticator,
    provider_freshness_seconds: i64,
    tls: bool,
}

#[derive(Clone, Copy, Debug)]
struct AutomationKey {
    project: Uuid,
    workflow: Uuid,
    binding: Uuid,
}

#[derive(Clone, Debug)]
struct ParsedCommand {
    key: AutomationKey,
    intent_id: Uuid,
    client_id: Uuid,
    command_id: Uuid,
    policy_id: Uuid,
    policy_epoch: u64,
    expected_source_version: String,
    ttl_seconds: i64,
    transition: WorkflowTransitionRequest,
    sha256: [u8; 32],
}

#[derive(FromRow)]
struct PolicyRow {
    id: Uuid,
    principal_id: Uuid,
    binding_id: Uuid,
    github_identity_id: Uuid,
    template_key: String,
    template_version: i32,
    template_sha256: Vec<u8>,
    mode: String,
    epoch: i64,
    max_executions: i32,
    max_pending_intents: i32,
    max_per_minute: i32,
    max_intent_ttl_seconds: i32,
    expires_at: Option<DateTime<Utc>>,
}

#[derive(FromRow)]
struct PrincipalRow {
    id: Uuid,
    service_actor_id: Uuid,
    workflow_role: i32,
    active: bool,
    revoked_at: Option<DateTime<Utc>>,
}

#[derive(FromRow)]
struct GithubIdentityRow {
    id: Uuid,
    github_identity: String,
    active: bool,
    revoked_at: Option<DateTime<Utc>>,
}

#[derive(FromRow)]
struct ObservationRow {
    observation_id: Uuid,
    project_id: Uuid,
    workflow_id: Uuid,
    principal_id: Uuid,
    policy_id: Uuid,
    policy_epoch: i64,
    intent_id: Uuid,
    client_id: Uuid,
    command_id: Uuid,
    command_sha256: Vec<u8>,
    first_seen_at: DateTime<Utc>,
    expires_at: DateTime<Utc>,
    state: i32,
}

struct Context {
    principal: PrincipalRow,
    policy: PolicyRow,
    github_identity: GithubIdentityRow,
}

struct Budget {
    value: WorkflowAutomationBudget,
    executions: i64,
    pending: i64,
    per_minute: i64,
}

type ExistingIntentRow = (Uuid, Vec<u8>, Vec<u8>, Vec<u8>, String);
type PendingIntentRow = (Uuid, Vec<u8>, Vec<u8>, DateTime<Utc>, i32);

fn digest(domain: &[u8], bytes: &[u8]) -> [u8; 32] {
    let mut hash = Sha256::new();
    hash.update(domain);
    hash.update(bytes);
    hash.finalize().into()
}

fn parse_command(value: Option<WorkflowAutomationCommand>) -> Result<ParsedCommand> {
    let command = value.ok_or_else(|| bad("automation command is required"))?;
    if command.expected_revision != 0
        || command.action() != WorkflowAction::Start
        || command.source.as_ref().is_none_or(|source| {
            source.stage() != WorkflowStage::RequirementsIntake || source.attempt != 1
        })
        || !(1..=300).contains(&command.intent_ttl_seconds)
        || !bounded(&command.expected_source_version, 256)
    {
        return Err(bad("automation command is outside the frozen allowlist"));
    }
    let encoded = command.encode_to_vec();
    let sha256 = digest(COMMAND_DOMAIN, &encoded);
    let transition = WorkflowTransitionRequest {
        client_id: command.client_id.clone(),
        command_id: command.command_id.clone(),
        expected_revision: command.expected_revision,
        source: command.source,
        action: command.action,
        rollback_target: None,
        reason: None,
    };
    Ok(ParsedCommand {
        key: AutomationKey {
            project: id(&command.project_id)?,
            workflow: id(&command.workflow_id)?,
            binding: id(&command.binding_id)?,
        },
        intent_id: id(&command.intent_id)?,
        client_id: id(&command.client_id)?,
        command_id: id(&command.command_id)?,
        policy_id: id(&command.expected_policy_id)?,
        policy_epoch: command.expected_policy_epoch,
        expected_source_version: command.expected_source_version,
        ttl_seconds: i64::from(command.intent_ttl_seconds),
        transition,
        sha256,
    })
}

fn key_from_workflow(project: Uuid, workflow: Uuid, binding: Uuid) -> Key {
    let _ = binding;
    Key { project, workflow }
}

impl WorkflowAutomationApi {
    pub fn new(
        pool: PgPool,
        auth: AutomationAuthenticator,
        provider_freshness: std::time::Duration,
    ) -> Self {
        Self {
            pool,
            auth,
            provider_freshness_seconds: i64::try_from(provider_freshness.as_secs())
                .unwrap_or(i64::MAX),
            tls: false,
        }
    }

    pub fn with_tls(mut self) -> Self {
        self.tls = true;
        self
    }

    fn principal<T>(&self, request: &Request<T>) -> Result<Uuid> {
        self.auth.authenticate_metadata(request.metadata())
    }

    async fn database_clock(tx: &mut Tx<'_>) -> Result<DateTime<Utc>> {
        sqlx::query_scalar("SELECT clock_timestamp()")
            .fetch_one(&mut **tx)
            .await
            .map_err(db)
    }

    async fn lock_command(tx: &mut Tx<'_>, command: &ParsedCommand) -> Result<()> {
        sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))")
            .bind(format!(
                "workflow-automation:{}:{}:{}:{}",
                command.key.project, command.key.workflow, command.client_id, command.command_id
            ))
            .execute(&mut **tx)
            .await
            .map_err(db)?;
        Ok(())
    }

    async fn audit(
        tx: &mut Tx<'_>,
        command: &ParsedCommand,
        context: &Context,
        outcome: &str,
    ) -> Result<()> {
        sqlx::query("INSERT INTO kshift.workflow_automation_audit(id,project_id,workflow_id,principal_id,policy_id,policy_epoch,client_id,command_id,command_sha256,outcome) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)")
            .bind(Uuid::new_v4())
            .bind(command.key.project)
            .bind(command.key.workflow)
            .bind(context.principal.id)
            .bind(context.policy.id)
            .bind(context.policy.epoch)
            .bind(command.client_id)
            .bind(command.command_id)
            .bind(command.sha256.as_slice())
            .bind(outcome)
            .execute(&mut **tx)
            .await
            .map_err(db)?;
        Ok(())
    }

    async fn load_context(
        tx: &mut Tx<'_>,
        project: Uuid,
        principal_id: Uuid,
        allow_inactive_policy: bool,
    ) -> Result<Context> {
        sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended('workflow-automation-policy:' || $1::uuid::text, 0))")
            .bind(project)
            .execute(&mut **tx)
            .await
            .map_err(db)?;
        let policy: Option<PolicyRow> = sqlx::query_as(
            "SELECT id,principal_id,binding_id,github_identity_id,template_key,template_version,template_sha256,mode,epoch,max_executions,max_pending_intents,max_per_minute,max_intent_ttl_seconds,expires_at FROM kshift.workflow_automation_policy WHERE project_id=$1",
        )
        .bind(project)
        .fetch_optional(&mut **tx)
        .await
        .map_err(db)?;
        let policy = policy.ok_or_else(|| precondition("automation_policy_missing"))?;
        if policy.principal_id != principal_id {
            return Err(ApiError::PermissionDenied);
        }
        let now = Self::database_clock(tx).await?;
        if !allow_inactive_policy && policy.expires_at.is_some_and(|expires| expires <= now) {
            return Err(precondition("automation_policy_expired"));
        }
        sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended('workflow-automation-principal:' || $1::uuid::text, 0))")
            .bind(principal_id)
            .execute(&mut **tx)
            .await
            .map_err(db)?;
        let principal: Option<PrincipalRow> = sqlx::query_as(
            "SELECT id,service_actor_id,workflow_role,active,revoked_at FROM kshift.workflow_automation_principal WHERE id=$1 AND project_id=$2",
        )
        .bind(principal_id)
        .bind(project)
        .fetch_optional(&mut **tx)
        .await
        .map_err(db)?;
        let principal = principal.ok_or(ApiError::PermissionDenied)?;
        if !principal.active
            || principal.revoked_at.is_some()
            || principal.workflow_role != ROLE_PRODUCT
        {
            return Err(precondition("automation_principal_revoked"));
        }
        sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended('workflow-automation-identity:' || $1::uuid::text, 0))")
            .bind(policy.github_identity_id)
            .execute(&mut **tx)
            .await
            .map_err(db)?;
        let github_identity: Option<GithubIdentityRow> = sqlx::query_as(
            "SELECT id,github_identity,active,revoked_at FROM kshift.workflow_automation_github_identity WHERE id=$1 AND project_id=$2 AND principal_id=$3",
        )
        .bind(policy.github_identity_id)
        .bind(project)
        .bind(principal_id)
        .fetch_optional(&mut **tx)
        .await
        .map_err(db)?;
        let github_identity =
            github_identity.ok_or_else(|| precondition("automation_bot_identity_missing"))?;
        if !github_identity.active || github_identity.revoked_at.is_some() {
            return Err(precondition("automation_bot_identity_revoked"));
        }
        sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended('workflow-automation-grant:' || $1::uuid::text || ':' || $2::uuid::text, 0))")
            .bind(principal_id)
            .bind(policy.binding_id)
            .execute(&mut **tx)
            .await
            .map_err(db)?;
        let grant: bool = sqlx::query_scalar(
            "SELECT EXISTS(SELECT 1 FROM kshift.workflow_automation_binding_grant WHERE principal_id=$1 AND project_id=$2 AND binding_id=$3 AND revoked_at IS NULL)",
        )
        .bind(principal_id)
        .bind(project)
        .bind(policy.binding_id)
        .fetch_one(&mut **tx)
        .await
        .map_err(db)?;
        if !grant {
            return Err(precondition("automation_binding_not_granted"));
        }
        Ok(Context {
            principal,
            policy,
            github_identity,
        })
    }

    fn policy_mode(policy: &PolicyRow) -> std::result::Result<i32, ApiError> {
        match policy.mode.as_str() {
            "observe" => Ok(WorkflowAutomationPolicyMode::Observe as i32),
            "enforce" => Ok(WorkflowAutomationPolicyMode::Enforce as i32),
            "suspended" => Ok(WorkflowAutomationPolicyMode::Suspended as i32),
            _ => Err(ApiError::Internal),
        }
    }

    async fn history_was_enforced(tx: &mut Tx<'_>, policy_id: Uuid, epoch: u64) -> Result<bool> {
        let epoch = i64::try_from(epoch).map_err(|_| bad("policy epoch out of range"))?;
        sqlx::query_scalar("SELECT EXISTS(SELECT 1 FROM kshift.workflow_automation_policy_history WHERE policy_id=$1 AND epoch=$2 AND mode='enforce')")
            .bind(policy_id)
            .bind(epoch)
            .fetch_one(&mut **tx)
            .await
            .map_err(db)
    }

    async fn state_without_lock(
        tx: &mut Tx<'_>,
        key: Key,
    ) -> Result<(WorkflowState, Option<WorkflowIntakeMetadata>)> {
        let (snapshot, previous): (Vec<u8>, Option<Vec<u8>>) = sqlx::query_as(
            "SELECT snapshot,last_locked_intake FROM kshift.workflow_instance WHERE project_id=$1 AND id=$2",
        )
        .bind(key.project)
        .bind(key.workflow)
        .fetch_optional(&mut **tx)
        .await
        .map_err(db)?
        .ok_or_else(|| ApiError::NotFound("workflow not found".into()))?;
        let state = decode(snapshot)?;
        validate_active_state(&state).map_err(|_| ApiError::Internal)?;
        Ok((state, previous.map(decode).transpose()?))
    }

    async fn lock_discussion(
        tx: &mut Tx<'_>,
        state: &WorkflowState,
        key: AutomationKey,
    ) -> Result<()> {
        let discussion = state.discussion.as_ref().ok_or(ApiError::Internal)?;
        let locked: Option<Uuid> = sqlx::query_scalar(
            "SELECT id FROM kshift.github_external_object WHERE binding_id=$1 AND kind='discussion' AND external_object_id=$2 AND visibility='visible' AND tombstoned_at IS NULL FOR SHARE",
        )
        .bind(key.binding)
        .bind(&discussion.external_object_id)
        .fetch_optional(&mut **tx)
        .await
        .map_err(db)?;
        if locked.is_none() {
            return Err(precondition("automation_discussion_not_available"));
        }
        Ok(())
    }

    async fn source(
        &self,
        tx: &mut Tx<'_>,
        state: &WorkflowState,
        key: AutomationKey,
    ) -> Result<(String, u64)> {
        let discussion = state.discussion.as_ref().ok_or(ApiError::Internal)?;
        if id(&discussion.binding_id)? != key.binding {
            return Err(precondition("automation_binding_mismatch"));
        }
        let source_version: String = sqlx::query_scalar(
            "SELECT o.source_version FROM kshift.github_external_object o JOIN kshift.github_project_binding b ON b.id=o.binding_id JOIN kshift.github_connection c ON c.id=b.connection_id WHERE b.id=$1 AND b.project_id=$2 AND o.kind='discussion' AND o.external_object_id=$3 AND b.state='enabled' AND c.state='active' AND o.visibility='visible' AND NOT o.is_truncated AND o.freshness='fresh' AND b.freshness='fresh' AND o.last_synced_at >= clock_timestamp()-make_interval(secs => $4::double precision) AND b.last_success_at >= clock_timestamp()-make_interval(secs => $4::double precision) FOR SHARE OF o,b,c",
        )
        .bind(key.binding)
        .bind(key.project)
        .bind(&discussion.external_object_id)
        .bind(self.provider_freshness_seconds as f64)
        .fetch_optional(&mut **tx)
        .await
        .map_err(db)?
        .ok_or_else(|| precondition("automation_discussion_not_fresh"))?;
        Ok((source_version, 0))
    }

    async fn load_binding(
        tx: &mut Tx<'_>,
        key: AutomationKey,
    ) -> Result<repository::BindingRecord> {
        repository::locked_imported_binding(tx, key.project, Some(key.binding)).await
    }

    async fn budget(
        tx: &mut Tx<'_>,
        context: &Context,
        exclude_intent: Option<Uuid>,
    ) -> Result<Budget> {
        let executions: i64 = sqlx::query_scalar(
            "SELECT count(*) FROM kshift.workflow_automation_receipt WHERE policy_id=$1",
        )
        .bind(context.policy.id)
        .fetch_one(&mut **tx)
        .await
        .map_err(db)?;
        let pending_intents: i64 = sqlx::query_scalar(
            "SELECT count(*) FROM kshift.workflow_automation_intent WHERE policy_id=$1 AND state=1 AND ($2::uuid IS NULL OR intent_id <> $2)",
        )
        .bind(context.policy.id).bind(exclude_intent)
        .fetch_one(&mut **tx)
        .await
        .map_err(db)?;
        let pending_observations: i64 = sqlx::query_scalar(
            "SELECT count(*) FROM kshift.workflow_automation_recovery_observation WHERE policy_id=$1 AND state=1",
        )
        .bind(context.policy.id)
        .fetch_one(&mut **tx)
        .await
        .map_err(db)?;
        let pending = pending_intents + pending_observations;
        let per_minute: i64 = sqlx::query_scalar("SELECT count(*) FROM kshift.workflow_automation_intent WHERE policy_id=$1 AND prepared_at > clock_timestamp()-interval '1 minute'").bind(context.policy.id).fetch_one(&mut **tx).await.map_err(db)?;
        Ok(Budget {
            value: WorkflowAutomationBudget {
                max_executions: context.policy.max_executions as u32,
                executions_remaining: (context.policy.max_executions as i64 - executions).max(0)
                    as u32,
                max_pending_intents: context.policy.max_pending_intents as u32,
                pending_intents: pending as u32,
                policy_expires_at_unix_seconds: context
                    .policy
                    .expires_at
                    .map_or(0, |value| value.timestamp()),
            },
            executions,
            pending,
            per_minute,
        })
    }

    fn impact(
        &self,
        context: &Context,
        state: &WorkflowState,
        evaluated: &core::Evaluation,
        source_version: String,
        binding_version: u64,
        budget: &Budget,
    ) -> WorkflowAutomationImpact {
        WorkflowAutomationImpact {
            decision: Some(evaluated.decision.clone()),
            automation_principal_id: context.principal.id.to_string(),
            workflow_role: ROLE_PRODUCT,
            policy_id: context.policy.id.to_string(),
            policy_epoch: context.policy.epoch as u64,
            policy_mode: Self::policy_mode(&context.policy).unwrap_or_default(),
            discussion: state.discussion.clone(),
            discussion_source_version: source_version,
            binding_version,
            budget: Some(budget.value),
            authorization_basis: WorkflowAuthorizationBasis::AutomationPolicy as i32,
        }
    }

    fn observation(
        row: &ObservationRow,
        context: &Context,
    ) -> WorkflowAutomationRecoveryObservation {
        WorkflowAutomationRecoveryObservation {
            observation_id: row.observation_id.to_string(),
            intent_id: row.intent_id.to_string(),
            project_id: row.project_id.to_string(),
            workflow_id: row.workflow_id.to_string(),
            automation_principal_id: row.principal_id.to_string(),
            policy_id: row.policy_id.to_string(),
            policy_epoch: row.policy_epoch as u64,
            client_id: row.client_id.to_string(),
            command_id: row.command_id.to_string(),
            command_sha256: row.command_sha256.clone(),
            first_seen_at_unix_seconds: row.first_seen_at.timestamp(),
            expires_at_unix_seconds: row.expires_at.timestamp(),
            state: row.state,
            authorization_basis: WorkflowAuthorizationBasis::AutomationPolicy as i32,
            automation: Some(WorkflowAutomationAttribution {
                principal_id: row.principal_id.to_string(),
                policy_id: row.policy_id.to_string(),
                policy_epoch: row.policy_epoch as u64,
                workflow_role: ROLE_PRODUCT,
                github_bot_identity: context.github_identity.github_identity.clone(),
            }),
        }
    }

    fn intent(row: &IntentResponseRow) -> WorkflowAutomationIntent {
        WorkflowAutomationIntent {
            intent_id: row.intent_id.to_string(),
            project_id: row.project_id.to_string(),
            workflow_id: row.workflow_id.to_string(),
            automation_principal_id: row.principal_id.to_string(),
            policy_id: row.policy_id.to_string(),
            policy_epoch: row.policy_epoch as u64,
            command_sha256: row.command_sha256.clone(),
            prepared_at_unix_seconds: row.prepared_at.timestamp(),
            expires_at_unix_seconds: row.expires_at.timestamp(),
            state: row.state,
            workflow_role: row.workflow_role,
            authorization_basis: WorkflowAuthorizationBasis::AutomationPolicy as i32,
        }
    }

    pub async fn prepare(
        &self,
        principal_id: Uuid,
        request: PrepareAutomatedWorkflowTransitionRequest,
    ) -> Result<PrepareAutomatedWorkflowTransitionResponse> {
        if !self.tls {
            return Err(precondition("automation_requires_tls"));
        }
        let command = parse_command(request.command)?;
        let mut tx = self.pool.begin().await.map_err(db)?;
        Self::lock_command(&mut tx, &command).await?;
        let context = Self::load_context(&mut tx, command.key.project, principal_id, false).await?;
        if context.policy.id != command.policy_id
            || context.policy.epoch as u64 != command.policy_epoch
        {
            return Err(precondition("automation_epoch_changed"));
        }
        if context.policy.template_key != delivery_template_pin().key
            || context.policy.template_version != delivery_template_pin().version as i32
            || context.policy.template_sha256 != delivery_template_pin().content_sha256
        {
            return Err(precondition("automation_template_pin_changed"));
        }
        let binding = Self::load_binding(&mut tx, command.key).await?;
        let (preview_state, _previous) = Self::state_without_lock(
            &mut tx,
            key_from_workflow(
                command.key.project,
                command.key.workflow,
                command.key.binding,
            ),
        )
        .await?;
        let (source_version, _) = self.source(&mut tx, &preview_state, command.key).await?;
        let (state, previous) = state(
            &mut tx,
            key_from_workflow(
                command.key.project,
                command.key.workflow,
                command.key.binding,
            ),
            true,
        )
        .await?;
        if state.revision != command.transition.expected_revision
            || state.discussion.as_ref() != preview_state.discussion.as_ref()
        {
            return Err(precondition("automation_revision_conflict"));
        }
        let mut roster = roster(&mut tx, command.key.project).await?;
        roster.insert(
            ROLE_PRODUCT,
            Principal {
                actor: context.principal.service_actor_id,
                human: false,
            },
        );
        let evaluated = core::evaluate(
            &state,
            &command.transition,
            previous.as_ref(),
            &roster,
            context.principal.service_actor_id,
            &[],
        );
        if !s3::protected_edge(&state, &command.transition, &evaluated.decision) {
            let mut decision = evaluated.decision;
            decision.allowed = false;
            decision.reasons.push("automation_edge_denied".into());
            let budget = Self::budget(&mut tx, &context, None).await?;
            return Ok(PrepareAutomatedWorkflowTransitionResponse {
                impact: Some(self.impact(
                    &context,
                    &state,
                    &core::Evaluation {
                        decision,
                        actor: None,
                        next: None,
                    },
                    source_version.clone(),
                    binding.version,
                    &budget,
                )),
                impact_sha256: digest(IMPACT_DOMAIN, b"denied").to_vec(),
                intent: None,
            });
        }
        let budget = Self::budget(&mut tx, &context, None).await?;
        if budget.executions >= i64::from(context.policy.max_executions)
            || budget.pending >= i64::from(context.policy.max_pending_intents)
            || budget.per_minute >= i64::from(context.policy.max_per_minute)
        {
            return Err(ApiError::ResourceExhausted(
                "automation_limit_reached".into(),
            ));
        }
        let impact = self.impact(
            &context,
            &state,
            &evaluated,
            source_version.clone(),
            binding.version,
            &budget,
        );
        let impact_sha256 = digest(IMPACT_DOMAIN, &impact.encode_to_vec());
        let impact_sha256_vec = impact_sha256.to_vec();
        let existing: Option<ExistingIntentRow> = sqlx::query_as(
            "SELECT intent_id,command_sha256,impact,impact_sha256,state::text FROM kshift.workflow_automation_intent WHERE project_id=$1 AND workflow_id=$2 AND client_id=$3 AND command_id=$4",
        )
        .bind(command.key.project)
        .bind(command.key.workflow)
        .bind(command.client_id)
        .bind(command.command_id)
        .fetch_optional(&mut *tx)
        .await
        .map_err(db)?;
        if let Some((intent_id, stored_command, stored_impact, stored_impact_sha256, state)) =
            existing
        {
            if intent_id != command.intent_id || stored_command != command.sha256 {
                return Err(ApiError::AlreadyExists(
                    "automation_command_collision".into(),
                ));
            }
            if state == "3" {
                return Err(precondition("automation_command_closed_uncommitted"));
            }
            let response: IntentResponseRow = sqlx::query_as(
                "SELECT intent_id,project_id,workflow_id,principal_id,policy_id,policy_epoch,command_sha256,prepared_at,expires_at,state,workflow_role FROM kshift.workflow_automation_intent WHERE intent_id=$1",
            ).bind(intent_id).fetch_one(&mut *tx).await.map_err(db)?;
            return Ok(PrepareAutomatedWorkflowTransitionResponse {
                impact: Some(decode(stored_impact)?),
                impact_sha256: stored_impact_sha256,
                intent: Some(Self::intent(&response)),
            });
        }
        let observation_state: Option<i32> = sqlx::query_scalar("SELECT state FROM kshift.workflow_automation_recovery_observation WHERE project_id=$1 AND workflow_id=$2 AND client_id=$3 AND command_id=$4").bind(command.key.project).bind(command.key.workflow).bind(command.client_id).bind(command.command_id).fetch_optional(&mut *tx).await.map_err(db)?;
        if observation_state == Some(1) {
            return Err(precondition("automation_recovery_observation_pending"));
        }
        if observation_state == Some(2) {
            return Err(precondition("automation_command_closed_uncommitted"));
        }
        let prepared_at = Self::database_clock(&mut tx).await?;
        let expires_at = prepared_at
            + chrono::Duration::seconds(
                command
                    .ttl_seconds
                    .min(i64::from(context.policy.max_intent_ttl_seconds)),
            );
        if context.policy.mode == "observe" {
            Self::audit(&mut tx, &command, &context, "observe_plan").await?;
            tx.commit().await.map_err(db)?;
            return Ok(PrepareAutomatedWorkflowTransitionResponse {
                impact: Some(impact),
                impact_sha256: impact_sha256_vec,
                intent: None,
            });
        }
        if context.policy.mode != "enforce" {
            return Err(precondition(if context.policy.mode == "suspended" {
                "automation_policy_suspended"
            } else {
                "automation_policy_missing"
            }));
        }
        sqlx::query("INSERT INTO kshift.workflow_automation_intent(intent_id,project_id,workflow_id,binding_id,principal_id,policy_id,policy_epoch,client_id,command_id,command_sha256,impact_sha256,impact,expected_revision,source_stage,source_attempt,expected_source_version,binding_version,workflow_role,authorization_basis,prepared_at,expires_at,state) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,2,$19,$20,1)")
            .bind(command.intent_id).bind(command.key.project).bind(command.key.workflow).bind(command.key.binding)
            .bind(context.principal.id).bind(context.policy.id).bind(context.policy.epoch)
            .bind(command.client_id).bind(command.command_id).bind(command.sha256.as_slice()).bind(impact_sha256.as_slice())
            .bind(impact.encode_to_vec()).bind(command.transition.expected_revision as i64).bind(WorkflowStage::RequirementsIntake as i32).bind(1_i64)
            .bind(&command.expected_source_version).bind(binding.version as i64).bind(ROLE_PRODUCT).bind(prepared_at).bind(expires_at)
            .execute(&mut *tx).await.map_err(db)?;
        let intent = WorkflowAutomationIntent {
            intent_id: command.intent_id.to_string(),
            project_id: command.key.project.to_string(),
            workflow_id: command.key.workflow.to_string(),
            automation_principal_id: context.principal.id.to_string(),
            policy_id: context.policy.id.to_string(),
            policy_epoch: context.policy.epoch as u64,
            command_sha256: command.sha256.to_vec(),
            prepared_at_unix_seconds: prepared_at.timestamp(),
            expires_at_unix_seconds: expires_at.timestamp(),
            state: WorkflowAutomationIntentState::Prepared as i32,
            workflow_role: ROLE_PRODUCT,
            authorization_basis: WorkflowAuthorizationBasis::AutomationPolicy as i32,
        };
        tx.commit().await.map_err(db)?;
        Ok(PrepareAutomatedWorkflowTransitionResponse {
            impact: Some(impact),
            impact_sha256: impact_sha256_vec,
            intent: Some(intent),
        })
    }

    pub async fn execute(
        &self,
        principal_id: Uuid,
        request: ExecuteAutomatedWorkflowTransitionRequest,
    ) -> Result<ExecuteAutomatedWorkflowTransitionResponse> {
        if !self.tls {
            return Err(precondition("automation_requires_tls"));
        }
        let command = parse_command(request.command)?;
        if request.impact_sha256.len() != 32 {
            return Err(bad("impact_sha256 must be 32 bytes"));
        }
        let mut tx = self.pool.begin().await.map_err(db)?;
        Self::lock_command(&mut tx, &command).await?;
        let context = Self::load_context(&mut tx, command.key.project, principal_id, false).await?;
        if context.policy.id != command.policy_id
            || context.policy.epoch as u64 != command.policy_epoch
        {
            return Err(precondition("automation_epoch_changed"));
        }
        if context.policy.mode == "suspended" {
            return Err(precondition("automation_policy_suspended"));
        }
        if context.policy.mode != "enforce" {
            return Err(precondition("automation_policy_not_enforced"));
        }
        let binding = Self::load_binding(&mut tx, command.key).await?;
        let (preview_state, _previous) = Self::state_without_lock(
            &mut tx,
            key_from_workflow(
                command.key.project,
                command.key.workflow,
                command.key.binding,
            ),
        )
        .await?;
        Self::lock_discussion(&mut tx, &preview_state, command.key).await?;
        let (state, previous) = state(
            &mut tx,
            key_from_workflow(
                command.key.project,
                command.key.workflow,
                command.key.binding,
            ),
            true,
        )
        .await?;
        let receipt: Option<Vec<u8>> = sqlx::query_scalar("SELECT response FROM kshift.workflow_automation_receipt WHERE project_id=$1 AND workflow_id=$2 AND client_id=$3 AND command_id=$4")
            .bind(command.key.project).bind(command.key.workflow).bind(command.client_id).bind(command.command_id).fetch_optional(&mut *tx).await.map_err(db)?;
        if let Some(response) = receipt {
            return decode(response);
        }
        let closed: Option<Vec<u8>> = sqlx::query_scalar("SELECT response FROM kshift.workflow_automation_closed_uncommitted WHERE project_id=$1 AND workflow_id=$2 AND client_id=$3 AND command_id=$4")
            .bind(command.key.project).bind(command.key.workflow).bind(command.client_id).bind(command.command_id).fetch_optional(&mut *tx).await.map_err(db)?;
        if closed.is_some() {
            return Err(precondition("automation_command_closed_uncommitted"));
        }
        let observation_state: Option<i32> = sqlx::query_scalar("SELECT state FROM kshift.workflow_automation_recovery_observation WHERE project_id=$1 AND workflow_id=$2 AND client_id=$3 AND command_id=$4").bind(command.key.project).bind(command.key.workflow).bind(command.client_id).bind(command.command_id).fetch_optional(&mut *tx).await.map_err(db)?;
        if observation_state == Some(1) {
            return Err(precondition("automation_recovery_observation_pending"));
        }
        if observation_state == Some(2) {
            return Err(precondition("automation_command_closed_uncommitted"));
        }
        let intent: Option<PendingIntentRow> = sqlx::query_as("SELECT intent_id,command_sha256,impact_sha256,expires_at,state FROM kshift.workflow_automation_intent WHERE project_id=$1 AND workflow_id=$2 AND client_id=$3 AND command_id=$4")
            .bind(command.key.project).bind(command.key.workflow).bind(command.client_id).bind(command.command_id).fetch_optional(&mut *tx).await.map_err(db)?;
        let (intent_id, stored_command, stored_impact, expires_at, intent_state) =
            intent.ok_or_else(|| precondition("automation_intent_missing"))?;
        if intent_id != command.intent_id
            || stored_command != command.sha256
            || stored_impact != request.impact_sha256
        {
            return Err(ApiError::AlreadyExists(
                "automation_command_collision".into(),
            ));
        }
        if intent_state != WorkflowAutomationIntentState::Prepared as i32 {
            return Err(precondition("automation_intent_not_prepared"));
        }
        if expires_at <= Self::database_clock(&mut tx).await? {
            return Err(precondition("automation_intent_expired"));
        }
        let (source_version, _) = self.source(&mut tx, &state, command.key).await?;
        if source_version != command.expected_source_version {
            return Err(precondition("automation_source_version_changed"));
        }
        let mut roster = roster(&mut tx, command.key.project).await?;
        roster.insert(
            ROLE_PRODUCT,
            Principal {
                actor: context.principal.service_actor_id,
                human: false,
            },
        );
        let evaluated = core::evaluate(
            &state,
            &command.transition,
            previous.as_ref(),
            &roster,
            context.principal.service_actor_id,
            &[],
        );
        if !evaluated.decision.allowed
            || !s3::protected_edge(&state, &command.transition, &evaluated.decision)
        {
            return Ok(ExecuteAutomatedWorkflowTransitionResponse {
                decision: Some(evaluated.decision),
                ..Default::default()
            });
        }
        let budget = Self::budget(&mut tx, &context, Some(command.intent_id)).await?;
        let impact = self.impact(
            &context,
            &state,
            &evaluated,
            source_version,
            binding.version,
            &budget,
        );
        if digest(IMPACT_DOMAIN, &impact.encode_to_vec()).as_slice()
            != request.impact_sha256.as_slice()
        {
            return Err(precondition("automation_impact_changed"));
        }
        let next = evaluated
            .next
            .ok_or_else(|| precondition("automation_not_applicable"))?;
        let event_id = Uuid::new_v4();
        let now = Self::database_clock(&mut tx).await?;
        let record = WorkflowTransitionRecord {
            workflow_id: next.workflow_id.clone(),
            event_id: event_id.to_string(),
            revision: next.revision,
            template: next.template.clone(),
            request: Some(command.transition.clone()),
            actor: None,
            from_status: core::frontier(&state).status,
            to_status: evaluated
                .decision
                .edge
                .as_ref()
                .ok_or(ApiError::Internal)?
                .to,
            destination: evaluated.decision.destination,
            evidence: Vec::new(),
            rollback: evaluated.decision.rollback.clone(),
            occurred_at: Some(prost_types::Timestamp {
                seconds: now.timestamp(),
                nanos: now.timestamp_subsec_nanos() as i32,
            }),
            source_facts: Vec::new(),
            gate_results: evaluated.decision.gates.clone(),
            authorization_basis: WorkflowAuthorizationBasis::AutomationPolicy as i32,
            automation: Some(WorkflowAutomationAttribution {
                principal_id: context.principal.id.to_string(),
                policy_id: context.policy.id.to_string(),
                policy_epoch: context.policy.epoch as u64,
                workflow_role: ROLE_PRODUCT,
                github_bot_identity: context.github_identity.github_identity.clone(),
            }),
        };
        let writeback = discussion_writeback(&next, &record).map_err(|_| ApiError::Internal)?;
        let receipt_id = Uuid::new_v4();
        let receipt = WorkflowAutomationReceipt {
            receipt_id: receipt_id.to_string(),
            intent_id: command.intent_id.to_string(),
            project_id: command.key.project.to_string(),
            workflow_id: command.key.workflow.to_string(),
            automation_principal_id: context.principal.id.to_string(),
            policy_id: context.policy.id.to_string(),
            policy_epoch: context.policy.epoch as u64,
            client_id: command.client_id.to_string(),
            command_id: command.command_id.to_string(),
            command_sha256: command.sha256.to_vec(),
            impact_sha256: request.impact_sha256.clone(),
            revision: next.revision,
            event_id: event_id.to_string(),
            committed_at_unix_seconds: now.timestamp(),
            authorization_basis: WorkflowAuthorizationBasis::AutomationPolicy as i32,
            automation: Some(WorkflowAutomationAttribution {
                principal_id: context.principal.id.to_string(),
                policy_id: context.policy.id.to_string(),
                policy_epoch: context.policy.epoch as u64,
                workflow_role: ROLE_PRODUCT,
                github_bot_identity: context.github_identity.github_identity.clone(),
            }),
        };
        let response = ExecuteAutomatedWorkflowTransitionResponse {
            decision: Some(evaluated.decision),
            state: Some(next.clone()),
            record: Some(record.clone()),
            writeback: Some(writeback.clone()),
            receipt: Some(receipt.clone()),
        };
        sqlx::query("UPDATE kshift.workflow_instance SET revision=$2,snapshot=$3,last_locked_intake=COALESCE($4,last_locked_intake) WHERE id=$1")
            .bind(command.key.workflow).bind(next.revision as i64).bind(next.encode_to_vec()).bind(Option::<Vec<u8>>::None).execute(&mut *tx).await.map_err(db)?;
        sqlx::query("INSERT INTO kshift.workflow_event(workflow_id,revision,event_id,client_id,command_id,actor_id,request,response,authorization_basis,automation_principal_id,automation_policy_id,automation_policy_epoch,automation_workflow_role,github_bot_identity) VALUES($1,$2,$3,$4,$5,NULL,$6,$7,2,$8,$9,$10,$11,$12)")
            .bind(command.key.workflow).bind(next.revision as i64).bind(event_id).bind(command.client_id).bind(command.command_id)
            .bind(command.transition.encode_to_vec()).bind(response.encode_to_vec()).bind(context.principal.id).bind(context.policy.id).bind(context.policy.epoch).bind(ROLE_PRODUCT).bind(&context.github_identity.github_identity).execute(&mut *tx).await.map_err(db)?;
        sqlx::query("INSERT INTO kshift.workflow_writeback(event_id,idempotency_key,body,automation_principal_id,automation_policy_id,automation_policy_epoch,github_bot_identity_id) VALUES($1,$2,$3,$4,$5,$6,$7)")
            .bind(event_id).bind(&writeback.idempotency_key).bind(format!("Kshift workflow `{}` revision {}: `Start` on `REQUIREMENTS_INTAKE` → `IN_PROGRESS`", next.workflow_id, next.revision))
            .bind(context.principal.id).bind(context.policy.id).bind(context.policy.epoch).bind(context.github_identity.id).execute(&mut *tx).await.map_err(db)?;
        sqlx::query("UPDATE kshift.workflow_automation_intent SET state=2,event_id=$2,consumed_at=clock_timestamp() WHERE intent_id=$1 AND state=1")
            .bind(command.intent_id).bind(event_id).execute(&mut *tx).await.map_err(db)?;
        sqlx::query("INSERT INTO kshift.workflow_automation_receipt(receipt_id,project_id,workflow_id,intent_id,principal_id,policy_id,policy_epoch,client_id,command_id,command_sha256,impact_sha256,revision,event_id,response) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14)")
            .bind(receipt_id).bind(command.key.project).bind(command.key.workflow).bind(command.intent_id).bind(context.principal.id).bind(context.policy.id).bind(context.policy.epoch)
            .bind(command.client_id).bind(command.command_id).bind(command.sha256.as_slice()).bind(request.impact_sha256.as_slice()).bind(next.revision as i64).bind(event_id).bind(response.encode_to_vec()).execute(&mut *tx).await.map_err(db)?;
        Self::audit(&mut tx, &command, &context, "committed").await?;
        tx.commit().await.map_err(db)?;
        Ok(response)
    }

    pub async fn recover(
        &self,
        principal_id: Uuid,
        request: RecoverAutomatedWorkflowTransitionRequest,
    ) -> Result<RecoverAutomatedWorkflowTransitionResponse> {
        if !self.tls {
            return Err(precondition("automation_requires_tls"));
        }
        let command = parse_command(request.command)?;
        let mut tx = self.pool.begin().await.map_err(db)?;
        Self::lock_command(&mut tx, &command).await?;
        let context = Self::load_context(&mut tx, command.key.project, principal_id, true).await?;
        if context.policy.id != command.policy_id {
            return Err(precondition("automation_epoch_changed"));
        }
        let _binding = Self::load_binding(&mut tx, command.key).await?;
        let (preview_state, _) = Self::state_without_lock(
            &mut tx,
            key_from_workflow(
                command.key.project,
                command.key.workflow,
                command.key.binding,
            ),
        )
        .await?;
        Self::lock_discussion(&mut tx, &preview_state, command.key).await?;
        let _ = state(
            &mut tx,
            key_from_workflow(
                command.key.project,
                command.key.workflow,
                command.key.binding,
            ),
            true,
        )
        .await?;
        if let Some(response) = sqlx::query_scalar::<_, Vec<u8>>("SELECT response FROM kshift.workflow_automation_receipt WHERE project_id=$1 AND workflow_id=$2 AND client_id=$3 AND command_id=$4").bind(command.key.project).bind(command.key.workflow).bind(command.client_id).bind(command.command_id).fetch_optional(&mut *tx).await.map_err(db)? {
            let execute: ExecuteAutomatedWorkflowTransitionResponse = decode(response)?;
            return Ok(RecoverAutomatedWorkflowTransitionResponse { recovery_state: WorkflowAutomationRecoveryState::Committed as i32, state: execute.state, record: execute.record, writeback: execute.writeback, receipt: execute.receipt, ..Default::default() });
        }
        if let Some(response) = sqlx::query_scalar::<_, Vec<u8>>("SELECT response FROM kshift.workflow_automation_closed_uncommitted WHERE project_id=$1 AND workflow_id=$2 AND client_id=$3 AND command_id=$4").bind(command.key.project).bind(command.key.workflow).bind(command.client_id).bind(command.command_id).fetch_optional(&mut *tx).await.map_err(db)? {
            return decode(response);
        }
        let observation: Option<ObservationRow> = sqlx::query_as("SELECT observation_id,project_id,workflow_id,principal_id,policy_id,policy_epoch,intent_id,client_id,command_id,command_sha256,first_seen_at,expires_at,state FROM kshift.workflow_automation_recovery_observation WHERE project_id=$1 AND workflow_id=$2 AND client_id=$3 AND command_id=$4 FOR UPDATE").bind(command.key.project).bind(command.key.workflow).bind(command.client_id).bind(command.command_id).fetch_optional(&mut *tx).await.map_err(db)?;
        let observation = if let Some(observation) = observation {
            observation
        } else {
            if !Self::history_was_enforced(&mut tx, context.policy.id, command.policy_epoch).await?
            {
                return Err(precondition("automation_policy_epoch_not_enforced"));
            }
            let first_seen = Self::database_clock(&mut tx).await?;
            let expires = first_seen
                + chrono::Duration::seconds(
                    command
                        .ttl_seconds
                        .min(i64::from(context.policy.max_intent_ttl_seconds)),
                );
            let observation_id = Uuid::new_v4();
            let observed_epoch = i64::try_from(command.policy_epoch)
                .map_err(|_| bad("policy epoch out of range"))?;
            sqlx::query("INSERT INTO kshift.workflow_automation_recovery_observation(observation_id,project_id,workflow_id,principal_id,policy_id,policy_epoch,intent_id,client_id,command_id,command_sha256,first_seen_at,expires_at,state) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,1)")
                .bind(observation_id).bind(command.key.project).bind(command.key.workflow).bind(context.principal.id).bind(context.policy.id).bind(observed_epoch)
                .bind(command.intent_id).bind(command.client_id).bind(command.command_id).bind(command.sha256.as_slice()).bind(first_seen).bind(expires).execute(&mut *tx).await.map_err(db)?;
            ObservationRow {
                observation_id,
                project_id: command.key.project,
                workflow_id: command.key.workflow,
                principal_id: context.principal.id,
                policy_id: context.policy.id,
                policy_epoch: observed_epoch,
                intent_id: command.intent_id,
                client_id: command.client_id,
                command_id: command.command_id,
                command_sha256: command.sha256.to_vec(),
                first_seen_at: first_seen,
                expires_at: expires,
                state: 1,
            }
        };
        let now = Self::database_clock(&mut tx).await?;
        if observation.state == 1 && now < observation.expires_at {
            let response = RecoverAutomatedWorkflowTransitionResponse {
                recovery_state: WorkflowAutomationRecoveryState::Pending as i32,
                observation: Some(Self::observation(&observation, &context)),
                ..Default::default()
            };
            tx.commit().await.map_err(db)?;
            return Ok(response);
        }
        if observation.state == 1 {
            let terminal_id = Uuid::new_v4();
            let closed_at = Self::database_clock(&mut tx).await?;
            let response = RecoverAutomatedWorkflowTransitionResponse {
                recovery_state: WorkflowAutomationRecoveryState::NotCommittedExpired as i32,
                closed_uncommitted: Some(WorkflowAutomationClosedUncommitted {
                    terminal_id: terminal_id.to_string(),
                    project_id: command.key.project.to_string(),
                    workflow_id: command.key.workflow.to_string(),
                    command_id: command.command_id.to_string(),
                    closed_at_unix_seconds: closed_at.timestamp(),
                    authorization_basis: WorkflowAuthorizationBasis::AutomationPolicy as i32,
                    automation: Some(WorkflowAutomationAttribution {
                        principal_id: context.principal.id.to_string(),
                        policy_id: context.policy.id.to_string(),
                        policy_epoch: observation.policy_epoch as u64,
                        workflow_role: ROLE_PRODUCT,
                        github_bot_identity: context.github_identity.github_identity.clone(),
                    }),
                    observation_id: observation.observation_id.to_string(),
                    intent_id: command.intent_id.to_string(),
                    automation_principal_id: context.principal.id.to_string(),
                    client_id: command.client_id.to_string(),
                    command_sha256: command.sha256.to_vec(),
                }),
                observation: Some(Self::observation(&observation, &context)),
                ..Default::default()
            };
            sqlx::query("UPDATE kshift.workflow_automation_recovery_observation SET state=2,closed_at=$2,terminal_id=$3 WHERE observation_id=$1 AND state=1").bind(observation.observation_id).bind(closed_at).bind(terminal_id).execute(&mut *tx).await.map_err(db)?;
            sqlx::query("INSERT INTO kshift.workflow_automation_closed_uncommitted(terminal_id,observation_id,project_id,workflow_id,intent_id,principal_id,policy_id,policy_epoch,client_id,command_id,command_sha256,closed_at,response) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13)")
                .bind(terminal_id).bind(observation.observation_id).bind(command.key.project).bind(command.key.workflow).bind(command.intent_id).bind(context.principal.id).bind(context.policy.id).bind(context.policy.epoch).bind(command.client_id).bind(command.command_id).bind(command.sha256.as_slice()).bind(closed_at).bind(response.encode_to_vec()).execute(&mut *tx).await.map_err(db)?;
            sqlx::query("UPDATE kshift.workflow_automation_intent SET state=3,closed_at=$2 WHERE intent_id=$1 AND state=1").bind(command.intent_id).bind(closed_at).execute(&mut *tx).await.map_err(db)?;
            Self::audit(&mut tx, &command, &context, "closed_uncommitted").await?;
            tx.commit().await.map_err(db)?;
            return Ok(response);
        }
        let closed: Vec<u8> = sqlx::query_scalar("SELECT response FROM kshift.workflow_automation_closed_uncommitted WHERE observation_id=$1").bind(observation.observation_id).fetch_one(&mut *tx).await.map_err(db)?;
        decode(closed)
    }
}

#[derive(FromRow)]
struct IntentResponseRow {
    intent_id: Uuid,
    project_id: Uuid,
    workflow_id: Uuid,
    principal_id: Uuid,
    policy_id: Uuid,
    policy_epoch: i64,
    command_sha256: Vec<u8>,
    prepared_at: DateTime<Utc>,
    expires_at: DateTime<Utc>,
    state: i32,
    workflow_role: i32,
}

#[tonic::async_trait]
impl WorkflowAutomationService for WorkflowAutomationApi {
    async fn prepare_automated_workflow_transition(
        &self,
        request: Request<PrepareAutomatedWorkflowTransitionRequest>,
    ) -> std::result::Result<Response<PrepareAutomatedWorkflowTransitionResponse>, Status> {
        let principal = self.principal(&request).map_err(|e| e.to_status())?;
        self.prepare(principal, request.into_inner())
            .await
            .map(Response::new)
            .map_err(|e| e.to_status())
    }
    async fn execute_automated_workflow_transition(
        &self,
        request: Request<ExecuteAutomatedWorkflowTransitionRequest>,
    ) -> std::result::Result<Response<ExecuteAutomatedWorkflowTransitionResponse>, Status> {
        let principal = self.principal(&request).map_err(|e| e.to_status())?;
        self.execute(principal, request.into_inner())
            .await
            .map(Response::new)
            .map_err(|e| e.to_status())
    }
    async fn recover_automated_workflow_transition(
        &self,
        request: Request<RecoverAutomatedWorkflowTransitionRequest>,
    ) -> std::result::Result<Response<RecoverAutomatedWorkflowTransitionResponse>, Status> {
        let principal = self.principal(&request).map_err(|e| e.to_status())?;
        self.recover(principal, request.into_inner())
            .await
            .map(Response::new)
            .map_err(|e| e.to_status())
    }
}
