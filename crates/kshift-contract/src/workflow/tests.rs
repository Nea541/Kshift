use prost::Message;

use super::*;
use WorkflowAction as Action;
use WorkflowContractError as Error;
use WorkflowGateVerdict as Verdict;
use WorkflowNodeStatus as Status;
use WorkflowStage as Stage;
use WorkflowTier as Tier;

fn aref(stage: Stage, attempt: u64) -> WorkflowAttemptRef {
    WorkflowAttemptRef {
        stage: stage.into(),
        attempt,
    }
}

fn evidence(kind: WorkflowEvidenceKind) -> WorkflowEvidenceRef {
    WorkflowEvidenceRef {
        evidence_id: format!("evidence-{kind:?}"),
        kind: kind.into(),
        source_version: None,
    }
}

fn metadata(tier: Tier) -> WorkflowIntakeMetadata {
    WorkflowIntakeMetadata {
        revision: 1,
        target_platforms: vec!["macos".into(), "server".into()],
        gate_profile: Some(gate_profile(tier, tier, None).unwrap()),
        platform_change_approval: None,
    }
}

fn version(version: u32, attempt: u64) -> WorkflowBaselineVersion {
    WorkflowBaselineVersion {
        version,
        content: Some(WorkflowBaselineContent {
            target_metrics: "one click fewer".into(),
            experience_boundaries: "targets listed in intake".into(),
            acceptance_criteria: "verification records the measured steps".into(),
        }),
        review_attempt: Some(aref(Stage::RequirementsReview, attempt)),
        evidence: vec![
            evidence(WorkflowEvidenceKind::HumanApproval),
            evidence(WorkflowEvidenceKind::Artifact),
        ],
        demo_not_applicable_reason: None,
    }
}

fn state(frontier: Stage, status: Status) -> WorkflowState {
    let attempts = STAGES
        .iter()
        .take_while(|&&stage| stage != frontier)
        .count()
        + 1;
    WorkflowState {
        workflow_id: "workflow-1".into(),
        discussion: Some(WorkflowDiscussionRef {
            binding_id: "binding-1".into(),
            external_object_id: "discussion-288".into(),
        }),
        revision: 100,
        template: Some(delivery_template_pin().clone()),
        active_attempts: STAGES[..attempts]
            .iter()
            .enumerate()
            .map(|(i, &s)| WorkflowNodeAttempt {
                attempt: Some(aref(s, i as u64 + 1)),
                status: if s == frontier {
                    status
                } else {
                    Status::Completed
                }
                .into(),
                intake_revision: (i > 0).then_some(1),
                baseline_version: (i > 1).then_some(1),
                matrix_items: vec![],
            })
            .collect(),
        locked_intake: (attempts > 1).then(|| metadata(Tier::L1)),
        baseline: Some(if attempts > 2 {
            WorkflowBaseline {
                status: WorkflowBaselineStatus::Locked.into(),
                locked_versions: vec![version(1, 2)],
                draft_content: None,
            }
        } else {
            WorkflowBaseline {
                status: WorkflowBaselineStatus::Draft.into(),
                locked_versions: vec![],
                draft_content: None,
            }
        }),
    }
}

fn request(state: &WorkflowState, action: Action) -> WorkflowTransitionRequest {
    WorkflowTransitionRequest {
        client_id: "client".into(),
        command_id: "command".into(),
        expected_revision: state.revision,
        source: state.active_attempts.last().unwrap().attempt,
        action: action.into(),
        ..Default::default()
    }
}

#[test]
fn wire_round_trip_and_all_edges_have_default_writeback() {
    let template = delivery_template();
    assert_eq!(
        WorkflowTemplate::decode(template.encode_to_vec().as_slice()).unwrap(),
        *template
    );
    assert_eq!(template.stages.len(), 11);
    assert_eq!(template.stages[0].gates.len(), 10);
    assert_eq!(template.stages[1].gates.len(), 7);
    assert_eq!(template.stages[2].gates.len(), 7);
    for stage in &template.stages {
        let mut unique = BTreeSet::new();
        for edge in &stage.transitions {
            assert!(unique.insert((edge.from, edge.action)));
            assert_eq!(
                edge.side_effects
                    .iter()
                    .filter(|&&e| e == i32::from(WorkflowSideEffect::DiscussionWriteback))
                    .count(),
                1
            );
        }
        assert!(stage
            .gates
            .iter()
            .all(|item| item.key != "discussion_writeback"));
    }
    assert_eq!(
        hex::encode(&delivery_template_pin().content_sha256),
        "cf987e392e483a08ef7c51a60450788def49ee530377b84d62866fc982335838"
    );
}

#[test]
fn only_declared_edges_and_current_attempt_resolve() {
    let state = state(Stage::RequirementsIntake, Status::PendingVerification);
    let command = request(&state, Action::Complete);
    let resolved = resolve_transition(&state, &command).unwrap();
    assert_eq!(resolved.definition.to(), Status::Completed);
    assert!(resolved
        .definition
        .guards
        .contains(&WorkflowGuard::IntakeMetadataLocked.into()));
    assert_eq!(
        resolved.unlock_successor,
        Some(aref(Stage::RequirementsReview, 102))
    );
    for (source, action) in [
        (aref(Stage::IssueWork, 1), Action::Start),
        (aref(Stage::RequirementsIntake, 99), Action::Complete),
        (aref(Stage::RequirementsIntake, 1), Action::Start),
    ] {
        let bad = WorkflowTransitionRequest {
            action: action.into(),
            source: Some(source),
            ..command.clone()
        };
        assert_eq!(resolve_transition(&state, &bad), Err(Error::Transition));
    }
    let stale = WorkflowTransitionRequest {
        expected_revision: 99,
        ..command.clone()
    };
    assert_eq!(resolve_transition(&state, &stale), Err(Error::Revision));
    let unknown = WorkflowTransitionRequest {
        action: 999,
        ..command
    };
    assert_eq!(resolve_transition(&state, &unknown), Err(Error::Transition));
}

#[test]
fn absent_stages_are_locked_and_an_injected_downstream_attempt_is_invalid() {
    let mut state = state(Stage::RequirementsReview, Status::InProgress);
    let command = request(&state, Action::Complete);
    assert_eq!(resolve_transition(&state, &command), Err(Error::Transition));
    state.active_attempts.push(WorkflowNodeAttempt {
        attempt: Some(aref(Stage::PrAcceptance, 3)),
        status: Status::NotStarted.into(),
        ..Default::default()
    });
    assert_eq!(validate_active_state(&state), Err(Error::State));
}

#[test]
fn profiles_keep_auditable_omissions_and_protect_mandatory_gates() {
    fn mode(tier: Tier, key: &str) -> WorkflowGateMode {
        gate_profile(tier, tier, None)
            .unwrap()
            .gates
            .into_iter()
            .find(|g| g.gate_key == key)
            .unwrap()
            .requirement
            .unwrap()
            .mode()
    }
    use WorkflowGateMode::*;
    assert_eq!(mode(Tier::L1, "market_and_competition"), Full);
    assert_eq!(mode(Tier::L2, "market_and_competition"), Condensed);
    assert_eq!(mode(Tier::L3, "market_and_competition"), Omitted);
    assert_eq!(mode(Tier::L3, "demo"), Substitute);
    for tier in [Tier::L1, Tier::L2, Tier::L3] {
        for gate in [
            "expected_effect_baseline",
            "issue_admission",
            "code_review",
            "ci_checks",
            "final_ux",
            "archive_readiness",
        ] {
            assert_eq!(mode(tier, gate), Full);
        }
    }
    assert_eq!(
        gate_profile(Tier::L1, Tier::L3, Some("downgrade")),
        Err(Error::TierProfile)
    );
    assert_eq!(
        gate_profile(Tier::L3, Tier::L1, None),
        Err(Error::TierProfile)
    );
    assert!(gate_profile(Tier::L3, Tier::L1, Some("data migration")).is_ok());
    let mut edited = metadata(Tier::L3);
    edited.gate_profile.as_mut().unwrap().gates.pop();
    assert_eq!(validate_intake_lock(&edited, None), Err(Error::TierProfile));
}

#[test]
fn platforms_cannot_drift_or_be_added_without_review() {
    let previous = metadata(Tier::L2);
    assert!(validate_intake_lock(&previous, None).is_ok());
    let mut inherited = WorkflowInheritedPlatforms {
        intake_revision: 1,
        platform_keys: vec!["server".into(), "macos".into()],
    };
    assert!(validate_platform_inheritance(&previous, &inherited).is_ok());
    inherited.intake_revision = 2;
    assert_eq!(
        validate_platform_inheritance(&previous, &inherited),
        Err(Error::Platforms)
    );
    inherited.intake_revision = 1;
    inherited.platform_keys.push("windows".into());
    assert_eq!(
        validate_platform_inheritance(&previous, &inherited),
        Err(Error::Platforms)
    );
    let mut next = WorkflowIntakeMetadata {
        revision: 2,
        target_platforms: inherited.platform_keys,
        ..previous.clone()
    };
    assert_eq!(
        validate_intake_lock(&next, Some(&previous)),
        Err(Error::Platforms)
    );
    next.platform_change_approval = Some(evidence(WorkflowEvidenceKind::HumanApproval));
    assert!(validate_intake_lock(&next, Some(&previous)).is_ok());
    let fork = platform_fork(Stage::BuildAcceptance, "final_ux", &next).unwrap();
    assert_eq!(fork.join_rule(), WorkflowJoinRule::All);
    assert_eq!(
        fork.branches
            .iter()
            .map(|branch| branch.key.as_str())
            .collect::<Vec<_>>(),
        ["macos", "server", "windows"]
    );
    next.target_platforms.push("server".into());
    assert_eq!(
        validate_intake_lock(&next, Some(&previous)),
        Err(Error::Platforms)
    );
}

#[test]
fn rollback_reopens_into_a_new_attempt_without_reusing_invalidated_ids() {
    let mut state = state(Stage::Build, Status::InProgress);
    let mut rollback = request(&state, Action::Rollback);
    rollback.rollback_target = Some(Stage::Archive.into());
    assert_eq!(resolve_transition(&state, &rollback), Err(Error::Reason));
    rollback.reason = Some("Change requested".into());
    assert_eq!(resolve_transition(&state, &rollback), Err(Error::Rollback));
    rollback.rollback_target = Some(Stage::DevelopmentPlan.into());
    let late = resolve_transition(&state, &rollback)
        .unwrap()
        .rollback
        .unwrap();
    assert!(!late.unfreeze_baseline);
    assert!(!late.unlock_intake_metadata);
    rollback.rollback_target = Some(Stage::RequirementsIntake.into());
    assert!(
        resolve_transition(&state, &rollback)
            .unwrap()
            .rollback
            .unwrap()
            .unlock_intake_metadata
    );
    rollback.rollback_target = Some(Stage::RequirementsReview.into());
    let before = state.clone();
    let resolved = resolve_transition(&state, &rollback).unwrap();
    let impact = resolved.rollback.unwrap();
    assert_eq!(
        impact.target_previous_attempt,
        Some(aref(Stage::RequirementsReview, 2))
    );
    assert_eq!(
        impact.invalidated_downstream,
        [
            aref(Stage::DevelopmentPlan, 3),
            aref(Stage::IssueWork, 4),
            aref(Stage::PrAcceptance, 5),
            aref(Stage::Merge, 6),
            aref(Stage::Build, 7)
        ]
    );
    assert!(impact.unfreeze_baseline);
    assert_eq!(impact.previous_locked_baseline_version, Some(1));
    assert_eq!(state, before); // A preview neither rewrites history nor executes.
    state.revision += 1;
    state.active_attempts.truncate(2);
    state.active_attempts[1].attempt = Some(resolved.destination);
    state.active_attempts[1].status = Status::InProgress.into();
    let baseline = state.baseline.as_mut().unwrap();
    baseline.status = WorkflowBaselineStatus::Unfrozen.into();
    let old_lock = baseline.locked_versions[0].clone();
    assert!(validate_baseline_lock(
        baseline,
        &state.active_attempts[1],
        &metadata(Tier::L1).gate_profile.unwrap(),
        &version(2, 102)
    )
    .is_ok());
    assert_eq!(baseline.locked_versions, [old_lock]);
    let second_return = WorkflowTransitionRequest {
        rollback_target: Some(Stage::RequirementsReview.into()),
        reason: Some("more changes".into()),
        ..request(&state, Action::Rollback)
    };
    assert!(
        !resolve_transition(&state, &second_return)
            .unwrap()
            .rollback
            .unwrap()
            .unfreeze_baseline
    );
    state.active_attempts[1].status = Status::PendingVerification.into();
    let completion = resolve_transition(&state, &request(&state, Action::Complete)).unwrap();
    assert_eq!(
        completion.unlock_successor,
        Some(aref(Stage::DevelopmentPlan, 103))
    );
    assert_ne!(
        completion.unlock_successor,
        Some(impact.invalidated_downstream[0])
    );
}

#[test]
fn baseline_lock_requires_current_review_and_tier_appropriate_evidence() {
    let state = state(Stage::RequirementsReview, Status::InProgress);
    let draft = state.baseline.unwrap();
    let review = &state.active_attempts[1];
    let profile = gate_profile(Tier::L3, Tier::L3, None).unwrap();
    let mut first = version(1, 2);
    first.evidence.pop();
    first.demo_not_applicable_reason = Some("No new interaction".into());
    let full = gate_profile(Tier::L1, Tier::L1, None).unwrap();
    assert!(validate_baseline_lock(&draft, review, &full, &first).is_ok());
    assert_eq!(
        validate_baseline_lock(&draft, review, &profile, &first),
        Err(Error::Baseline)
    );
    first.demo_not_applicable_reason = None;
    first
        .evidence
        .push(evidence(WorkflowEvidenceKind::Artifact));
    assert!(validate_baseline_lock(&draft, review, &profile, &first).is_ok());
    let skipped = WorkflowBaselineVersion {
        version: 3,
        ..first.clone()
    };
    assert_eq!(
        validate_baseline_lock(&draft, review, &profile, &skipped),
        Err(Error::Baseline)
    );
    let locked = WorkflowBaseline {
        status: WorkflowBaselineStatus::Locked.into(),
        locked_versions: vec![first.clone()],
        draft_content: None,
    };
    assert_eq!(
        validate_baseline_lock(&locked, review, &profile, &first),
        Err(Error::Baseline)
    );
    let unfrozen = WorkflowBaseline {
        status: WorkflowBaselineStatus::Unfrozen.into(),
        ..locked
    };
    let old_attempt = WorkflowBaselineVersion {
        version: 2,
        ..first
    };
    assert_eq!(
        validate_baseline_lock(&unfrozen, review, &profile, &old_attempt),
        Err(Error::Baseline)
    );
}

#[test]
fn joins_count_distinct_current_branches_and_fail_closed() {
    let attempt = aref(Stage::PrAcceptance, 7);
    let mut fork = WorkflowFork {
        branches: [
            ("design", WorkflowRole::Design),
            ("qa", WorkflowRole::Qa),
            ("engineering", WorkflowRole::Engineering),
        ]
        .map(|(key, role)| WorkflowBranchDefinition {
            key: key.into(),
            role: role.into(),
            required_evidence_kinds: vec![WorkflowEvidenceKind::HumanApproval.into()],
            platform_key: None,
        })
        .to_vec(),
        join_rule: WorkflowJoinRule::All.into(),
        ..Default::default()
    };
    let mut results = fork
        .branches
        .iter()
        .map(|branch| WorkflowBranchResult {
            branch_key: branch.key.clone(),
            attempt: Some(attempt),
            dri: Some(WorkflowDri {
                actor_id: branch.key.clone(),
                role: branch.role,
            }),
            verdict: Verdict::Passed.into(),
            evidence: vec![evidence(WorkflowEvidenceKind::HumanApproval)],
        })
        .collect::<Vec<_>>();
    assert_eq!(
        evaluate_join(&fork, &attempt, &results[..1]),
        Ok(Verdict::Unknown)
    );
    results[1].verdict = Verdict::Stale.into();
    assert_eq!(evaluate_join(&fork, &attempt, &results), Ok(Verdict::Stale));
    results[1].verdict = Verdict::Failed.into();
    assert_eq!(
        evaluate_join(&fork, &attempt, &results),
        Ok(Verdict::Failed)
    );
    fork.join_rule = WorkflowJoinRule::Any.into();
    assert_eq!(evaluate_join(&fork, &attempt, &results), Err(Error::Join));
    fork.remaining_branches = Some(WorkflowBranchDisposition::Cancel.into());
    assert_eq!(
        evaluate_join(&fork, &attempt, &results[..1]),
        Ok(Verdict::Passed)
    );
    fork.join_rule = WorkflowJoinRule::Quorum.into();
    fork.quorum = Some(4);
    assert_eq!(evaluate_join(&fork, &attempt, &results), Err(Error::Join));
    fork.quorum = Some(2);
    assert_eq!(
        evaluate_join(&fork, &attempt, &results),
        Ok(Verdict::Passed)
    );
    assert_eq!(
        evaluate_join(&fork, &attempt, &[results[0].clone(), results[0].clone()]),
        Err(Error::Join)
    );
    assert_eq!(
        evaluate_join(&fork, &aref(Stage::PrAcceptance, 8), &results),
        Err(Error::Join)
    );
    fork.join_rule = WorkflowJoinRule::RoleIndependent.into();
    fork.quorum = None;
    fork.remaining_branches = None;
    results[1].verdict = Verdict::Passed.into();
    assert_eq!(
        evaluate_join(&fork, &attempt, &results),
        Ok(Verdict::Passed)
    );
    results[1].dri.as_mut().unwrap().actor_id = "design".into();
    assert_eq!(evaluate_join(&fork, &attempt, &results), Err(Error::Join));
    fork.same_actor_exception_reason = Some("Approved independent-role exception".into());
    assert_eq!(
        evaluate_join(&fork, &attempt, &results),
        Ok(Verdict::Passed)
    );
    results[1].evidence.clear();
    assert_eq!(evaluate_join(&fork, &attempt, &results), Err(Error::Join));
}

#[test]
fn writeback_identity_is_stable_for_retries_and_scoped_to_event_and_workflow() {
    let mut state = state(Stage::RequirementsIntake, Status::InProgress);
    let mut event = WorkflowTransitionRecord {
        workflow_id: state.workflow_id.clone(),
        event_id: "event-1".into(),
        revision: 100,
        template: state.template.clone(),
        ..Default::default()
    };
    let original = discussion_writeback(&state, &event).unwrap();
    state.revision += 1;
    assert_eq!(discussion_writeback(&state, &event).unwrap(), original);
    event.event_id = "event-2".into();
    assert_ne!(
        discussion_writeback(&state, &event)
            .unwrap()
            .idempotency_key,
        original.idempotency_key
    );
    event.event_id = "event-1".into();
    event.workflow_id = "workflow-2".into();
    assert_eq!(discussion_writeback(&state, &event), Err(Error::Writeback));
    state.workflow_id = event.workflow_id.clone();
    assert_ne!(
        discussion_writeback(&state, &event)
            .unwrap()
            .idempotency_key,
        original.idempotency_key
    );
}

#[test]
fn archive_reopens_and_review_restart_cannot_bypass_locked_baseline() {
    let archive = state(Stage::Archive, Status::Completed);
    let mut command = request(&archive, Action::Rollback);
    command.rollback_target = Some(Stage::Archive.into());
    command.reason = Some("Reopen the archive to amend the record".into());
    let reopened = resolve_transition(&archive, &command).unwrap();
    assert_eq!(reopened.definition.to(), Status::InProgress);
    assert_eq!(reopened.destination, aref(Stage::Archive, 102));
    assert!(reopened.rollback.unwrap().invalidated_downstream.is_empty());

    let mut review = state(Stage::RequirementsReview, Status::Rejected);
    assert!(resolve_transition(&review, &request(&review, Action::Restart)).is_ok());
    review.baseline = Some(WorkflowBaseline {
        status: WorkflowBaselineStatus::Locked.into(),
        locked_versions: vec![version(1, 2)],
        draft_content: None,
    });
    assert_eq!(
        resolve_transition(&review, &request(&review, Action::Restart)),
        Err(Error::Baseline)
    );
}

#[test]
fn active_snapshots_bind_matrix_dri_and_metadata_to_the_active_versions() {
    let mut state = state(Stage::DevelopmentPlan, Status::InProgress);
    assert_eq!(validate_active_state(&state), Ok(()));
    state.active_attempts[2].intake_revision = Some(2);
    assert_eq!(validate_active_state(&state), Err(Error::Platforms));
    state.active_attempts[2].intake_revision = Some(1);
    state.active_attempts[2].baseline_version = Some(2);
    assert_eq!(validate_active_state(&state), Err(Error::Baseline));
    state.active_attempts[2].baseline_version = Some(1);
    state.active_attempts[2]
        .matrix_items
        .push(WorkflowMatrixItem {
            gate_key: "technical_feasibility".into(),
            status: WorkflowMatrixStatus::Drafting.into(),
            ..Default::default()
        });
    assert_eq!(validate_active_state(&state), Err(Error::State));
    state.active_attempts[2].matrix_items[0].dri = Some(WorkflowDri {
        actor_id: "engineer".into(),
        role: WorkflowRole::Engineering.into(),
    });
    assert_eq!(validate_active_state(&state), Ok(()));
}
