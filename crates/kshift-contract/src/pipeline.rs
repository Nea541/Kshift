//! Frozen read-only delivery-pipeline template, ruleset and snapshot checks.

use std::{collections::BTreeMap, sync::LazyLock};

use prost::Message;
use sha2::{Digest, Sha256};
use thiserror::Error;

use crate::v1::{
    DeliveryPipelineRulesetPin, DeliveryPipelineSnapshot, DeliveryPipelineTemplate,
    DeliveryPipelineTemplatePin, PipelineConditionKind, PipelineGraphIsolationReason,
    PipelineNextCondition, PipelineNodeDefinition, PipelineRuleDefinition, PipelineRuleKind,
    PipelineRuleRef, PipelineRuleResult, PipelineRuleSeverity, PipelineSourceAuthority,
    PipelineStageDefinition, PipelineStageState, PipelineTransitionDefinition,
    PipelineTransitionKind,
};

pub const DELIVERY_PIPELINE_TEMPLATE_KEY: &str = "delivery_pipeline";
pub const DELIVERY_PIPELINE_TEMPLATE_VERSION: u32 = 1;
pub const DELIVERY_PIPELINE_RULESET_KEY: &str = "delivery_pipeline_criteria";
pub const DELIVERY_PIPELINE_RULESET_VERSION: u32 = 1;
pub const DELIVERY_PIPELINE_RESULT_VERSION_PREFIX: &str = "sha256:";

static TEMPLATE: LazyLock<DeliveryPipelineTemplate> = LazyLock::new(|| {
    let nodes = node_definitions();
    let stages = stage_definitions(&nodes);
    let transitions = transition_definitions(&nodes);
    let body = DeliveryPipelineTemplate {
        pin: None,
        nodes: nodes.clone(),
        stages: stages.clone(),
        transitions: transitions.clone(),
    };
    let pin = DeliveryPipelineTemplatePin {
        key: DELIVERY_PIPELINE_TEMPLATE_KEY.to_owned(),
        version: DELIVERY_PIPELINE_TEMPLATE_VERSION,
        content_sha256: Sha256::digest(body.encode_to_vec()).to_vec(),
    };
    DeliveryPipelineTemplate {
        pin: Some(pin),
        nodes,
        stages,
        transitions,
    }
});

static RULESET_PIN: LazyLock<DeliveryPipelineRulesetPin> = LazyLock::new(|| {
    let mut digest = Sha256::new();
    for rule in delivery_pipeline_template()
        .nodes
        .iter()
        .flat_map(|node| &node.rules)
    {
        digest.update(rule.encode_to_vec());
    }
    DeliveryPipelineRulesetPin {
        key: DELIVERY_PIPELINE_RULESET_KEY.to_owned(),
        version: DELIVERY_PIPELINE_RULESET_VERSION,
        content_sha256: digest.finalize().to_vec(),
    }
});

#[derive(Clone, Debug, Eq, PartialEq, Error)]
pub enum DeliveryPipelineContractError {
    #[error("pipeline identity is invalid")]
    Identity,
    #[error("pipeline template or ruleset pin does not match the frozen contract")]
    Pin,
    #[error("pipeline nodes, stages or rule definitions are inconsistent")]
    Structure,
    #[error("pipeline reference does not resolve inside the snapshot")]
    Reference,
    #[error("pipeline waiver is invalid or expired")]
    Waiver,
    #[error("pipeline compliance does not match its rule results")]
    Compliance,
    #[error("pipeline result digest is invalid")]
    Digest,
}

pub fn delivery_pipeline_template() -> &'static DeliveryPipelineTemplate {
    &TEMPLATE
}

pub fn delivery_pipeline_ruleset_pin() -> &'static DeliveryPipelineRulesetPin {
    &RULESET_PIN
}

pub fn delivery_pipeline_result_sha256(snapshot: &DeliveryPipelineSnapshot) -> Vec<u8> {
    let mut digest_input = snapshot.clone();
    digest_input.result_sha256.clear();
    digest_input.result_version.clear();
    digest_input.evaluated_at = None;
    Sha256::digest(digest_input.encode_to_vec()).to_vec()
}

pub fn finalize_delivery_pipeline_snapshot(
    mut snapshot: DeliveryPipelineSnapshot,
    evaluated_at: prost_types::Timestamp,
) -> DeliveryPipelineSnapshot {
    snapshot.result_sha256.clear();
    snapshot.result_version.clear();
    snapshot.evaluated_at = Some(evaluated_at);
    let digest = delivery_pipeline_result_sha256(&snapshot);
    snapshot.result_version = format!(
        "{}{}",
        DELIVERY_PIPELINE_RESULT_VERSION_PREFIX,
        hex::encode(&digest)
    );
    snapshot.result_sha256 = digest;
    snapshot
}

pub fn validate_delivery_pipeline_snapshot(
    snapshot: &DeliveryPipelineSnapshot,
) -> Result<(), DeliveryPipelineContractError> {
    use DeliveryPipelineContractError as Error;

    if snapshot.project_id.trim().is_empty()
        || snapshot.anchor_object_id.trim().is_empty()
        || snapshot.surface_state.trim().is_empty()
        || snapshot.facts_revision == 0
        || snapshot
            .evaluated_at
            .as_ref()
            .is_none_or(|value| !(0..1_000_000_000).contains(&value.nanos))
        || !snapshot
            .result_version
            .strip_prefix(DELIVERY_PIPELINE_RESULT_VERSION_PREFIX)
            .is_some_and(|digest| digest.len() == 64)
    {
        return Err(Error::Identity);
    }
    if snapshot.template.as_ref() != Some(delivery_pipeline_template())
        || snapshot.ruleset.as_ref() != Some(delivery_pipeline_ruleset_pin())
    {
        return Err(Error::Pin);
    }
    if snapshot.facts_sources.is_empty()
        || snapshot.facts_sources.iter().any(|source| {
            source.binding_id.trim().is_empty()
                || source.projection_revision == 0
                || source.freshness() == crate::v1::GitHubFreshness::Unspecified
        })
        || snapshot
            .facts_sources
            .iter()
            .map(|source| source.binding_id.as_str())
            .collect::<std::collections::BTreeSet<_>>()
            .len()
            != snapshot.facts_sources.len()
    {
        return Err(Error::Structure);
    }

    let expected_nodes = &delivery_pipeline_template().nodes;
    if snapshot.nodes.len() != expected_nodes.len() {
        return Err(Error::Structure);
    }
    let mut expected_by_id = BTreeMap::new();
    for definition in expected_nodes {
        expected_by_id.insert(definition.node_id.as_str(), definition);
    }
    let mut actual_by_id = BTreeMap::new();
    for node in &snapshot.nodes {
        let definition = expected_by_id
            .get(node.node_id.as_str())
            .ok_or(Error::Structure)?;
        if node.ordinal != definition.ordinal || node.stage_id != definition.stage_id {
            return Err(Error::Structure);
        }
        if actual_by_id.insert(node.node_id.as_str(), node).is_some() {
            return Err(Error::Structure);
        }
        let mut seen_rules = std::collections::BTreeSet::new();
        if node.rules.len() != definition.rules.len()
            || !node.rules.iter().all(|rule| {
                seen_rules.insert(rule.rule_code.as_str())
                    && rule.node_id == node.node_id
                    && rule.result() != PipelineRuleResult::Unspecified
                    && definition.rules.iter().any(|expected| {
                        expected.rule_code == rule.rule_code
                            && expected.kind == rule.kind
                            && expected.severity == rule.severity
                            && expected.source == rule.source
                            && expected.source_authority == rule.source_authority
                            && expected.requirement == rule.requirement
                            && expected.next_action == rule.next_action
                    })
            })
        {
            return Err(Error::Structure);
        }
        for rule in &node.rules {
            if rule.source_authority() == PipelineSourceAuthority::ExternalCapabilityGap
                && !matches!(
                    rule.result(),
                    PipelineRuleResult::Unknown | PipelineRuleResult::Waiting
                )
            {
                return Err(Error::Structure);
            }
            let evidence_identity_is_valid = |evidence: &crate::v1::PipelineEvidenceRef| {
                let observed_at = evidence.observed_at.as_ref();
                let evaluated_at = snapshot.evaluated_at.as_ref();
                let facts_source = snapshot
                    .facts_sources
                    .iter()
                    .find(|source| source.binding_id == evidence.binding_id);
                let graph_object = snapshot.graph.as_ref().and_then(|graph| {
                    graph.objects.iter().find(|object| {
                        object.object_id == evidence.object_id
                            && object.binding_id == evidence.binding_id
                    })
                });
                evidence.object_id.trim().is_empty()
                    || evidence.binding_id.trim().is_empty()
                    || evidence.external_object_id.trim().is_empty()
                    || evidence.source_version.trim().is_empty()
                    || evidence.source_authority() == PipelineSourceAuthority::Unspecified
                    || evidence.source_authority() != rule.source_authority()
                    || evidence.freshness() == crate::v1::GitHubFreshness::Unspecified
                    || evidence.visibility() == crate::v1::GitHubObjectVisibility::Unspecified
                    || observed_at.is_none_or(|value| {
                        !(0..1_000_000_000).contains(&value.nanos)
                            || evaluated_at.is_none_or(|evaluated| {
                                timestamp_key(value) > timestamp_key(evaluated)
                            })
                    })
                    || facts_source.is_none()
                    || (evidence.source_authority() == PipelineSourceAuthority::GithubFact
                        && (evidence.kind() == crate::v1::GitHubObjectKind::Unspecified
                            || graph_object.is_none_or(|object| {
                                object.kind != evidence.kind
                                    || object.external_object_id != evidence.external_object_id
                                    || object.source_version != evidence.source_version
                            })))
            };
            if rule.evidence.iter().any(evidence_identity_is_valid) {
                return Err(Error::Structure);
            }
            if rule.result() == PipelineRuleResult::Pass {
                let pass_evidence_is_valid = |evidence: &crate::v1::PipelineEvidenceRef| {
                    let facts_source = snapshot
                        .facts_sources
                        .iter()
                        .find(|source| source.binding_id == evidence.binding_id);
                    let graph_object = snapshot.graph.as_ref().and_then(|graph| {
                        graph.objects.iter().find(|object| {
                            object.object_id == evidence.object_id
                                && object.binding_id == evidence.binding_id
                        })
                    });
                    let is_quarantined = snapshot.graph.as_ref().is_some_and(|graph| {
                        graph.quarantined.iter().any(|item| {
                            item.object_id == evidence.object_id
                                || item.external_object_id == evidence.external_object_id
                        })
                    });
                    evidence.freshness() != crate::v1::GitHubFreshness::Fresh
                        || evidence.visibility() != crate::v1::GitHubObjectVisibility::Visible
                        || facts_source.is_none_or(|source| {
                            source.freshness() != crate::v1::GitHubFreshness::Fresh
                                || source.truncated
                        })
                        || (evidence.source_authority() == PipelineSourceAuthority::GithubFact
                            && (is_quarantined
                                || graph_object.is_none_or(|object| {
                                    object.freshness() != crate::v1::GitHubFreshness::Fresh
                                        || object.visibility()
                                            != crate::v1::GitHubObjectVisibility::Visible
                                        || object.is_truncated
                                })))
                };
                if rule.evidence.is_empty() || rule.evidence.iter().any(pass_evidence_is_valid) {
                    return Err(Error::Structure);
                }
            }
        }
    }
    let inferred_node = expected_by_id
        .get(snapshot.inferred_node_id.as_str())
        .ok_or(Error::Reference)?;
    let effective_node = expected_by_id
        .get(snapshot.effective_node_id.as_str())
        .ok_or(Error::Reference)?;
    if effective_node.stage_id != snapshot.effective_stage_id
        || effective_node.ordinal > inferred_node.ordinal
        || !forward_transition_path_exists(&snapshot.inferred_node_id)
        || !forward_transition_path_exists(&snapshot.effective_node_id)
    {
        return Err(Error::Reference);
    }
    let effective_node_snapshot = actual_by_id
        .get(snapshot.effective_node_id.as_str())
        .ok_or(Error::Reference)?;
    if inferred_node.ordinal > effective_node.ordinal {
        if !node_has_blocking_gap(effective_node_snapshot)
            || !forward_transition_path_exists_between(
                &snapshot.effective_node_id,
                &snapshot.inferred_node_id,
            )
        {
            return Err(Error::Reference);
        }
        let blocked_transition_id = first_forward_transition(&snapshot.effective_node_id)
            .map(|transition| transition.transition_id.as_str());
        if blocked_transition_id != Some(snapshot.blocked_transition_id.as_str()) {
            return Err(Error::Reference);
        }
    } else if !snapshot.blocked_transition_id.is_empty() {
        return Err(Error::Reference);
    }

    if snapshot.stages.len() != delivery_pipeline_template().stages.len() {
        return Err(Error::Structure);
    }
    for stage in &snapshot.stages {
        let Some(definition) = delivery_pipeline_template()
            .stages
            .iter()
            .find(|definition| definition.stage_id == stage.stage_id)
        else {
            return Err(Error::Reference);
        };
        if stage.ordinal != definition.ordinal
            || stage.title != definition.title
            || stage.node_ids != definition.node_ids
            || stage.node_ids.iter().any(|node_id| {
                actual_by_id
                    .get(node_id.as_str())
                    .is_none_or(|node| node.stage_id != stage.stage_id)
            })
        {
            return Err(Error::Reference);
        }
    }

    for node in &snapshot.nodes {
        let has_waiting_rule = node
            .rules
            .iter()
            .any(|rule| rule.result() == PipelineRuleResult::Waiting);
        let has_blocking_gap = node_has_blocking_gap(node);
        if (node.ordinal > effective_node.ordinal
            && node
                .rules
                .iter()
                .any(|rule| rule.result() != PipelineRuleResult::Waiting))
            || (node.ordinal <= effective_node.ordinal && has_waiting_rule)
        {
            return Err(Error::Structure);
        }
        let expected_state = if node.ordinal < effective_node.ordinal {
            if has_blocking_gap {
                return Err(Error::Structure);
            }
            crate::v1::PipelineNodeState::Completed
        } else if node.ordinal == effective_node.ordinal {
            if has_blocking_gap {
                crate::v1::PipelineNodeState::Blocked
            } else {
                crate::v1::PipelineNodeState::Current
            }
        } else {
            crate::v1::PipelineNodeState::Waiting
        };
        if node.state != expected_state as i32 {
            return Err(Error::Structure);
        }
    }

    let expected_stage_state = stage_states(snapshot);
    if snapshot.stages.iter().any(|stage| {
        expected_stage_state
            .get(stage.stage_id.as_str())
            .is_none_or(|state| *state as i32 != stage.state)
    }) {
        return Err(Error::Structure);
    }
    for stage in &snapshot.stages {
        let definition = delivery_pipeline_template()
            .stages
            .iter()
            .find(|definition| definition.stage_id == stage.stage_id)
            .ok_or(Error::Reference)?;
        let stage_rules = snapshot
            .nodes
            .iter()
            .filter(|node| node.stage_id == stage.stage_id)
            .flat_map(|node| &node.rules)
            .collect::<Vec<_>>();
        let satisfied = |rule_code: &str| {
            stage_rules.iter().any(|rule| {
                rule.rule_code == rule_code
                    && (rule.waiver.is_some() || rule.result() == PipelineRuleResult::Pass)
            })
        };
        if !definition.invariant_rule_codes.iter().all(|rule_code| {
            stage_rules.iter().any(|rule| {
                rule.rule_code == *rule_code
                    && rule.severity() == PipelineRuleSeverity::Warning
                    && rule.result() != PipelineRuleResult::Unspecified
            })
        }) {
            return Err(Error::Structure);
        }
        match stage.state() {
            PipelineStageState::Completed => {
                if !definition
                    .exit_rule_codes
                    .iter()
                    .all(|code| satisfied(code))
                {
                    return Err(Error::Structure);
                }
            }
            PipelineStageState::Current => {
                if !definition
                    .entry_rule_codes
                    .iter()
                    .all(|code| satisfied(code))
                {
                    return Err(Error::Structure);
                }
            }
            PipelineStageState::Waiting => {
                if stage_rules
                    .iter()
                    .any(|rule| rule.result() != PipelineRuleResult::Waiting)
                {
                    return Err(Error::Structure);
                }
            }
            PipelineStageState::Blocked | PipelineStageState::Unspecified => {}
        }
    }

    for rule in snapshot.nodes.iter().flat_map(|node| &node.rules) {
        if let Some(waiver) = &rule.waiver {
            let issued = waiver.issued_at.as_ref();
            let expires = waiver.expires_at.as_ref();
            let evaluated_at = snapshot.evaluated_at.as_ref().ok_or(Error::Waiver)?;
            if waiver.reason.trim().is_empty()
                || waiver.approver.trim().is_empty()
                || waiver.ruleset_version != delivery_pipeline_ruleset_pin().version.to_string()
                || issued.is_none()
                || expires.is_none()
                || timestamp_key(issued.unwrap()) >= timestamp_key(expires.unwrap())
                || timestamp_key(issued.unwrap()) > timestamp_key(evaluated_at)
                || timestamp_key(evaluated_at) >= timestamp_key(expires.unwrap())
            {
                return Err(Error::Waiver);
            }
        }
    }

    let mut actual_compliance_blocked = false;
    let mut actual_compliance_unknown = false;
    let mut actual_compliance_stale = false;
    for rule in snapshot.nodes.iter().flat_map(|node| &node.rules) {
        if rule.waiver.is_some() || rule.severity() != PipelineRuleSeverity::Blocker {
            continue;
        }
        match rule.result() {
            PipelineRuleResult::Fail if rule.severity() == PipelineRuleSeverity::Blocker => {
                actual_compliance_blocked = true;
            }
            PipelineRuleResult::Unknown => actual_compliance_unknown = true,
            PipelineRuleResult::Stale => actual_compliance_stale = true,
            _ => {}
        }
    }
    let expected = if actual_compliance_blocked {
        crate::v1::PipelineCompliance::Blocked
    } else if actual_compliance_unknown {
        crate::v1::PipelineCompliance::Unknown
    } else if actual_compliance_stale {
        crate::v1::PipelineCompliance::Stale
    } else {
        crate::v1::PipelineCompliance::Compliant
    };
    if snapshot.compliance != expected as i32 {
        return Err(Error::Compliance);
    }

    let graph = snapshot.graph.as_ref().ok_or(Error::Structure)?;
    if graph.anchor_object_id != snapshot.anchor_object_id
        || !graph
            .objects
            .iter()
            .any(|object| object.object_id == snapshot.anchor_object_id)
        || graph.quarantined.iter().any(|item| {
            item.object_id == snapshot.anchor_object_id
                || item.external_object_id
                    == graph
                        .objects
                        .iter()
                        .find(|object| object.object_id == snapshot.anchor_object_id)
                        .map_or("", |object| object.external_object_id.as_str())
        })
    {
        return Err(Error::Reference);
    }
    let mut graph_edges = BTreeMap::new();
    let mut graph_objects = std::collections::BTreeSet::new();
    if graph
        .objects
        .iter()
        .any(|object| !graph_objects.insert(object.object_id.as_str()))
    {
        return Err(Error::Structure);
    }
    for edge in &graph.edges {
        if edge.edge_id.trim().is_empty() || graph_edges.insert(&edge.edge_id, edge).is_some() {
            return Err(Error::Structure);
        }
        if !graph
            .objects
            .iter()
            .any(|object| object.object_id == edge.source_object_id)
        {
            return Err(Error::Reference);
        }
        if !graph
            .objects
            .iter()
            .any(|object| object.object_id == edge.target_object_id)
        {
            return Err(Error::Reference);
        }
        if graph.quarantined.iter().any(|item| {
            item.object_id == edge.source_object_id || item.object_id == edge.target_object_id
        }) {
            return Err(Error::Reference);
        }
    }
    if graph.quarantined.iter().any(|item| {
        item.object_id.trim().is_empty()
            || item.external_object_id.trim().is_empty()
            || item.reason.trim().is_empty()
            || item.reason_kind() == PipelineGraphIsolationReason::Unspecified
    }) {
        return Err(Error::Structure);
    }
    if graph.truncated
        && snapshot
            .nodes
            .iter()
            .flat_map(|node| &node.rules)
            .any(|rule| {
                matches!(
                    rule.kind(),
                    PipelineRuleKind::Graph | PipelineRuleKind::CrossEntity
                ) && rule.result() == PipelineRuleResult::Pass
                    && rule.waiver.is_none()
            })
    {
        return Err(Error::Compliance);
    }

    let expected_blockers = nonpass_refs(snapshot, PipelineRuleSeverity::Blocker);
    let expected_warnings = nonpass_refs(snapshot, PipelineRuleSeverity::Warning);
    if refs(snapshot.blockers.as_slice()) != expected_blockers
        || refs(snapshot.warnings.as_slice()) != expected_warnings
        || snapshot.blockers.len() != refs(snapshot.blockers.as_slice()).len()
        || snapshot.warnings.len() != refs(snapshot.warnings.as_slice()).len()
    {
        return Err(Error::Compliance);
    }
    let expected_conditions = expected_conditions(snapshot);
    if condition_refs(snapshot.next_conditions.as_slice()) != expected_conditions
        || snapshot.next_conditions.len()
            != condition_refs(snapshot.next_conditions.as_slice()).len()
    {
        return Err(Error::Compliance);
    }
    for condition in &snapshot.next_conditions {
        let rule = snapshot
            .nodes
            .iter()
            .flat_map(|node| &node.rules)
            .find(|rule| rule.node_id == condition.node_id && rule.rule_code == condition.rule_code)
            .ok_or(Error::Reference)?;
        if condition.condition_id.trim().is_empty()
            || condition.rule_code.trim().is_empty()
            || condition.description.trim().is_empty()
            || condition.description != rule.next_action
            || condition.kind() == PipelineConditionKind::Unspecified
        {
            return Err(Error::Structure);
        }
    }

    let expected_digest = delivery_pipeline_result_sha256(snapshot);
    let expected_version = format!(
        "{}{}",
        DELIVERY_PIPELINE_RESULT_VERSION_PREFIX,
        hex::encode(&expected_digest)
    );
    if snapshot.result_sha256 != expected_digest || snapshot.result_version != expected_version {
        return Err(Error::Digest);
    }
    Ok(())
}

fn refs(values: &[PipelineRuleRef]) -> BTreeMap<(&str, &str), ()> {
    values
        .iter()
        .map(|value| ((value.node_id.as_str(), value.rule_code.as_str()), ()))
        .collect()
}

fn nonpass_refs(
    snapshot: &DeliveryPipelineSnapshot,
    severity: PipelineRuleSeverity,
) -> BTreeMap<(&str, &str), ()> {
    snapshot
        .nodes
        .iter()
        .flat_map(|node| &node.rules)
        .filter(|rule| {
            rule.severity() == severity
                && rule.waiver.is_none()
                && !matches!(
                    rule.result(),
                    PipelineRuleResult::Pass | PipelineRuleResult::Waiting
                )
        })
        .map(|rule| ((rule.node_id.as_str(), rule.rule_code.as_str()), ()))
        .collect()
}

fn expected_conditions(
    snapshot: &DeliveryPipelineSnapshot,
) -> BTreeMap<(String, String, String, PipelineConditionKind), ()> {
    snapshot
        .nodes
        .iter()
        .flat_map(|node| &node.rules)
        .filter(|rule| {
            rule.waiver.is_none()
                && !matches!(
                    rule.result(),
                    PipelineRuleResult::Pass | PipelineRuleResult::Waiting
                )
        })
        .map(|rule| {
            (
                (
                    format!("{}:{}", rule.node_id, rule.rule_code),
                    rule.node_id.clone(),
                    rule.rule_code.clone(),
                    condition_kind(rule.kind()),
                ),
                (),
            )
        })
        .collect()
}

fn condition_refs(
    values: &[PipelineNextCondition],
) -> BTreeMap<(String, String, String, PipelineConditionKind), ()> {
    values
        .iter()
        .map(|value| {
            (
                (
                    value.condition_id.clone(),
                    value.node_id.clone(),
                    value.rule_code.clone(),
                    value.kind(),
                ),
                (),
            )
        })
        .collect()
}

fn condition_kind(kind: PipelineRuleKind) -> PipelineConditionKind {
    match kind {
        PipelineRuleKind::Field | PipelineRuleKind::Text => PipelineConditionKind::FactGap,
        PipelineRuleKind::CrossEntity => PipelineConditionKind::PrerequisiteGap,
        PipelineRuleKind::Temporal => PipelineConditionKind::FlowViolation,
        PipelineRuleKind::Freshness => PipelineConditionKind::RefreshRequired,
        PipelineRuleKind::Graph => PipelineConditionKind::GraphIsolation,
        PipelineRuleKind::Unspecified => PipelineConditionKind::Unspecified,
    }
}

fn timestamp_key(value: &prost_types::Timestamp) -> (i64, i32) {
    (value.seconds, value.nanos)
}

fn stage_states(snapshot: &DeliveryPipelineSnapshot) -> BTreeMap<&str, PipelineStageState> {
    let mut states = BTreeMap::new();
    for stage in &snapshot.stages {
        let nodes = stage
            .node_ids
            .iter()
            .filter_map(|id| snapshot.nodes.iter().find(|node| &node.node_id == id))
            .collect::<Vec<_>>();
        let state = if nodes
            .iter()
            .any(|node| node.state() == crate::v1::PipelineNodeState::Blocked)
        {
            PipelineStageState::Blocked
        } else if nodes
            .iter()
            .all(|node| node.state() == crate::v1::PipelineNodeState::Completed)
        {
            PipelineStageState::Completed
        } else if nodes
            .iter()
            .any(|node| node.state() == crate::v1::PipelineNodeState::Current)
        {
            PipelineStageState::Current
        } else {
            PipelineStageState::Waiting
        };
        states.insert(stage.stage_id.as_str(), state);
    }
    states
}

fn forward_transition_path_exists(target_node_id: &str) -> bool {
    let Some(start) = delivery_pipeline_template().nodes.first() else {
        return false;
    };
    forward_transition_path_exists_between(&start.node_id, target_node_id)
}

fn forward_transition_path_exists_between(start_node_id: &str, target_node_id: &str) -> bool {
    let template = delivery_pipeline_template();
    let mut pending = vec![start_node_id];
    let mut visited = std::collections::BTreeSet::new();
    while let Some(node_id) = pending.pop() {
        if node_id == target_node_id {
            return true;
        }
        if !visited.insert(node_id) {
            continue;
        }
        pending.extend(template.transitions.iter().filter_map(|transition| {
            (transition.from_node_id == node_id
                && matches!(
                    transition.kind(),
                    PipelineTransitionKind::Forward | PipelineTransitionKind::Close
                ))
            .then_some(transition.to_node_id.as_str())
        }));
    }
    false
}

fn first_forward_transition(from_node_id: &str) -> Option<&'static PipelineTransitionDefinition> {
    delivery_pipeline_template()
        .transitions
        .iter()
        .find(|transition| {
            transition.from_node_id == from_node_id
                && matches!(
                    transition.kind(),
                    PipelineTransitionKind::Forward | PipelineTransitionKind::Close
                )
        })
}

fn node_has_blocking_gap(node: &crate::v1::PipelineNodeSnapshot) -> bool {
    node.rules.iter().any(|rule| {
        rule.waiver.is_none()
            && rule.severity() == PipelineRuleSeverity::Blocker
            && matches!(
                rule.result(),
                PipelineRuleResult::Fail | PipelineRuleResult::Unknown | PipelineRuleResult::Stale
            )
    })
}

fn node_definitions() -> Vec<PipelineNodeDefinition> {
    use PipelineRuleKind::*;
    use PipelineRuleSeverity::*;
    use PipelineSourceAuthority::*;

    let rule = |code: &str,
                kind: PipelineRuleKind,
                severity: PipelineRuleSeverity,
                requirement: &str,
                source: &str,
                next_action: &str| PipelineRuleDefinition {
        rule_code: code.to_owned(),
        node_id: String::new(),
        kind: kind as i32,
        severity: severity as i32,
        requirement: requirement.to_owned(),
        source: source.to_owned(),
        next_action: next_action.to_owned(),
        source_authority: if source.starts_with("github.") || source.starts_with("git.") {
            GithubFact as i32
        } else if source.starts_with("kshift.") || source.starts_with("docs.") {
            KshiftFact as i32
        } else {
            ExternalCapabilityGap as i32
        },
    };
    let node = |id: &str,
                ordinal: u32,
                stage: &str,
                title: &str,
                description: &str,
                mut rules: Vec<PipelineRuleDefinition>| {
        for rule in &mut rules {
            rule.node_id = id.to_owned();
        }
        PipelineNodeDefinition {
            node_id: id.to_owned(),
            ordinal,
            stage_id: stage.to_owned(),
            title: title.to_owned(),
            description: description.to_owned(),
            rules,
        }
    };

    vec![
        node(
            "requirements_intake",
            1,
            "requirements_intake",
            "需求补充",
            "补齐问题现象、影响范围、复现步骤和提出者信息。",
            vec![
                rule(
                    "FIELD-001",
                    Field,
                    Blocker,
                    "问题现象必须包含触发条件与影响",
                    "github.discussion.body",
                    "补齐问题现象和触发条件",
                ),
                rule(
                    "FIELD-002",
                    Field,
                    Blocker,
                    "影响范围必须非空",
                    "github.discussion.body",
                    "补充受影响的用户、环境或业务范围",
                ),
                rule(
                    "FIELD-003",
                    Field,
                    Blocker,
                    "复现步骤必须可执行且非空",
                    "github.discussion.body",
                    "补齐可复现步骤",
                ),
                rule(
                    "FIELD-004",
                    Field,
                    Blocker,
                    "提出者必须存在",
                    "github.discussion.author",
                    "补充提出者身份",
                ),
            ],
        ),
        node(
            "auto_group",
            2,
            "requirements_intake",
            "自动建群",
            "检查协作群、值班成员和通知模板。",
            vec![
                rule(
                    "FIELD-010",
                    Field,
                    Warning,
                    "协作群标识必须存在",
                    "provider.group",
                    "完成协作群创建或绑定",
                ),
                rule(
                    "FIELD-011",
                    Field,
                    Warning,
                    "值班成员至少 2 名",
                    "provider.group.members",
                    "补充值班成员",
                ),
            ],
        ),
        node(
            "requirements_review",
            3,
            "requirements_review",
            "需求评审",
            "检查目标、范围、非目标和验收标准。",
            vec![
                rule(
                    "FIELD-020",
                    Field,
                    Blocker,
                    "目标必须非空",
                    "github.issue.body",
                    "补充目标",
                ),
                rule(
                    "FIELD-021",
                    Field,
                    Warning,
                    "非目标必须存在",
                    "github.issue.body",
                    "补充非目标",
                ),
                rule(
                    "FIELD-022",
                    Field,
                    Blocker,
                    "验收标准必须可测试",
                    "github.issue.body",
                    "补齐 GWT 或等价验收矩阵",
                ),
            ],
        ),
        node(
            "solution_confirm",
            4,
            "development_plan",
            "方案确认",
            "检查方案、风险、回滚和批准结论。",
            vec![
                rule(
                    "TEXT-030",
                    Text,
                    Blocker,
                    "技术方案必须包含架构与边界",
                    "github.issue.comment",
                    "补充技术方案与边界",
                ),
                rule(
                    "TEXT-031",
                    Text,
                    Blocker,
                    "风险与回滚必须同时存在",
                    "github.issue.comment",
                    "补充风险、监控和回滚",
                ),
            ],
        ),
        node(
            "responsibility_confirm",
            5,
            "development_plan",
            "责任确认",
            "检查 DRI、协作者和最终批准人。",
            vec![
                rule(
                    "FIELD-040",
                    Field,
                    Blocker,
                    "DRI 必须唯一",
                    "kshift.member",
                    "指定唯一 DRI",
                ),
                rule(
                    "FIELD-041",
                    Field,
                    Blocker,
                    "批准人必须存在",
                    "kshift.member",
                    "指定最终批准人",
                ),
            ],
        ),
        node(
            "permission_plan",
            6,
            "development_plan",
            "需求单与权限",
            "检查权限清单、数据范围与授权证明。",
            vec![
                rule(
                    "FIELD-050",
                    Field,
                    Blocker,
                    "权限清单必须最小化且非空",
                    "github.issue.body",
                    "列出最小权限",
                ),
                rule(
                    "FIELD-051",
                    Field,
                    Blocker,
                    "数据范围必须限定项目或仓库",
                    "kshift.permission",
                    "补充数据范围和授权证明",
                ),
            ],
        ),
        node(
            "issue_ticket",
            7,
            "issue_work",
            "Issue 工单",
            "检查主/子 Issue、标签、依赖和验收字段。",
            vec![
                rule(
                    "CROSS-060",
                    CrossEntity,
                    Blocker,
                    "交付子 Issue 必须存在",
                    "github.issue",
                    "创建或关联交付子 Issue",
                ),
                rule(
                    "CROSS-061",
                    CrossEntity,
                    Blocker,
                    "父工单锚点必须一致",
                    "github.sub_issues",
                    "修正父工单锚点",
                ),
                rule(
                    "CROSS-062",
                    CrossEntity,
                    Blocker,
                    "未完成依赖必须为 0",
                    "github.dependencies",
                    "关闭或解除未完成依赖",
                ),
                rule(
                    "TEXT-063",
                    Text,
                    Blocker,
                    "Acceptance 字段必须可测试",
                    "github.issue.body",
                    "补齐 Acceptance",
                ),
                rule(
                    "GRAPH-064",
                    Graph,
                    Blocker,
                    "图谱不得包含孤立、多主或循环实体",
                    "kshift.graph",
                    "隔离或修正异常关系",
                ),
            ],
        ),
        node(
            "fix_review",
            8,
            "issue_work",
            "修复及 Review",
            "检查 branch、测试、Review 与修复证据。",
            vec![
                rule(
                    "CROSS-070",
                    CrossEntity,
                    Blocker,
                    "Branch 必须属于子 Issue",
                    "github.branch",
                    "修正 branch 关联",
                ),
                rule(
                    "CROSS-071",
                    CrossEntity,
                    Blocker,
                    "Code Review 至少 1 个批准",
                    "github.reviews",
                    "取得 Code Review",
                ),
                rule(
                    "FRESH-072",
                    Freshness,
                    Blocker,
                    "测试证据必须 fresh",
                    "kshift.evidence",
                    "刷新测试证据",
                ),
            ],
        ),
        node(
            "pr_review",
            9,
            "pr_acceptance",
            "PR 验收",
            "检查 PR 关联、正文、CI 和 Review。",
            vec![
                rule(
                    "CROSS-080",
                    CrossEntity,
                    Blocker,
                    "PR 必须关联正确子 Issue",
                    "github.pr.timeline",
                    "修正 PR 关联",
                ),
                rule(
                    "TEXT-081",
                    Text,
                    Blocker,
                    "PR 必须包含 Summary、Changes、Verification、Risk",
                    "github.pr.body",
                    "补齐 PR 必需段落",
                ),
                rule(
                    "FRESH-082",
                    Freshness,
                    Blocker,
                    "所有必需 CI 必须 SUCCESS 且 fresh",
                    "github.check_runs",
                    "刷新或修复 CI",
                ),
                rule(
                    "CROSS-083",
                    CrossEntity,
                    Blocker,
                    "PR 至少 1 个批准 Review",
                    "github.reviews",
                    "取得 PR Review",
                ),
            ],
        ),
        node(
            "merge",
            10,
            "merge",
            "Merge",
            "检查合并提交、目标分支和关联引用。",
            vec![
                rule(
                    "TEMPORAL-090",
                    Temporal,
                    Blocker,
                    "Merge commit 必须存在",
                    "git.commit",
                    "完成 Merge",
                ),
                rule(
                    "CROSS-091",
                    CrossEntity,
                    Blocker,
                    "目标分支必须为 main",
                    "github.pr.base",
                    "修正目标分支",
                ),
                rule(
                    "TEMPORAL-092",
                    Temporal,
                    Blocker,
                    "Merge 必须晚于批准事件",
                    "github.timeline",
                    "核对并修正事件顺序",
                ),
            ],
        ),
        node(
            "build",
            11,
            "build",
            "构建",
            "检查 CD Build、digest 和 provenance。",
            vec![
                rule(
                    "FRESH-100",
                    Freshness,
                    Blocker,
                    "CD Build 必须 SUCCESS 且 fresh",
                    "ci.build",
                    "重新构建",
                ),
                rule(
                    "FIELD-101",
                    Field,
                    Blocker,
                    "产物 digest 必须完整",
                    "release.artifact",
                    "生成或补齐 digest",
                ),
                rule(
                    "FIELD-102",
                    Field,
                    Blocker,
                    "provenance 必须存在",
                    "release.artifact",
                    "生成 provenance",
                ),
            ],
        ),
        node(
            "artifact_acceptance",
            12,
            "build_acceptance",
            "构建产物验收",
            "检查验收矩阵、UX 证据和阻断项。",
            vec![
                rule(
                    "FIELD-110",
                    Field,
                    Blocker,
                    "验收结论必须通过",
                    "kshift.acceptance",
                    "完成验收",
                ),
                rule(
                    "FIELD-111",
                    Field,
                    Blocker,
                    "UX 证据必须存在",
                    "kshift.evidence",
                    "归档 Before/After 或替代证据",
                ),
                rule(
                    "FRESH-112",
                    Freshness,
                    Blocker,
                    "验收证据必须 fresh",
                    "kshift.evidence",
                    "刷新验收证据",
                ),
            ],
        ),
        node(
            "publish",
            13,
            "delivery",
            "发布上传",
            "检查产物上传、签名和发布状态。",
            vec![
                rule(
                    "FIELD-130",
                    Field,
                    Blocker,
                    "上传状态必须 complete",
                    "release.upload",
                    "上传产物",
                ),
                rule(
                    "FIELD-131",
                    Field,
                    Blocker,
                    "签名必须 verified",
                    "release.signature",
                    "验证签名",
                ),
            ],
        ),
        node(
            "consistency_review",
            14,
            "consistency_review",
            "一致性复核与文档",
            "检查 Expected Effect Baseline 偏差、交付文档和知识沉淀。",
            vec![
                rule(
                    "FIELD-120",
                    Field,
                    Blocker,
                    "Expected Effect Baseline 必须完成逐项一致性结论",
                    "kshift.consistency",
                    "完成一致性复核",
                ),
                rule(
                    "FIELD-121",
                    Field,
                    Warning,
                    "交付文档与 Release note 必须存在",
                    "docs.delivery",
                    "补充交付文档和 Release note",
                ),
            ],
        ),
        node(
            "close",
            15,
            "archive",
            "归档关闭",
            "检查关联事项关闭、证据归档与最终结论。",
            vec![
                rule(
                    "CROSS-140",
                    CrossEntity,
                    Warning,
                    "关联 Issue/PR 必须全部关闭",
                    "github.issue",
                    "关闭或记录例外",
                ),
                rule(
                    "FIELD-141",
                    Field,
                    Blocker,
                    "证据归档路径必须存在",
                    "kshift.evidence",
                    "迁移证据",
                ),
                rule(
                    "TEMPORAL-142",
                    Temporal,
                    Blocker,
                    "关闭必须晚于发布",
                    "github.timeline",
                    "核对并修正事件顺序",
                ),
            ],
        ),
    ]
}

fn stage_definitions(nodes: &[PipelineNodeDefinition]) -> Vec<PipelineStageDefinition> {
    let stage_specs = [
        ("requirements_intake", "Requirements intake"),
        ("requirements_review", "Requirements review"),
        ("development_plan", "Development plan"),
        ("issue_work", "Issue work"),
        ("pr_acceptance", "PR acceptance"),
        ("merge", "Merge"),
        ("build", "Build"),
        ("build_acceptance", "Build acceptance"),
        ("delivery", "Delivery"),
        ("consistency_review", "Consistency review"),
        ("archive", "Archive"),
    ];

    stage_specs
        .into_iter()
        .enumerate()
        .map(|(index, (stage_id, title))| {
            let stage_nodes = nodes
                .iter()
                .filter(|node| node.stage_id == stage_id)
                .collect::<Vec<_>>();
            let first_node = stage_nodes.first().expect("stage contains a node");
            PipelineStageDefinition {
                stage_id: stage_id.to_owned(),
                ordinal: index as u32 + 1,
                title: title.to_owned(),
                node_ids: stage_nodes
                    .iter()
                    .map(|node| node.node_id.clone())
                    .collect(),
                entry_rule_codes: rule_codes(
                    first_node.rules.iter(),
                    Some(PipelineRuleSeverity::Blocker),
                ),
                exit_rule_codes: rule_codes(
                    stage_nodes.iter().flat_map(|node| node.rules.iter()),
                    Some(PipelineRuleSeverity::Blocker),
                ),
                invariant_rule_codes: rule_codes(
                    stage_nodes.iter().flat_map(|node| node.rules.iter()),
                    Some(PipelineRuleSeverity::Warning),
                ),
            }
        })
        .collect()
}

fn transition_definitions(nodes: &[PipelineNodeDefinition]) -> Vec<PipelineTransitionDefinition> {
    let node_by_id = nodes
        .iter()
        .map(|node| (node.node_id.as_str(), node))
        .collect::<BTreeMap<_, _>>();
    let mut transitions = Vec::new();

    for pair in nodes.windows(2) {
        let from = &pair[0];
        let to = &pair[1];
        transitions.push(PipelineTransitionDefinition {
            transition_id: format!("T-{}-TO-{}", from.node_id, to.node_id),
            from_node_id: from.node_id.clone(),
            to_node_id: to.node_id.clone(),
            kind: if to.node_id == "close" {
                PipelineTransitionKind::Close as i32
            } else {
                PipelineTransitionKind::Forward as i32
            },
            required_rule_codes: rule_codes(from.rules.iter(), Some(PipelineRuleSeverity::Blocker)),
        });
    }

    let rollback_paths = [
        ("requirements_review", "requirements_intake"),
        ("solution_confirm", "requirements_review"),
        ("issue_ticket", "solution_confirm"),
        ("pr_review", "issue_ticket"),
        ("merge", "pr_review"),
        ("build", "pr_review"),
        ("artifact_acceptance", "build"),
        ("publish", "artifact_acceptance"),
        ("consistency_review", "artifact_acceptance"),
        ("close", "consistency_review"),
    ];
    for (from_id, to_id) in rollback_paths {
        let from = node_by_id
            .get(from_id)
            .expect("rollback source is in the frozen template");
        let to = node_by_id
            .get(to_id)
            .expect("rollback target is in the frozen template");
        transitions.push(PipelineTransitionDefinition {
            transition_id: format!("R-{}-TO-{}", from.node_id, to.node_id),
            from_node_id: from.node_id.clone(),
            to_node_id: to.node_id.clone(),
            kind: PipelineTransitionKind::Rollback as i32,
            required_rule_codes: rule_codes(from.rules.iter(), Some(PipelineRuleSeverity::Blocker)),
        });
    }

    transitions
}

fn rule_codes<'a>(
    rules: impl Iterator<Item = &'a PipelineRuleDefinition>,
    severity: Option<PipelineRuleSeverity>,
) -> Vec<String> {
    rules
        .filter(|rule| severity.is_none_or(|expected| rule.severity() == expected))
        .map(|rule| rule.rule_code.clone())
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::v1::{
        DeliveryPipelineSnapshot, GitHubFreshness, GitHubObjectKind, GitHubObjectVisibility,
        PipelineCompliance, PipelineEvidenceRef, PipelineFactsSource, PipelineGraphEdge,
        PipelineGraphObject, PipelineGraphSnapshot, PipelineNextCondition, PipelineNodeSnapshot,
        PipelineNodeState, PipelineQuarantinedObject, PipelineRuleRef, PipelineRuleResultRecord,
        PipelineStageSnapshot, PipelineWaiver,
    };

    const EVALUATED_AT_SECONDS: i64 = 1_800_000_000;

    fn evaluated_at() -> prost_types::Timestamp {
        prost_types::Timestamp {
            seconds: EVALUATED_AT_SECONDS,
            nanos: 0,
        }
    }

    fn test_github_evidence() -> PipelineEvidenceRef {
        PipelineEvidenceRef {
            object_id: "object-1".into(),
            binding_id: "binding-1".into(),
            kind: GitHubObjectKind::Issue as i32,
            external_object_id: "1".into(),
            source_version: "v1".into(),
            web_url: "https://github.com/example/repo/issues/1".into(),
            freshness: GitHubFreshness::Fresh as i32,
            visibility: GitHubObjectVisibility::Visible as i32,
            observed_at: Some(evaluated_at()),
            source_authority: PipelineSourceAuthority::GithubFact as i32,
        }
    }

    fn test_kshift_evidence() -> PipelineEvidenceRef {
        PipelineEvidenceRef {
            object_id: "workflow-evidence-1".into(),
            binding_id: "binding-1".into(),
            kind: GitHubObjectKind::Unspecified as i32,
            external_object_id: "workflow-1".into(),
            source_version: "r7".into(),
            web_url: String::new(),
            freshness: GitHubFreshness::Fresh as i32,
            visibility: GitHubObjectVisibility::Visible as i32,
            observed_at: Some(evaluated_at()),
            source_authority: PipelineSourceAuthority::KshiftFact as i32,
        }
    }

    fn refresh_projection(snapshot: &mut DeliveryPipelineSnapshot) {
        snapshot.blockers = nonpass_refs(snapshot, PipelineRuleSeverity::Blocker)
            .into_keys()
            .map(|(node_id, rule_code)| PipelineRuleRef {
                node_id: node_id.to_owned(),
                rule_code: rule_code.to_owned(),
            })
            .collect();
        snapshot.warnings = nonpass_refs(snapshot, PipelineRuleSeverity::Warning)
            .into_keys()
            .map(|(node_id, rule_code)| PipelineRuleRef {
                node_id: node_id.to_owned(),
                rule_code: rule_code.to_owned(),
            })
            .collect();
        snapshot.next_conditions = snapshot
            .nodes
            .iter()
            .flat_map(|node| &node.rules)
            .filter(|rule| {
                rule.waiver.is_none()
                    && !matches!(
                        rule.result(),
                        PipelineRuleResult::Pass | PipelineRuleResult::Waiting
                    )
            })
            .map(|rule| PipelineNextCondition {
                condition_id: format!("{}:{}", rule.node_id, rule.rule_code),
                node_id: rule.node_id.clone(),
                rule_code: rule.rule_code.clone(),
                kind: condition_kind(rule.kind()) as i32,
                description: rule.next_action.clone(),
            })
            .collect();
    }

    fn first_pass_rule_mut(
        snapshot: &mut DeliveryPipelineSnapshot,
        source_authority: PipelineSourceAuthority,
    ) -> &mut PipelineRuleResultRecord {
        snapshot
            .nodes
            .iter_mut()
            .flat_map(|node| &mut node.rules)
            .find(|rule| {
                rule.source_authority() == source_authority
                    && rule.result() == PipelineRuleResult::Pass
            })
            .expect("template contains an evidenced rule")
    }

    fn set_effective_node(snapshot: &mut DeliveryPipelineSnapshot, node_id: &str) {
        let effective_ordinal = delivery_pipeline_template()
            .nodes
            .iter()
            .find(|node| node.node_id == node_id)
            .expect("effective node exists")
            .ordinal;
        for node in &mut snapshot.nodes {
            node.state = if node.ordinal < effective_ordinal {
                PipelineNodeState::Completed as i32
            } else if node.ordinal == effective_ordinal {
                PipelineNodeState::Current as i32
            } else {
                PipelineNodeState::Waiting as i32
            };
            if node.ordinal > effective_ordinal {
                for rule in &mut node.rules {
                    rule.result = PipelineRuleResult::Waiting as i32;
                    rule.evidence.clear();
                }
            }
        }
        let stage_states = stage_states(snapshot)
            .into_iter()
            .map(|(stage_id, state)| (stage_id.to_owned(), state as i32))
            .collect::<Vec<_>>();
        for stage in &mut snapshot.stages {
            stage.state = stage_states
                .iter()
                .find_map(|(stage_id, state)| (stage_id == &stage.stage_id).then_some(*state))
                .expect("stage state exists");
        }
        snapshot.inferred_node_id = node_id.to_owned();
        snapshot.effective_node_id = node_id.to_owned();
        snapshot.blocked_transition_id.clear();
        snapshot.effective_stage_id = delivery_pipeline_template()
            .nodes
            .iter()
            .find(|node| node.node_id == node_id)
            .expect("effective node exists")
            .stage_id
            .clone();
        refresh_projection(snapshot);
    }

    fn empty_snapshot() -> DeliveryPipelineSnapshot {
        DeliveryPipelineSnapshot {
            project_id: "project-1".into(),
            anchor_object_id: "object-1".into(),
            template: Some(delivery_pipeline_template().clone()),
            ruleset: Some(delivery_pipeline_ruleset_pin().clone()),
            facts_revision: 1,
            facts_sources: vec![],
            result_version: String::new(),
            result_sha256: Vec::new(),
            surface_state: "Issue OPEN".into(),
            inferred_node_id: "requirements_intake".into(),
            effective_node_id: "requirements_intake".into(),
            effective_stage_id: "requirements_intake".into(),
            compliance: PipelineCompliance::Compliant as i32,
            stages: vec![],
            nodes: vec![],
            graph: None,
            blockers: vec![],
            warnings: vec![],
            next_conditions: vec![],
            evaluated_at: None,
            blocked_transition_id: String::new(),
        }
    }

    fn valid_snapshot() -> DeliveryPipelineSnapshot {
        let template = delivery_pipeline_template();
        let nodes = template
            .nodes
            .iter()
            .map(|definition| PipelineNodeSnapshot {
                node_id: definition.node_id.clone(),
                ordinal: definition.ordinal,
                stage_id: definition.stage_id.clone(),
                title: definition.title.clone(),
                description: definition.description.clone(),
                state: if definition.node_id == "close" {
                    PipelineNodeState::Current as i32
                } else {
                    PipelineNodeState::Completed as i32
                },
                rules: definition
                    .rules
                    .iter()
                    .map(|rule| PipelineRuleResultRecord {
                        rule_code: rule.rule_code.clone(),
                        node_id: rule.node_id.clone(),
                        kind: rule.kind,
                        severity: rule.severity,
                        result: if rule.source_authority()
                            == PipelineSourceAuthority::ExternalCapabilityGap
                        {
                            PipelineRuleResult::Unknown as i32
                        } else {
                            PipelineRuleResult::Pass as i32
                        },
                        requirement: rule.requirement.clone(),
                        observed_value: "present".into(),
                        evidence: if rule.source_authority()
                            == PipelineSourceAuthority::ExternalCapabilityGap
                        {
                            vec![]
                        } else {
                            vec![
                                if rule.source_authority() == PipelineSourceAuthority::GithubFact {
                                    test_github_evidence()
                                } else {
                                    test_kshift_evidence()
                                },
                            ]
                        },
                        next_action: rule.next_action.clone(),
                        waiver: (rule.source_authority()
                            == PipelineSourceAuthority::ExternalCapabilityGap
                            && rule.severity() == PipelineRuleSeverity::Blocker)
                            .then(|| PipelineWaiver {
                                reason: "capability gap accepted for contract fixture".into(),
                                approver: "owner-1".into(),
                                issued_at: Some(prost_types::Timestamp {
                                    seconds: EVALUATED_AT_SECONDS - 1,
                                    nanos: 0,
                                }),
                                expires_at: Some(prost_types::Timestamp {
                                    seconds: EVALUATED_AT_SECONDS + 1,
                                    nanos: 0,
                                }),
                                ruleset_version: "1".into(),
                            }),
                        source: rule.source.clone(),
                        source_authority: rule.source_authority,
                    })
                    .collect(),
            })
            .collect::<Vec<_>>();
        let stages = template
            .stages
            .iter()
            .map(|definition| PipelineStageSnapshot {
                stage_id: definition.stage_id.clone(),
                ordinal: definition.ordinal,
                title: definition.title.clone(),
                state: if definition.stage_id == "archive" {
                    PipelineStageState::Current as i32
                } else {
                    PipelineStageState::Completed as i32
                },
                node_ids: definition.node_ids.clone(),
            })
            .collect::<Vec<_>>();
        let graph = PipelineGraphSnapshot {
            anchor_object_id: "object-1".into(),
            objects: vec![PipelineGraphObject {
                object_id: "object-1".into(),
                binding_id: "binding-1".into(),
                kind: GitHubObjectKind::Issue as i32,
                external_object_id: "1".into(),
                title: "Issue".into(),
                source_version: "v1".into(),
                web_url: "https://github.com/example/repo/issues/1".into(),
                freshness: GitHubFreshness::Fresh as i32,
                visibility: GitHubObjectVisibility::Visible as i32,
                is_truncated: false,
                last_synced_at: None,
                tombstoned_at: None,
            }],
            edges: Vec::<PipelineGraphEdge>::new(),
            quarantined: vec![],
            truncated: false,
        };
        let mut snapshot = DeliveryPipelineSnapshot {
            project_id: "project-1".into(),
            anchor_object_id: "object-1".into(),
            template: Some(template.clone()),
            ruleset: Some(delivery_pipeline_ruleset_pin().clone()),
            facts_revision: 7,
            facts_sources: vec![PipelineFactsSource {
                binding_id: "binding-1".into(),
                projection_revision: 7,
                freshness: GitHubFreshness::Fresh as i32,
                last_success_at: None,
                truncated: false,
            }],
            result_version: String::new(),
            result_sha256: Vec::new(),
            surface_state: "Issue CLOSED · PR MERGED · CI SUCCESS".into(),
            inferred_node_id: "close".into(),
            effective_node_id: "close".into(),
            effective_stage_id: "archive".into(),
            compliance: PipelineCompliance::Compliant as i32,
            stages,
            nodes,
            graph: Some(graph),
            blockers: vec![],
            warnings: vec![],
            next_conditions: vec![],
            evaluated_at: Some(evaluated_at()),
            blocked_transition_id: String::new(),
        };
        refresh_projection(&mut snapshot);
        finalize_delivery_pipeline_snapshot(snapshot, evaluated_at())
    }

    #[test]
    fn template_is_frozen_and_ordered() {
        let template = delivery_pipeline_template();
        assert_eq!(template.nodes.len(), 15);
        assert_eq!(
            template.nodes.first().unwrap().node_id,
            "requirements_intake"
        );
        assert_eq!(template.nodes.last().unwrap().node_id, "close");
        assert!(template.nodes.iter().enumerate().all(|(index, node)| {
            node.ordinal == index as u32 + 1
                && node.rules.iter().all(|rule| {
                    rule.node_id == node.node_id
                        && rule.source_authority() != PipelineSourceAuthority::Unspecified
                })
        }));
        let stage_order = template
            .nodes
            .iter()
            .map(|node| node.stage_id.as_str())
            .collect::<Vec<_>>();
        assert_eq!(
            stage_order,
            vec![
                "requirements_intake",
                "requirements_intake",
                "requirements_review",
                "development_plan",
                "development_plan",
                "development_plan",
                "issue_work",
                "issue_work",
                "pr_acceptance",
                "merge",
                "build",
                "build_acceptance",
                "delivery",
                "consistency_review",
                "archive",
            ]
        );
        let mut rule_codes = template
            .nodes
            .iter()
            .flat_map(|node| node.rules.iter().map(|rule| rule.rule_code.as_str()))
            .collect::<Vec<_>>();
        let original = rule_codes.len();
        rule_codes.sort_unstable();
        rule_codes.dedup();
        assert_eq!(rule_codes.len(), original);
    }

    #[test]
    fn ruleset_pin_is_stable() {
        let first = delivery_pipeline_ruleset_pin().content_sha256.clone();
        let second = delivery_pipeline_ruleset_pin().content_sha256.clone();
        assert_eq!(first, second);
        assert_eq!(first.len(), 32);
    }

    #[test]
    fn empty_snapshot_is_rejected() {
        assert_eq!(
            validate_delivery_pipeline_snapshot(&empty_snapshot()),
            Err(DeliveryPipelineContractError::Identity)
        );
    }

    #[test]
    fn facts_revision_and_anchor_must_be_usable() {
        let mut snapshot = valid_snapshot();
        snapshot.facts_revision = 0;
        snapshot = finalize_delivery_pipeline_snapshot(snapshot, evaluated_at());
        assert_eq!(
            validate_delivery_pipeline_snapshot(&snapshot),
            Err(DeliveryPipelineContractError::Identity)
        );

        let mut snapshot = valid_snapshot();
        snapshot
            .graph
            .as_mut()
            .unwrap()
            .quarantined
            .push(PipelineQuarantinedObject {
                object_id: snapshot.anchor_object_id.clone(),
                external_object_id: "1".into(),
                reason: "anchor is isolated".into(),
                reason_kind: PipelineGraphIsolationReason::MultipleAnchors as i32,
            });
        snapshot = finalize_delivery_pipeline_snapshot(snapshot, evaluated_at());
        assert_eq!(
            validate_delivery_pipeline_snapshot(&snapshot),
            Err(DeliveryPipelineContractError::Structure)
        );
    }

    #[test]
    fn valid_snapshot_is_accepted_and_digest_bound() {
        let snapshot = valid_snapshot();
        assert_eq!(validate_delivery_pipeline_snapshot(&snapshot), Ok(()));
        let later = finalize_delivery_pipeline_snapshot(
            snapshot.clone(),
            prost_types::Timestamp {
                seconds: EVALUATED_AT_SECONDS + 30,
                nanos: 0,
            },
        );
        assert_eq!(later.result_version, snapshot.result_version);
        assert_eq!(later.result_sha256, snapshot.result_sha256);
        assert_eq!(
            validate_delivery_pipeline_snapshot(&later),
            Err(DeliveryPipelineContractError::Waiver)
        );
        let mut different_time = snapshot.clone();
        different_time.evaluated_at = Some(prost_types::Timestamp {
            seconds: EVALUATED_AT_SECONDS + 60,
            nanos: 0,
        });
        assert_eq!(
            delivery_pipeline_result_sha256(&snapshot),
            delivery_pipeline_result_sha256(&different_time)
        );
        let json = serde_json::to_vec(&snapshot).expect("serialize pipeline snapshot");
        let decoded: DeliveryPipelineSnapshot =
            serde_json::from_slice(&json).expect("deserialize pipeline snapshot");
        assert_eq!(decoded, snapshot);
        let mut changed = snapshot.clone();
        changed.facts_revision += 1;
        assert_eq!(
            validate_delivery_pipeline_snapshot(&changed),
            Err(DeliveryPipelineContractError::Digest)
        );
    }

    #[test]
    fn unknown_or_stale_cannot_be_compliant() {
        let mut snapshot = valid_snapshot();
        snapshot.nodes[0].rules[0].result = PipelineRuleResult::Unknown as i32;
        set_effective_node(&mut snapshot, "requirements_intake");
        snapshot.nodes[0].state = PipelineNodeState::Blocked as i32;
        snapshot.stages[0].state = PipelineStageState::Blocked as i32;
        snapshot.compliance = PipelineCompliance::Compliant as i32;
        snapshot = finalize_delivery_pipeline_snapshot(snapshot, evaluated_at());
        assert_eq!(
            validate_delivery_pipeline_snapshot(&snapshot),
            Err(DeliveryPipelineContractError::Compliance)
        );
    }

    #[test]
    fn warning_does_not_block_but_must_be_projected() {
        let mut snapshot = valid_snapshot();
        let (node_id, rule_code) = snapshot
            .nodes
            .iter_mut()
            .find_map(|node| {
                node.rules
                    .iter_mut()
                    .find(|rule| {
                        rule.severity() == PipelineRuleSeverity::Warning
                            && rule.source_authority()
                                != PipelineSourceAuthority::ExternalCapabilityGap
                    })
                    .map(|rule| {
                        rule.result = PipelineRuleResult::Fail as i32;
                        (node.node_id.clone(), rule.rule_code.clone())
                    })
            })
            .expect("template contains warnings");
        snapshot.compliance = PipelineCompliance::Compliant as i32;
        refresh_projection(&mut snapshot);
        assert!(snapshot
            .warnings
            .iter()
            .any(|warning| { warning.node_id == node_id && warning.rule_code == rule_code }));
        snapshot = finalize_delivery_pipeline_snapshot(snapshot, evaluated_at());
        assert_eq!(validate_delivery_pipeline_snapshot(&snapshot), Ok(()));

        snapshot.warnings.clear();
        snapshot = finalize_delivery_pipeline_snapshot(snapshot, evaluated_at());
        assert_eq!(
            validate_delivery_pipeline_snapshot(&snapshot),
            Err(DeliveryPipelineContractError::Compliance)
        );
    }

    #[test]
    fn warning_unknown_and_stale_are_projected_without_blocking() {
        let mut snapshot = valid_snapshot();
        let mut warnings = snapshot
            .nodes
            .iter_mut()
            .flat_map(|node| &mut node.rules)
            .filter(|rule| {
                rule.severity() == PipelineRuleSeverity::Warning
                    && rule.source_authority() != PipelineSourceAuthority::ExternalCapabilityGap
            });
        warnings.next().expect("warning rule").result = PipelineRuleResult::Unknown as i32;
        warnings.next().expect("warning rule").result = PipelineRuleResult::Stale as i32;
        snapshot.compliance = PipelineCompliance::Compliant as i32;
        refresh_projection(&mut snapshot);
        assert_eq!(snapshot.warnings.len(), 4);
        snapshot = finalize_delivery_pipeline_snapshot(snapshot, evaluated_at());
        assert_eq!(validate_delivery_pipeline_snapshot(&snapshot), Ok(()));
    }

    #[test]
    fn external_capability_gap_cannot_be_pass() {
        let mut snapshot = valid_snapshot();
        let rule = snapshot
            .nodes
            .iter_mut()
            .flat_map(|node| &mut node.rules)
            .find(|rule| rule.source_authority() == PipelineSourceAuthority::ExternalCapabilityGap)
            .expect("template contains an external capability gap");
        rule.result = PipelineRuleResult::Pass as i32;
        refresh_projection(&mut snapshot);
        snapshot = finalize_delivery_pipeline_snapshot(snapshot, evaluated_at());
        assert_eq!(
            validate_delivery_pipeline_snapshot(&snapshot),
            Err(DeliveryPipelineContractError::Structure)
        );
    }

    #[test]
    fn pass_requires_evidence_identity() {
        let mut snapshot = valid_snapshot();
        first_pass_rule_mut(&mut snapshot, PipelineSourceAuthority::GithubFact)
            .evidence
            .clear();
        snapshot = finalize_delivery_pipeline_snapshot(snapshot, evaluated_at());
        assert_eq!(
            validate_delivery_pipeline_snapshot(&snapshot),
            Err(DeliveryPipelineContractError::Structure)
        );
    }

    #[test]
    fn pass_evidence_must_be_fresh_visible_and_traceable() {
        let base = valid_snapshot();
        let mut cases = Vec::new();

        let mut stale = base.clone();
        first_pass_rule_mut(&mut stale, PipelineSourceAuthority::GithubFact).evidence[0]
            .freshness = GitHubFreshness::Stale as i32;
        cases.push(stale);

        let mut inaccessible = base.clone();
        first_pass_rule_mut(&mut inaccessible, PipelineSourceAuthority::GithubFact).evidence[0]
            .visibility = GitHubObjectVisibility::Inaccessible as i32;
        cases.push(inaccessible);

        let mut unknown_kind = base.clone();
        first_pass_rule_mut(&mut unknown_kind, PipelineSourceAuthority::GithubFact).evidence[0]
            .kind = GitHubObjectKind::Unspecified as i32;
        cases.push(unknown_kind);

        let mut wrong_binding = base.clone();
        first_pass_rule_mut(&mut wrong_binding, PipelineSourceAuthority::GithubFact).evidence[0]
            .binding_id = "missing-binding".into();
        cases.push(wrong_binding);

        let mut missing_object = base.clone();
        first_pass_rule_mut(&mut missing_object, PipelineSourceAuthority::GithubFact).evidence[0]
            .object_id = "missing-object".into();
        cases.push(missing_object);

        let mut future = base.clone();
        first_pass_rule_mut(&mut future, PipelineSourceAuthority::GithubFact).evidence[0]
            .observed_at = Some(prost_types::Timestamp {
            seconds: EVALUATED_AT_SECONDS + 1,
            nanos: 0,
        });
        cases.push(future);

        let mut wrong_authority = base.clone();
        first_pass_rule_mut(&mut wrong_authority, PipelineSourceAuthority::GithubFact).evidence
            [0]
        .source_authority = PipelineSourceAuthority::KshiftFact as i32;
        cases.push(wrong_authority);

        let mut truncated_source = base.clone();
        truncated_source.facts_sources[0].truncated = true;
        cases.push(truncated_source);

        let mut stale_source = base.clone();
        stale_source.facts_sources[0].freshness = GitHubFreshness::Stale as i32;
        cases.push(stale_source);

        let mut unauthorized_source = base.clone();
        unauthorized_source.facts_sources[0].freshness = GitHubFreshness::Unauthorized as i32;
        cases.push(unauthorized_source);

        let mut kshift_truncated_source = base.clone();
        assert_eq!(
            first_pass_rule_mut(
                &mut kshift_truncated_source,
                PipelineSourceAuthority::KshiftFact
            )
            .evidence[0]
                .source_authority(),
            PipelineSourceAuthority::KshiftFact
        );
        kshift_truncated_source.facts_sources[0].truncated = true;
        cases.push(kshift_truncated_source);

        let mut stale_object = base.clone();
        stale_object.graph.as_mut().unwrap().objects[0].freshness = GitHubFreshness::Stale as i32;
        cases.push(stale_object);

        let mut inaccessible_object = base.clone();
        inaccessible_object.graph.as_mut().unwrap().objects[0].visibility =
            GitHubObjectVisibility::Inaccessible as i32;
        cases.push(inaccessible_object);

        let mut truncated_object = base.clone();
        truncated_object.graph.as_mut().unwrap().objects[0].is_truncated = true;
        cases.push(truncated_object);

        let mut quarantined_object = base.clone();
        quarantined_object
            .graph
            .as_mut()
            .unwrap()
            .quarantined
            .push(PipelineQuarantinedObject {
                object_id: "object-1".into(),
                external_object_id: "1".into(),
                reason: "conflicting graph component".into(),
                reason_kind: PipelineGraphIsolationReason::MultipleAnchors as i32,
            });
        cases.push(quarantined_object);

        for mut snapshot in cases {
            refresh_projection(&mut snapshot);
            snapshot = finalize_delivery_pipeline_snapshot(snapshot, evaluated_at());
            assert_eq!(
                validate_delivery_pipeline_snapshot(&snapshot),
                Err(DeliveryPipelineContractError::Structure)
            );
        }
    }

    #[test]
    fn effective_node_cannot_lag_without_a_blocking_gap() {
        let mut snapshot = valid_snapshot();
        set_effective_node(&mut snapshot, "requirements_intake");
        snapshot.inferred_node_id = "close".into();
        snapshot = finalize_delivery_pipeline_snapshot(snapshot, evaluated_at());
        assert_eq!(
            validate_delivery_pipeline_snapshot(&snapshot),
            Err(DeliveryPipelineContractError::Reference)
        );
    }

    #[test]
    fn lagging_effective_node_identifies_the_blocked_transition() {
        let mut snapshot = valid_snapshot();
        snapshot.nodes[0].rules[0].result = PipelineRuleResult::Unknown as i32;
        set_effective_node(&mut snapshot, "requirements_intake");
        snapshot.nodes[0].state = PipelineNodeState::Blocked as i32;
        snapshot.stages[0].state = PipelineStageState::Blocked as i32;
        snapshot.inferred_node_id = "close".into();
        snapshot.blocked_transition_id = "T-requirements_intake-TO-auto_group".to_owned();
        snapshot.compliance = PipelineCompliance::Unknown as i32;
        refresh_projection(&mut snapshot);
        snapshot = finalize_delivery_pipeline_snapshot(snapshot, evaluated_at());
        assert_eq!(validate_delivery_pipeline_snapshot(&snapshot), Ok(()));

        snapshot.blocked_transition_id = "not-a-transition".into();
        snapshot = finalize_delivery_pipeline_snapshot(snapshot, evaluated_at());
        assert_eq!(
            validate_delivery_pipeline_snapshot(&snapshot),
            Err(DeliveryPipelineContractError::Reference)
        );
    }

    #[test]
    fn truncated_graph_cannot_keep_cross_entity_pass() {
        let mut snapshot = valid_snapshot();
        set_effective_node(&mut snapshot, "issue_ticket");
        for rule in snapshot
            .nodes
            .iter_mut()
            .flat_map(|node| &mut node.rules)
            .filter(|rule| rule.kind() == PipelineRuleKind::Graph)
        {
            rule.result = PipelineRuleResult::Unknown as i32;
        }
        snapshot.nodes[6].state = PipelineNodeState::Blocked as i32;
        snapshot.stages[3].state = PipelineStageState::Blocked as i32;
        snapshot.inferred_node_id = "close".into();
        snapshot.blocked_transition_id = "T-issue_ticket-TO-fix_review".into();
        snapshot.compliance = PipelineCompliance::Unknown as i32;
        snapshot.graph.as_mut().unwrap().truncated = true;
        refresh_projection(&mut snapshot);
        snapshot = finalize_delivery_pipeline_snapshot(snapshot, evaluated_at());
        assert_eq!(
            validate_delivery_pipeline_snapshot(&snapshot),
            Err(DeliveryPipelineContractError::Compliance)
        );
    }

    #[test]
    fn valid_waiver_is_scoped_and_invalid_waiver_fails_closed() {
        let mut snapshot = valid_snapshot();
        let rule = snapshot
            .nodes
            .iter_mut()
            .flat_map(|node| &mut node.rules)
            .find(|rule| rule.severity() == PipelineRuleSeverity::Blocker)
            .expect("template contains blockers");
        rule.result = PipelineRuleResult::Fail as i32;
        rule.waiver = Some(PipelineWaiver {
            reason: "time-bounded product exception".into(),
            approver: "owner-1".into(),
            issued_at: Some(prost_types::Timestamp {
                seconds: EVALUATED_AT_SECONDS - 1,
                nanos: 0,
            }),
            expires_at: Some(prost_types::Timestamp {
                seconds: EVALUATED_AT_SECONDS + 1,
                nanos: 0,
            }),
            ruleset_version: "1".into(),
        });
        snapshot.compliance = PipelineCompliance::Compliant as i32;
        snapshot = finalize_delivery_pipeline_snapshot(snapshot, evaluated_at());
        assert_eq!(validate_delivery_pipeline_snapshot(&snapshot), Ok(()));

        snapshot.nodes[0].rules[0]
            .waiver
            .as_mut()
            .unwrap()
            .approver
            .clear();
        snapshot = finalize_delivery_pipeline_snapshot(snapshot, evaluated_at());
        assert_eq!(
            validate_delivery_pipeline_snapshot(&snapshot),
            Err(DeliveryPipelineContractError::Waiver)
        );
    }

    #[test]
    fn waiver_must_be_active_at_evaluation_time() {
        let mut snapshot = valid_snapshot();
        let rule = snapshot
            .nodes
            .iter_mut()
            .flat_map(|node| &mut node.rules)
            .find(|rule| rule.severity() == PipelineRuleSeverity::Blocker)
            .expect("template contains blockers");
        rule.result = PipelineRuleResult::Fail as i32;
        rule.waiver = Some(PipelineWaiver {
            reason: "time-bounded product exception".into(),
            approver: "owner-1".into(),
            issued_at: Some(prost_types::Timestamp {
                seconds: EVALUATED_AT_SECONDS - 10,
                nanos: 0,
            }),
            expires_at: Some(prost_types::Timestamp {
                seconds: EVALUATED_AT_SECONDS,
                nanos: 0,
            }),
            ruleset_version: "1".into(),
        });
        snapshot.compliance = PipelineCompliance::Compliant as i32;
        snapshot = finalize_delivery_pipeline_snapshot(snapshot, evaluated_at());
        assert_eq!(
            validate_delivery_pipeline_snapshot(&snapshot),
            Err(DeliveryPipelineContractError::Waiver)
        );

        snapshot.nodes[0].rules[0]
            .waiver
            .as_mut()
            .unwrap()
            .issued_at = Some(prost_types::Timestamp {
            seconds: EVALUATED_AT_SECONDS + 1,
            nanos: 0,
        });
        snapshot.nodes[0].rules[0]
            .waiver
            .as_mut()
            .unwrap()
            .expires_at = Some(prost_types::Timestamp {
            seconds: EVALUATED_AT_SECONDS + 2,
            nanos: 0,
        });
        snapshot = finalize_delivery_pipeline_snapshot(snapshot, evaluated_at());
        assert_eq!(
            validate_delivery_pipeline_snapshot(&snapshot),
            Err(DeliveryPipelineContractError::Waiver)
        );
    }

    #[test]
    fn stage_and_transition_contract_is_frozen() {
        let template = delivery_pipeline_template();
        assert_eq!(template.stages.len(), 11);
        assert_eq!(
            template
                .transitions
                .iter()
                .filter(|transition| transition.kind() == PipelineTransitionKind::Forward)
                .count(),
            13
        );
        assert_eq!(
            template
                .transitions
                .iter()
                .filter(|transition| transition.kind() == PipelineTransitionKind::Rollback)
                .count(),
            10
        );
        assert_eq!(
            template
                .transitions
                .iter()
                .filter(|transition| transition.kind() == PipelineTransitionKind::Close)
                .count(),
            1
        );
        let node_ids = template
            .nodes
            .iter()
            .map(|node| node.node_id.as_str())
            .collect::<std::collections::BTreeSet<_>>();
        let rule_codes = template
            .nodes
            .iter()
            .flat_map(|node| node.rules.iter().map(|rule| rule.rule_code.as_str()))
            .collect::<std::collections::BTreeSet<_>>();
        assert!(template.stages.iter().all(|stage| {
            !stage.node_ids.is_empty()
                && stage
                    .node_ids
                    .iter()
                    .all(|node| node_ids.contains(node.as_str()))
                && stage
                    .entry_rule_codes
                    .iter()
                    .chain(&stage.exit_rule_codes)
                    .chain(&stage.invariant_rule_codes)
                    .all(|rule| rule_codes.contains(rule.as_str()))
        }));
        assert!(template.transitions.iter().all(|transition| {
            node_ids.contains(transition.from_node_id.as_str())
                && node_ids.contains(transition.to_node_id.as_str())
                && transition.kind() != PipelineTransitionKind::Unspecified
                && transition
                    .required_rule_codes
                    .iter()
                    .all(|rule| rule_codes.contains(rule.as_str()))
        }));
    }

    #[test]
    fn future_rules_cannot_contaminate_the_current_verdict() {
        let mut snapshot = valid_snapshot();
        set_effective_node(&mut snapshot, "requirements_intake");
        snapshot.nodes[1].rules[0].result = PipelineRuleResult::Fail as i32;
        snapshot = finalize_delivery_pipeline_snapshot(snapshot, evaluated_at());
        assert_eq!(
            validate_delivery_pipeline_snapshot(&snapshot),
            Err(DeliveryPipelineContractError::Structure)
        );
    }
}
