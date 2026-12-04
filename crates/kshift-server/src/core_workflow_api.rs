//! Shell-neutral workflow evaluation. Transport and repository code supply only
//! authenticated principals, attempt-bound attestations and checked provider facts.
use std::collections::BTreeMap;

use contract::{v1::*, workflow::*};
use uuid::Uuid;

#[derive(Clone, Copy)]
pub(crate) struct Principal {
    pub actor: Uuid,
    pub human: bool,
}
pub(crate) type Roster = BTreeMap<i32, Principal>;

pub(crate) struct Attestation {
    pub input: RecordWorkflowEvidenceRequest,
    pub id: Uuid,
    pub actor: Uuid,
    pub expired: bool,
    pub provider: WorkflowGateVerdict,
}

impl Attestation {
    pub fn evidence(&self) -> Vec<WorkflowEvidenceRef> {
        use WorkflowEvidenceKind::*;
        let entry =
            |kind: WorkflowEvidenceKind, index: usize, source_version| WorkflowEvidenceRef {
                evidence_id: format!("{}:{}:{index}", self.id, kind as i32),
                kind: kind.into(),
                source_version,
            };
        std::iter::once(entry(HumanApproval, 0, None))
            .chain(
                self.input
                    .artifact_refs
                    .iter()
                    .enumerate()
                    .map(|(i, _)| entry(Artifact, i, None)),
            )
            .chain(
                self.input
                    .source_facts
                    .iter()
                    .enumerate()
                    .map(|(i, f)| entry(ProviderFact, i, Some(f.source_version.clone()))),
            )
            .collect()
    }
}

pub(crate) fn initial_state(
    id: Uuid,
    discussion: WorkflowDiscussionRef,
    roster: &Roster,
) -> WorkflowState {
    WorkflowState {
        workflow_id: id.to_string(),
        discussion: Some(discussion),
        template: Some(delivery_template_pin().clone()),
        active_attempts: vec![new_node(
            WorkflowAttemptRef {
                stage: WorkflowStage::RequirementsIntake.into(),
                attempt: 1,
            },
            WorkflowNodeStatus::NotStarted.into(),
            None,
            None,
            roster,
        )],
        baseline: Some(WorkflowBaseline {
            status: WorkflowBaselineStatus::Draft.into(),
            ..Default::default()
        }),
        ..Default::default()
    }
}

fn new_node(
    attempt: WorkflowAttemptRef,
    status: i32,
    intake: Option<&WorkflowIntakeMetadata>,
    baseline_version: Option<u32>,
    roster: &Roster,
) -> WorkflowNodeAttempt {
    let stage = stage_definition(attempt.stage);
    let matrix_items = stage
        .gates
        .iter()
        .filter_map(|gate| {
            let principal = roster.get(&gate.dri_role)?;
            let omitted = intake
                .and_then(|i| i.gate_profile.as_ref())
                .is_some_and(|profile| {
                    profile.gates.iter().any(|g| {
                        g.stage == stage.stage
                            && g.gate_key == gate.key
                            && g.requirement
                                .as_ref()
                                .is_some_and(|r| r.mode() == WorkflowGateMode::Omitted)
                    })
                });
            (!omitted && principal.human).then(|| WorkflowMatrixItem {
                gate_key: gate.key.clone(),
                status: WorkflowMatrixStatus::NotStarted.into(),
                dri: Some(WorkflowDri {
                    actor_id: principal.actor.to_string(),
                    role: gate.dri_role,
                }),
                ..Default::default()
            })
        })
        .collect();
    WorkflowNodeAttempt {
        attempt: Some(attempt),
        status,
        intake_revision: intake.map(|i| i.revision),
        baseline_version,
        matrix_items,
    }
}

pub(crate) fn stage_definition(stage: i32) -> &'static WorkflowStageDefinition {
    delivery_template()
        .stages
        .iter()
        .find(|s| s.stage == stage)
        .expect("validated stage")
}

pub(crate) fn frontier(state: &WorkflowState) -> &WorkflowNodeAttempt {
    state.active_attempts.last().expect("validated prefix")
}

pub(crate) fn requirements(state: &WorkflowState) -> Vec<WorkflowEffectiveGate> {
    let stage = frontier(state).attempt.expect("validated attempt").stage;
    let profile = state
        .locked_intake
        .as_ref()
        .and_then(|i| i.gate_profile.clone())
        .unwrap_or_else(|| {
            gate_profile(WorkflowTier::L1, WorkflowTier::L1, None).expect("base profile")
        });
    profile
        .gates
        .into_iter()
        .filter(|g| g.stage == stage)
        .collect()
}

pub(crate) fn explain(
    state: &WorkflowState,
    roster: &Roster,
    attestations: &[Attestation],
) -> ExplainWorkflowGatesResponse {
    let node = frontier(state);
    let attempt = node.attempt.expect("validated attempt");
    let requirements = requirements(state);
    let gates = requirements
        .iter()
        .filter_map(|g| {
            let requirement = g.requirement.as_ref()?;
            if requirement.mode() == WorkflowGateMode::Omitted {
                return None;
            }
            let gate = stage_definition(attempt.stage)
                .gates
                .iter()
                .find(|d| d.key == g.gate_key)?;
            let dri = node
                .matrix_items
                .iter()
                .find(|m| m.gate_key == g.gate_key)
                .and_then(|m| m.dri.as_ref());
            let evaluate = |platform: Option<&str>| {
                let mut evidence = Vec::new();
                let (verdict, reason) =
                    match dri
                        .zip(roster.get(&gate.dri_role))
                        .filter(|(dri, principal)| {
                            principal.human && dri.actor_id == principal.actor.to_string()
                        }) {
                        None => (WorkflowGateVerdict::Unknown, "gate_dri_unavailable"),
                        Some((_, principal)) => match attestations.iter().find(|a| {
                            a.input.gate_key == gate.key
                                && a.input.platform_key.as_deref() == platform
                        }) {
                            Some(a) if a.actor == principal.actor => {
                                evidence = a.evidence();
                                if a.expired {
                                    (WorkflowGateVerdict::Stale, "evidence_expired")
                                } else if a.provider != WorkflowGateVerdict::Passed {
                                    (a.provider, "provider_evidence_not_verified")
                                } else if !requirement
                                    .required_evidence_kinds
                                    .iter()
                                    .all(|kind| evidence.iter().any(|e| e.kind == *kind))
                                {
                                    (WorkflowGateVerdict::Unknown, "required_evidence_missing")
                                } else {
                                    (WorkflowGateVerdict::Passed, "passed")
                                }
                            }
                            _ => (WorkflowGateVerdict::Unknown, "attestation_missing"),
                        },
                    };
                (verdict, reason, evidence)
            };
            let mut result = WorkflowGateResult {
                gate_key: g.gate_key.clone(),
                attempt: Some(attempt),
                ..Default::default()
            };
            if gate.fork.is_some() {
                // v1 has no named forks. Reject unknown extensions, not weaker joins.
                result.verdict = WorkflowGateVerdict::Unknown.into();
                result.explanation = Some("unsupported_fork".into());
            } else if gate.all_target_platforms {
                let fork = state
                    .locked_intake
                    .as_ref()
                    .and_then(|m| platform_fork(attempt.stage(), &gate.key, m).ok());
                if let Some(fork) = fork {
                    result.branch_results = fork
                        .branches
                        .iter()
                        .map(|b| {
                            let (verdict, _, evidence) = evaluate(b.platform_key.as_deref());
                            WorkflowBranchResult {
                                branch_key: b.key.clone(),
                                attempt: Some(attempt),
                                dri: dri.cloned(),
                                verdict: verdict.into(),
                                evidence,
                            }
                        })
                        .collect();
                    result.verdict = evaluate_join(&fork, &attempt, &result.branch_results)
                        .unwrap_or(WorkflowGateVerdict::Unknown)
                        .into();
                    result.evidence.extend(
                        result
                            .branch_results
                            .iter()
                            .flat_map(|b| b.evidence.clone()),
                    );
                } else {
                    result.verdict = WorkflowGateVerdict::Unknown.into();
                }
                result.explanation = Some(
                    if result.verdict() == WorkflowGateVerdict::Passed {
                        "passed"
                    } else {
                        "platform_join_not_passed"
                    }
                    .into(),
                );
            } else {
                let (verdict, reason, evidence) = evaluate(None);
                result.verdict = verdict.into();
                result.evidence = evidence;
                result.explanation = Some(reason.into());
            }
            Some(result)
        })
        .collect();
    ExplainWorkflowGatesResponse {
        revision: state.revision,
        gates,
        requirements,
    }
}

pub(crate) struct Evaluation {
    pub decision: WorkflowTransitionDecision,
    pub actor: Option<WorkflowDri>,
    pub next: Option<WorkflowState>,
}

pub(crate) fn evaluate(
    state: &WorkflowState,
    request: &WorkflowTransitionRequest,
    previous_intake: Option<&WorkflowIntakeMetadata>,
    roster: &Roster,
    actor: Uuid,
    attestations: &[Attestation],
) -> Evaluation {
    use WorkflowGuard::*;
    use WorkflowNodeStatus::Completed;
    let mut decision = WorkflowTransitionDecision {
        current_revision: state.revision,
        ..Default::default()
    };
    let shape = match resolve_transition(state, request) {
        Ok(shape) => shape,
        Err(error) => {
            use WorkflowContractError::*;
            decision.reasons.push(
                match error {
                    Revision => "revision_conflict",
                    Transition => "illegal_transition",
                    Reason => "reason_required",
                    Rollback => "rollback_target_invalid",
                    Baseline => "baseline_guard",
                    Command => "invalid_command",
                    _ => "invalid_workflow_state",
                }
                .into(),
            );
            return Evaluation {
                decision,
                actor: None,
                next: None,
            };
        }
    };
    let node = frontier(state);
    let attempt = node.attempt.expect("validated attempt");
    let actor_role = shape.definition.allowed_roles.iter().find_map(|role| {
        roster
            .get(role)
            .filter(|p| p.actor == actor)
            .map(|p| (*role, p.human))
    });
    decision.edge = Some(shape.definition.clone());
    decision.destination = Some(shape.destination);
    decision.unlock_successor = shape.unlock_successor;
    decision.rollback = shape.rollback.clone();
    if actor_role.is_none() {
        decision.reasons.push("role_denied".into());
    }
    if request.action() == WorkflowAction::Complete {
        decision.gates = explain(state, roster, attestations).gates;
    }
    let mut next = state.clone();
    let attestation = |key: &str| {
        attestations
            .iter()
            .find(|a| a.input.gate_key == key && a.input.platform_key.is_none())
    };
    for &guard in &shape.definition.guards {
        let denial = match WorkflowGuard::try_from(guard) {
            Ok(PredecessorCompleted) => (state.active_attempts.len() < 2
                || state.active_attempts[state.active_attempts.len() - 2].status() != Completed)
                .then_some("predecessor_not_completed"),
            Ok(HumanApproval) => {
                (!actor_role.is_some_and(|(_, human)| human)).then_some("human_approval_required")
            }
            Ok(EffectiveGatesPassed) => (decision.gates.is_empty()
                || decision
                    .gates
                    .iter()
                    .any(|g| g.verdict() != WorkflowGateVerdict::Passed))
            .then_some("gates_not_passed"),
            Ok(IntakeMetadataLocked) => {
                next.locked_intake = attestation("tier_routing")
                    .zip(attestation("target_platforms"))
                    .and_then(|(tier, platforms)| intake_lock(tier, platforms, previous_intake));
                next.locked_intake
                    .is_none()
                    .then_some("intake_lock_required")
            }
            Ok(BaselineLocked) => {
                let mut baseline = next.baseline.take().expect("validated baseline");
                if attempt.stage() == WorkflowStage::RequirementsReview {
                    if let Some(version) = attestation("demo")
                        .zip(attestation("expected_effect_baseline"))
                        .and_then(|(demo, content)| baseline_lock(state, &baseline, demo, content))
                    {
                        baseline.locked_versions.push(version);
                        baseline.status = WorkflowBaselineStatus::Locked.into();
                        baseline.draft_content = None;
                    }
                }
                let denial = (baseline.status() != WorkflowBaselineStatus::Locked)
                    .then_some("baseline_lock_required");
                next.baseline = Some(baseline);
                denial
            }
            Ok(RollbackTargetReached | ReasonRecorded | ReviewBaselineNotLocked) => None, // resolved structurally above
            _ => Some("unsupported_guard"),
        };
        if let Some(reason) = denial {
            decision.reasons.push(reason.into());
        }
    }
    if !decision.reasons.is_empty() {
        return Evaluation {
            decision,
            actor: None,
            next: None,
        };
    }
    next.revision += 1; // resolve_transition checked revision + 1
    if let Some(rollback) = &shape.rollback {
        let target = rollback
            .target_previous_attempt
            .expect("resolved rollback target");
        let index = next
            .active_attempts
            .iter()
            .position(|n| n.attempt == Some(target))
            .expect("resolved rollback target in prefix");
        next.active_attempts.truncate(index);
        if rollback.unlock_intake_metadata {
            next.locked_intake = None;
        }
        if rollback.unfreeze_baseline {
            let baseline = next.baseline.as_mut().expect("validated baseline");
            baseline.status = WorkflowBaselineStatus::Unfrozen.into();
            baseline.draft_content = baseline
                .locked_versions
                .last()
                .and_then(|v| v.content.clone());
        }
    } else if request.action() == WorkflowAction::Restart {
        next.active_attempts.pop();
    }
    let baseline_version = next
        .baseline
        .as_ref()
        .filter(|b| b.status() == WorkflowBaselineStatus::Locked)
        .and_then(|b| b.locked_versions.last().map(|v| v.version));
    let create_node = |dest: WorkflowAttemptRef, status| {
        new_node(
            dest,
            status,
            next.locked_intake.as_ref(),
            baseline_version,
            roster,
        )
    };
    if shape.destination != attempt {
        next.active_attempts
            .push(create_node(shape.destination, shape.definition.to));
    } else {
        let node = next.active_attempts.last_mut().expect("current frontier");
        node.status = shape.definition.to;
        if request.action() == WorkflowAction::Complete {
            node.intake_revision = next.locked_intake.as_ref().map(|m| m.revision);
            node.baseline_version = baseline_version;
            for item in &mut node.matrix_items {
                if let Some(gate) = decision.gates.iter().find(|g| g.gate_key == item.gate_key) {
                    item.status = WorkflowMatrixStatus::Locked.into();
                    item.evidence.clone_from(&gate.evidence);
                    item.conclusion = Some(
                        attestations
                            .iter()
                            .filter(|a| a.input.gate_key == item.gate_key)
                            .map(|a| a.input.conclusion.as_str())
                            .collect::<Vec<_>>()
                            .join("\n"),
                    );
                }
            }
        }
        if let Some(successor) = shape.unlock_successor {
            next.active_attempts.push(new_node(
                successor,
                WorkflowNodeStatus::NotStarted.into(),
                next.locked_intake.as_ref(),
                baseline_version,
                roster,
            ));
        }
    }
    if validate_active_state(&next).is_err() {
        decision.reasons.push("invalid_resulting_state".into());
        return Evaluation {
            decision,
            actor: None,
            next: None,
        };
    }
    decision.allowed = true;
    Evaluation {
        decision,
        actor: actor_role.map(|(role, _)| WorkflowDri {
            role,
            actor_id: actor.to_string(),
        }),
        next: Some(next),
    }
}

fn intake_lock(
    tier: &Attestation,
    platforms: &Attestation,
    previous: Option<&WorkflowIntakeMetadata>,
) -> Option<WorkflowIntakeMetadata> {
    let input = tier.input.tier.as_ref()?;
    let requested = input.requested_tier();
    let effective = if input.high_risk {
        WorkflowTier::L1
    } else {
        requested
    };
    if previous
        .and_then(|p| p.gate_profile.as_ref())
        .is_some_and(|p| p.effective_tier < effective as i32)
    {
        return None;
    }
    let profile = gate_profile(requested, effective, input.upgrade_reason.as_deref()).ok()?;
    let input = platforms.input.platforms.as_ref()?;
    let mut target_platforms = input.target_platforms.clone();
    target_platforms.sort();
    let metadata = WorkflowIntakeMetadata {
        revision: previous.map_or(Some(1), |m| m.revision.checked_add(1))?,
        target_platforms,
        gate_profile: Some(profile),
        platform_change_approval: input
            .change_approval_reason
            .as_ref()
            .and_then(|_| platforms.evidence().into_iter().next()),
    };
    validate_intake_lock(&metadata, previous).ok()?;
    Some(metadata)
}

fn baseline_lock(
    state: &WorkflowState,
    baseline: &WorkflowBaseline,
    demo: &Attestation,
    content: &Attestation,
) -> Option<WorkflowBaselineVersion> {
    let node = frontier(state);
    let version = WorkflowBaselineVersion {
        version: baseline
            .locked_versions
            .last()
            .map_or(Some(1), |v| v.version.checked_add(1))?,
        content: content.input.baseline.clone(),
        review_attempt: node.attempt,
        evidence: demo
            .evidence()
            .into_iter()
            .chain(content.evidence())
            .collect(),
        demo_not_applicable_reason: demo.input.demo_not_applicable_reason.clone(),
    };
    let profile = state.locked_intake.as_ref()?.gate_profile.as_ref()?;
    validate_baseline_lock(baseline, node, profile, &version).ok()?;
    Some(version)
}
