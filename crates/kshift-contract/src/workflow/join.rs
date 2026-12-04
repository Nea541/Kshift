use std::collections::{BTreeMap, BTreeSet};

use super::{platforms, present, valid_evidence, WorkflowContractError};
use crate::v1::*;

/// Derives an all-targets fork from locked intake, not from editable per-stage lists.
pub fn platform_fork(
    stage: WorkflowStage,
    gate_key: &str,
    metadata: &WorkflowIntakeMetadata,
) -> Result<WorkflowFork, WorkflowContractError> {
    use WorkflowContractError::Join as Invalid;
    super::valid_profile(metadata)?;
    let profile = metadata.gate_profile.as_ref().expect("validated profile");
    let requirement = profile
        .gates
        .iter()
        .find(|g| g.stage() == stage && g.gate_key == gate_key)
        .and_then(|g| g.requirement.as_ref())
        .ok_or(Invalid)?;
    let gate = super::delivery_template()
        .stages
        .iter()
        .find(|s| s.stage() == stage)
        .and_then(|s| s.gates.iter().find(|g| g.key == gate_key))
        .ok_or(Invalid)?;
    if !gate.all_target_platforms
        || gate.fork.is_some()
        || metadata.revision == 0
        || requirement.mode() == WorkflowGateMode::Omitted
    {
        return Err(Invalid);
    }
    let branches = platforms(&metadata.target_platforms)?
        .into_iter()
        .map(|platform| WorkflowBranchDefinition {
            key: platform.into(),
            role: gate.dri_role,
            required_evidence_kinds: requirement.required_evidence_kinds.clone(),
            platform_key: Some(platform.into()),
        })
        .collect();
    Ok(WorkflowFork {
        branches,
        join_rule: WorkflowJoinRule::All.into(),
        ..Default::default()
    })
}

/// Aggregates already evaluated branch facts; it does not authenticate the DRI or
/// compute freshness. Any/quorum disposition is applied by the runtime on success.
pub fn evaluate_join(
    fork: &WorkflowFork,
    attempt: &WorkflowAttemptRef,
    results: &[WorkflowBranchResult],
) -> Result<WorkflowGateVerdict, WorkflowContractError> {
    use WorkflowContractError::Join as Invalid;
    use WorkflowGateVerdict::*;
    use WorkflowJoinRule::{All, Any, Quorum, RoleIndependent};
    let count = fork.branches.len();
    if count == 0 || attempt.attempt == 0 || attempt.stage() == WorkflowStage::Unspecified {
        return Err(Invalid);
    }
    let rule = fork.join_rule();
    let threshold = match (rule, fork.quorum) {
        (All | RoleIndependent, None) => count,
        (Any, None) => 1,
        (Quorum, Some(n)) if n > 0 && (n as usize) <= count => n as usize,
        _ => return Err(Invalid),
    };
    if (matches!(rule, Any | Quorum)
        && fork.remaining_branches() == WorkflowBranchDisposition::Unspecified)
        || (matches!(rule, All | RoleIndependent) && fork.remaining_branches.is_some())
        || fork
            .same_actor_exception_reason
            .as_deref()
            .is_some_and(|reason| rule != RoleIndependent || !present(reason))
    {
        return Err(Invalid);
    }
    let mut branches = BTreeMap::new();
    let mut roles = BTreeSet::new();
    for branch in &fork.branches {
        if !present(&branch.key)
            || branch.role() == WorkflowRole::Unspecified
            || branches.insert(branch.key.as_str(), branch).is_some()
            || branch.required_evidence_kinds.is_empty()
            || branch.required_evidence_kinds.iter().any(|&k| {
                matches!(
                    WorkflowEvidenceKind::try_from(k),
                    Ok(WorkflowEvidenceKind::Unspecified) | Err(_)
                )
            })
            || (rule == RoleIndependent
                && (branch.role() == WorkflowRole::System
                    || !roles.insert(branch.role)
                    || !branch
                        .required_evidence_kinds
                        .contains(&WorkflowEvidenceKind::HumanApproval.into())))
        {
            return Err(Invalid);
        }
    }
    let mut actors = BTreeSet::new();
    let mut seen = BTreeSet::new();
    let (mut passed, mut failed, mut stale) = (0, 0, 0);
    for result in results {
        let branch = branches.get(result.branch_key.as_str()).ok_or(Invalid)?;
        let dri = result
            .dri
            .as_ref()
            .filter(|d| d.role == branch.role && present(&d.actor_id))
            .ok_or(Invalid)?;
        if result.attempt.as_ref() != Some(attempt) || !seen.insert(result.branch_key.as_str()) {
            return Err(Invalid);
        }
        match result.verdict() {
            Passed => {
                if !result.evidence.iter().all(valid_evidence)
                    || !branch
                        .required_evidence_kinds
                        .iter()
                        .all(|&kind| result.evidence.iter().any(|e| e.kind == kind))
                    || (rule == RoleIndependent
                        && fork.same_actor_exception_reason.is_none()
                        && !actors.insert(dri.actor_id.as_str()))
                {
                    return Err(Invalid);
                }
                passed += 1;
            }
            Failed => failed += 1,
            Stale => stale += 1,
            Unknown => (),
            Unspecified => return Err(Invalid),
        }
    }
    Ok(if passed >= threshold {
        Passed
    } else if count - failed < threshold {
        Failed
    } else if stale > 0 {
        Stale
    } else {
        Unknown
    })
}
