//! Project opt-in, admin-pinned P-256 verification, and one-transaction S3 consumption.
use super::*;
use sha2::{Digest, Sha256};

const TTL_SECONDS: i64 = 90;

type Hash = [u8; 32];
fn digest(domain: &[u8], parts: &[&[u8]]) -> Hash {
    let mut h = Sha256::new();
    h.update(domain);
    for p in parts {
        h.update((p.len() as u64).to_be_bytes());
        h.update(p);
    }
    h.finalize().into()
}

pub(super) fn impact_digest(impact: &WorkflowS3Impact, encoded: &[u8]) -> Hash {
    digest(b"kshift-s3-impact-v1", &[&impact.encode_to_vec(), encoded])
}

pub(super) struct Policy {
    active: bool,
    generation: Uuid,
}

pub(super) async fn policy(tx: &mut Tx<'_>, project: Uuid) -> Result<Option<Policy>> {
    sqlx::query("SELECT pg_advisory_xact_lock_shared(hashtextextended('workflow-s3:' || $1::uuid::text, 0))")
        .bind(project).execute(&mut **tx).await.map_err(db)?;
    Ok(sqlx::query_as(
        "SELECT active,generation FROM kshift.workflow_s3_policy WHERE project_id=$1",
    )
    .bind(project)
    .fetch_optional(&mut **tx)
    .await
    .map_err(db)?
    .map(|(active, generation)| Policy { active, generation }))
}

// Narrow allowlist: the resolved initial intake Start, no unlock, rollback,
// approvals, platform change, or provider operation other than the usual outbox.
pub(super) fn protected_edge(
    state: &WorkflowState,
    request: &WorkflowTransitionRequest,
    decision: &WorkflowTransitionDecision,
) -> bool {
    let source = request.source.as_ref();
    state.revision == 0
        && source.is_some_and(|a| a.stage() == WorkflowStage::RequirementsIntake)
        && decision.destination.as_ref() == source
        && decision.edge.as_ref().is_some_and(|edge| {
            edge.action() == WorkflowAction::Start
                && edge.from() == WorkflowNodeStatus::NotStarted
                && edge.to() == WorkflowNodeStatus::InProgress
                && edge.guards.is_empty()
                && edge.side_effects == [i32::from(WorkflowSideEffect::DiscussionWriteback)]
        })
        && decision.unlock_successor.is_none()
        && decision.rollback.is_none()
}

fn input(
    selector: Option<WorkflowSelector>,
    transition: Option<WorkflowTransitionRequest>,
) -> Result<(Key, WorkflowTransitionRequest)> {
    let key = key(selector)?;
    let transition = transition.ok_or_else(|| bad("transition is required"))?;
    id(&transition.client_id)?;
    id(&transition.command_id)?;
    if transition
        .reason
        .as_ref()
        .is_some_and(|r| !bounded(r, 2048))
    {
        return Err(bad("invalid transition reason"));
    }
    Ok((key, transition))
}

#[derive(Clone, Copy)]
struct Session {
    credential: Uuid,
    id: Uuid,
}
fn session(input: Option<WorkflowS3Session>) -> Result<Session> {
    let s = input.ok_or(ApiError::PermissionDenied)?;
    Ok(Session {
        credential: id(&s.credential_id)?,
        id: id(&s.session_id)?,
    })
}
async fn credential(
    tx: &mut Tx<'_>,
    key: Key,
    actor: Uuid,
    session: Session,
    issue: bool,
) -> Result<Vec<u8>> {
    sqlx::query_scalar::<_, Option<Vec<u8>>>(
        "SELECT kshift.lock_workflow_s3_credential($1,$2,$3,$4)",
    )
    .bind(session.credential)
    .bind(key.project)
    .bind(actor)
    .bind(issue)
    .fetch_one(&mut **tx)
    .await
    .map_err(db)?
    .ok_or(ApiError::PermissionDenied)
}

pub(super) async fn require_human(tx: &mut Tx<'_>, key: Key, actor: Uuid, role: i32) -> Result<()> {
    let allowed: bool = sqlx::query_scalar("SELECT kshift.lock_workflow_s3_principal($1,$2,$3)")
        .bind(key.project)
        .bind(actor)
        .bind(role)
        .fetch_one(&mut **tx)
        .await
        .map_err(db)?;
    if allowed {
        Ok(())
    } else {
        Err(ApiError::PermissionDenied)
    }
}

pub(super) struct CommitProof {
    session: Session,
    challenge: Uuid,
    signature: Vec<u8>,
    recover: bool,
}
#[derive(sqlx::FromRow)]
pub(super) struct Verified {
    id: Uuid,
    policy_generation: Uuid,
    pub event_id: Option<Uuid>,
    pub impact_sha256: Vec<u8>,
    signing_message: Vec<u8>,
    expired: bool,
    #[sqlx(skip)]
    recover: bool,
}

pub(super) async fn verify(
    tx: &mut Tx<'_>,
    key: Key,
    actor: Uuid,
    encoded: &[u8],
    proof: CommitProof,
) -> Result<Verified> {
    let public = credential(tx, key, actor, proof.session, false).await?;
    let hash = digest(b"kshift-s3-command-v1", &[encoded]);
    let mut row: Verified = sqlx::query_as("SELECT id,policy_generation,event_id,impact_sha256,signing_message,expires_at <= clock_timestamp() AS expired FROM kshift.workflow_s3_challenge WHERE id=$1 AND workflow_id=$2 AND credential_id=$3 AND session_id=$4 AND command_sha256=$5 FOR UPDATE")
        .bind(proof.challenge).bind(key.workflow).bind(proof.session.credential).bind(proof.session.id).bind(hash.as_slice())
        .fetch_optional(&mut **tx).await.map_err(db)?.ok_or(ApiError::PermissionDenied)?;
    ring::signature::UnparsedPublicKey::new(&ring::signature::ECDSA_P256_SHA256_ASN1, public)
        .verify(&row.signing_message, &proof.signature)
        .map_err(|_| ApiError::PermissionDenied)?;
    row.recover = proof.recover;
    Ok(row)
}

impl Verified {
    pub(super) fn require_fresh(&self, policy: Option<&Policy>) -> Result<()> {
        if self.recover {
            return Err(ApiError::NotFound("s3_receipt_not_found".into()));
        }
        if self.expired
            || self.event_id.is_some()
            || !policy.is_some_and(|p| p.active && p.generation == self.policy_generation)
        {
            return Err(precondition("s3_confirmation_expired_or_inactive"));
        }
        Ok(())
    }
    pub(super) async fn consume(self, tx: &mut Tx<'_>, event: Uuid) -> Result<()> {
        let changed = sqlx::query("UPDATE kshift.workflow_s3_challenge SET event_id=$2,consumed_at=clock_timestamp() WHERE id=$1 AND expires_at > clock_timestamp() AND event_id IS NULL")
            .bind(self.id).bind(event).execute(&mut **tx).await.map_err(db)?.rows_affected();
        if changed != 1 {
            return Err(precondition("s3_confirmation_expired_or_inactive"));
        }
        Ok(())
    }
}

pub(super) async fn has_receipt(tx: &mut Tx<'_>, event: Uuid) -> Result<bool> {
    sqlx::query_scalar("SELECT EXISTS(SELECT FROM kshift.workflow_s3_challenge WHERE event_id=$1)")
        .bind(event)
        .fetch_one(&mut **tx)
        .await
        .map_err(db)
}

impl WorkflowApi {
    async fn s3_source(
        &self,
        tx: &mut Tx<'_>,
        key: Key,
        state: &WorkflowState,
    ) -> Result<(String, i64)> {
        let discussion = state.discussion.as_ref().ok_or(ApiError::Internal)?;
        sqlx::query_as("SELECT o.source_version,b.version FROM kshift.github_external_object o JOIN kshift.github_project_binding b ON b.id=o.binding_id JOIN kshift.github_connection c ON c.id=b.connection_id WHERE b.id=$1 AND b.project_id=$2 AND o.kind='discussion' AND o.external_object_id=$3 AND b.state='enabled' AND c.state='active' AND o.visibility='visible' AND NOT o.is_truncated AND o.freshness='fresh' AND b.freshness='fresh' AND o.last_synced_at >= clock_timestamp()-make_interval(secs => $4::double precision) AND b.last_success_at >= clock_timestamp()-make_interval(secs => $4::double precision) FOR SHARE OF o,b,c")
            .bind(id(&discussion.binding_id)?).bind(key.project).bind(&discussion.external_object_id).bind(self.provider_freshness_seconds as f64)
            .fetch_optional(&mut **tx).await.map_err(db)?.ok_or_else(|| precondition("s3_discussion_not_fresh"))
    }

    pub(super) async fn s3_impact(
        &self,
        tx: &mut Tx<'_>,
        key: Key,
        actor: Uuid,
        project_role: &str,
        state: &WorkflowState,
        evaluated: &core::Evaluation,
    ) -> Result<WorkflowS3Impact> {
        let discussion = state.discussion.as_ref().ok_or(ApiError::Internal)?;
        let (source_version, binding_version) = self.s3_source(tx, key, state).await?;
        let role = evaluated
            .actor
            .as_ref()
            .ok_or(ApiError::PermissionDenied)?
            .role;
        require_human(tx, key, actor, role).await?;
        let baseline = state.baseline.as_ref().ok_or(ApiError::Internal)?;
        Ok(WorkflowS3Impact {
            decision: Some(evaluated.decision.clone()),
            actor_id: actor.to_string(),
            role,
            project_role: project_role.into(),
            discussion: Some(discussion.clone()),
            discussion_source_version: source_version,
            binding_version: binding_version as u64,
            baseline_status: baseline.status,
            baseline_version: baseline.locked_versions.last().map_or(0, |v| v.version),
        })
    }

    pub(super) async fn s3_draft(
        &self,
        actor: Uuid,
        request: DraftWorkflowTransitionRequest,
    ) -> Result<DraftWorkflowTransitionResponse> {
        let (key, command) = input(request.selector, request.transition)?;
        let (mut tx, _) = self.begin(key, actor, false).await?;
        self.s3_active(&mut tx, key).await?;
        let (state, previous) = state(&mut tx, key, false).await?;
        // This decision is draft eligibility, not the operator's authority.
        // Start has no approval, evidence or other guard; only a readable scope,
        // a fresh source and the narrow resolved edge are needed to propose it.
        let mut decision = core::evaluate(
            &state,
            &command,
            previous.as_ref(),
            &Roster::default(),
            actor,
            &[],
        )
        .decision;
        if protected_edge(&state, &command, &decision) {
            self.s3_source(&mut tx, key, &state).await?;
            decision.reasons.retain(|reason| reason != "role_denied");
            decision.allowed = decision.reasons.is_empty();
        } else {
            decision.allowed = false;
            decision.reasons.push("s3_action_excluded".into());
        }
        Ok(DraftWorkflowTransitionResponse {
            decision: Some(decision),
        })
    }

    async fn s3_active(&self, tx: &mut Tx<'_>, key: Key) -> Result<Policy> {
        if !self.s3_tls {
            return Err(precondition("s3_requires_tls"));
        }
        policy(tx, key.project)
            .await?
            .filter(|p| p.active)
            .ok_or_else(|| precondition("s3_inactive"))
    }

    async fn s3_evaluate(
        &self,
        tx: &mut Tx<'_>,
        key: Key,
        actor: Uuid,
        role: &str,
        command: &WorkflowTransitionRequest,
    ) -> Result<(Policy, core::Evaluation, Option<WorkflowS3Impact>)> {
        let policy = self.s3_active(tx, key).await?;
        let (state, previous) = state(tx, key, false).await?;
        let roster = roster(tx, key.project).await?;
        let mut evaluated = core::evaluate(&state, command, previous.as_ref(), &roster, actor, &[]);
        if !protected_edge(&state, command, &evaluated.decision) {
            evaluated.decision.allowed = false;
            evaluated.decision.reasons.push("s3_action_excluded".into());
        }
        let impact = if evaluated.decision.allowed {
            let principal = evaluated.actor.as_ref().and_then(|a| roster.get(&a.role));
            if !principal.is_some_and(|p| p.human) {
                return Err(ApiError::PermissionDenied);
            }
            Some(
                self.s3_impact(tx, key, actor, role, &state, &evaluated)
                    .await?,
            )
        } else {
            None
        };
        Ok((policy, evaluated, impact))
    }

    pub(super) async fn s3_preview(
        &self,
        actor: Uuid,
        request: PreviewS3WorkflowTransitionRequest,
        issue: Option<Vec<u8>>,
    ) -> Result<(
        PreviewS3WorkflowTransitionResponse,
        Option<IssueWorkflowTransitionChallengeResponse>,
    )> {
        let (key, command) = input(request.selector, request.transition)?;
        let session = session(request.session)?;
        let (mut tx, role) = self.begin(key, actor, true).await?;
        let (policy, evaluation, impact) = self
            .s3_evaluate(&mut tx, key, actor, &role, &command)
            .await?;
        credential(&mut tx, key, actor, session, issue.is_some()).await?;
        let Some(impact) = impact else {
            if issue.is_some() {
                return Err(precondition("s3_preview_denied"));
            }
            return Ok((
                PreviewS3WorkflowTransitionResponse {
                    impact: Some(WorkflowS3Impact {
                        decision: Some(evaluation.decision),
                        ..Default::default()
                    }),
                    impact_sha256: vec![],
                },
                None,
            ));
        };
        let encoded = command.encode_to_vec();
        let impact_sha = impact_digest(&impact, &encoded);
        let challenge = if let Some(expected) = issue {
            if expected != impact_sha {
                return Err(precondition("s3_impact_changed"));
            }
            let client_id = id(&command.client_id)?;
            let command_id = id(&command.command_id)?;
            let existing: Option<(Uuid, Vec<u8>, i64)> = sqlx::query_as("SELECT id,signing_message,extract(epoch FROM expires_at)::bigint FROM kshift.workflow_s3_challenge WHERE workflow_id=$1 AND credential_id=$2 AND session_id=$3 AND policy_generation=$4 AND client_id=$5 AND command_id=$6 AND impact_sha256=$7 AND event_id IS NULL AND expires_at > clock_timestamp() ORDER BY created_at DESC LIMIT 1")
                .bind(key.workflow).bind(session.credential).bind(session.id).bind(policy.generation).bind(client_id).bind(command_id).bind(impact_sha.as_slice()).fetch_optional(&mut *tx).await.map_err(db)?;
            if let Some((id, signing_message, expires_at_unix_seconds)) = existing {
                tx.commit().await.map_err(db)?;
                return Ok((
                    PreviewS3WorkflowTransitionResponse {
                        impact: Some(impact),
                        impact_sha256: impact_sha.to_vec(),
                    },
                    Some(IssueWorkflowTransitionChallengeResponse {
                        challenge_id: id.to_string(),
                        signing_message,
                        expires_at_unix_seconds,
                    }),
                ));
            }
            let count: i64 = sqlx::query_scalar("SELECT count(*) FROM kshift.workflow_s3_challenge WHERE credential_id=$1 AND event_id IS NULL AND expires_at > clock_timestamp()")
                .bind(session.credential).fetch_one(&mut *tx).await.map_err(db)?;
            if count >= 8 {
                return Err(precondition("s3_too_many_challenges"));
            }
            let challenge = Uuid::new_v4();
            let cmd_hash = digest(b"kshift-s3-command-v1", &[&encoded]);
            let now: i64 =
                sqlx::query_scalar("SELECT floor(extract(epoch FROM clock_timestamp()))::bigint")
                    .fetch_one(&mut *tx)
                    .await
                    .map_err(db)?;
            let expires = now + TTL_SECONDS;
            let signing = digest(
                b"kshift-s3-confirm-v1",
                &[
                    challenge.as_bytes(),
                    actor.as_bytes(),
                    session.credential.as_bytes(),
                    session.id.as_bytes(),
                    key.project.as_bytes(),
                    key.workflow.as_bytes(),
                    policy.generation.as_bytes(),
                    &cmd_hash,
                    &impact_sha,
                    &expires.to_be_bytes(),
                ],
            );
            sqlx::query("INSERT INTO kshift.workflow_s3_challenge(id,workflow_id,credential_id,session_id,policy_generation,client_id,command_id,command_sha256,impact_sha256,signing_message,expected_revision,source_version,binding_version,expires_at) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,to_timestamp($14::double precision))")
                .bind(challenge).bind(key.workflow).bind(session.credential).bind(session.id).bind(policy.generation)
                .bind(id(&command.client_id)?).bind(id(&command.command_id)?).bind(cmd_hash.as_slice()).bind(impact_sha.as_slice()).bind(signing.as_slice()).bind(bigint(command.expected_revision)?).bind(&impact.discussion_source_version).bind(bigint(impact.binding_version)?).bind(expires as f64).execute(&mut *tx).await.map_err(db)?;
            Some(IssueWorkflowTransitionChallengeResponse {
                challenge_id: challenge.to_string(),
                signing_message: signing.to_vec(),
                expires_at_unix_seconds: expires,
            })
        } else {
            None
        };
        tx.commit().await.map_err(db)?;
        Ok((
            PreviewS3WorkflowTransitionResponse {
                impact: Some(impact),
                impact_sha256: impact_sha.to_vec(),
            },
            challenge,
        ))
    }

    pub(super) async fn s3_commit(
        &self,
        actor: Uuid,
        request: CommitS3WorkflowTransitionRequest,
    ) -> Result<ExecuteWorkflowTransitionResponse> {
        if !self.s3_tls {
            return Err(precondition("s3_requires_tls"));
        }
        if !(8..=80).contains(&request.signature_der.len()) {
            return Err(ApiError::PermissionDenied);
        }
        let preview = request.preview.ok_or_else(|| bad("preview required"))?;
        let challenge = id(&request.challenge_id)?;
        let proof = CommitProof {
            challenge,
            session: session(preview.session)?,
            signature: request.signature_der,
            recover: request.recover_only,
        };
        let result = self
            .transition(
                actor,
                preview.selector,
                preview.transition,
                true,
                Some(proof),
            )
            .await;
        if result.as_ref().map_or(true, |r| r.record.is_none()) {
            let outcome = match &result {
                Ok(_) => "guard_denied",
                Err(ApiError::PermissionDenied) => "permission_denied",
                Err(ApiError::NotFound(_)) => "receipt_missing",
                Err(ApiError::FailedPrecondition(_)) => "precondition",
                Err(_) => "error",
            };
            tracing::info!(%actor, %challenge, %outcome, "workflow S3 submit did not commit");
        }
        result
    }
}
