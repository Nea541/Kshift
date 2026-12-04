//! Pure v1 contract checks. No permissions, live gate evaluation, or writes.

mod join;
mod template;

#[cfg(test)]
mod tests;

use std::collections::BTreeSet;

use sha2::{Digest, Sha256};
use thiserror::Error;

use crate::v1::*;

pub use join::{evaluate_join, platform_fork};
use template::STAGES;
pub use template::{delivery_template, delivery_template_pin, gate_profile};

#[derive(Debug, Error, PartialEq, Eq)]
pub enum WorkflowContractError {
    #[error("unsupported workflow template pin")]
    Template,
    #[error("invalid workflow state or active attempt sequence")]
    State,
    #[error("invalid workflow command identity")]
    Command,
    #[error("workflow revision does not match")]
    Revision,
    #[error("transition is not declared for the current frontier attempt")]
    Transition,
    #[error("transition reason is required")]
    Reason,
    #[error("invalid rollback target")]
    Rollback,
    #[error("invalid generated tier profile or upgrade")]
    TierProfile,
    #[error("invalid or drifting target platforms")]
    Platforms,
    #[error("invalid expected effect baseline or evidence")]
    Baseline,
    #[error("invalid fork/join definition or result")]
    Join,
    #[error("invalid writeback identity")]
    Writeback,
}

fn present(value: &str) -> bool {
    !value.trim().is_empty()
}

fn platform_key(value: &str) -> bool {
    !value.is_empty()
        && value.split('-').all(|part| {
            !part.is_empty()
                && part
                    .bytes()
                    .all(|byte| byte.is_ascii_lowercase() || byte.is_ascii_digit())
        })
}

fn platforms(values: &[String]) -> Result<BTreeSet<&str>, WorkflowContractError> {
    let keys: BTreeSet<_> = values.iter().map(String::as_str).collect();
    if keys.is_empty() || keys.len() != values.len() || !keys.iter().all(|key| platform_key(key)) {
        return Err(WorkflowContractError::Platforms);
    }
    Ok(keys)
}

fn valid_evidence(evidence: &WorkflowEvidenceRef) -> bool {
    let kind = evidence.kind();
    present(&evidence.evidence_id)
        && kind != WorkflowEvidenceKind::Unspecified
        && (kind != WorkflowEvidenceKind::ProviderFact
            || evidence.source_version.as_deref().is_some_and(present))
}

fn has_evidence(evidence: &[WorkflowEvidenceRef], kind: WorkflowEvidenceKind) -> bool {
    evidence
        .iter()
        .any(|item| item.kind() == kind && valid_evidence(item))
}

fn valid_profile(metadata: &WorkflowIntakeMetadata) -> Result<(), WorkflowContractError> {
    let profile = metadata
        .gate_profile
        .as_ref()
        .ok_or(WorkflowContractError::TierProfile)?;
    if *profile
        != gate_profile(
            profile.requested_tier(),
            profile.effective_tier(),
            profile.upgrade_reason.as_deref(),
        )?
    {
        return Err(WorkflowContractError::TierProfile);
    }
    Ok(())
}

/// Checks the proposed next lock. The caller must establish that intake is being
/// completed and that the approval reference names a real, authorized approval.
pub fn validate_intake_lock(
    proposed: &WorkflowIntakeMetadata,
    previous: Option<&WorkflowIntakeMetadata>,
) -> Result<(), WorkflowContractError> {
    valid_profile(proposed)?;
    let target_set = platforms(&proposed.target_platforms)?;
    let (revision, changed) = match previous {
        None => (1, false),
        Some(previous) => (
            previous
                .revision
                .checked_add(1)
                .ok_or(WorkflowContractError::Platforms)?,
            platforms(&previous.target_platforms)? != target_set,
        ),
    };
    if proposed.revision != revision
        || (changed
            && !proposed.platform_change_approval.as_ref().is_some_and(|e| {
                valid_evidence(e) && e.kind() == WorkflowEvidenceKind::HumanApproval
            }))
    {
        return Err(WorkflowContractError::Platforms);
    }
    Ok(())
}

pub fn validate_platform_inheritance(
    metadata: &WorkflowIntakeMetadata,
    projection: &WorkflowInheritedPlatforms,
) -> Result<(), WorkflowContractError> {
    if metadata.revision == 0
        || metadata.revision != projection.intake_revision
        || platforms(&metadata.target_platforms)? != platforms(&projection.platform_keys)?
    {
        return Err(WorkflowContractError::Platforms);
    }
    Ok(())
}

fn baseline_is_valid(baseline: &WorkflowBaseline) -> bool {
    use WorkflowBaselineStatus::*;
    match baseline.status() {
        Draft => baseline.locked_versions.is_empty(),
        Locked | Unfrozen => {
            (!baseline.locked_versions.is_empty())
                && (baseline.status() != Locked || baseline.draft_content.is_none())
                && baseline
                    .locked_versions
                    .iter()
                    .enumerate()
                    .all(|(index, version)| {
                        version.version as usize == index + 1
                            && version.review_attempt.as_ref().is_some_and(|attempt| {
                                attempt.stage() == WorkflowStage::RequirementsReview
                                    && attempt.attempt > 0
                            })
                            && version.content.as_ref().is_some_and(|content| {
                                present(&content.target_metrics)
                                    && present(&content.experience_boundaries)
                                    && present(&content.acceptance_criteria)
                            })
                            && match version.demo_not_applicable_reason.as_deref() {
                                Some(reason) => present(reason),
                                None => {
                                    has_evidence(&version.evidence, WorkflowEvidenceKind::Artifact)
                                }
                            }
                            && version.evidence.iter().all(valid_evidence)
                            && has_evidence(&version.evidence, WorkflowEvidenceKind::HumanApproval)
                    })
        }
        Unspecified => false,
    }
}

/// Validates a new lock against immutable history and the current review attempt.
/// Evidence freshness, authority and gate results are established outside this check.
pub fn validate_baseline_lock(
    baseline: &WorkflowBaseline,
    review: &WorkflowNodeAttempt,
    profile: &WorkflowGateProfile,
    proposed: &WorkflowBaselineVersion,
) -> Result<(), WorkflowContractError> {
    let candidate = proposed.review_attempt.as_ref();
    let demo = gate_profile(
        profile.requested_tier(),
        profile.effective_tier(),
        profile.upgrade_reason.as_deref(),
    )?;
    if demo != *profile {
        return Err(WorkflowContractError::TierProfile);
    }
    let demo = demo
        .gates
        .iter()
        .find(|g| g.stage() == WorkflowStage::RequirementsReview && g.gate_key == "demo")
        .and_then(|g| g.requirement.as_ref())
        .expect("default review has a demo requirement");
    if !baseline_is_valid(baseline)
        || baseline.status() == WorkflowBaselineStatus::Locked
        || !matches!(
            review.status(),
            WorkflowNodeStatus::InProgress | WorkflowNodeStatus::PendingVerification
        )
        || review.attempt.as_ref() != candidate
        || !candidate.is_some_and(|attempt| {
            attempt.stage() == WorkflowStage::RequirementsReview && attempt.attempt > 0
        })
        || !demo.required_evidence_kinds.iter().all(|&kind| {
            has_evidence(
                &proposed.evidence,
                WorkflowEvidenceKind::try_from(kind).expect("typed gate evidence"),
            )
        })
    {
        return Err(WorkflowContractError::Baseline);
    }
    if baseline.locked_versions.last().is_some_and(|last| {
        last.review_attempt
            .as_ref()
            .zip(candidate)
            .is_some_and(|(old, new)| old.attempt >= new.attempt)
    }) {
        return Err(WorkflowContractError::Baseline);
    }
    if proposed.demo_not_applicable_reason.is_some() && demo.mode() == WorkflowGateMode::Substitute
    {
        return Err(WorkflowContractError::Baseline);
    }
    let mut locked = baseline.clone();
    locked.draft_content = None;
    locked.status = WorkflowBaselineStatus::Locked.into();
    locked.locked_versions.push(proposed.clone());
    if !baseline_is_valid(&locked) {
        return Err(WorkflowContractError::Baseline);
    }
    Ok(())
}

/// Checks materialization and metadata references in the current snapshot.
/// It does not re-evaluate the evidence that produced historical completions.
pub fn validate_active_state(state: &WorkflowState) -> Result<(), WorkflowContractError> {
    use WorkflowContractError as E;
    if state.template.as_ref() != Some(delivery_template_pin()) {
        return Err(E::Template);
    }
    if !present(&state.workflow_id)
        || !state
            .discussion
            .as_ref()
            .is_some_and(|d| present(&d.binding_id) && present(&d.external_object_id))
    {
        return Err(E::State);
    }
    let max_attempt = state.revision.checked_add(1).ok_or(E::Revision)?;
    let n = state.active_attempts.len();
    if n == 0 || n > STAGES.len() {
        return Err(E::State);
    }
    let mut last_attempt = 0;
    for (index, (node, &stage)) in state.active_attempts.iter().zip(&STAGES).enumerate() {
        if !node.attempt.as_ref().is_some_and(|a| {
            a.stage() == stage && (last_attempt < a.attempt && a.attempt <= max_attempt)
        }) || node.status() == WorkflowNodeStatus::Unspecified
            || (index + 1 < n && node.status() != WorkflowNodeStatus::Completed)
            || (index + 1 == n
                && n < STAGES.len()
                && node.status() == WorkflowNodeStatus::Completed)
        {
            return Err(E::State);
        }
        last_attempt = node.attempt.expect("checked attempt").attempt;
    }
    let baseline = state
        .baseline
        .as_ref()
        .filter(|b| baseline_is_valid(b))
        .ok_or(E::Baseline)?;
    let current_baseline = if baseline.status() == WorkflowBaselineStatus::Locked {
        let lock = baseline
            .locked_versions
            .last()
            .expect("checked locked history");
        if n < 2 || state.active_attempts[1].attempt != lock.review_attempt {
            return Err(E::Baseline);
        }
        Some(lock.version)
    } else {
        None
    };
    if n > 2 && current_baseline.is_none() {
        return Err(E::Baseline);
    }
    if let Some(intake) = state.locked_intake.as_ref() {
        valid_profile(intake)?;
        if intake.revision == 0 {
            return Err(E::Platforms);
        }
        platforms(&intake.target_platforms)?;
    } else if n > 1 {
        return Err(E::Platforms);
    }
    for (index, node) in state.active_attempts.iter().enumerate() {
        if index > 0 && node.intake_revision != state.locked_intake.as_ref().map(|m| m.revision) {
            return Err(E::Platforms);
        }
        if index > 1 && node.baseline_version != current_baseline {
            return Err(E::Baseline);
        }
        let mut keys = BTreeSet::new();
        let stage = &delivery_template().stages[index];
        for item in &node.matrix_items {
            let gate = stage
                .gates
                .iter()
                .find(|g| g.key == item.gate_key)
                .ok_or(E::State)?;
            if !keys.insert(&item.gate_key)
                || item.status() == WorkflowMatrixStatus::Unspecified
                || !item
                    .dri
                    .as_ref()
                    .is_some_and(|d| present(&d.actor_id) && d.role == gate.dri_role)
                || item.supporting_roles.iter().any(|&r| {
                    matches!(
                        WorkflowRole::try_from(r),
                        Ok(WorkflowRole::Unspecified) | Err(_)
                    )
                })
                || !item.evidence.iter().all(valid_evidence)
            {
                return Err(E::State);
            }
        }
    }
    Ok(())
}

#[derive(Debug, PartialEq)]
pub struct TransitionShape<'a> {
    pub definition: &'a WorkflowTransitionDefinition,
    pub destination: WorkflowAttemptRef,
    pub unlock_successor: Option<WorkflowAttemptRef>,
    pub rollback: Option<WorkflowRollbackImpact>,
}

/// Resolves a declared edge against the current active prefix. The result is
/// structural only: never treat it as approval to execute a transition.
pub fn resolve_transition(
    state: &WorkflowState,
    request: &WorkflowTransitionRequest,
) -> Result<TransitionShape<'static>, WorkflowContractError> {
    use WorkflowContractError as E;
    if request.expected_revision != state.revision {
        return Err(E::Revision);
    }
    if !present(&request.client_id) || !present(&request.command_id) {
        return Err(E::Command);
    }
    validate_active_state(state)?;
    let max_attempt = state.revision.checked_add(1).ok_or(E::Revision)?;
    let frontier = state.active_attempts.last().expect("checked active prefix");
    let n = state.active_attempts.len();
    let source = request
        .source
        .as_ref()
        .filter(|source| Some(*source) == frontier.attempt.as_ref())
        .ok_or(E::Transition)?;
    let stage = &delivery_template().stages[n - 1];
    let definition = stage
        .transitions
        .iter()
        .find(|edge| edge.from == frontier.status && edge.action == request.action)
        .ok_or(E::Transition)?;
    if definition
        .guards
        .contains(&WorkflowGuard::ReasonRecorded.into())
        && !request.reason.as_deref().is_some_and(present)
    {
        return Err(E::Reason);
    }
    let allocate = |stage| {
        Ok::<_, E>(WorkflowAttemptRef {
            stage,
            attempt: max_attempt.checked_add(1).ok_or(E::Revision)?,
        })
    };
    let mut rollback = None;
    let mut destination = *source;
    if request.action() == WorkflowAction::Rollback {
        let target_index = STAGES
            .iter()
            .position(|stage| Some(i32::from(*stage)) == request.rollback_target)
            .filter(|&index| index < n)
            .ok_or(E::Rollback)?;
        let baseline = state
            .baseline
            .as_ref()
            .filter(|b| baseline_is_valid(b))
            .ok_or(E::Baseline)?;
        let locked = baseline.status() == WorkflowBaselineStatus::Locked;
        let target = state.active_attempts[target_index]
            .attempt
            .expect("checked active prefix");
        rollback = Some(WorkflowRollbackImpact {
            target_previous_attempt: Some(target),
            invalidated_downstream: state.active_attempts[target_index + 1..]
                .iter()
                .filter_map(|a| a.attempt)
                .collect(),
            unfreeze_baseline: locked && target_index <= 1,
            previous_locked_baseline_version: baseline.locked_versions.last().map(|b| b.version),
            unlock_intake_metadata: target_index == 0,
        });
        destination = allocate(target.stage)?;
    } else if request.rollback_target.is_some() {
        return Err(E::Rollback);
    } else if request.action() == WorkflowAction::Restart {
        // A rejected review with a locked Baseline requires explicit rollback
        // to unfreeze it; restart cannot silently keep or replace that lock.
        if definition
            .guards
            .contains(&WorkflowGuard::ReviewBaselineNotLocked.into())
            && state
                .baseline
                .as_ref()
                .is_some_and(|b| b.status() == WorkflowBaselineStatus::Locked)
        {
            return Err(E::Baseline);
        }
        destination = allocate(destination.stage)?;
    }
    let unlock_successor = if request.action() == WorkflowAction::Complete {
        STAGES
            .get(n)
            .map(|stage| allocate((*stage).into()))
            .transpose()?
    } else {
        None
    };
    Ok(TransitionShape {
        definition,
        destination,
        unlock_successor,
        rollback,
    })
}

/// Creates the same outbox identity for every retry of the same committed event.
/// Persistence must enforce the uniqueness of the event and the outbox key.
pub fn discussion_writeback(
    state: &WorkflowState,
    event: &WorkflowTransitionRecord,
) -> Result<WorkflowDiscussionWriteback, WorkflowContractError> {
    let discussion = state
        .discussion
        .as_ref()
        .filter(|d| present(&d.binding_id) && present(&d.external_object_id))
        .ok_or(WorkflowContractError::Writeback)?;
    if !present(&event.workflow_id)
        || !present(&event.event_id)
        || state.workflow_id != event.workflow_id
        || event.revision == 0
        || event.revision > state.revision
        || event.template.as_ref() != Some(delivery_template_pin())
    {
        return Err(WorkflowContractError::Writeback);
    }
    let mut hasher = Sha256::new();
    for item in [&event.workflow_id, &event.event_id] {
        hasher.update((item.len() as u64).to_be_bytes());
        hasher.update(item.as_bytes());
    }
    Ok(WorkflowDiscussionWriteback {
        workflow_id: event.workflow_id.clone(),
        event_id: event.event_id.clone(),
        discussion: Some(discussion.clone()),
        idempotency_key: format!("wf-discussion-v1:{}", hex::encode(hasher.finalize())),
        revision: event.revision,
    })
}

/// Projection of protobuf's imported timestamp for the bounded workflow C ABI.
pub(crate) mod timestamp_json {
    use prost_types::Timestamp;
    use serde::{Deserialize, Deserializer, Serialize, Serializer};

    #[derive(Serialize, Deserialize)]
    #[serde(deny_unknown_fields)]
    struct TimestampParts {
        seconds: i64,
        nanos: i32,
    }

    pub fn serialize<S: Serializer>(
        value: &Option<Timestamp>,
        serializer: S,
    ) -> Result<S::Ok, S::Error> {
        value
            .as_ref()
            .map(|t| TimestampParts {
                seconds: t.seconds,
                nanos: t.nanos,
            })
            .serialize(serializer)
    }

    pub fn deserialize<'de, D: Deserializer<'de>>(
        deserializer: D,
    ) -> Result<Option<Timestamp>, D::Error> {
        Option::<TimestampParts>::deserialize(deserializer).map(|value| {
            value.map(|t| Timestamp {
                seconds: t.seconds,
                nanos: t.nanos,
            })
        })
    }
}
