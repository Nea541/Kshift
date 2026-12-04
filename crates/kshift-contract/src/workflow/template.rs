use std::sync::LazyLock;

use prost::Message;
use sha2::{Digest, Sha256};

use super::{present, WorkflowContractError};
use crate::v1::*;

pub(super) const STAGES: [WorkflowStage; 11] = [
    WorkflowStage::RequirementsIntake,
    WorkflowStage::RequirementsReview,
    WorkflowStage::DevelopmentPlan,
    WorkflowStage::IssueWork,
    WorkflowStage::PrAcceptance,
    WorkflowStage::Merge,
    WorkflowStage::Build,
    WorkflowStage::BuildAcceptance,
    WorkflowStage::Delivery,
    WorkflowStage::ConsistencyReview,
    WorkflowStage::Archive,
];

static TEMPLATE: LazyLock<WorkflowTemplate> = LazyLock::new(|| {
    use WorkflowRole::*;
    use WorkflowStage::*;

    WorkflowTemplate {
        key: "discussion_delivery".into(),
        version: 1,
        stages: STAGES
            .iter()
            .copied()
            .enumerate()
            .map(|(index, stage)| {
                let (owner, reviewer) = match stage {
                    RequirementsIntake | RequirementsReview => (Product, Product),
                    DevelopmentPlan | IssueWork => (Engineering, Engineering),
                    PrAcceptance => (Engineering, Qa),
                    Merge => (Engineering, Engineering),
                    Build => (System, System),
                    BuildAcceptance => (Engineering, Qa),
                    Delivery => (Release, Release),
                    ConsistencyReview => (Product, Product),
                    Archive => (Owner, Owner),
                    WorkflowStage::Unspecified => unreachable!(),
                };
                WorkflowStageDefinition {
                    stage: stage.into(),
                    predecessor: index.checked_sub(1).map(|i| STAGES[i].into()),
                    gates: stage_gates(stage),
                    transitions: transitions(stage, owner, reviewer),
                }
            })
            .collect(),
    }
});

static PIN: LazyLock<WorkflowTemplatePin> = LazyLock::new(|| WorkflowTemplatePin {
    key: TEMPLATE.key.clone(),
    version: TEMPLATE.version,
    content_sha256: Sha256::digest(TEMPLATE.encode_to_vec()).to_vec(),
});

/// The immutable v1 seed; callers cannot provide an edited template or gate profile.
pub fn delivery_template() -> &'static WorkflowTemplate {
    &TEMPLATE
}

pub fn delivery_template_pin() -> &'static WorkflowTemplatePin {
    &PIN
}

fn transitions(
    stage: WorkflowStage,
    owner: WorkflowRole,
    reviewer: WorkflowRole,
) -> Vec<WorkflowTransitionDefinition> {
    use WorkflowAction::*;
    use WorkflowGuard::*;
    use WorkflowNodeStatus::*;
    use WorkflowSideEffect::*;

    let mut rows = Vec::new();
    let mut edge = |from: WorkflowNodeStatus,
                    action: WorkflowAction,
                    to: WorkflowNodeStatus,
                    role: WorkflowRole,
                    guards: &[WorkflowGuard],
                    extras: &[WorkflowSideEffect]| {
        rows.push(WorkflowTransitionDefinition {
            from: from.into(),
            action: action.into(),
            to: to.into(),
            guards: guards.iter().copied().map(i32::from).collect(),
            allowed_roles: vec![role.into()],
            side_effects: std::iter::once(DiscussionWriteback)
                .chain(extras.iter().copied())
                .map(i32::from)
                .collect(),
        });
    };
    let start_guards = if stage == WorkflowStage::RequirementsIntake {
        &[][..]
    } else {
        &[PredecessorCompleted][..]
    };
    edge(NotStarted, Start, InProgress, owner, start_guards, &[]);
    edge(InProgress, Submit, PendingVerification, owner, &[], &[]);
    let mut completion_guards = vec![EffectiveGatesPassed];
    if reviewer != WorkflowRole::System {
        completion_guards.push(HumanApproval);
    }
    match stage {
        WorkflowStage::RequirementsIntake => completion_guards.push(IntakeMetadataLocked),
        _ => completion_guards.push(BaselineLocked),
    }
    // Intake creates the metadata lock, review creates the Baseline lock. The
    // guards constrain the same committed result, not just its pre-state.
    edge(
        PendingVerification,
        Complete,
        Completed,
        reviewer,
        &completion_guards,
        if stage == WorkflowStage::Archive {
            &[]
        } else {
            &[UnlockSuccessor]
        },
    );
    edge(
        PendingVerification,
        Reject,
        Rejected,
        reviewer,
        &[ReasonRecorded],
        &[],
    );
    let mut restart_guards = start_guards.to_vec();
    if stage == WorkflowStage::RequirementsReview {
        restart_guards.push(ReviewBaselineNotLocked);
    }
    edge(
        Rejected,
        Restart,
        InProgress,
        owner,
        &restart_guards,
        &[OpenNewAttempt],
    );
    for status in [NotStarted, InProgress, PendingVerification] {
        edge(
            status,
            Cancel,
            Cancelled,
            WorkflowRole::Owner,
            &[HumanApproval, ReasonRecorded],
            &[],
        );
    }
    for status in [
        NotStarted,
        InProgress,
        PendingVerification,
        Completed,
        Rejected,
        Cancelled,
    ] {
        edge(
            status,
            Rollback,
            InProgress,
            WorkflowRole::Owner,
            &[HumanApproval, RollbackTargetReached, ReasonRecorded],
            &[
                OpenNewAttempt,
                InvalidateDownstream,
                UnfreezeBaselineIfApplicable,
            ],
        );
    }
    rows
}

fn gate(
    key: &str,
    role: WorkflowRole,
    description: &str,
    evidence: WorkflowEvidenceKind,
    per_platform: bool,
) -> WorkflowGateDefinition {
    WorkflowGateDefinition {
        key: key.into(),
        dri_role: role.into(),
        tier_requirements: [WorkflowTier::L1, WorkflowTier::L2, WorkflowTier::L3]
            .map(|tier| WorkflowGateRequirement {
                tier: tier.into(),
                mode: WorkflowGateMode::Full.into(),
                evidence_requirement: description.into(),
                required_evidence_kinds: vec![evidence.into()],
                routing_reason: None,
            })
            .to_vec(),
        all_target_platforms: per_platform,
        fork: None,
    }
}

fn stage_gates(stage: WorkflowStage) -> Vec<WorkflowGateDefinition> {
    use WorkflowEvidenceKind::*;
    use WorkflowRole::*;
    use WorkflowStage::*;

    let rows: &[(&str, WorkflowRole, &str, WorkflowEvidenceKind, bool)] = match stage {
        RequirementsIntake => &[
            ("tier_routing", Product, "Approved tier routing", HumanApproval, false),
            ("target_platforms", Product, "Approved target platform set", HumanApproval, false),
            ("context", Product, "Pain points and supporting data or feedback", Artifact, false),
            ("business_goal", Product, "Measurable results and target metrics", Artifact, false),
            ("audience", Product, "Target users and roles", Artifact, false),
            ("core_flow", Product, "Normal workflow and outcomes", Artifact, false),
            ("business_rules", Product, "Key rules, state and platform boundaries", Artifact, false),
            ("reference_material", Design, "Reference context; reviewed Demo is linked from requirements review", Artifact, false),
            ("fallbacks", Product, "Exceptions, fallback and degradation", Artifact, false),
            ("non_goals", Product, "Explicit out-of-scope items", Artifact, false),
        ],
        RequirementsReview => &[
            ("current_baseline", Product, "Observed current behavior and measurements", Artifact, false),
            ("efficiency_and_benefit", Product, "Evidence of measurable improvement", Artifact, false),
            ("market_and_competition", Product, "Market and competitor research; evidence for at least two product options", Artifact, false),
            ("experience_goals", Design, "Measurable experience goals and boundaries", Artifact, false),
            ("demo", Design, "Demo of key paths and platform differences, or approved non-applicability with reason", HumanApproval, false),
            ("expected_effect_baseline", Product, "Locked metrics, experience boundaries and acceptance criteria", HumanApproval, false),
            ("net_benefit", Product, "Approved net benefit, selected option and trade-offs against alternatives", HumanApproval, false),
        ],
        DevelopmentPlan => &[
            ("technical_feasibility", Engineering, "Technical feasibility and benchmarks", Artifact, false),
            ("development_route", Engineering, "Delivery route tied to the locked baseline", Artifact, false),
            ("architecture", Engineering, "Architecture alternatives, module boundaries and dependencies", Artifact, false),
            ("contract_and_data", Engineering, "Contract, compatibility and migration impact", Artifact, false),
            ("platform_strategy", Engineering, "Reuse, differences and implementation ownership across target platforms", Artifact, true),
            ("test_mapping", Qa, "Baseline-to-test-to-evidence mapping", Artifact, false),
            ("risk_and_rollback", Engineering, "Risk, monitoring, mitigation and rollback plan", Artifact, false),
        ],
        IssueWork => &[
            ("issue_admission", Engineering, "Valid Issue template and routing; native sub-issues where required", ProviderFact, false),
            ("implementation", Engineering, "Assigned work and implementation evidence", Artifact, true),
        ],
        PrAcceptance => &[
            ("pr_template", Engineering, "PR metadata and completed PR template", ProviderFact, false),
            ("functional_acceptance", Qa, "Independent functional verification", Artifact, true),
            ("visual_acceptance", Design, "Before/After evidence for UI work or approved non-applicability", HumanApproval, false),
            ("code_review", Engineering, "Required code review passed", ProviderFact, false),
            ("ci_checks", Engineering, "Required CI checks passed", ProviderFact, false),
        ],
        Merge => &[("merge_receipt", Engineering, "Authorized merge into Main confirmed by provider", ProviderFact, false)],
        Build => &[("build_receipts", Engineering, "CD build provenance and outputs", ProviderFact, true)],
        BuildAcceptance => &[("final_ux", Qa, "Build artifact and final UX acceptance, with screenshots where applicable", HumanApproval, true)],
        Delivery => &[("delivery_receipts", Release, "Authorized delivery and receipt per target", HumanApproval, true)],
        ConsistencyReview => &[("consistency_signoff", Product, "Human sign-off on a baseline comparison and deviation dispositions", HumanApproval, false)],
        Archive => &[("archive_readiness", Owner, "Concept documentation, evidence migration, cleanup and close gate", HumanApproval, false)],
        WorkflowStage::Unspecified => unreachable!(),
    };
    rows.iter()
        .map(|&(key, role, description, evidence, per_platform)| {
            let mut definition = gate(key, role, description, evidence, per_platform);
            for row in &mut definition.tier_requirements {
                use WorkflowGateMode::*;
                use WorkflowTier::*;
                let change = match (stage, key, row.tier()) {
                    (RequirementsReview, "market_and_competition", L2) => (
                        Condensed,
                        "Brief market context and lightweight product alternatives",
                    ),
                    (RequirementsReview, "market_and_competition", L3) => (Omitted, ""),
                    (RequirementsReview, "net_benefit", L2) => (
                        Condensed,
                        "Approved benefit and rationale with brief alternatives comparison",
                    ),
                    (RequirementsReview, "net_benefit", L3) => (
                        Condensed,
                        "Approved benefit and decision rationale; no alternatives comparison",
                    ),
                    (RequirementsReview, "demo", L3) => (
                        Substitute,
                        "Approve focused reproduction/acceptance evidence instead of a full Demo",
                    ),
                    (
                        DevelopmentPlan,
                        "technical_feasibility" | "architecture" | "development_route",
                        L3,
                    ) => (
                        Condensed,
                        "Focused implementation impact and feasibility note",
                    ),
                    _ => continue,
                };
                row.mode = change.0.into();
                row.evidence_requirement = change.1.into();
                row.routing_reason = Some(format!(
                    "{} default template routing",
                    row.tier().as_str_name()
                ));
                if change.0 == Omitted {
                    row.required_evidence_kinds.clear();
                }
                if change.0 == Substitute {
                    row.required_evidence_kinds.push(Artifact.into());
                }
            }
            definition
        })
        .collect()
}

/// Selects audited requirement rows from the published seed, never a caller-edited list.
pub fn gate_profile(
    requested: WorkflowTier,
    effective: WorkflowTier,
    upgrade_reason: Option<&str>,
) -> Result<WorkflowGateProfile, WorkflowContractError> {
    use WorkflowTier::*;
    let upgrade = matches!((requested, effective), (L3, L2 | L1) | (L2, L1));
    if requested == Unspecified
        || (!upgrade && effective != requested)
        || (upgrade && !upgrade_reason.is_some_and(present))
        || (!upgrade && upgrade_reason.is_some())
    {
        return Err(WorkflowContractError::TierProfile);
    }
    let mut gates = Vec::new();
    for stage in &TEMPLATE.stages {
        for gate in &stage.gates {
            let requirement = gate
                .tier_requirements
                .iter()
                .find(|r| r.tier() == effective)
                .unwrap();
            gates.push(WorkflowEffectiveGate {
                stage: stage.stage,
                gate_key: gate.key.clone(),
                requirement: Some(requirement.clone()),
            });
        }
    }
    Ok(WorkflowGateProfile {
        requested_tier: requested.into(),
        effective_tier: effective.into(),
        upgrade_reason: upgrade_reason.map(str::to_owned),
        gates,
    })
}
