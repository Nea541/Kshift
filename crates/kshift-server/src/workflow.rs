//! Workflow Core repository and typed gRPC adapter. Workflow revisions are
//! separate from task/project snapshot revisions and never synthesize provider facts.
use std::time::Duration;

use chrono::Utc;
use contract::{
    v1::{workflow_service_server::WorkflowService, *},
    workflow::*,
    ApiError,
};
use prost::Message;
use sqlx::{PgPool, Postgres, Transaction};
use tonic::{Request, Response, Status};
use uuid::Uuid;

use crate::{
    auth::{load_user, TokenAuthenticator},
    core_workflow_api::{self as core, Attestation, Principal, Roster},
};

mod automation;
mod evidence;
pub mod pipeline;
mod repo_binding;
mod s3;

pub use automation::WorkflowAutomationApi;

pub mod writeback;

#[derive(Clone)]
pub struct WorkflowApi {
    pool: PgPool,
    auth: TokenAuthenticator,
    provider_freshness_seconds: i64,
    github: Option<crate::github::GitHubApi>,
    s3_tls: bool,
}

#[derive(Clone, Copy)]
struct Key {
    project: Uuid,
    workflow: Uuid,
}
type Tx<'a> = Transaction<'a, Postgres>;
type Result<T> = std::result::Result<T, ApiError>;

fn db(error: sqlx::Error) -> ApiError {
    tracing::error!(%error, "workflow repository error");
    ApiError::Internal
}

fn bad(message: &str) -> ApiError {
    ApiError::InvalidArgument(message.to_owned())
}
fn precondition(message: &str) -> ApiError {
    ApiError::FailedPrecondition(message.to_owned())
}
fn id(value: &str) -> Result<Uuid> {
    let parsed = Uuid::parse_str(value).map_err(|_| bad("expected canonical UUID"))?;
    if parsed.is_nil() || parsed.to_string() != value {
        return Err(bad("expected non-nil canonical UUID"));
    }
    Ok(parsed)
}
fn bounded(value: &str, max: usize) -> bool {
    !value.trim().is_empty() && value.len() <= max && !value.contains('\0')
}
fn key(selector: Option<WorkflowSelector>) -> Result<Key> {
    let selector = selector.ok_or_else(|| bad("selector is required"))?;
    Ok(Key {
        project: id(&selector.project_id)?,
        workflow: id(&selector.workflow_id)?,
    })
}
fn decode<M: Message + Default>(bytes: Vec<u8>) -> Result<M> {
    M::decode(bytes.as_slice()).map_err(|_| ApiError::Internal)
}

impl WorkflowApi {
    pub fn new(pool: PgPool, auth: TokenAuthenticator, provider_freshness: Duration) -> Self {
        Self {
            pool,
            auth,
            github: None,
            s3_tls: false,
            provider_freshness_seconds: i64::try_from(provider_freshness.as_secs())
                .unwrap_or(i64::MAX),
        }
    }

    /// Enable imported repository binding with the existing GitHub authority.
    pub fn with_github(mut self, github: crate::github::GitHubApi) -> Self {
        self.github = Some(github);
        self
    }

    /// Enable the S3 channel only when serving behind the TLS listener.
    pub fn with_s3_tls(mut self) -> Self {
        self.s3_tls = true;
        self
    }

    async fn actor<T>(&self, request: &Request<T>) -> Result<Uuid> {
        let actor = self.auth.authenticate_metadata(request.metadata())?;
        Ok(load_user(&self.pool, actor).await?.id)
    }

    async fn begin(&self, key: Key, actor: Uuid, write: bool) -> Result<(Tx<'_>, String)> {
        let mut tx = self.pool.begin().await.map_err(db)?;
        // No global admin bypass for workflow actions: both active Workspace
        // membership and active ProjectMember role are required.
        let access = crate::access::project_access(&mut *tx, actor, key.project, true).await?;
        let role = access
            .and_then(|access| access.project_role)
            .ok_or(ApiError::PermissionDenied)?;
        if write && !role.can_write() {
            return Err(ApiError::PermissionDenied);
        }
        let role = match role {
            domain::ProjectRole::Viewer => "viewer",
            domain::ProjectRole::Editor => "editor",
            domain::ProjectRole::Admin => "admin",
        }
        .to_owned();
        Ok((tx, role))
    }

    async fn create(
        &self,
        actor: Uuid,
        input: CreateWorkflowRequest,
    ) -> Result<CreateWorkflowResponse> {
        let key = key(input.selector)?;
        let discussion = input
            .discussion
            .ok_or_else(|| bad("discussion is required"))?;
        let binding = id(&discussion.binding_id)?;
        if !bounded(&discussion.external_object_id, 256) {
            return Err(bad("invalid Discussion external ID"));
        }
        let (mut tx, role) = self.begin(key, actor, true).await?;
        let roster = roster(&mut tx, key.project).await?;
        if role != "admin"
            || !roster
                .get(&(WorkflowRole::Owner as i32))
                .is_some_and(|p| p.human && p.actor == actor)
        {
            return Err(ApiError::PermissionDenied);
        }
        let exists = sqlx::query_scalar::<_, Uuid>("SELECT o.id FROM kshift.github_external_object o JOIN kshift.github_project_binding b ON o.binding_id=b.id WHERE b.id=$1 AND b.project_id=$2 AND b.state='enabled' AND o.kind='discussion' AND o.external_object_id=$3 AND o.visibility='visible' FOR SHARE OF b,o")
            .bind(binding).bind(key.project).bind(&discussion.external_object_id).fetch_optional(&mut *tx).await.map_err(db)?.is_some();
        if !exists {
            return Err(precondition("discussion_not_available"));
        }
        let initial = core::initial_state(key.workflow, discussion.clone(), &roster);
        let inserted = sqlx::query("INSERT INTO kshift.workflow_instance (id,project_id,binding_id,discussion_external_id,revision,snapshot) VALUES ($1,$2,$3,$4,0,$5) ON CONFLICT DO NOTHING")
            .bind(key.workflow).bind(key.project).bind(binding).bind(&discussion.external_object_id).bind(initial.encode_to_vec()).execute(&mut *tx).await.map_err(db)?.rows_affected();
        let state = if inserted == 1 {
            initial
        } else {
            let (state, _) = state(&mut tx, key, true).await.map_err(|e| match e {
                ApiError::NotFound(_) => ApiError::AlreadyExists(
                    "workflow identity or Discussion already registered".into(),
                ),
                e => e,
            })?;
            if state.discussion.as_ref() != Some(&discussion) {
                return Err(ApiError::AlreadyExists(
                    "workflow identity or Discussion already registered".into(),
                ));
            }
            state
        };
        tx.commit().await.map_err(db)?;
        Ok(CreateWorkflowResponse { state: Some(state) })
    }

    async fn read(&self, actor: Uuid, input: GetWorkflowRequest) -> Result<GetWorkflowResponse> {
        let key = key(input.selector)?;
        let (mut tx, _) = self.begin(key, actor, false).await?;
        let (state, _) = state(&mut tx, key, false).await?;
        let locked_stages = delivery_template()
            .stages
            .iter()
            .skip(state.active_attempts.len())
            .map(|s| s.stage)
            .collect();
        let inherited_platforms =
            state
                .locked_intake
                .as_ref()
                .map(|m| WorkflowInheritedPlatforms {
                    intake_revision: m.revision,
                    platform_keys: m.target_platforms.clone(),
                });
        // Bound history to the state revision already read (READ COMMITTED).
        // Project only navigation facts, not the complete replay receipts/attestations.
        let recent_history = if input.include_recent_history {
            let rows: Vec<Vec<u8>> = sqlx::query_scalar(
                "SELECT response FROM kshift.workflow_event WHERE workflow_id=$1 AND revision <= $2 ORDER BY revision DESC LIMIT 12",
            )
            .bind(key.workflow)
            .bind(bigint(state.revision)?)
            .fetch_all(&mut *tx)
            .await
            .map_err(db)?;
            rows.into_iter()
                .map(|row| {
                    let record = ExecuteWorkflowTransitionResponse::decode(row.as_slice())
                        .ok()
                        .and_then(|response| response.record)
                        .ok_or(ApiError::Internal)?;
                    let request = record.request.ok_or(ApiError::Internal)?;
                    Ok(WorkflowHistoryEntry {
                        event_id: record.event_id,
                        revision: record.revision,
                        source: request.source,
                        action: request.action,
                        destination: record.destination,
                        occurred_at: record.occurred_at,
                        authorization_basis: record.authorization_basis,
                        automation: record.automation,
                    })
                })
                .collect::<Result<Vec<_>>>()?
        } else {
            Vec::new()
        };
        let active_sources = if input.include_recent_history {
            active_sources(&mut tx, key, &state).await?
        } else {
            Vec::new()
        };
        let delivery_event = input
            .writeback_event_id
            .or_else(|| recent_history.first().map(|entry| entry.event_id.clone()));
        let writeback_delivery = if let Some(event) = delivery_event {
            let event_id = id(&event)?;
            let (operation_id, operation_state, handoff_error): (Option<Uuid>, Option<String>, Option<String>) = sqlx::query_as(
                "SELECT w.operation_id,g.state,w.last_error_code FROM kshift.workflow_writeback w JOIN kshift.workflow_event e ON w.event_id=e.event_id LEFT JOIN kshift.github_outbound_operation g ON w.operation_id=g.id AND g.project_id=$1 WHERE e.workflow_id=$2 AND e.event_id=$3",
            ).bind(key.project).bind(key.workflow).bind(event_id).fetch_optional(&mut *tx).await.map_err(db)?.ok_or_else(|| ApiError::NotFound("workflow event not found".into()))?;
            let operation_state = operation_state
                .as_deref()
                .and_then(domain::github_write::GitHubOperationState::parse)
                .map(contract::operation_state_to_proto)
                .unwrap_or(GitHubOperationState::Unspecified);
            Some(WorkflowWritebackDelivery {
                event_id: event,
                operation_id: operation_id.map(|id| id.to_string()),
                operation_state: operation_state.into(),
                handoff_error,
            })
        } else {
            None
        };
        let has_binding: bool = sqlx::query_scalar(
            "SELECT EXISTS(SELECT FROM kshift.workflow_binding_receipt WHERE workflow_id=$1)",
        )
        .bind(key.workflow)
        .fetch_one(&mut *tx)
        .await
        .map_err(db)?;
        let repository_binding_status = if has_binding {
            WorkflowRepositoryBindingStatus::GuiBound
        } else {
            WorkflowRepositoryBindingStatus::LegacyOnly
        };
        tx.commit().await.map_err(db)?;
        Ok(GetWorkflowResponse {
            repository_binding_status: repository_binding_status.into(),
            state: Some(state),
            locked_stages,
            inherited_platforms,
            writeback_delivery,
            recent_history,
            active_sources,
        })
    }

    async fn explain(
        &self,
        actor: Uuid,
        input: ExplainWorkflowGatesRequest,
    ) -> Result<ExplainWorkflowGatesResponse> {
        let key = key(input.selector)?;
        let (mut tx, _) = self.begin(key, actor, false).await?;
        let (state, _) = state(&mut tx, key, false).await?;
        let roster = roster(&mut tx, key.project).await?;
        let rows = self.attestations(&mut tx, key, &state).await?;
        let response = core::explain(&state, &roster, &rows);
        tx.commit().await.map_err(db)?;
        Ok(response)
    }

    async fn record(
        &self,
        actor: Uuid,
        input: RecordWorkflowEvidenceRequest,
    ) -> Result<RecordWorkflowEvidenceResponse> {
        let key = key(input.selector.clone())?;
        let (mut tx, _) = self.begin(key, actor, true).await?;
        let (state, _) = state(&mut tx, key, true).await?;
        if input.expected_revision != state.revision {
            return Err(precondition("revision_conflict"));
        }
        let node = core::frontier(&state);
        let attempt = node.attempt.ok_or(ApiError::Internal)?;
        if input.attempt != Some(attempt)
            || !matches!(
                node.status(),
                WorkflowNodeStatus::InProgress | WorkflowNodeStatus::PendingVerification
            )
        {
            return Err(precondition("attempt_not_collecting_evidence"));
        }
        let gate = core::stage_definition(attempt.stage)
            .gates
            .iter()
            .find(|g| g.key == input.gate_key)
            .ok_or_else(|| bad("unknown gate"))?;
        let roster = roster(&mut tx, key.project).await?;
        let authorized = roster
            .get(&gate.dri_role)
            .is_some_and(|p| p.actor == actor && p.human)
            && node.matrix_items.iter().any(|item| {
                item.gate_key == gate.key
                    && item
                        .dri
                        .as_ref()
                        .is_some_and(|dri| dri.actor_id == actor.to_string())
            });
        if !authorized {
            return Err(ApiError::PermissionDenied);
        }
        let requirement = core::requirements(&state)
            .into_iter()
            .find(|g| g.gate_key == gate.key)
            .and_then(|g| g.requirement)
            .ok_or(ApiError::Internal)?;
        validate_attestation(&state, gate, &requirement, &input)?;
        let encoded = input.encode_to_vec();
        let evidence_id = Uuid::new_v4();
        let platform = input.platform_key.as_deref().unwrap_or_default();
        let stored = sqlx::query("INSERT INTO kshift.workflow_attestation (workflow_id,stage,attempt,gate_key,platform_key,id,actor_id,input) VALUES ($1,$2,$3,$4,$5,$6,$7,$8) ON CONFLICT DO NOTHING")
            .bind(key.workflow).bind(attempt.stage).bind(bigint(attempt.attempt)?).bind(&gate.key).bind(platform).bind(evidence_id).bind(actor).bind(&encoded).execute(&mut *tx).await.map_err(db)?.rows_affected();
        let evidence_id = if stored == 1 {
            evidence_id
        } else {
            let (id, previous, previous_actor): (Uuid, Vec<u8>, Uuid) = sqlx::query_as("SELECT id,input,actor_id FROM kshift.workflow_attestation WHERE workflow_id=$1 AND stage=$2 AND attempt=$3 AND gate_key=$4 AND platform_key=$5")
                .bind(key.workflow).bind(attempt.stage).bind(bigint(attempt.attempt)?).bind(&gate.key).bind(platform).fetch_one(&mut *tx).await.map_err(db)?;
            let mut prior: RecordWorkflowEvidenceRequest = decode(previous)?;
            prior.expected_revision = input.expected_revision;
            if prior != input || previous_actor != actor {
                return Err(ApiError::AlreadyExists(
                    "attempt gate evidence is immutable; open a new attempt to replace it".into(),
                ));
            }
            id
        };
        let evidence = Attestation {
            input,
            id: evidence_id,
            actor,
            expired: false,
            provider: WorkflowGateVerdict::Unknown,
        }
        .evidence();
        tx.commit().await.map_err(db)?;
        Ok(RecordWorkflowEvidenceResponse { evidence })
    }

    async fn transition(
        &self,
        actor: Uuid,
        selector: Option<WorkflowSelector>,
        transition: Option<WorkflowTransitionRequest>,
        execute: bool,
        proof: Option<s3::CommitProof>,
    ) -> Result<ExecuteWorkflowTransitionResponse> {
        let key = key(selector)?;
        let request = transition.ok_or_else(|| bad("transition is required"))?;
        let client_id = id(&request.client_id)?;
        let command_id = id(&request.command_id)?;
        if request
            .reason
            .as_ref()
            .is_some_and(|reason| !bounded(reason, 2048))
        {
            return Err(bad("invalid transition reason"));
        }
        let (mut tx, project_role) = self.begin(key, actor, execute).await?;
        let automation_policy_present = if execute {
            automation::WorkflowAutomationApi::policy_exists(&mut tx, key.project).await?
        } else {
            false
        };
        if execute && automation_policy_present && s3::protected_request(&request) {
            return Err(precondition("automation_policy_requires_workload"));
        }
        let policy = if execute {
            s3::policy(&mut tx, key.project).await?
        } else {
            None
        };
        let (state, previous_intake) = state(&mut tx, key, execute).await?;
        let roster = roster(&mut tx, key.project).await?;
        let encoded = request.encode_to_vec();
        let verified = if let Some(proof) = proof {
            Some(s3::verify(&mut tx, key, actor, &encoded, proof).await?)
        } else {
            None
        };
        if execute {
            let replay: Option<(Uuid, Vec<u8>, Vec<u8>)> = sqlx::query_as("SELECT actor_id, request, response FROM kshift.workflow_event WHERE workflow_id=$1 AND client_id=$2 AND command_id=$3")
                .bind(key.workflow).bind(client_id).bind(command_id).fetch_optional(&mut *tx).await.map_err(db)?;
            if let Some((original_actor, original_request, response)) = replay {
                if original_actor != actor {
                    return Err(ApiError::PermissionDenied);
                }
                if original_request != encoded {
                    return Err(ApiError::AlreadyExists(
                        "workflow command identity already used with different input".into(),
                    ));
                }
                let response: ExecuteWorkflowTransitionResponse = decode(response)?;
                let event = id(&response.record.as_ref().ok_or(ApiError::Internal)?.event_id)?;
                if let Some(verified) = &verified {
                    if verified.event_id != Some(event) {
                        return Err(ApiError::PermissionDenied);
                    }
                    let role = response
                        .record
                        .as_ref()
                        .and_then(|r| r.actor.as_ref())
                        .ok_or(ApiError::Internal)?
                        .role;
                    s3::require_human(&mut tx, key, actor, role).await?;
                } else if s3::has_receipt(&mut tx, event).await? {
                    return Err(ApiError::PermissionDenied);
                }
                if !response
                    .record
                    .as_ref()
                    .and_then(|r| r.actor.as_ref())
                    .and_then(|a| roster.get(&a.role))
                    .is_some_and(|p| p.actor == actor)
                {
                    return Err(ApiError::PermissionDenied);
                }
                tx.commit().await.map_err(db)?;
                return Ok(response);
            }
        }
        if let Some(verified) = &verified {
            if verified.expired_without_commit() {
                // The workflow row is locked and the exact receipt is absent. The
                // expired proof cannot race into a commit after this read-only result.
                return Ok(ExecuteWorkflowTransitionResponse {
                    decision: Some(WorkflowTransitionDecision {
                        current_revision: state.revision,
                        reasons: vec!["s3_not_committed_expired".into()],
                        ..Default::default()
                    }),
                    ..Default::default()
                });
            }
            verified.require_fresh(policy.as_ref())?;
        }
        let attestations = if request.action() == WorkflowAction::Complete
            && state.revision == request.expected_revision
        {
            self.attestations(&mut tx, key, &state).await?
        } else {
            Vec::new()
        };
        let mut evaluated = core::evaluate(
            &state,
            &request,
            previous_intake.as_ref(),
            &roster,
            actor,
            &attestations,
        );
        let protected = s3::protected_edge(&state, &request, &evaluated.decision);
        if let Some(verified) = &verified {
            if !protected || !evaluated.decision.allowed {
                if evaluated.decision.allowed {
                    return Err(precondition("s3_action_excluded"));
                }
                return Ok(ExecuteWorkflowTransitionResponse {
                    decision: Some(evaluated.decision),
                    ..Default::default()
                });
            }
            let impact = self
                .s3_impact(&mut tx, key, actor, &project_role, &state, &evaluated)
                .await?;
            if verified.impact_sha256 != s3::impact_digest(&impact, &encoded) {
                return Err(precondition("s3_impact_changed"));
            }
        } else if execute && policy.is_some() && protected && evaluated.decision.allowed {
            evaluated.decision.allowed = false;
            evaluated
                .decision
                .reasons
                .push("s3_confirmation_required".into());
            evaluated.next = None;
        }
        let mut response = ExecuteWorkflowTransitionResponse {
            decision: Some(evaluated.decision),
            ..Default::default()
        };
        if let (true, Some(next), Some(dri)) = (execute, evaluated.next, evaluated.actor) {
            let event_id = Uuid::new_v4();
            let decision = response.decision.as_ref().ok_or(ApiError::Internal)?;
            let now = Utc::now();
            let gates = &decision.gates;
            let evidence = gates.iter().flat_map(|g| g.evidence.clone()).collect();
            let record = WorkflowTransitionRecord {
                workflow_id: next.workflow_id.clone(),
                event_id: event_id.to_string(),
                revision: next.revision,
                template: next.template.clone(),
                request: Some(request),
                actor: Some(dri),
                from_status: core::frontier(&state).status,
                to_status: decision.edge.as_ref().ok_or(ApiError::Internal)?.to,
                destination: decision.destination,
                evidence,
                rollback: decision.rollback.clone(),
                occurred_at: Some(prost_types::Timestamp {
                    seconds: now.timestamp(),
                    nanos: now.timestamp_subsec_nanos() as i32,
                }),
                source_facts: attestations
                    .iter()
                    .flat_map(|a| a.input.source_facts.clone())
                    .collect(),
                gate_results: gates.clone(),
                authorization_basis: WorkflowAuthorizationBasis::Human as i32,
                automation: None,
            };
            let writeback = discussion_writeback(&next, &record).map_err(|_| ApiError::Internal)?;
            let body = format!(
                "Kshift workflow `{}` revision {}: `{}` on `{}` → `{}`",
                next.workflow_id,
                next.revision,
                record
                    .request
                    .as_ref()
                    .ok_or(ApiError::Internal)?
                    .action()
                    .as_str_name(),
                record
                    .destination
                    .ok_or(ApiError::Internal)?
                    .stage()
                    .as_str_name(),
                record.to_status().as_str_name()
            );
            let last_intake = next
                .locked_intake
                .as_ref()
                .or(previous_intake.as_ref())
                .map(Message::encode_to_vec);
            sqlx::query("UPDATE kshift.workflow_instance SET revision=$2,snapshot=$3,last_locked_intake=$4 WHERE id=$1")
                .bind(key.workflow).bind(bigint(next.revision)?).bind(next.encode_to_vec()).bind(last_intake).execute(&mut *tx).await.map_err(db)?;
            response.state = Some(next);
            response.record = Some(record);
            response.writeback = Some(writeback.clone());
            sqlx::query("INSERT INTO kshift.workflow_event (workflow_id,revision,event_id,client_id,command_id,actor_id,request,response) VALUES ($1,$2,$3,$4,$5,$6,$7,$8)")
                .bind(key.workflow).bind(bigint(writeback.revision)?).bind(event_id).bind(client_id).bind(command_id).bind(actor).bind(encoded).bind(response.encode_to_vec()).execute(&mut *tx).await.map_err(db)?;
            sqlx::query("INSERT INTO kshift.workflow_writeback (event_id,idempotency_key,body) VALUES ($1,$2,$3)")
                .bind(event_id).bind(&writeback.idempotency_key).bind(body).execute(&mut *tx).await.map_err(db)?;
            if let Some(verified) = verified {
                verified.consume(&mut tx, event_id).await?;
            }
        }
        tx.commit().await.map_err(db)?;
        Ok(response)
    }
}

// Active attempt scopes are indexed by the attestation primary key. Do not scan
// old events for provider identities or reuse invalidated attempt evidence.
async fn active_sources(
    tx: &mut Tx<'_>,
    key: Key,
    state: &WorkflowState,
) -> Result<Vec<WorkflowAttemptSources>> {
    let mut sources = Vec::new();
    for node in &state.active_attempts {
        let attempt = node.attempt.ok_or(ApiError::Internal)?;
        let provider_keys: Vec<String> = core::stage_definition(attempt.stage)
            .gates
            .iter()
            .filter(|gate| {
                gate.tier_requirements.iter().any(|r| {
                    r.required_evidence_kinds
                        .contains(&(WorkflowEvidenceKind::ProviderFact as i32))
                })
            })
            .map(|gate| gate.key.clone())
            .collect();
        if provider_keys.is_empty() {
            continue;
        }
        let rows: Vec<Vec<u8>> = sqlx::query_scalar(
            "SELECT input FROM kshift.workflow_attestation WHERE workflow_id=$1 AND stage=$2 AND attempt=$3 AND gate_key=ANY($4) ORDER BY gate_key,platform_key LIMIT 64",
        )
        .bind(key.workflow)
        .bind(attempt.stage)
        .bind(bigint(attempt.attempt)?)
        .bind(provider_keys)
        .fetch_all(&mut **tx)
        .await
        .map_err(db)?;
        let mut source_facts = Vec::new();
        'attestations: for row in rows {
            let input: RecordWorkflowEvidenceRequest = decode(row)?;
            for fact in input.source_facts {
                if !source_facts.contains(&fact) {
                    source_facts.push(fact);
                    if source_facts.len() == 24 {
                        break 'attestations;
                    }
                }
            }
        }
        if !source_facts.is_empty() {
            sources.push(WorkflowAttemptSources {
                attempt: Some(attempt),
                source_facts,
            });
        }
    }
    Ok(sources)
}

async fn state(
    tx: &mut Tx<'_>,
    key: Key,
    lock: bool,
) -> Result<(WorkflowState, Option<WorkflowIntakeMetadata>)> {
    let sql = if lock {
        "SELECT snapshot,last_locked_intake FROM kshift.workflow_instance WHERE project_id=$1 AND id=$2 FOR UPDATE"
    } else {
        "SELECT snapshot,last_locked_intake FROM kshift.workflow_instance WHERE project_id=$1 AND id=$2 FOR SHARE"
    };
    let (snapshot, previous): (Vec<u8>, Option<Vec<u8>>) = sqlx::query_as(sql)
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

async fn roster(tx: &mut Tx<'_>, project: Uuid) -> Result<Roster> {
    let rows: Vec<(i32, Uuid, bool)> = sqlx::query_as("SELECT p.role,p.actor_id,p.human FROM kshift.workflow_principal p JOIN kshift.project_member m ON p.project_id=m.project_id AND p.actor_id=m.user_id JOIN kshift.app_user u ON p.actor_id=u.id WHERE p.project_id=$1 AND m.role IN ('editor','admin') AND u.is_active AND NOT EXISTS (SELECT FROM kshift.workflow_principal other WHERE other.actor_id=p.actor_id AND other.human<>p.human) FOR SHARE OF m,u")
        .bind(project).fetch_all(&mut **tx).await.map_err(db)?;
    Ok(rows
        .into_iter()
        .map(|(role, actor, human)| (role, Principal { actor, human }))
        .collect())
}

fn bigint(value: u64) -> Result<i64> {
    i64::try_from(value).map_err(|_| bad("workflow revision out of range"))
}

fn validate_attestation(
    state: &WorkflowState,
    gate: &WorkflowGateDefinition,
    req: &WorkflowGateRequirement,
    input: &RecordWorkflowEvidenceRequest,
) -> Result<()> {
    use WorkflowEvidenceKind::*;
    if req.mode() == WorkflowGateMode::Omitted || gate.fork.is_some() {
        return Err(bad("gate is not attestable"));
    }
    match input.platform_key.as_ref() {
        Some(p)
            if gate.all_target_platforms
                && state
                    .locked_intake
                    .as_ref()
                    .is_some_and(|m| m.target_platforms.contains(p)) => {}
        None if !gate.all_target_platforms => {}
        _ => return Err(bad("platform is not an inherited branch of this gate")),
    }
    let binding = &state
        .discussion
        .as_ref()
        .ok_or(ApiError::Internal)?
        .binding_id;
    if !bounded(&input.conclusion, 1024)
        || input.artifact_refs.len() > 12
        || input.artifact_refs.iter().any(|a| !bounded(a, 512))
        || input.source_facts.len() > 12
        || input.source_facts.iter().any(|f| {
            &f.binding_id != binding
                || f.kind() == GitHubObjectKind::Unspecified
                || !bounded(&f.external_object_id, 256)
                || !bounded(&f.source_version, 256)
        })
    {
        return Err(bad("invalid evidence envelope"));
    }
    if (gate.key == "tier_routing") != input.tier.is_some()
        || (gate.key == "target_platforms") != input.platforms.is_some()
        || (gate.key == "expected_effect_baseline") != input.baseline.is_some()
    {
        return Err(bad("typed attestation does not match gate"));
    }
    if let Some(tier) = &input.tier {
        if tier
            .upgrade_reason
            .as_ref()
            .is_some_and(|r| !bounded(r, 1024))
        {
            return Err(bad("invalid tier upgrade reason"));
        }
        let effective = if tier.high_risk {
            WorkflowTier::L1
        } else {
            tier.requested_tier()
        };
        gate_profile(
            tier.requested_tier(),
            effective,
            tier.upgrade_reason.as_deref(),
        )
        .map_err(|_| bad("invalid tier routing"))?;
    }
    if let Some(platforms) = &input.platforms {
        if platforms.target_platforms.len() > 8
            || platforms.target_platforms.iter().any(|p| !bounded(p, 64))
            || platforms
                .change_approval_reason
                .as_ref()
                .is_some_and(|r| !bounded(r, 1024))
        {
            return Err(bad("invalid platform attestation"));
        }
        validate_intake_lock(
            &WorkflowIntakeMetadata {
                revision: 1,
                target_platforms: platforms.target_platforms.clone(),
                gate_profile: Some(
                    gate_profile(WorkflowTier::L1, WorkflowTier::L1, None).expect("base profile"),
                ),
                platform_change_approval: None,
            },
            None,
        )
        .map_err(|_| bad("invalid platform set"))?;
    }
    if let Some(content) = &input.baseline {
        if [
            &content.target_metrics,
            &content.experience_boundaries,
            &content.acceptance_criteria,
        ]
        .iter()
        .any(|s| !bounded(s, 2048))
        {
            return Err(bad("invalid baseline content"));
        }
    }
    if let Some(reason) = &input.demo_not_applicable_reason {
        if gate.key != "demo"
            || req.mode() == WorkflowGateMode::Substitute
            || !bounded(reason, 1024)
            || !input.artifact_refs.is_empty()
        {
            return Err(bad("Demo non-applicability is not valid for this gate"));
        }
    }
    let artifact_required = req.required_evidence_kinds.contains(&(Artifact as i32))
        || (gate.key == "demo" && input.demo_not_applicable_reason.is_none());
    let provider_required = req.required_evidence_kinds.contains(&(ProviderFact as i32));
    if matches!(gate.key.as_str(), "pr_template" | "merge_receipt") && input.source_facts.len() != 1
    {
        return Err(bad(
            "the PR anchor must reference exactly one provider object",
        ));
    }
    if (artifact_required && input.artifact_refs.is_empty())
        || (provider_required == input.source_facts.is_empty())
    {
        return Err(bad(
            "required evidence missing or unexpected provider evidence",
        ));
    }
    Ok(())
}

#[tonic::async_trait]
impl WorkflowService for WorkflowApi {
    async fn list_workflow_binding_sources(
        &self,
        request: Request<ListWorkflowBindingSourcesRequest>,
    ) -> std::result::Result<Response<ListWorkflowBindingSourcesResponse>, Status> {
        self.binding_sources(request)
            .await
            .map(Response::new)
            .map_err(|e| e.to_status())
    }
    async fn preview_workflow_binding(
        &self,
        request: Request<PreviewWorkflowBindingRequest>,
    ) -> std::result::Result<Response<PreviewWorkflowBindingResponse>, Status> {
        self.binding_preview(request)
            .await
            .map(Response::new)
            .map_err(|e| e.to_status())
    }
    async fn commit_workflow_binding(
        &self,
        request: Request<CommitWorkflowBindingRequest>,
    ) -> std::result::Result<Response<CommitWorkflowBindingResponse>, Status> {
        self.binding_commit(request)
            .await
            .map(Response::new)
            .map_err(|e| e.to_status())
    }
    async fn get_workflow_template(
        &self,
        request: Request<GetWorkflowTemplateRequest>,
    ) -> std::result::Result<Response<GetWorkflowTemplateResponse>, Status> {
        self.actor(&request).await.map_err(|e| e.to_status())?;
        Ok(Response::new(GetWorkflowTemplateResponse {
            template: Some(delivery_template().clone()),
            pin: Some(delivery_template_pin().clone()),
        }))
    }
    async fn create_workflow(
        &self,
        request: Request<CreateWorkflowRequest>,
    ) -> std::result::Result<Response<CreateWorkflowResponse>, Status> {
        let actor = self.actor(&request).await.map_err(|e| e.to_status())?;
        let input = request.into_inner();
        self.create(actor, input)
            .await
            .map(Response::new)
            .map_err(|e| e.to_status())
    }
    async fn get_workflow(
        &self,
        request: Request<GetWorkflowRequest>,
    ) -> std::result::Result<Response<GetWorkflowResponse>, Status> {
        let actor = self.actor(&request).await.map_err(|e| e.to_status())?;
        let input = request.into_inner();
        self.read(actor, input)
            .await
            .map(Response::new)
            .map_err(|e| e.to_status())
    }
    async fn record_workflow_evidence(
        &self,
        request: Request<RecordWorkflowEvidenceRequest>,
    ) -> std::result::Result<Response<RecordWorkflowEvidenceResponse>, Status> {
        let actor = self.actor(&request).await.map_err(|e| e.to_status())?;
        let input = request.into_inner();
        self.record(actor, input)
            .await
            .map(Response::new)
            .map_err(|e| e.to_status())
    }
    async fn explain_workflow_gates(
        &self,
        request: Request<ExplainWorkflowGatesRequest>,
    ) -> std::result::Result<Response<ExplainWorkflowGatesResponse>, Status> {
        let actor = self.actor(&request).await.map_err(|e| e.to_status())?;
        let input = request.into_inner();
        self.explain(actor, input)
            .await
            .map(Response::new)
            .map_err(|e| e.to_status())
    }
    async fn preview_workflow_transition(
        &self,
        request: Request<PreviewWorkflowTransitionRequest>,
    ) -> std::result::Result<Response<PreviewWorkflowTransitionResponse>, Status> {
        let actor = self.actor(&request).await.map_err(|e| e.to_status())?;
        let input = request.into_inner();
        let result = self
            .transition(actor, input.selector, input.transition, false, None)
            .await
            .map_err(|e| e.to_status())?;
        Ok(Response::new(PreviewWorkflowTransitionResponse {
            decision: result.decision,
        }))
    }
    async fn draft_workflow_transition(
        &self,
        request: Request<DraftWorkflowTransitionRequest>,
    ) -> std::result::Result<Response<DraftWorkflowTransitionResponse>, Status> {
        let actor = self.actor(&request).await.map_err(|e| e.to_status())?;
        self.s3_draft(actor, request.into_inner())
            .await
            .map(Response::new)
            .map_err(|e| e.to_status())
    }
    async fn preview_s3_workflow_transition(
        &self,
        request: Request<PreviewS3WorkflowTransitionRequest>,
    ) -> std::result::Result<Response<PreviewS3WorkflowTransitionResponse>, Status> {
        let actor = self.actor(&request).await.map_err(|e| e.to_status())?;
        self.s3_preview(actor, request.into_inner(), None)
            .await
            .map(|(preview, _)| Response::new(preview))
            .map_err(|e| e.to_status())
    }
    async fn issue_workflow_transition_challenge(
        &self,
        request: Request<IssueWorkflowTransitionChallengeRequest>,
    ) -> std::result::Result<Response<IssueWorkflowTransitionChallengeResponse>, Status> {
        let actor = self.actor(&request).await.map_err(|e| e.to_status())?;
        let input = request.into_inner();
        self.s3_preview(
            actor,
            input
                .preview
                .ok_or_else(|| bad("preview required").to_status())?,
            Some(s3::Issuance {
                impact: input.impact_sha256,
                ticket: input.confirmation_ticket,
                signature: input.signature_der,
            }),
        )
        .await
        .and_then(|(_, challenge)| challenge.ok_or(ApiError::Internal))
        .map(Response::new)
        .map_err(|e| e.to_status())
    }
    async fn commit_s3_workflow_transition(
        &self,
        request: Request<CommitS3WorkflowTransitionRequest>,
    ) -> std::result::Result<Response<CommitS3WorkflowTransitionResponse>, Status> {
        let actor = self.actor(&request).await.map_err(|e| e.to_status())?;
        self.s3_commit(actor, request.into_inner())
            .await
            .map(|r| {
                Response::new(CommitS3WorkflowTransitionResponse {
                    decision: r.decision,
                    state: r.state,
                    record: r.record,
                    writeback: r.writeback,
                })
            })
            .map_err(|e| e.to_status())
    }
    async fn execute_workflow_transition(
        &self,
        request: Request<ExecuteWorkflowTransitionRequest>,
    ) -> std::result::Result<Response<ExecuteWorkflowTransitionResponse>, Status> {
        let actor = self.actor(&request).await.map_err(|e| e.to_status())?;
        let input = request.into_inner();
        self.transition(actor, input.selector, input.transition, true, None)
            .await
            .map(Response::new)
            .map_err(|e| e.to_status())
    }
}
