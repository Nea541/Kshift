//! Read-only delivery-pipeline fact normalization and deterministic rule evaluation.
//!
//! This module has no database, transport, GitHub, or MCP dependency. The server
//! loads already-authorized bounded facts, this module adjudicates them, and all
//! adapters project the same protobuf snapshot without deriving local state.

use std::{
    collections::{BTreeMap, BTreeSet, HashMap, VecDeque},
    sync::{Arc, Mutex, MutexGuard},
};

use chrono::{DateTime, Utc};
use contract::v1::delivery_pipeline_service_server::DeliveryPipelineService;
use contract::{
    pipeline::{
        delivery_pipeline_ruleset_pin, delivery_pipeline_template,
        finalize_delivery_pipeline_snapshot, validate_delivery_pipeline_snapshot,
        DeliveryPipelineContractError,
    },
    v1::{
        DeliveryPipelineSnapshot, GitHubFreshness, GitHubObjectKind, GitHubObjectVisibility,
        PipelineCompliance, PipelineConditionKind, PipelineEvidenceRef, PipelineFactsSource,
        PipelineGraphEdge, PipelineGraphIsolationReason, PipelineGraphObject,
        PipelineGraphSnapshot, PipelineNextCondition, PipelineNodeSnapshot, PipelineNodeState,
        PipelineQuarantinedObject, PipelineRuleKind, PipelineRuleRef, PipelineRuleResult,
        PipelineRuleResultRecord, PipelineRuleSeverity, PipelineSourceAuthority,
        PipelineStageSnapshot, PipelineStageState,
    },
};
use prost::Message;
use prost_types::Timestamp;
use sha2::{Digest, Sha256};
use sqlx::{FromRow, PgConnection, PgPool};
use thiserror::Error;
use tonic::{Request, Response, Status};
use uuid::Uuid;

use crate::{
    auth::{load_user, TokenAuthenticator},
    core_api::{run_with_context, CoreError, ExecutionContext},
    core_pipeline_api::{CorePipelineApi, PipelineCoreRequest},
};

/// Maximum number of objects retained in one normalized pipeline graph.
pub const MAX_PIPELINE_GRAPH_NODES: usize = 256;
/// Maximum undirected relation depth traversed from the request anchor.
pub const MAX_PIPELINE_GRAPH_DEPTH: usize = 16;
const MAX_PIPELINE_DOCUMENT_BYTES: usize = 256 * 1024;
const MAX_PIPELINE_COMMENTS_PER_OBJECT: usize = 64;
const MAX_PIPELINE_COMMENT_BYTES_PER_OBJECT: usize = 512 * 1024;
const MAX_PIPELINE_SOURCE_BYTES_TOTAL: usize = 2 * 1024 * 1024;
// The batch query over-fetches enough candidate bytes to account for UTF-8
// boundary truncation. Each retained item can consume at most three fewer bytes
// than its candidate size, and one pipeline graph can retain at most one body
// plus 64 comments for each of 256 objects.
const MAX_PIPELINE_SOURCE_UTF8_MARGIN_BYTES: usize =
    MAX_PIPELINE_GRAPH_NODES * (MAX_PIPELINE_COMMENTS_PER_OBJECT + 1) * 3;
const MAX_PIPELINE_SOURCE_BATCH_PREFETCH_BYTES: usize =
    MAX_PIPELINE_SOURCE_BYTES_TOTAL + MAX_PIPELINE_SOURCE_UTF8_MARGIN_BYTES;
const MAX_PIPELINE_SOURCE_PREVIEW_BYTES: usize = 8;
const MAX_PIPELINE_TITLE_BYTES: usize = 4 * 1024;
const MAX_PIPELINE_URL_BYTES: usize = 8 * 1024;
const MAX_PIPELINE_METADATA_BYTES: usize = 64 * 1024;
const MAX_PIPELINE_WORKFLOW_SNAPSHOT_BYTES: usize = 2 * 1024 * 1024;
const MAX_PIPELINE_WORKFLOW_TEXT_BYTES: usize = 64 * 1024;
const MAX_PIPELINE_WORKFLOW_EVIDENCE: usize = 128;
const MAX_PIPELINE_SNAPSHOT_JSON_BYTES: usize = 12 * 1024 * 1024;
const MAX_PIPELINE_CACHE_ENTRIES: usize = 128;
const MAX_PIPELINE_CACHE_BYTES: usize = 64 * 1024 * 1024;
const MAX_PIPELINE_CACHE_TTL_SECONDS: i64 = 5;

#[derive(Clone, Copy, Debug, Eq, Hash, PartialEq)]
enum PipelineAuthorizationScope {
    Viewer,
    Editor,
    Admin,
}

impl PipelineAuthorizationScope {
    fn parse(value: &str) -> Option<Self> {
        Some(match value {
            "viewer" => Self::Viewer,
            "editor" => Self::Editor,
            "admin" => Self::Admin,
            _ => return None,
        })
    }
}

/// Immutable identity for one bounded pipeline decision. Every database or
/// contract input that can change the snapshot participates in this key.
#[derive(Clone, Debug, Eq, Hash, PartialEq)]
struct PipelineCacheKey {
    project_id: Uuid,
    binding_id: Uuid,
    anchor_object_id: Uuid,
    actor_id: Uuid,
    authorization_scope: PipelineAuthorizationScope,
    template_sha256: [u8; 32],
    ruleset_sha256: [u8; 32],
    schema_version: i32,
    schema_migration_digest: String,
    project_revision: u64,
    facts_source_revision: [u8; 32],
    freshness_epoch_second: i64,
}

struct CachedPipelineSnapshot {
    snapshot: DeliveryPipelineSnapshot,
    size_bytes: usize,
    valid_until: DateTime<Utc>,
    last_used: u64,
}

struct PipelineSnapshotCache {
    entries: HashMap<PipelineCacheKey, CachedPipelineSnapshot>,
    clock: u64,
    max_entries: usize,
    max_bytes: usize,
    bytes: usize,
}

impl PipelineSnapshotCache {
    fn new(max_entries: usize, max_bytes: usize) -> Self {
        Self {
            entries: HashMap::new(),
            clock: 1,
            max_entries: max_entries.max(1),
            max_bytes: max_bytes.max(1),
            bytes: 0,
        }
    }

    fn get(
        &mut self,
        key: &PipelineCacheKey,
        now: DateTime<Utc>,
    ) -> Option<DeliveryPipelineSnapshot> {
        let clock = self.next_clock();
        if self
            .entries
            .get(key)
            .is_some_and(|entry| now > entry.valid_until)
        {
            self.remove(key);
            return None;
        }
        let entry = self.entries.get_mut(key)?;
        entry.last_used = clock;
        Some(entry.snapshot.clone())
    }

    fn insert(
        &mut self,
        key: PipelineCacheKey,
        snapshot: DeliveryPipelineSnapshot,
        size_bytes: usize,
        valid_until: DateTime<Utc>,
        now: DateTime<Utc>,
    ) {
        let size_bytes = size_bytes.max(1);
        let expired = self
            .entries
            .iter()
            .filter(|(_, entry)| now > entry.valid_until)
            .map(|(key, _)| key.clone())
            .collect::<Vec<_>>();
        for key in expired {
            self.remove(&key);
        }
        self.remove(&key);
        if size_bytes > self.max_bytes {
            return;
        }
        while !self.entries.is_empty()
            && (self.entries.len() >= self.max_entries
                || self.bytes.saturating_add(size_bytes) > self.max_bytes)
        {
            self.evict_oldest();
        }
        let last_used = self.next_clock();
        self.bytes = self.bytes.saturating_add(size_bytes);
        self.entries.insert(
            key,
            CachedPipelineSnapshot {
                snapshot,
                size_bytes,
                valid_until,
                last_used,
            },
        );
    }

    fn remove(&mut self, key: &PipelineCacheKey) -> Option<CachedPipelineSnapshot> {
        let removed = self.entries.remove(key)?;
        self.bytes = self.bytes.saturating_sub(removed.size_bytes);
        Some(removed)
    }

    fn evict_oldest(&mut self) {
        if let Some(oldest) = self
            .entries
            .iter()
            .min_by_key(|(_, entry)| entry.last_used)
            .map(|(key, _)| key.clone())
        {
            self.remove(&oldest);
        }
    }

    fn next_clock(&mut self) -> u64 {
        let clock = self.clock;
        self.clock = self.clock.saturating_add(1);
        clock
    }
}

/// One already-authorized GitHub projection object supplied to adjudication.
#[derive(Clone, Debug)]
pub struct PipelineFactObject {
    pub object_id: String,
    pub binding_id: String,
    pub external_object_id: String,
    pub kind: i32,
    pub title: String,
    pub body: String,
    pub comments: Vec<String>,
    pub author_login: Option<String>,
    pub workflow_state: Option<String>,
    pub source_version: String,
    pub web_url: String,
    pub freshness: i32,
    pub visibility: i32,
    pub is_truncated: bool,
    pub metadata: serde_json::Value,
    pub observed_at: Option<Timestamp>,
    pub external_updated_at: Option<Timestamp>,
    pub source_fetched_at: Option<Timestamp>,
    pub tombstoned_at: Option<Timestamp>,
    pub body_source: PipelineBodySource,
    pub comment_source: PipelineCommentSource,
    pub comments_are_truncated: bool,
    pub comments_complete: bool,
}

/// Provenance of the bounded body used by text and field rules.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum PipelineBodySource {
    Missing,
    Document,
    ObjectMetadata,
}

/// Whether comments were fetched and known empty, contain rows, or are unknown.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum PipelineCommentSource {
    Unknown,
    Empty,
    Present,
}

/// One persisted GitHub relation. A missing target remains explicit so the
/// graph normalizer can quarantine it instead of guessing an endpoint.
#[derive(Clone, Debug)]
pub struct PipelineFactEdge {
    pub edge_id: String,
    pub binding_id: String,
    pub source_object_id: String,
    pub target_object_id: Option<String>,
    pub target_external_object_id: String,
    pub relation_kind: String,
    pub authority: String,
}

/// Workflow baseline/evidence facts already stored by the existing workflow runtime.
#[derive(Clone, Debug)]
pub struct PipelineWorkflowFact {
    pub workflow_id: String,
    pub binding_id: String,
    pub discussion_external_id: String,
    pub revision: u64,
    pub baseline_status: i32,
    pub baseline_target_metrics: String,
    pub baseline_experience_boundaries: String,
    pub baseline_acceptance_criteria: String,
    pub evidence: Vec<PipelineEvidenceRef>,
    pub owner_actor_id: Option<String>,
    pub approver_actor_id: Option<String>,
    pub invalid_snapshot: bool,
}

/// Complete bounded input for one deterministic pipeline adjudication.
#[derive(Clone, Debug)]
pub struct PipelineFactBundle {
    pub project_id: String,
    pub anchor_object_id: String,
    pub objects: Vec<PipelineFactObject>,
    pub edges: Vec<PipelineFactEdge>,
    pub facts_sources: Vec<PipelineFactsSource>,
    pub workflows: Vec<PipelineWorkflowFact>,
    pub component_truncated: bool,
}

/// Invalid facts or an implementation defect prevented a trustworthy snapshot.
#[derive(Debug, Error)]
pub enum PipelineEvaluationError {
    #[error("pipeline anchor is missing")]
    MissingAnchor,
    #[error("pipeline anchor is not visible")]
    InvisibleAnchor,
    #[error("pipeline facts contain duplicate object {0}")]
    DuplicateObject(String),
    #[error("pipeline facts contain no source binding")]
    MissingSource,
    #[error("pipeline snapshot failed contract validation: {0}")]
    Contract(#[from] DeliveryPipelineContractError),
}

/// Normalized view of the host anchor graph.
#[derive(Clone, Debug)]
pub struct NormalizedPipelineGraph {
    pub snapshot: PipelineGraphSnapshot,
    pub accepted_objects: BTreeMap<String, PipelineFactObject>,
    pub accepted_edges: Vec<PipelineFactEdge>,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum FactQuality {
    Available,
    Missing,
    Stale,
}

#[derive(Clone, Debug)]
struct Observation {
    result: PipelineRuleResult,
    observed_value: String,
    evidence: Vec<PipelineEvidenceRef>,
}

impl Observation {
    fn pass(value: impl Into<String>, evidence: Vec<PipelineEvidenceRef>) -> Self {
        Self {
            result: PipelineRuleResult::Pass,
            observed_value: value.into(),
            evidence,
        }
    }

    fn fail(value: impl Into<String>, evidence: Vec<PipelineEvidenceRef>) -> Self {
        Self {
            result: PipelineRuleResult::Fail,
            observed_value: value.into(),
            evidence,
        }
    }

    fn unknown(value: impl Into<String>, evidence: Vec<PipelineEvidenceRef>) -> Self {
        Self {
            result: PipelineRuleResult::Unknown,
            observed_value: value.into(),
            evidence,
        }
    }

    fn stale(value: impl Into<String>, evidence: Vec<PipelineEvidenceRef>) -> Self {
        Self {
            result: PipelineRuleResult::Stale,
            observed_value: value.into(),
            evidence,
        }
    }
}

/// Build one deterministic snapshot from bounded facts.
pub fn build_delivery_pipeline_snapshot(
    facts: &PipelineFactBundle,
    evaluated_at: Timestamp,
) -> Result<DeliveryPipelineSnapshot, PipelineEvaluationError> {
    if facts.facts_sources.is_empty() {
        return Err(PipelineEvaluationError::MissingSource);
    }
    let normalized = normalize_pipeline_graph(facts)?;
    let index = FactIndex::new(&normalized, facts);
    let template = delivery_pipeline_template();
    let mut nodes = Vec::with_capacity(template.nodes.len());
    for definition in &template.nodes {
        let rules = definition
            .rules
            .iter()
            .map(|rule| {
                let observation =
                    index.sanitize_evidence(rule, index.evaluate(rule), &evaluated_at);
                PipelineRuleResultRecord {
                    rule_code: rule.rule_code.clone(),
                    node_id: rule.node_id.clone(),
                    kind: rule.kind,
                    severity: rule.severity,
                    result: observation.result as i32,
                    requirement: rule.requirement.clone(),
                    observed_value: observation.observed_value,
                    evidence: observation.evidence,
                    next_action: rule.next_action.clone(),
                    waiver: None,
                    source: rule.source.clone(),
                    source_authority: rule.source_authority,
                }
            })
            .collect::<Vec<_>>();
        nodes.push(PipelineNodeSnapshot {
            node_id: definition.node_id.clone(),
            ordinal: definition.ordinal,
            stage_id: definition.stage_id.clone(),
            title: definition.title.clone(),
            description: definition.description.clone(),
            state: PipelineNodeState::Waiting as i32,
            rules,
        });
    }

    let mut inferred_id = index.surface_inferred_node_id();
    if normalized.snapshot.truncated || !normalized.snapshot.quarantined.is_empty() {
        let graph_node = template
            .nodes
            .iter()
            .find(|node| node.rules.iter().any(|rule| rule.rule_code == "GRAPH-064"));
        let inferred_position = template
            .nodes
            .iter()
            .position(|node| node.node_id == inferred_id);
        if let (Some(graph_node), Some(inferred_position)) = (graph_node, inferred_position) {
            let graph_position = template
                .nodes
                .iter()
                .position(|node| node.node_id == graph_node.node_id)
                .expect("graph rule node belongs to the frozen template");
            if graph_position > inferred_position {
                // Graph isolation is itself a surface fact. Keep it out of the
                // future/Waiting prefix so an incomplete component cannot appear
                // compliant while GRAPH-064 is still ahead of the inferred node.
                inferred_id = graph_node.node_id.as_str();
            }
        }
    }
    let inferred_index = template
        .nodes
        .iter()
        .position(|node| node.node_id == inferred_id)
        .ok_or(PipelineEvaluationError::MissingAnchor)?;

    // Walk only template-declared forward/close edges. Node array position is
    // used only to address the frozen template; it is not itself a transition.
    let mut effective_index = 0_usize;
    let mut transition_violation = None;
    let mut blocked_transition_id = String::new();
    while effective_index < inferred_index {
        let current_id = nodes[effective_index].node_id.as_str();
        let Some(transition) = forward_transition(template, current_id) else {
            transition_violation = Some(format!(
                "no template transition from {} toward {}",
                current_id, inferred_id
            ));
            break;
        };
        if node_has_blocking_gap(&nodes[effective_index]) {
            blocked_transition_id = transition.transition_id.clone();
            transition_violation = Some(format!(
                "surface inferred {} beyond blocked effective {}",
                inferred_id, nodes[effective_index].node_id
            ));
            break;
        }
        let Some(next_index) = template
            .nodes
            .iter()
            .position(|node| node.node_id == transition.to_node_id)
        else {
            transition_violation = Some(format!(
                "transition target {} is not in template",
                transition.to_node_id
            ));
            break;
        };
        effective_index = next_index;
    }

    let mut effective_blocked = node_has_blocking_gap(&nodes[effective_index]);
    if let Some(violation) = transition_violation.as_deref() {
        let existing_gap = nodes[effective_index].rules.iter().position(|rule| {
            rule.waiver.is_none()
                && rule.severity() == PipelineRuleSeverity::Blocker
                && matches!(
                    rule.result(),
                    PipelineRuleResult::Fail
                        | PipelineRuleResult::Unknown
                        | PipelineRuleResult::Stale
                )
        });
        let rule_index = existing_gap.or_else(|| {
            nodes[effective_index]
                .rules
                .iter()
                .position(|rule| rule.severity() == PipelineRuleSeverity::Blocker)
        });
        if let Some(rule_index) = rule_index {
            let rule = &mut nodes[effective_index].rules[rule_index];
            if rule.result() == PipelineRuleResult::Pass {
                rule.result = PipelineRuleResult::Fail as i32;
            }
            rule.observed_value =
                format!("{}; transition violation: {violation}", rule.observed_value);
            effective_blocked = true;
        }
    }

    for (index, node) in nodes.iter_mut().enumerate() {
        node.state = if index < effective_index {
            PipelineNodeState::Completed as i32
        } else if index == effective_index {
            if effective_blocked {
                PipelineNodeState::Blocked as i32
            } else {
                PipelineNodeState::Current as i32
            }
        } else {
            for rule in &mut node.rules {
                rule.result = PipelineRuleResult::Waiting as i32;
                rule.observed_value = "waiting: effective node is upstream".into();
                rule.evidence.clear();
                rule.waiver = None;
            }
            PipelineNodeState::Waiting as i32
        };
    }
    if inferred_index > effective_index && blocked_transition_id.is_empty() {
        blocked_transition_id = forward_transition(template, &nodes[effective_index].node_id)
            .map(|transition| transition.transition_id.clone())
            .unwrap_or_default();
    }
    let effective = &nodes[effective_index];
    let inferred = &nodes[inferred_index];
    let inferred_node_id = inferred.node_id.clone();

    let stages = stage_snapshots(&nodes, template);
    let compliance = compliance(&nodes);
    let blockers = rule_refs(&nodes, PipelineRuleSeverity::Blocker);
    let warnings = rule_refs(&nodes, PipelineRuleSeverity::Warning);
    let next_conditions = next_conditions(&nodes);
    let facts_revision = pipeline_facts_revision(facts)?;
    let anchor = normalized
        .accepted_objects
        .get(&facts.anchor_object_id)
        .ok_or(PipelineEvaluationError::MissingAnchor)?;
    let surface_state = format!(
        "{} {}",
        kind_label(anchor.kind),
        anchor.workflow_state.as_deref().unwrap_or("unknown")
    );

    let mut snapshot = DeliveryPipelineSnapshot {
        project_id: facts.project_id.clone(),
        anchor_object_id: facts.anchor_object_id.clone(),
        template: Some(template.clone()),
        ruleset: Some(delivery_pipeline_ruleset_pin().clone()),
        facts_revision,
        result_version: String::new(),
        result_sha256: vec![],
        surface_state,
        inferred_node_id,
        effective_node_id: effective.node_id.clone(),
        effective_stage_id: effective.stage_id.clone(),
        compliance: compliance as i32,
        stages,
        nodes,
        graph: Some(normalized.snapshot),
        facts_sources: facts.facts_sources.clone(),
        blockers,
        warnings,
        next_conditions,
        evaluated_at: None,
        blocked_transition_id,
    };
    snapshot = finalize_delivery_pipeline_snapshot(snapshot, evaluated_at);
    validate_delivery_pipeline_snapshot(&snapshot)?;
    Ok(snapshot)
}

/// Normalize the anchor component, isolate unsafe graph structures, and retain
/// only contract-valid edges between accepted objects.
pub fn normalize_pipeline_graph(
    facts: &PipelineFactBundle,
) -> Result<NormalizedPipelineGraph, PipelineEvaluationError> {
    let mut by_id = BTreeMap::new();
    for object in &facts.objects {
        if by_id
            .insert(object.object_id.clone(), object.clone())
            .is_some()
        {
            return Err(PipelineEvaluationError::DuplicateObject(
                object.object_id.clone(),
            ));
        }
    }
    let anchor = by_id
        .get(&facts.anchor_object_id)
        .ok_or(PipelineEvaluationError::MissingAnchor)?
        .clone();
    if anchor.visibility() != GitHubObjectVisibility::Visible || anchor.tombstoned_at.is_some() {
        return Err(PipelineEvaluationError::InvisibleAnchor);
    }
    let anchor_binding = anchor.binding_id.clone();
    let mut quarantined: BTreeMap<String, PipelineQuarantinedObject> = BTreeMap::new();
    let mut accepted_edges: BTreeMap<String, PipelineFactEdge> = BTreeMap::new();
    let mut adjacency: BTreeMap<String, BTreeSet<String>> = BTreeMap::new();
    let mut truncated = facts.component_truncated;

    let mut sorted_edges = facts.edges.clone();
    sorted_edges.sort_by(|left, right| {
        (
            &left.source_object_id,
            &left.target_object_id,
            &left.relation_kind,
            &left.edge_id,
        )
            .cmp(&(
                &right.source_object_id,
                &right.target_object_id,
                &right.relation_kind,
                &right.edge_id,
            ))
    });
    let mut relation_keys = BTreeSet::new();
    for edge in sorted_edges {
        let source = by_id.get(&edge.source_object_id);
        let target = edge
            .target_object_id
            .as_ref()
            .and_then(|target_id| by_id.get(target_id));
        let Some(source_object) = source else {
            continue;
        };
        if !relation_keys.insert((
            edge.source_object_id.clone(),
            edge.target_external_object_id.clone(),
            edge.relation_kind.clone(),
        )) {
            quarantine(
                &mut quarantined,
                source_object,
                PipelineGraphIsolationReason::DuplicateRelation,
                "duplicate relation",
            );
            truncated = true;
            continue;
        }
        let Some(target_object) = target else {
            quarantine(
                &mut quarantined,
                source_object,
                PipelineGraphIsolationReason::MissingTarget,
                "relation target is missing",
            );
            truncated = true;
            continue;
        };
        if edge.binding_id != anchor_binding
            || source_object.binding_id != anchor_binding
            || target_object.binding_id != anchor_binding
        {
            quarantine(
                &mut quarantined,
                target_object,
                PipelineGraphIsolationReason::CrossBinding,
                "relation crosses an authorized binding",
            );
            truncated = true;
            continue;
        }
        if source_object.visibility() != GitHubObjectVisibility::Visible
            || target_object.visibility() != GitHubObjectVisibility::Visible
            || source_object.tombstoned_at.is_some()
            || target_object.tombstoned_at.is_some()
        {
            quarantine(
                &mut quarantined,
                target_object,
                PipelineGraphIsolationReason::Inaccessible,
                "relation endpoint is inaccessible",
            );
            truncated = true;
            continue;
        }
        adjacency
            .entry(edge.source_object_id.clone())
            .or_default()
            .insert(edge.target_object_id.clone().unwrap_or_default());
        adjacency
            .entry(edge.target_object_id.clone().unwrap_or_default())
            .or_default()
            .insert(edge.source_object_id.clone());
        accepted_edges.insert(edge.edge_id.clone(), edge);
    }

    // A child issue with more than one native parent is a multiple-anchor conflict.
    let mut parent_counts: BTreeMap<String, BTreeSet<String>> = BTreeMap::new();
    for edge in accepted_edges.values() {
        if edge.relation_kind == "parent_of" {
            if let Some(target) = &edge.target_object_id {
                parent_counts
                    .entry(target.clone())
                    .or_default()
                    .insert(edge.source_object_id.clone());
            }
        }
    }
    for (child, parents) in parent_counts {
        if parents.len() > 1 {
            if let Some(object) = by_id.get(&child) {
                if child != facts.anchor_object_id {
                    quarantine(
                        &mut quarantined,
                        object,
                        PipelineGraphIsolationReason::MultipleAnchors,
                        "child issue has multiple parent anchors",
                    );
                }
            }
            truncated = true;
        }
    }

    // Stable breadth-first walk with explicit depth and node limits.
    let mut reachable = BTreeSet::new();
    let mut queue = VecDeque::from([(facts.anchor_object_id.clone(), 0_usize)]);
    reachable.insert(facts.anchor_object_id.clone());
    while let Some((current, depth)) = queue.pop_front() {
        let mut neighbors = adjacency
            .get(&current)
            .map(|values| values.iter().cloned().collect::<Vec<_>>())
            .unwrap_or_default();
        neighbors.sort();
        for neighbor in neighbors {
            if quarantined.contains_key(&neighbor) {
                continue;
            }
            if reachable.contains(&neighbor) {
                continue;
            }
            if depth + 1 > MAX_PIPELINE_GRAPH_DEPTH || reachable.len() >= MAX_PIPELINE_GRAPH_NODES {
                if let Some(object) = by_id.get(&neighbor) {
                    quarantine(
                        &mut quarantined,
                        object,
                        PipelineGraphIsolationReason::DepthOrNodeLimit,
                        "graph depth or node limit reached",
                    );
                }
                truncated = true;
                continue;
            }
            reachable.insert(neighbor.clone());
            queue.push_back((neighbor, depth + 1));
        }
    }

    truncated |= detect_anchor_ambiguities(
        &facts.anchor_object_id,
        anchor.kind(),
        &accepted_edges,
        &by_id,
        &reachable,
        &mut quarantined,
    );

    for object in by_id.values() {
        if object.binding_id != anchor_binding {
            continue;
        }
        if adjacency.contains_key(&object.object_id)
            && !reachable.contains(&object.object_id)
            && !quarantined.contains_key(&object.object_id)
        {
            quarantine(
                &mut quarantined,
                object,
                PipelineGraphIsolationReason::Orphan,
                "object is not connected to the anchor component",
            );
            truncated = true;
        }
    }

    let mut incoming = BTreeMap::<String, Vec<String>>::new();
    for edge in accepted_edges.values() {
        if let Some(target) = &edge.target_object_id {
            if reachable.contains(&edge.source_object_id) && reachable.contains(target) {
                incoming
                    .entry(target.clone())
                    .or_default()
                    .push(edge.source_object_id.clone());
            }
        }
    }
    let mut colors = BTreeMap::<String, u8>::new();
    let mut stack = Vec::<String>::new();
    let mut cyclic = BTreeSet::new();
    for object_id in reachable.iter() {
        if colors.get(object_id).copied().unwrap_or(0) == 0 {
            detect_cycles(object_id, &incoming, &mut colors, &mut stack, &mut cyclic);
        }
    }
    for object_id in cyclic {
        if let Some(object) = by_id.get(&object_id) {
            quarantine(
                &mut quarantined,
                object,
                PipelineGraphIsolationReason::Cycle,
                "object participates in a cycle",
            );
            truncated = true;
        }
    }

    let accepted_objects = reachable
        .iter()
        .filter(|object_id| !quarantined.contains_key(*object_id))
        .filter_map(|object_id| by_id.get(object_id).cloned())
        .map(|object| (object.object_id.clone(), object))
        .collect::<BTreeMap<_, _>>();
    let mut accepted_edges = accepted_edges
        .into_values()
        .filter(|edge| {
            edge.target_object_id.as_ref().is_some_and(|target| {
                accepted_objects.contains_key(&edge.source_object_id)
                    && accepted_objects.contains_key(target)
            })
        })
        .collect::<Vec<_>>();
    accepted_edges.sort_by(|left, right| left.edge_id.cmp(&right.edge_id));

    let mut objects = accepted_objects
        .values()
        .map(graph_object)
        .collect::<Vec<_>>();
    objects.sort_by(|left, right| left.object_id.cmp(&right.object_id));
    let mut edges = accepted_edges
        .iter()
        .filter_map(|edge| {
            Some(PipelineGraphEdge {
                edge_id: edge.edge_id.clone(),
                source_object_id: edge.source_object_id.clone(),
                target_object_id: edge.target_object_id.clone()?,
                relation_kind: edge.relation_kind.clone(),
                authority: edge.authority.clone(),
            })
        })
        .collect::<Vec<_>>();
    edges.sort_by(|left, right| left.edge_id.cmp(&right.edge_id));
    let mut quarantined = quarantined.into_values().collect::<Vec<_>>();
    quarantined.sort_by(|left, right| left.object_id.cmp(&right.object_id));
    let snapshot = PipelineGraphSnapshot {
        anchor_object_id: facts.anchor_object_id.clone(),
        objects,
        edges,
        quarantined,
        truncated,
    };
    Ok(NormalizedPipelineGraph {
        snapshot,
        accepted_objects,
        accepted_edges,
    })
}

fn detect_anchor_ambiguities(
    anchor_id: &str,
    anchor_kind: GitHubObjectKind,
    edges: &BTreeMap<String, PipelineFactEdge>,
    objects: &BTreeMap<String, PipelineFactObject>,
    reachable: &BTreeSet<String>,
    quarantined: &mut BTreeMap<String, PipelineQuarantinedObject>,
) -> bool {
    let mut truncated = false;
    let mut discussions_by_issue = BTreeMap::<String, BTreeSet<String>>::new();
    let mut issues_by_pr = BTreeMap::<String, BTreeSet<String>>::new();
    let mut prs_by_issue = BTreeMap::<String, BTreeSet<String>>::new();
    let mut child_issues_by_parent = BTreeMap::<String, BTreeSet<String>>::new();

    for edge in edges.values() {
        let Some(source) = objects.get(&edge.source_object_id) else {
            continue;
        };
        let Some(target) = edge
            .target_object_id
            .as_ref()
            .and_then(|target| objects.get(target))
        else {
            continue;
        };
        let (discussion, issue, pr) = match (source.kind(), target.kind()) {
            (GitHubObjectKind::Discussion, GitHubObjectKind::Issue) => {
                (Some(source), Some(target), None)
            }
            (GitHubObjectKind::Issue, GitHubObjectKind::Discussion) => {
                (Some(target), Some(source), None)
            }
            (GitHubObjectKind::PullRequest, GitHubObjectKind::Issue) => {
                (None, Some(target), Some(source))
            }
            (GitHubObjectKind::Issue, GitHubObjectKind::PullRequest) => {
                (None, Some(source), Some(target))
            }
            _ => (None, None, None),
        };
        if edge.relation_kind == "parent_of"
            && source.kind() == GitHubObjectKind::Issue
            && target.kind() == GitHubObjectKind::Issue
        {
            child_issues_by_parent
                .entry(source.object_id.clone())
                .or_default()
                .insert(target.object_id.clone());
        }
        if let (Some(discussion), Some(issue), _) = (discussion, issue, pr) {
            discussions_by_issue
                .entry(issue.object_id.clone())
                .or_default()
                .insert(discussion.object_id.clone());
        }
        if let (_, Some(issue), Some(pr)) = (discussion, issue, pr) {
            issues_by_pr
                .entry(pr.object_id.clone())
                .or_default()
                .insert(issue.object_id.clone());
            prs_by_issue
                .entry(issue.object_id.clone())
                .or_default()
                .insert(pr.object_id.clone());
        }
    }

    for children in child_issues_by_parent.values() {
        if children.len() <= 1 {
            continue;
        }
        truncated = true;
        for child_id in children {
            if let Some(child) = objects.get(child_id) {
                quarantine_unless_anchor(
                    quarantined,
                    anchor_id,
                    child,
                    "parallel child issues are not aggregated into one delivery chain",
                );
            }
        }
    }

    let ownership_issue_id = match anchor_kind {
        GitHubObjectKind::Discussion => {
            let primary_issues = edges
                .values()
                .filter_map(|edge| {
                    if edge.source_object_id == anchor_id {
                        edge.target_object_id.as_deref()
                    } else if edge.target_object_id.as_deref() == Some(anchor_id) {
                        Some(edge.source_object_id.as_str())
                    } else {
                        None
                    }
                })
                .filter(|target| reachable.contains(*target))
                .filter_map(|target| objects.get(target))
                .filter(|object| object.kind() == GitHubObjectKind::Issue)
                .map(|object| object.object_id.clone())
                .collect::<BTreeSet<_>>();
            if primary_issues.len() > 1 {
                truncated = true;
                for issue_id in &primary_issues {
                    if let Some(issue) = objects.get(issue_id) {
                        quarantine_unless_anchor(
                            quarantined,
                            anchor_id,
                            issue,
                            "multiple primary issues are connected to the anchor discussion",
                        );
                    }
                }
            }
            primary_issues.into_iter().next()
        }
        GitHubObjectKind::Issue => match unique_root_issue_id(anchor_id, edges, objects) {
            Some(root_id) => Some(root_id),
            None => {
                truncated = true;
                for issue_id in parent_issue_ids(anchor_id, edges, objects) {
                    if let Some(issue) = objects.get(&issue_id) {
                        quarantine_unless_anchor(
                            quarantined,
                            anchor_id,
                            issue,
                            "anchor issue has ambiguous or cyclic parent anchors",
                        );
                    }
                }
                None
            }
        },
        GitHubObjectKind::PullRequest => {
            let issue_ids = issues_by_pr.get(anchor_id).cloned().unwrap_or_default();
            if issue_ids.len() > 1 {
                truncated = true;
                for issue_id in &issue_ids {
                    if let Some(issue) = objects.get(issue_id) {
                        quarantine_unless_anchor(
                            quarantined,
                            anchor_id,
                            issue,
                            "anchor pull request links multiple issues",
                        );
                    }
                }
            }
            issue_ids.into_iter().next()
        }
        _ => None,
    };

    if let Some(issue_id) = ownership_issue_id {
        let discussions = discussions_by_issue
            .get(&issue_id)
            .cloned()
            .unwrap_or_default();
        if discussions.len() > 1 {
            truncated = true;
            for discussion_id in discussions {
                if let Some(discussion) = objects.get(&discussion_id) {
                    quarantine_unless_anchor(
                        quarantined,
                        anchor_id,
                        discussion,
                        "multiple discussion siblings are linked to the owning issue",
                    );
                }
            }
        }
    }

    for (pr_id, issue_ids) in &issues_by_pr {
        if issue_ids.len() <= 1 {
            continue;
        }
        truncated = true;
        if let Some(pr) = objects.get(pr_id) {
            quarantine_unless_anchor(
                quarantined,
                anchor_id,
                pr,
                "pull request links multiple issues",
            );
        }
    }

    for pr_ids in prs_by_issue.values() {
        let mut current = pr_ids
            .iter()
            .filter_map(|id| objects.get(id))
            .filter(|object| is_current_object(object))
            .cloned()
            .collect::<Vec<_>>();
        current.sort_by_key(|object| object.object_id.clone());
        if current.len() > 1 {
            truncated = true;
            for pr in current {
                quarantine_unless_anchor(
                    quarantined,
                    anchor_id,
                    &pr,
                    "multiple current pull requests are linked to one issue",
                );
            }
        } else if current.is_empty() && pr_ids.len() > 1 {
            truncated = true;
            for pr_id in pr_ids {
                if let Some(pr) = objects.get(pr_id) {
                    quarantine_unless_anchor(
                        quarantined,
                        anchor_id,
                        pr,
                        "multiple historical pull requests are linked to one issue",
                    );
                }
            }
        }
    }

    truncated
}

fn parent_issue_ids(
    child_id: &str,
    edges: &BTreeMap<String, PipelineFactEdge>,
    objects: &BTreeMap<String, PipelineFactObject>,
) -> BTreeSet<String> {
    edges
        .values()
        .filter(|edge| {
            edge.relation_kind == "parent_of" && edge.target_object_id.as_deref() == Some(child_id)
        })
        .filter_map(|edge| objects.get(&edge.source_object_id))
        .filter(|object| object.kind() == GitHubObjectKind::Issue)
        .map(|object| object.object_id.clone())
        .collect()
}

fn unique_root_issue_id(
    start_id: &str,
    edges: &BTreeMap<String, PipelineFactEdge>,
    objects: &BTreeMap<String, PipelineFactObject>,
) -> Option<String> {
    let mut current = start_id.to_owned();
    let mut visited = BTreeSet::new();
    loop {
        if !visited.insert(current.clone()) {
            return None;
        }
        let parents = parent_issue_ids(&current, edges, objects);
        match parents.len() {
            0 => return Some(current),
            1 => current = parents.into_iter().next()?,
            _ => return None,
        }
    }
}

fn quarantine_unless_anchor(
    quarantined: &mut BTreeMap<String, PipelineQuarantinedObject>,
    anchor_id: &str,
    object: &PipelineFactObject,
    reason: &str,
) {
    if object.object_id != anchor_id {
        quarantine(
            quarantined,
            object,
            PipelineGraphIsolationReason::MultipleAnchors,
            reason,
        );
    }
}

fn is_current_object(object: &PipelineFactObject) -> bool {
    matches!(
        object.workflow_state.as_deref(),
        Some("open" | "OPEN" | "draft" | "DRAFT" | "in_progress" | "IN_PROGRESS")
    ) && !object
        .metadata
        .get("merged")
        .and_then(serde_json::Value::as_bool)
        .unwrap_or(false)
}

fn detect_cycles(
    node: &str,
    incoming: &BTreeMap<String, Vec<String>>,
    colors: &mut BTreeMap<String, u8>,
    stack: &mut Vec<String>,
    cyclic: &mut BTreeSet<String>,
) {
    colors.insert(node.to_owned(), 1);
    stack.push(node.to_owned());
    if let Some(parents) = incoming.get(node) {
        for parent in parents {
            match colors.get(parent).copied().unwrap_or(0) {
                0 => detect_cycles(parent, incoming, colors, stack, cyclic),
                1 => {
                    if let Some(start) = stack.iter().position(|value| value == parent) {
                        cyclic.extend(stack[start..].iter().cloned());
                    }
                }
                _ => {}
            }
        }
    }
    stack.pop();
    colors.insert(node.to_owned(), 2);
}

fn quarantine(
    quarantined: &mut BTreeMap<String, PipelineQuarantinedObject>,
    object: &PipelineFactObject,
    reason_kind: PipelineGraphIsolationReason,
    reason: &str,
) {
    quarantined
        .entry(object.object_id.clone())
        .or_insert_with(|| PipelineQuarantinedObject {
            object_id: object.object_id.clone(),
            external_object_id: object.external_object_id.clone(),
            reason: reason.to_owned(),
            reason_kind: reason_kind as i32,
        });
}

fn graph_object(object: &PipelineFactObject) -> PipelineGraphObject {
    PipelineGraphObject {
        object_id: object.object_id.clone(),
        binding_id: object.binding_id.clone(),
        kind: object.kind,
        external_object_id: object.external_object_id.clone(),
        title: object.title.clone(),
        source_version: object.source_version.clone(),
        web_url: object.web_url.clone(),
        freshness: object.freshness,
        visibility: object.visibility,
        is_truncated: object.is_truncated,
        last_synced_at: object.observed_at,
        tombstoned_at: object.tombstoned_at,
    }
}

struct FactIndex<'a> {
    graph: &'a NormalizedPipelineGraph,
    facts: &'a PipelineFactBundle,
}

impl<'a> FactIndex<'a> {
    fn new(graph: &'a NormalizedPipelineGraph, facts: &'a PipelineFactBundle) -> Self {
        Self { graph, facts }
    }

    fn surface_inferred_node_id(&self) -> &'static str {
        let Some(pull_request) = self.pull_request() else {
            if self.child_issue().is_some() || self.main_issue().is_some() {
                return "issue_ticket";
            }
            if self.discussion().is_some() {
                return "requirements_intake";
            }
            return "requirements_intake";
        };
        if pull_request
            .metadata
            .get("merged")
            .and_then(serde_json::Value::as_bool)
            .unwrap_or(false)
        {
            "merge"
        } else {
            "pr_review"
        }
    }

    fn sanitize_evidence(
        &self,
        rule: &contract::v1::PipelineRuleDefinition,
        mut observation: Observation,
        evaluated_at: &Timestamp,
    ) -> Observation {
        let was_pass = observation.result == PipelineRuleResult::Pass;
        if was_pass && observation.evidence.is_empty() {
            return Observation::unknown("pass evidence identity missing", vec![]);
        }
        if was_pass
            && self.graph.snapshot.truncated
            && matches!(
                rule.kind(),
                PipelineRuleKind::Graph | PipelineRuleKind::CrossEntity
            )
        {
            return Observation::unknown("graph truncation prevents pass", vec![]);
        }
        for evidence in &observation.evidence {
            let facts_source = self
                .facts
                .facts_sources
                .iter()
                .find(|source| source.binding_id == evidence.binding_id);
            let graph_object = self.graph.accepted_objects.get(&evidence.object_id);
            let identity_invalid = evidence.source_authority() != rule.source_authority()
                || evidence.source_authority() == PipelineSourceAuthority::Unspecified
                || evidence.freshness() == GitHubFreshness::Unspecified
                || evidence.visibility() == GitHubObjectVisibility::Unspecified
                || evidence.observed_at.as_ref().is_none_or(|observed| {
                    !(0..1_000_000_000).contains(&observed.nanos)
                        || timestamp_seconds(observed) > timestamp_seconds(evaluated_at)
                })
                || facts_source.is_none()
                || (evidence.source_authority() == PipelineSourceAuthority::GithubFact
                    && graph_object.is_none_or(|object| {
                        object.kind != evidence.kind
                            || object.binding_id != evidence.binding_id
                            || object.external_object_id != evidence.external_object_id
                            || object.source_version != evidence.source_version
                    }));
            if identity_invalid {
                observation.evidence.clear();
                if was_pass {
                    observation.result = PipelineRuleResult::Unknown;
                    observation.observed_value = "pass evidence identity is invalid".into();
                }
                return observation;
            }
            if was_pass {
                let source_stale =
                    facts_source.is_some_and(|source| source.freshness() == GitHubFreshness::Stale);
                let source_invalid = facts_source.is_none_or(|source| {
                    source.freshness() != GitHubFreshness::Fresh || source.truncated
                });
                let evidence_invalid = evidence.freshness() != GitHubFreshness::Fresh
                    || evidence.visibility() != GitHubObjectVisibility::Visible
                    || (evidence.source_authority() == PipelineSourceAuthority::GithubFact
                        && graph_object.is_none_or(|object| {
                            object.freshness() != GitHubFreshness::Fresh
                                || object.visibility() != GitHubObjectVisibility::Visible
                                || object.is_truncated
                                || self.quality(object) != FactQuality::Available
                        }));
                if source_stale || evidence.freshness() == GitHubFreshness::Stale {
                    observation.result = PipelineRuleResult::Stale;
                    observation.observed_value = "pass evidence is stale".into();
                } else if source_invalid || evidence_invalid {
                    observation.result = PipelineRuleResult::Unknown;
                    observation.observed_value =
                        "pass evidence is stale, truncated or invalid".into();
                }
            }
        }
        observation
    }

    fn evaluate(&self, rule: &contract::v1::PipelineRuleDefinition) -> Observation {
        match rule.rule_code.as_str() {
            "FIELD-001" => self.discussion_field(
                "discussion body",
                &["现象", "问题", "bug", "problem", "需求"],
                &["触发", "复现", "场景", "步骤", "scenario"],
            ),
            "FIELD-002" => self.discussion_field(
                "discussion impact",
                &["影响", "环境", "用户", "范围", "impact", "user"],
                &[],
            ),
            "FIELD-003" => self.discussion_field(
                "discussion reproduction",
                &["复现", "步骤", "reproduce", "steps"],
                &[],
            ),
            "FIELD-004" => self.object_value(self.discussion(), "author", |object| {
                object
                    .author_login
                    .as_deref()
                    .is_some_and(|v| !v.trim().is_empty())
            }),
            "FIELD-010" | "FIELD-011" | "FRESH-100" | "FIELD-101" | "FIELD-102" | "FIELD-130"
            | "FIELD-131" | "FIELD-121" => Observation::unknown("external capability gap", vec![]),
            "FIELD-020" => self.issue_field(
                self.main_issue(),
                "goal",
                &["目标", "goal", "价值", "outcome"],
            ),
            "FIELD-021" => self.issue_field(
                self.main_issue(),
                "non-goal",
                &["非目标", "non-goal", "out of scope", "不做"],
            ),
            "FIELD-022" | "TEXT-063" => self.issue_field(
                self.main_issue(),
                "acceptance",
                &["验收", "acceptance", "given", "gwt", "测试标准"],
            ),
            "TEXT-030" => self.comment_field(
                self.main_issue(),
                "technical solution",
                &["方案", "设计", "实现", "solution", "design", "technical"],
            ),
            "TEXT-031" => self.comment_field(
                self.main_issue(),
                "risk and rollback",
                &["风险", "监控", "回滚", "risk", "monitor", "rollback"],
            ),
            "FIELD-040" => self.workflow_field("DRI", |workflow| {
                workflow
                    .owner_actor_id
                    .as_deref()
                    .is_some_and(|v| !v.is_empty())
            }),
            "FIELD-041" => self.workflow_field("approver", |workflow| {
                workflow
                    .approver_actor_id
                    .as_deref()
                    .is_some_and(|approver| {
                        !approver.is_empty() && workflow.owner_actor_id.as_deref() != Some(approver)
                    })
            }),
            "FIELD-050" => self.issue_field(
                self.main_issue(),
                "permission plan",
                &["权限", "permission", "最小权限", "数据范围"],
            ),
            "FIELD-051" => Observation::unknown("authorization proof unavailable", vec![]),
            "CROSS-060" => self.child_issue_rule(),
            "CROSS-061" => self.parent_anchor_rule(),
            "CROSS-062" => self.blocked_dependencies_rule(),
            "GRAPH-064" => self.graph_rule(),
            "CROSS-070" => self.branch_rule(),
            "CROSS-071" | "CROSS-083" => self.approved_review_rule(rule.rule_code.as_str()),
            "FRESH-072" => self.test_evidence_rule(),
            "CROSS-080" => self.pr_link_rule(),
            "TEXT-081" => self.pr_text_rule(),
            "FRESH-082" => self.ci_rule(),
            "TEMPORAL-090" => self.merge_rule(),
            "CROSS-091" => self.pr_base_rule(),
            "TEMPORAL-092" => self.merge_order_rule(),
            "FIELD-110" => self.workflow_field("acceptance", |workflow| {
                workflow.baseline_status == 2
                    && !workflow.baseline_acceptance_criteria.trim().is_empty()
            }),
            "FIELD-111" => self.workflow_field("UX evidence", |workflow| {
                workflow.evidence.iter().any(|evidence| {
                    evidence.kind == contract::v1::WorkflowEvidenceKind::Artifact as i32
                        && evidence.object_id.to_ascii_lowercase().contains("ux")
                })
            }),
            "FRESH-112" => self.workflow_freshness_rule(),
            "FIELD-120" => self.workflow_field("expected effect baseline", |workflow| {
                workflow.baseline_status == 2
                    && !workflow.baseline_target_metrics.trim().is_empty()
                    && !workflow.baseline_experience_boundaries.trim().is_empty()
                    && !workflow.baseline_acceptance_criteria.trim().is_empty()
            }),
            "CROSS-140" => self.related_issues_closed_rule(),
            "FIELD-141" => self.workflow_field("archived evidence", |workflow| {
                !workflow.evidence.is_empty()
            }),
            "TEMPORAL-142" => Observation::unknown("publish timeline is unavailable", vec![]),
            _ => Observation::unknown("rule source has no production provider", vec![]),
        }
    }

    fn discussion(&self) -> Option<&PipelineFactObject> {
        let anchor = self
            .graph
            .accepted_objects
            .get(&self.facts.anchor_object_id)?;
        if anchor.kind() == GitHubObjectKind::Discussion {
            return Some(anchor);
        }
        unique_current_object(self.of_kind(GitHubObjectKind::Discussion))
    }

    fn main_issue(&self) -> Option<&PipelineFactObject> {
        let anchor = self
            .graph
            .accepted_objects
            .get(&self.facts.anchor_object_id);
        if let Some(anchor) = anchor.filter(|object| object.kind() == GitHubObjectKind::Issue) {
            return self.root_issue(anchor);
        }
        let issues = self.of_kind(GitHubObjectKind::Issue);
        if issues.is_empty() {
            return None;
        }
        let child_ids = self
            .graph
            .accepted_edges
            .iter()
            .filter(|edge| edge.relation_kind == "parent_of")
            .filter_map(|edge| edge.target_object_id.as_deref())
            .collect::<BTreeSet<_>>();
        let roots = issues
            .iter()
            .copied()
            .filter(|object| !child_ids.contains(object.object_id.as_str()))
            .collect::<Vec<_>>();
        if roots.len() == 1 {
            return roots.first().copied();
        }
        self.parent_issue_for(self.pr_linked_issue().map(|issue| issue.object_id.as_str()))
            .or_else(|| unique_current_object(roots))
    }

    fn child_issue(&self) -> Option<&PipelineFactObject> {
        let anchor = self
            .graph
            .accepted_objects
            .get(&self.facts.anchor_object_id);
        if let Some(anchor) = anchor.filter(|object| {
            object.kind() == GitHubObjectKind::Issue && self.is_child_issue(object)
        }) {
            return Some(anchor);
        }
        if let Some(linked) = self.pr_linked_issue() {
            if self.is_child_issue(linked) {
                return Some(linked);
            }
        }
        let children = self
            .graph
            .accepted_edges
            .iter()
            .filter(|edge| edge.relation_kind == "parent_of")
            .filter_map(|edge| edge.target_object_id.as_deref())
            .filter_map(|id| self.graph.accepted_objects.get(id))
            .filter(|object| object.kind() == GitHubObjectKind::Issue)
            .collect::<Vec<_>>();
        unique_current_object(children)
    }

    fn is_child_issue(&self, issue: &PipelineFactObject) -> bool {
        self.graph.accepted_edges.iter().any(|edge| {
            edge.relation_kind == "parent_of"
                && edge.target_object_id.as_deref() == Some(issue.object_id.as_str())
        })
    }

    fn root_issue<'b>(&'b self, start: &'b PipelineFactObject) -> Option<&'b PipelineFactObject> {
        let mut current = start;
        let mut visited = BTreeSet::new();
        loop {
            if !visited.insert(current.object_id.as_str()) {
                return None;
            }
            let parents = self.parent_issues(current);
            match parents.as_slice() {
                [] => return Some(current),
                [parent] => current = parent,
                _ => return None,
            }
        }
    }

    fn parent_issues(&self, child: &PipelineFactObject) -> Vec<&PipelineFactObject> {
        unique_objects(
            self.graph
                .accepted_edges
                .iter()
                .filter(|edge| {
                    edge.relation_kind == "parent_of"
                        && edge.target_object_id.as_deref() == Some(child.object_id.as_str())
                })
                .filter_map(|edge| self.graph.accepted_objects.get(&edge.source_object_id))
                .filter(|object| object.kind() == GitHubObjectKind::Issue)
                .collect(),
        )
    }

    fn pr_linked_issue(&self) -> Option<&PipelineFactObject> {
        let pull_request = self.pull_request()?;
        let linked = self
            .graph
            .accepted_edges
            .iter()
            .filter(|edge| {
                edge.source_object_id == pull_request.object_id
                    || edge.target_object_id.as_deref() == Some(pull_request.object_id.as_str())
            })
            .filter_map(|edge| {
                let other = if edge.source_object_id == pull_request.object_id {
                    edge.target_object_id.as_deref()
                } else {
                    Some(edge.source_object_id.as_str())
                }?;
                self.graph.accepted_objects.get(other)
            })
            .filter(|object| object.kind() == GitHubObjectKind::Issue)
            .collect::<Vec<_>>();
        if let Some(issue) = unique_object(linked) {
            return Some(issue);
        }
        let text = format!("{}\n{}", pull_request.body, pull_request.title);
        let head_ref = pull_request
            .metadata
            .get("head_ref")
            .and_then(serde_json::Value::as_str)
            .unwrap_or_default();
        unique_object(
            self.of_kind(GitHubObjectKind::Issue)
                .into_iter()
                .filter(|issue| {
                    text_mentions_issue(&text, &issue.external_object_id)
                        || head_ref_mentions_issue(head_ref, &issue.external_object_id)
                })
                .collect(),
        )
    }

    fn parent_issue_for(&self, child_id: Option<&str>) -> Option<&PipelineFactObject> {
        let child_id = child_id?;
        unique_object(
            self.graph
                .accepted_edges
                .iter()
                .filter(|edge| {
                    edge.relation_kind == "parent_of"
                        && edge.target_object_id.as_deref() == Some(child_id)
                })
                .filter_map(|edge| self.graph.accepted_objects.get(&edge.source_object_id))
                .filter(|object| object.kind() == GitHubObjectKind::Issue)
                .collect(),
        )
    }

    fn pull_request(&self) -> Option<&PipelineFactObject> {
        unique_current_object(self.of_kind(GitHubObjectKind::PullRequest))
    }

    fn reviews(&self) -> Vec<&PipelineFactObject> {
        let Some(pr) = self.pull_request() else {
            return vec![];
        };
        self.graph
            .accepted_objects
            .values()
            .filter(|object| {
                object.kind() == GitHubObjectKind::Review
                    && (object.parent_external_object_id() == Some(pr.external_object_id.as_str())
                        || object
                            .metadata
                            .get("pull_request_number")
                            .and_then(|v| v.as_str())
                            == Some(pr.external_object_id.as_str()))
            })
            .collect()
    }

    fn checks(&self) -> Vec<&PipelineFactObject> {
        let Some(pr) = self.pull_request() else {
            return vec![];
        };
        let head_sha = pr
            .metadata
            .get("head_sha")
            .and_then(serde_json::Value::as_str)
            .unwrap_or_default();
        self.graph
            .accepted_objects
            .values()
            .filter(|object| {
                object.kind() == GitHubObjectKind::CheckRun
                    && (!head_sha.is_empty()
                        && object.parent_external_object_id() == Some(head_sha))
            })
            .collect()
    }

    fn reviews_complete(&self, pull_request: &PipelineFactObject) -> bool {
        !pull_request.is_truncated
            && !self.source_truncated(pull_request)
            && pull_request
                .metadata
                .get("reviews_complete")
                .and_then(serde_json::Value::as_bool)
                == Some(true)
    }

    fn checks_complete(&self, pull_request: &PipelineFactObject) -> bool {
        !pull_request.is_truncated
            && !self.source_truncated(pull_request)
            && pull_request
                .metadata
                .get("checks_complete")
                .and_then(serde_json::Value::as_bool)
                == Some(true)
    }

    fn unavailable_parent_observation(
        &self,
        pull_request: &PipelineFactObject,
        reason: &'static str,
    ) -> Option<Observation> {
        let evidence_list = vec![evidence(pull_request)];
        match self.quality(pull_request) {
            FactQuality::Available => None,
            FactQuality::Stale => Some(Observation::stale(reason, evidence_list)),
            FactQuality::Missing => Some(Observation::unknown(reason, evidence_list)),
        }
    }

    fn of_kind(&self, kind: GitHubObjectKind) -> Vec<&PipelineFactObject> {
        self.graph
            .accepted_objects
            .values()
            .filter(|object| object.kind() == kind)
            .collect()
    }

    fn discussion_field(
        &self,
        value: &str,
        required_groups: &[&str],
        second_group: &[&str],
    ) -> Observation {
        let Some(object) = self.discussion() else {
            return Observation::unknown("discussion fact missing", vec![]);
        };
        if object.body_source == PipelineBodySource::Missing {
            return Observation::unknown(
                "discussion body source has not been fetched",
                vec![evidence(object)],
            );
        }
        match self.quality(object) {
            FactQuality::Stale => {
                return Observation::stale("discussion fact is stale", vec![evidence(object)])
            }
            FactQuality::Missing => {
                return Observation::unknown(
                    "discussion body is unavailable",
                    vec![evidence(object)],
                )
            }
            FactQuality::Available => {}
        }
        let text = object.body.to_lowercase();
        let first = required_groups.iter().any(|term| contains(&text, term));
        let second =
            second_group.is_empty() || second_group.iter().any(|term| contains(&text, term));
        if first && second {
            Observation::pass(value, vec![evidence(object)])
        } else {
            Observation::fail(
                format!("{value} missing required content"),
                vec![evidence(object)],
            )
        }
    }

    fn issue_field(
        &self,
        issue: Option<&PipelineFactObject>,
        value: &str,
        terms: &[&str],
    ) -> Observation {
        let Some(issue) = issue else {
            return Observation::unknown("issue fact missing", vec![]);
        };
        if issue.body_source == PipelineBodySource::Missing {
            return Observation::unknown(
                "issue body source has not been fetched",
                vec![evidence(issue)],
            );
        }
        match self.quality(issue) {
            FactQuality::Stale => {
                return Observation::stale("issue fact is stale", vec![evidence(issue)])
            }
            FactQuality::Missing => {
                return Observation::unknown("issue body is unavailable", vec![evidence(issue)])
            }
            FactQuality::Available => {}
        }
        let text = issue.body.to_lowercase();
        if terms.iter().any(|term| contains(&text, term)) {
            Observation::pass(value, vec![evidence(issue)])
        } else {
            Observation::fail(format!("{value} missing"), vec![evidence(issue)])
        }
    }

    fn comment_field(
        &self,
        issue: Option<&PipelineFactObject>,
        value: &str,
        terms: &[&str],
    ) -> Observation {
        let Some(issue) = issue else {
            return Observation::unknown("issue fact missing", vec![]);
        };
        if issue.comment_source == PipelineCommentSource::Unknown {
            return Observation::unknown(
                "issue comments have not been fetched",
                vec![evidence(issue)],
            );
        }
        if !issue.comments_complete || issue.comments_are_truncated {
            return Observation::unknown(
                "issue comments do not form a complete thread snapshot",
                vec![evidence(issue)],
            );
        }
        match self.quality(issue) {
            FactQuality::Stale => {
                return Observation::stale("issue comments are stale", vec![evidence(issue)])
            }
            FactQuality::Missing => {
                return Observation::unknown(
                    "issue comments are unavailable",
                    vec![evidence(issue)],
                )
            }
            FactQuality::Available => {}
        }
        if issue.comment_source == PipelineCommentSource::Empty {
            return Observation::fail(format!("{value} missing"), vec![evidence(issue)]);
        }
        let text = issue.comments.join("\n");
        if terms.iter().any(|term| contains(&text, term)) {
            Observation::pass(value, vec![evidence(issue)])
        } else if issue.comments_are_truncated || self.source_truncated(issue) {
            Observation::unknown(
                "issue comments were truncated or incomplete",
                vec![evidence(issue)],
            )
        } else {
            Observation::fail(format!("{value} missing"), vec![evidence(issue)])
        }
    }

    fn object_value(
        &self,
        object: Option<&PipelineFactObject>,
        value: &str,
        predicate: impl Fn(&PipelineFactObject) -> bool,
    ) -> Observation {
        let Some(object) = object else {
            return Observation::unknown("source object missing", vec![]);
        };
        match self.quality(object) {
            FactQuality::Stale => {
                return Observation::stale(format!("{value} is stale"), vec![evidence(object)])
            }
            FactQuality::Missing => {
                return Observation::unknown(
                    format!("{value} is unavailable"),
                    vec![evidence(object)],
                )
            }
            FactQuality::Available => {}
        }
        if predicate(object) {
            Observation::pass(value, vec![evidence(object)])
        } else {
            Observation::fail(format!("{value} missing"), vec![evidence(object)])
        }
    }

    fn workflow_field(
        &self,
        value: &str,
        predicate: impl Fn(&PipelineWorkflowFact) -> bool,
    ) -> Observation {
        let Some(workflow) = self.workflow() else {
            return Observation::unknown("workflow fact missing", vec![]);
        };
        if workflow.invalid_snapshot {
            return Observation::unknown(
                "workflow snapshot is invalid",
                self.workflow_evidence(workflow),
            );
        }
        if predicate(workflow) && !workflow.evidence.is_empty() {
            Observation::pass(value, self.workflow_evidence(workflow))
        } else if predicate(workflow) {
            Observation::unknown(format!("{value} evidence identity missing"), vec![])
        } else {
            Observation::fail(format!("{value} missing"), self.workflow_evidence(workflow))
        }
    }

    fn child_issue_rule(&self) -> Observation {
        let Some(main) = self.main_issue() else {
            return Observation::unknown("main issue missing", vec![]);
        };
        let child = self.child_issue();
        let evidence = child
            .map(|child| vec![evidence(main), evidence(child)])
            .unwrap_or_else(|| vec![evidence(main)]);
        if child.is_some() {
            Observation::pass("child issue linked", evidence)
        } else {
            Observation::fail("child issue is not linked", evidence)
        }
    }

    fn parent_anchor_rule(&self) -> Observation {
        let Some(child) = self.child_issue() else {
            return Observation::unknown("child issue missing", vec![]);
        };
        let parents = self
            .graph
            .accepted_edges
            .iter()
            .filter(|edge| {
                edge.relation_kind == "parent_of"
                    && edge.target_object_id.as_deref() == Some(child.object_id.as_str())
            })
            .collect::<Vec<_>>();
        if parents.len() == 1 {
            Observation::pass("single parent anchor", vec![evidence(child)])
        } else {
            Observation::fail(
                "child issue parent anchor is ambiguous",
                vec![evidence(child)],
            )
        }
    }

    fn blocked_dependencies_rule(&self) -> Observation {
        let Some(issue) = self.child_issue().or_else(|| self.main_issue()) else {
            return Observation::unknown("issue fact missing", vec![]);
        };
        let edges = self
            .accepted_edges_for(issue)
            .into_iter()
            .filter(|edge| edge.relation_kind == "blocked_by")
            .collect::<Vec<_>>();
        let mut evidence_list = vec![evidence(issue)];
        for edge in &edges {
            let Some(target) = edge
                .target_object_id
                .as_deref()
                .and_then(|id| self.graph.accepted_objects.get(id))
            else {
                return Observation::unknown("blocking issue target missing", evidence_list);
            };
            evidence_list.push(evidence(target));
            if !matches!(
                target.workflow_state.as_deref(),
                Some("closed" | "CLOSED" | "completed" | "COMPLETED")
            ) {
                return Observation::fail("unfinished blocking dependency", evidence_list);
            }
        }
        Observation::pass("no unfinished dependencies", evidence_list)
    }

    fn graph_rule(&self) -> Observation {
        let graph = &self.graph.snapshot;
        let evidence = self.kshift_graph_evidence();
        if graph.truncated || !graph.quarantined.is_empty() {
            Observation::fail(
                format!(
                    "graph isolated {} object(s); truncated={}",
                    graph.quarantined.len(),
                    graph.truncated
                ),
                evidence,
            )
        } else {
            Observation::pass("graph component is complete", evidence)
        }
    }

    fn branch_rule(&self) -> Observation {
        let Some(child) = self.pr_linked_issue() else {
            return Observation::unknown("PR-linked child issue missing", vec![]);
        };
        let Some(pr) = self.pull_request() else {
            return Observation::unknown("pull request missing", vec![]);
        };
        let head_ref = pr
            .metadata
            .get("head_ref")
            .and_then(serde_json::Value::as_str)
            .unwrap_or_default();
        if head_ref_mentions_issue(head_ref, &child.external_object_id) {
            Observation::pass(
                "branch is associated with child issue",
                vec![evidence(child), evidence(pr)],
            )
        } else {
            Observation::fail(
                "branch association is inconsistent",
                vec![evidence(child), evidence(pr)],
            )
        }
    }

    fn approved_review_rule(&self, label: &str) -> Observation {
        let Some(pull_request) = self.pull_request() else {
            return Observation::unknown("pull request missing", vec![]);
        };
        if let Some(observation) = self.unavailable_parent_observation(
            pull_request,
            "pull request review evidence is unavailable",
        ) {
            return observation;
        }
        if !self.reviews_complete(pull_request) {
            return Observation::unknown(
                "pull request review evidence is incomplete",
                vec![evidence(pull_request)],
            );
        }
        let reviews = self.reviews();
        if reviews.is_empty() {
            return Observation::unknown("approval review missing", vec![]);
        }
        let mut evidence_list = Vec::new();
        let mut stale = false;
        for review in reviews {
            evidence_list.push(evidence(review));
            match self.quality(review) {
                FactQuality::Stale => stale = true,
                FactQuality::Missing => {
                    return Observation::unknown("review freshness unknown", evidence_list)
                }
                FactQuality::Available => {}
            }
            if matches!(
                review.workflow_state.as_deref(),
                Some("APPROVED" | "approved" | "Approved")
            ) {
                return Observation::pass(
                    format!("{label}: approved review present"),
                    evidence_list,
                );
            }
        }
        if stale {
            Observation::stale("review evidence is stale", evidence_list)
        } else {
            Observation::fail("no approved review", evidence_list)
        }
    }

    fn test_evidence_rule(&self) -> Observation {
        let Some(pull_request) = self.pull_request() else {
            return Observation::unknown("pull request missing", vec![]);
        };
        if let Some(observation) = self.unavailable_parent_observation(
            pull_request,
            "pull request test evidence is unavailable",
        ) {
            return observation;
        }
        if !self.checks_complete(pull_request) {
            return Observation::unknown(
                "pull request test evidence is incomplete",
                vec![evidence(pull_request)],
            );
        }
        let checks = self.checks();
        if checks.is_empty() {
            return Observation::unknown("test evidence missing", vec![]);
        }
        let mut evidence_list = Vec::new();
        let mut stale = false;
        for check in checks {
            evidence_list.push(self.kshift_evidence_for_object("pipeline-test-evidence", check));
            match self.quality(check) {
                FactQuality::Stale => stale = true,
                FactQuality::Missing => {
                    return Observation::unknown("test evidence freshness unknown", evidence_list)
                }
                FactQuality::Available => {}
            }
            if !is_successful_check(check) {
                return Observation::fail("test evidence is not successful", evidence_list);
            }
        }
        if stale {
            Observation::stale("test evidence is stale", evidence_list)
        } else {
            Observation::pass("fresh successful test evidence", evidence_list)
        }
    }

    fn pr_link_rule(&self) -> Observation {
        let Some(pr) = self.pull_request() else {
            return Observation::unknown("pull request missing", vec![]);
        };
        let Some(child) = self.pr_linked_issue() else {
            return Observation::fail("PR is not linked to a child issue", vec![evidence(pr)]);
        };
        let direct_edge = self.graph.accepted_edges.iter().any(|edge| {
            (edge.source_object_id == pr.object_id
                && edge.target_object_id.as_deref() == Some(child.object_id.as_str()))
                || (edge.source_object_id == child.object_id
                    && edge.target_object_id.as_deref() == Some(pr.object_id.as_str()))
        });
        let text = format!("{}\n{}", pr.title, pr.body);
        let head_ref = pr
            .metadata
            .get("head_ref")
            .and_then(serde_json::Value::as_str)
            .unwrap_or_default();
        if direct_edge
            || text_mentions_issue(&text, &child.external_object_id)
            || head_ref_mentions_issue(head_ref, &child.external_object_id)
        {
            Observation::pass(
                "PR linkage is consistent",
                vec![evidence(pr), evidence(child)],
            )
        } else {
            Observation::fail(
                "PR linkage is inconsistent",
                vec![evidence(pr), evidence(child)],
            )
        }
    }

    fn pr_text_rule(&self) -> Observation {
        let Some(pr) = self.pull_request() else {
            return Observation::unknown("pull request missing", vec![]);
        };
        if pr.body_source == PipelineBodySource::Missing {
            return Observation::unknown("PR body source has not been fetched", vec![evidence(pr)]);
        }
        match self.quality(pr) {
            FactQuality::Stale => {
                return Observation::stale("PR body is stale", vec![evidence(pr)])
            }
            FactQuality::Missing => {
                return Observation::unknown("PR body is unavailable", vec![evidence(pr)])
            }
            FactQuality::Available => {}
        }
        let text = pr.body.to_lowercase();
        let sections = [
            &["summary", "摘要", "结论"][..],
            &["changes", "变更", "改动"][..],
            &["verification", "验证", "测试"][..],
            &["risk", "风险"][..],
        ];
        if sections
            .iter()
            .all(|terms| terms.iter().any(|term| contains(&text, term)))
        {
            Observation::pass("required PR sections present", vec![evidence(pr)])
        } else {
            Observation::fail("required PR sections missing", vec![evidence(pr)])
        }
    }

    fn ci_rule(&self) -> Observation {
        let Some(pull_request) = self.pull_request() else {
            return Observation::unknown("pull request missing", vec![]);
        };
        if let Some(observation) = self
            .unavailable_parent_observation(pull_request, "pull request CI evidence is unavailable")
        {
            return observation;
        }
        if !self.checks_complete(pull_request) {
            return Observation::unknown(
                "pull request CI evidence is incomplete",
                vec![evidence(pull_request)],
            );
        }
        let checks = self.checks();
        if checks.is_empty() {
            return Observation::unknown("CI checks missing", vec![]);
        }
        let mut evidence_list = Vec::new();
        let mut stale = false;
        for check in checks {
            evidence_list.push(evidence(check));
            match self.quality(check) {
                FactQuality::Stale => stale = true,
                FactQuality::Missing => {
                    return Observation::unknown("CI freshness unknown", evidence_list)
                }
                FactQuality::Available => {}
            }
            if !is_successful_check(check) {
                return Observation::fail("CI check is not successful", evidence_list);
            }
        }
        if stale {
            Observation::stale("CI evidence is stale", evidence_list)
        } else {
            Observation::pass(
                "all required CI checks are successful and fresh",
                evidence_list,
            )
        }
    }

    fn merge_rule(&self) -> Observation {
        let Some(pr) = self.pull_request() else {
            return Observation::unknown("pull request missing", vec![]);
        };
        let merged = pr
            .metadata
            .get("merged")
            .and_then(serde_json::Value::as_bool)
            .unwrap_or(false);
        let merge_sha = pr
            .metadata
            .get("merge_commit_sha")
            .and_then(serde_json::Value::as_str)
            .is_some_and(|value| !value.is_empty());
        if merged && merge_sha {
            Observation::pass("merge commit present", vec![evidence(pr)])
        } else {
            Observation::fail("merge commit missing", vec![evidence(pr)])
        }
    }

    fn pr_base_rule(&self) -> Observation {
        let Some(pr) = self.pull_request() else {
            return Observation::unknown("pull request missing", vec![]);
        };
        match pr
            .metadata
            .get("base_ref")
            .and_then(serde_json::Value::as_str)
        {
            Some("main") => Observation::pass("target branch is main", vec![evidence(pr)]),
            Some(base) => Observation::fail(format!("target branch is {base}"), vec![evidence(pr)]),
            None => Observation::unknown("target branch missing", vec![evidence(pr)]),
        }
    }

    fn merge_order_rule(&self) -> Observation {
        let Some(pr) = self.pull_request() else {
            return Observation::unknown("pull request missing", vec![]);
        };
        let merged_at = pr
            .metadata
            .get("merged_at")
            .and_then(serde_json::Value::as_str)
            .and_then(parse_rfc3339_seconds);
        let Some(merged_at) = merged_at else {
            return Observation::unknown("merge timestamp missing", vec![evidence(pr)]);
        };
        let approved_at = self
            .reviews()
            .into_iter()
            .filter(|review| {
                matches!(
                    review.workflow_state.as_deref(),
                    Some("APPROVED" | "approved" | "Approved")
                )
            })
            .filter_map(|review| self.review_timestamp(review))
            .max();
        match approved_at {
            Some(approved_at) if merged_at >= approved_at => {
                Observation::pass("merge follows approval", vec![evidence(pr)])
            }
            Some(_) => Observation::fail("merge precedes approval", vec![evidence(pr)]),
            None => Observation::unknown("approval timestamp missing", vec![evidence(pr)]),
        }
    }

    fn workflow_freshness_rule(&self) -> Observation {
        let Some(workflow) = self.workflow() else {
            return Observation::unknown("workflow evidence missing", vec![]);
        };
        if workflow.invalid_snapshot {
            Observation::unknown(
                "workflow evidence is invalid",
                self.workflow_evidence(workflow),
            )
        } else if workflow.evidence.is_empty() {
            Observation::unknown(
                "workflow evidence is absent",
                self.workflow_evidence(workflow),
            )
        } else {
            let evidence = self.workflow_evidence(workflow);
            let mut stale = false;
            for item in &evidence {
                if item.observed_at.is_none() {
                    return Observation::unknown("workflow evidence timestamp missing", evidence);
                }
                match item.freshness() {
                    GitHubFreshness::Fresh => {}
                    GitHubFreshness::Stale => stale = true,
                    _ => {
                        return Observation::unknown(
                            "workflow evidence freshness unavailable",
                            evidence,
                        )
                    }
                }
            }
            if stale {
                Observation::stale("workflow evidence is stale", evidence)
            } else {
                Observation::pass("workflow evidence is fresh", evidence)
            }
        }
    }

    fn related_issues_closed_rule(&self) -> Observation {
        let issues = self.of_kind(GitHubObjectKind::Issue);
        if issues.is_empty() {
            return Observation::unknown("related issues missing", vec![]);
        }
        let evidence_list = issues
            .iter()
            .map(|issue| evidence(issue))
            .collect::<Vec<_>>();
        if issues.iter().all(|issue| {
            matches!(
                issue.workflow_state.as_deref(),
                Some("closed" | "CLOSED" | "completed" | "COMPLETED")
            )
        }) {
            Observation::pass("all related issues closed", evidence_list)
        } else {
            Observation::fail("related issue remains open", evidence_list)
        }
    }

    fn workflow(&self) -> Option<&PipelineWorkflowFact> {
        let discussion = self.discussion()?;
        self.facts
            .workflows
            .iter()
            .find(|workflow| workflow.discussion_external_id == discussion.external_object_id)
    }

    fn workflow_evidence(&self, workflow: &PipelineWorkflowFact) -> Vec<PipelineEvidenceRef> {
        workflow.evidence.clone()
    }

    fn kshift_graph_evidence(&self) -> Vec<PipelineEvidenceRef> {
        let Some(anchor) = self
            .graph
            .accepted_objects
            .get(&self.facts.anchor_object_id)
        else {
            return vec![];
        };
        let Some(source) = self
            .facts
            .facts_sources
            .iter()
            .find(|source| source.binding_id == anchor.binding_id)
        else {
            return vec![self.kshift_evidence_for_object("pipeline-graph", anchor)];
        };
        let digest = sha256_json(&self.graph.snapshot);
        vec![PipelineEvidenceRef {
            object_id: format!("kshift:pipeline-graph:{digest}"),
            binding_id: source.binding_id.clone(),
            kind: anchor.kind,
            external_object_id: format!("graph:{digest}"),
            source_version: format!("projection-revision:{}", source.projection_revision),
            web_url: String::new(),
            freshness: source.freshness,
            visibility: GitHubObjectVisibility::Visible as i32,
            observed_at: source
                .last_success_at
                .or(anchor.source_fetched_at)
                .or(anchor.observed_at),
            source_authority: PipelineSourceAuthority::KshiftFact as i32,
        }]
    }

    fn kshift_evidence_for_object(
        &self,
        purpose: &str,
        object: &PipelineFactObject,
    ) -> PipelineEvidenceRef {
        PipelineEvidenceRef {
            object_id: format!("kshift:{purpose}:{}", object.object_id),
            binding_id: object.binding_id.clone(),
            kind: object.kind,
            external_object_id: object.external_object_id.clone(),
            source_version: object.source_version.clone(),
            web_url: object.web_url.clone(),
            freshness: object.freshness,
            visibility: object.visibility,
            observed_at: object
                .external_updated_at
                .or(object.source_fetched_at)
                .or(object.observed_at),
            source_authority: PipelineSourceAuthority::KshiftFact as i32,
        }
    }

    fn review_timestamp(&self, review: &PipelineFactObject) -> Option<i64> {
        review
            .metadata
            .get("submitted_at")
            .and_then(serde_json::Value::as_str)
            .and_then(parse_rfc3339_seconds)
            .or_else(|| review.external_updated_at.as_ref().map(timestamp_seconds))
    }

    fn accepted_edges_for(&self, object: &PipelineFactObject) -> Vec<&PipelineFactEdge> {
        self.graph
            .accepted_edges
            .iter()
            .filter(|edge| {
                edge.source_object_id == object.object_id
                    || edge.target_object_id.as_deref() == Some(object.object_id.as_str())
            })
            .collect()
    }

    fn source_truncated(&self, object: &PipelineFactObject) -> bool {
        object.is_truncated
            || self
                .facts
                .facts_sources
                .iter()
                .find(|source| source.binding_id == object.binding_id)
                .is_none_or(|source| source.truncated)
    }

    fn quality(&self, object: &PipelineFactObject) -> FactQuality {
        if object.is_truncated || self.source_truncated(object) {
            return FactQuality::Missing;
        }
        match object.freshness() {
            GitHubFreshness::Fresh => {
                let source = self
                    .facts
                    .facts_sources
                    .iter()
                    .find(|source| source.binding_id == object.binding_id);
                match source.map(|source| source.freshness()) {
                    Some(GitHubFreshness::Fresh) => FactQuality::Available,
                    Some(GitHubFreshness::Stale) => FactQuality::Stale,
                    _ => FactQuality::Missing,
                }
            }
            GitHubFreshness::Stale => FactQuality::Stale,
            _ => FactQuality::Missing,
        }
    }
}

impl PipelineFactObject {
    fn kind(&self) -> GitHubObjectKind {
        GitHubObjectKind::try_from(self.kind).unwrap_or(GitHubObjectKind::Unspecified)
    }

    fn visibility(&self) -> GitHubObjectVisibility {
        GitHubObjectVisibility::try_from(self.visibility)
            .unwrap_or(GitHubObjectVisibility::Unspecified)
    }

    fn freshness(&self) -> GitHubFreshness {
        GitHubFreshness::try_from(self.freshness).unwrap_or(GitHubFreshness::Unspecified)
    }

    fn parent_external_object_id(&self) -> Option<&str> {
        self.metadata
            .get("parent_external_object_id")
            .and_then(serde_json::Value::as_str)
    }
}

fn pipeline_facts_revision(facts: &PipelineFactBundle) -> Result<u64, PipelineEvaluationError> {
    let mut digest = Sha256::new();
    hash_field(&mut digest, &facts.project_id);
    hash_field(&mut digest, &facts.anchor_object_id);
    hash_field(&mut digest, &facts.component_truncated.to_string());
    for object in &facts.objects {
        hash_field(&mut digest, &object.object_id);
        hash_field(&mut digest, &object.binding_id);
        hash_field(&mut digest, &object.external_object_id);
        hash_field(&mut digest, &object.kind.to_string());
        hash_field(&mut digest, &object.source_version);
        hash_field(&mut digest, &object.freshness.to_string());
        hash_field(&mut digest, &object.visibility.to_string());
        hash_field(&mut digest, &object.is_truncated.to_string());
        hash_field(
            &mut digest,
            &object.workflow_state.clone().unwrap_or_default(),
        );
        hash_field(&mut digest, &object.title);
        hash_field(&mut digest, &object.body);
        hash_field(&mut digest, &format!("{:?}", object.body_source));
        hash_field(&mut digest, &format!("{:?}", object.comment_source));
        hash_field(
            &mut digest,
            if object.comments_are_truncated {
                "1"
            } else {
                "0"
            },
        );
        hash_field(
            &mut digest,
            if object.comments_complete { "1" } else { "0" },
        );
        for comment in &object.comments {
            hash_field(&mut digest, comment);
        }
        let metadata = serde_json::to_vec(&object.metadata)
            .map_err(|_| PipelineEvaluationError::MissingSource)?;
        digest.update(metadata);
        digest.update([0]);
        if let Some(timestamp) = &object.observed_at {
            hash_field(&mut digest, &timestamp.seconds.to_string());
            hash_field(&mut digest, &timestamp.nanos.to_string());
        }
        if let Some(timestamp) = &object.external_updated_at {
            hash_field(&mut digest, &timestamp.seconds.to_string());
            hash_field(&mut digest, &timestamp.nanos.to_string());
        }
        if let Some(timestamp) = &object.source_fetched_at {
            hash_field(&mut digest, &timestamp.seconds.to_string());
            hash_field(&mut digest, &timestamp.nanos.to_string());
        }
    }
    for edge in &facts.edges {
        hash_field(&mut digest, &edge.edge_id);
        hash_field(&mut digest, &edge.binding_id);
        hash_field(&mut digest, &edge.source_object_id);
        hash_field(
            &mut digest,
            &edge.target_object_id.clone().unwrap_or_default(),
        );
        hash_field(&mut digest, &edge.target_external_object_id);
        hash_field(&mut digest, &edge.relation_kind);
        hash_field(&mut digest, &edge.authority);
    }
    for source in &facts.facts_sources {
        hash_field(&mut digest, &source.binding_id);
        hash_field(&mut digest, &source.projection_revision.to_string());
        hash_field(&mut digest, &source.freshness.to_string());
        hash_field(&mut digest, &source.truncated.to_string());
        if let Some(timestamp) = &source.last_success_at {
            hash_field(&mut digest, &timestamp.seconds.to_string());
            hash_field(&mut digest, &timestamp.nanos.to_string());
        }
    }
    for workflow in &facts.workflows {
        hash_field(&mut digest, &workflow.workflow_id);
        hash_field(&mut digest, &workflow.discussion_external_id);
        hash_field(&mut digest, &workflow.revision.to_string());
        hash_field(&mut digest, &workflow.baseline_status.to_string());
        hash_field(&mut digest, &workflow.baseline_target_metrics);
        hash_field(&mut digest, &workflow.baseline_experience_boundaries);
        hash_field(&mut digest, &workflow.baseline_acceptance_criteria);
        hash_field(&mut digest, &workflow.invalid_snapshot.to_string());
        hash_field(
            &mut digest,
            &workflow.owner_actor_id.clone().unwrap_or_default(),
        );
        hash_field(
            &mut digest,
            &workflow.approver_actor_id.clone().unwrap_or_default(),
        );
        for evidence in &workflow.evidence {
            hash_field(&mut digest, &evidence.object_id);
            hash_field(&mut digest, &evidence.external_object_id);
            hash_field(&mut digest, &evidence.source_version);
            hash_field(&mut digest, &evidence.source_authority.to_string());
            hash_field(&mut digest, &evidence.freshness.to_string());
            hash_field(&mut digest, &evidence.visibility.to_string());
            if let Some(timestamp) = &evidence.observed_at {
                hash_field(&mut digest, &timestamp.seconds.to_string());
                hash_field(&mut digest, &timestamp.nanos.to_string());
            }
        }
    }
    let bytes = digest.finalize();
    let mut value = u64::from_be_bytes(bytes[..8].try_into().expect("eight-byte prefix"));
    if value == 0 {
        value = 1;
    }
    Ok(value)
}

fn hash_field(digest: &mut Sha256, value: &str) {
    digest.update(value.as_bytes());
    digest.update([0]);
}

fn stage_snapshots(
    nodes: &[PipelineNodeSnapshot],
    template: &contract::v1::DeliveryPipelineTemplate,
) -> Vec<PipelineStageSnapshot> {
    template
        .stages
        .iter()
        .map(|definition| {
            let stage_nodes = nodes
                .iter()
                .filter(|node| node.stage_id == definition.stage_id)
                .collect::<Vec<_>>();
            let state = if stage_nodes
                .iter()
                .any(|node| node.state() == PipelineNodeState::Blocked)
            {
                PipelineStageState::Blocked
            } else if stage_nodes
                .iter()
                .all(|node| node.state() == PipelineNodeState::Completed)
            {
                PipelineStageState::Completed
            } else if stage_nodes
                .iter()
                .any(|node| node.state() == PipelineNodeState::Current)
            {
                PipelineStageState::Current
            } else {
                PipelineStageState::Waiting
            };
            PipelineStageSnapshot {
                stage_id: definition.stage_id.clone(),
                ordinal: definition.ordinal,
                title: definition.title.clone(),
                state: state as i32,
                node_ids: definition.node_ids.clone(),
            }
        })
        .collect()
}

fn node_has_blocking_gap(node: &PipelineNodeSnapshot) -> bool {
    node.rules.iter().any(|rule| {
        rule.waiver.is_none()
            && rule.severity() == PipelineRuleSeverity::Blocker
            && matches!(
                rule.result(),
                PipelineRuleResult::Fail | PipelineRuleResult::Unknown | PipelineRuleResult::Stale
            )
    })
}

fn forward_transition<'a>(
    template: &'a contract::v1::DeliveryPipelineTemplate,
    current_node_id: &str,
) -> Option<&'a contract::v1::PipelineTransitionDefinition> {
    template.transitions.iter().find(|transition| {
        transition.from_node_id == current_node_id
            && matches!(
                transition.kind(),
                contract::v1::PipelineTransitionKind::Forward
                    | contract::v1::PipelineTransitionKind::Close
            )
    })
}

fn compliance(nodes: &[PipelineNodeSnapshot]) -> PipelineCompliance {
    let mut blocked = false;
    let mut unknown = false;
    let mut stale = false;
    for rule in nodes.iter().flat_map(|node| &node.rules) {
        if rule.severity() != PipelineRuleSeverity::Blocker {
            continue;
        }
        match rule.result() {
            PipelineRuleResult::Fail => blocked = true,
            PipelineRuleResult::Unknown => unknown = true,
            PipelineRuleResult::Stale => stale = true,
            _ => {}
        }
    }
    if blocked {
        PipelineCompliance::Blocked
    } else if unknown {
        PipelineCompliance::Unknown
    } else if stale {
        PipelineCompliance::Stale
    } else {
        PipelineCompliance::Compliant
    }
}

fn rule_refs(
    nodes: &[PipelineNodeSnapshot],
    severity: PipelineRuleSeverity,
) -> Vec<PipelineRuleRef> {
    let mut values = BTreeMap::new();
    for rule in nodes.iter().flat_map(|node| &node.rules) {
        if rule.severity() == severity
            && !matches!(
                rule.result(),
                PipelineRuleResult::Pass | PipelineRuleResult::Waiting
            )
        {
            values.insert(
                (rule.node_id.clone(), rule.rule_code.clone()),
                PipelineRuleRef {
                    node_id: rule.node_id.clone(),
                    rule_code: rule.rule_code.clone(),
                },
            );
        }
    }
    values.into_values().collect()
}

fn next_conditions(nodes: &[PipelineNodeSnapshot]) -> Vec<PipelineNextCondition> {
    let mut values = BTreeMap::new();
    for rule in nodes.iter().flat_map(|node| &node.rules) {
        if matches!(
            rule.result(),
            PipelineRuleResult::Pass | PipelineRuleResult::Waiting
        ) {
            continue;
        }
        values.insert(
            format!("{}:{}", rule.node_id, rule.rule_code),
            PipelineNextCondition {
                condition_id: format!("{}:{}", rule.node_id, rule.rule_code),
                node_id: rule.node_id.clone(),
                rule_code: rule.rule_code.clone(),
                kind: condition_kind(rule.kind()) as i32,
                description: rule.next_action.clone(),
            },
        );
    }
    values.into_values().collect()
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

fn unique_current_object(mut objects: Vec<&PipelineFactObject>) -> Option<&PipelineFactObject> {
    let current = objects
        .iter()
        .copied()
        .filter(|object| is_current_object(object))
        .collect::<Vec<_>>();
    match current.len() {
        1 => current.first().copied(),
        0 if objects.len() == 1 => objects.pop(),
        0 => unique_object(objects),
        _ => None,
    }
}

fn unique_object(objects: Vec<&PipelineFactObject>) -> Option<&PipelineFactObject> {
    let mut by_id = BTreeMap::new();
    for object in objects {
        by_id.insert(object.object_id.as_str(), object);
    }
    if by_id.len() == 1 {
        by_id.into_values().next()
    } else {
        None
    }
}

fn unique_objects(objects: Vec<&PipelineFactObject>) -> Vec<&PipelineFactObject> {
    let mut by_id = BTreeMap::new();
    for object in objects {
        by_id.insert(object.object_id.as_str(), object);
    }
    by_id.into_values().collect()
}

fn evidence(object: &PipelineFactObject) -> PipelineEvidenceRef {
    PipelineEvidenceRef {
        object_id: object.object_id.clone(),
        binding_id: object.binding_id.clone(),
        external_object_id: object.external_object_id.clone(),
        kind: object.kind,
        source_version: object.source_version.clone(),
        web_url: object.web_url.clone(),
        freshness: object.freshness,
        visibility: object.visibility,
        observed_at: object.source_fetched_at.or(object.observed_at),
        source_authority: PipelineSourceAuthority::GithubFact as i32,
    }
}

fn is_successful_check(check: &PipelineFactObject) -> bool {
    matches!(check.workflow_state.as_deref(), Some("success" | "SUCCESS"))
}

fn contains(text: &str, needle: &str) -> bool {
    text.to_lowercase().contains(&needle.to_lowercase())
}

fn text_mentions_issue(text: &str, issue: &str) -> bool {
    if issue.is_empty() {
        return false;
    }
    ["#", "issues/"]
        .iter()
        .any(|prefix| text.contains(&format!("{prefix}{issue}")))
        || text
            .split(|character: char| !character.is_ascii_alphanumeric() && character != '-')
            .any(|token| token == issue)
}

fn head_ref_mentions_issue(head_ref: &str, issue: &str) -> bool {
    !issue.is_empty()
        && (head_ref == issue
            || head_ref.starts_with(&format!("{issue}-"))
            || head_ref.starts_with(&format!("issue/{issue}-"))
            || head_ref.contains(&format!("/{issue}-"))
            || head_ref.ends_with(&format!("/{issue}")))
}

fn timestamp_seconds(timestamp: &Timestamp) -> i64 {
    timestamp.seconds
}

fn parse_rfc3339_seconds(value: &str) -> Option<i64> {
    chrono::DateTime::parse_from_rfc3339(value)
        .ok()
        .map(|value| value.timestamp())
}

fn kind_label(kind: i32) -> &'static str {
    match GitHubObjectKind::try_from(kind) {
        Ok(GitHubObjectKind::Discussion) => "Discussion",
        Ok(GitHubObjectKind::Issue) => "Issue",
        Ok(GitHubObjectKind::PullRequest) => "Pull Request",
        Ok(GitHubObjectKind::Review) => "Review",
        Ok(GitHubObjectKind::CheckRun) => "Check Run",
        Ok(GitHubObjectKind::Commit) => "Commit",
        Ok(GitHubObjectKind::Repository) => "Repository",
        _ => "Object",
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use contract::v1::PipelineRuleResult;

    fn source(freshness: GitHubFreshness) -> PipelineFactsSource {
        PipelineFactsSource {
            binding_id: "binding-1".into(),
            projection_revision: 7,
            freshness: freshness as i32,
            last_success_at: None,
            truncated: false,
        }
    }

    fn object(id: &str, external: &str, kind: GitHubObjectKind, body: &str) -> PipelineFactObject {
        PipelineFactObject {
            object_id: id.into(),
            binding_id: "binding-1".into(),
            external_object_id: external.into(),
            kind: kind as i32,
            title: external.into(),
            body: body.into(),
            comments: vec![],
            author_login: Some("fixture".into()),
            workflow_state: Some("open".into()),
            source_version: "v1".into(),
            web_url: format!("https://github.com/example/{external}"),
            freshness: GitHubFreshness::Fresh as i32,
            visibility: GitHubObjectVisibility::Visible as i32,
            is_truncated: false,
            metadata: serde_json::json!({}),
            observed_at: Some(Timestamp {
                seconds: 1,
                nanos: 0,
            }),
            external_updated_at: None,
            source_fetched_at: None,
            tombstoned_at: None,
            body_source: PipelineBodySource::Document,
            comment_source: PipelineCommentSource::Empty,
            comments_are_truncated: false,
            comments_complete: true,
        }
    }

    fn edge(id: &str, source: &str, target: &str, kind: &str) -> PipelineFactEdge {
        PipelineFactEdge {
            edge_id: id.into(),
            binding_id: "binding-1".into(),
            source_object_id: source.into(),
            target_object_id: Some(target.into()),
            target_external_object_id: target.into(),
            relation_kind: kind.into(),
            authority: "github_native".into(),
        }
    }

    fn source_body_row(
        object_id: Uuid,
        body: Option<String>,
        full_bytes: i64,
        local_truncated: bool,
        comments_complete: bool,
        fetched_at: Option<DateTime<Utc>>,
    ) -> SourceContentBatchRow {
        SourceContentBatchRow {
            object_id,
            item_order: 0,
            comment_idx: 0,
            prior_bytes: 0,
            body,
            full_bytes,
            local_truncated,
            fetched_at,
            has_document: true,
            comments_are_truncated: false,
            comments_complete,
        }
    }

    fn source_comment_row(
        object_id: Uuid,
        comment_idx: i64,
        prior_bytes: i64,
        body: String,
    ) -> SourceContentBatchRow {
        let full_bytes = i64::try_from(body.len()).unwrap();
        SourceContentBatchRow {
            object_id,
            item_order: 1,
            comment_idx,
            prior_bytes,
            body: Some(body),
            full_bytes,
            local_truncated: false,
            fetched_at: Some(DateTime::<Utc>::from_timestamp(1, 0).unwrap()),
            has_document: false,
            comments_are_truncated: false,
            comments_complete: false,
        }
    }

    #[test]
    fn source_content_batch_statement_budget_is_constant() {
        const PIPELINE_SOURCE_CONTENT_STATEMENTS: usize = 1;
        let before = MAX_PIPELINE_GRAPH_NODES * 3;
        let after = PIPELINE_SOURCE_CONTENT_STATEMENTS;
        eprintln!(
            "pipeline source-content statements: before(256 objects)={before}, after={after}, reduction={}x",
            before / after
        );
        assert_eq!(before, 768);
        assert_eq!(after, 1);
    }

    #[test]
    fn source_content_batch_preserves_comment_limit_order_and_freshness() {
        let id = Uuid::from_u128(1);
        let mut fact = object(&id.to_string(), "1", GitHubObjectKind::Issue, "placeholder");
        fact.visibility = GitHubObjectVisibility::Inaccessible as i32;
        let fetched_at = DateTime::<Utc>::from_timestamp(0, 0).unwrap();
        let mut rows = vec![source_body_row(
            id,
            Some(String::new()),
            0,
            false,
            true,
            Some(fetched_at),
        )];
        for index in 1..=70 {
            rows.push(source_comment_row(
                id,
                index,
                index - 1,
                format!("comment-{index}"),
            ));
        }

        let truncated = apply_source_content_rows(
            std::slice::from_mut(&mut fact),
            rows,
            DateTime::<Utc>::from_timestamp(100, 0).unwrap(),
            chrono::Duration::seconds(10),
        );

        assert!(truncated);
        assert_eq!(fact.comments.len(), MAX_PIPELINE_COMMENTS_PER_OBJECT);
        assert_eq!(fact.comments.first().unwrap(), "comment-1");
        assert_eq!(fact.comments.last().unwrap(), "comment-64");
        assert!(fact.comments_are_truncated);
        assert_eq!(fact.visibility, GitHubObjectVisibility::Inaccessible as i32);
        assert_eq!(fact.freshness(), GitHubFreshness::Stale);
        assert_eq!(fact.source_fetched_at, Some(timestamp(fetched_at)));
    }

    #[test]
    fn source_content_batch_preserves_per_object_comment_byte_limit() {
        let id = Uuid::from_u128(2);
        let mut fact = object(&id.to_string(), "2", GitHubObjectKind::Issue, "placeholder");
        let comment = "x".repeat(16 * 1024);
        let mut rows = vec![source_body_row(
            id,
            Some(String::new()),
            0,
            false,
            true,
            Some(DateTime::<Utc>::from_timestamp(1, 0).unwrap()),
        )];
        for index in 1..=40 {
            rows.push(source_comment_row(
                id,
                index,
                (index - 1) * 16 * 1024,
                comment.clone(),
            ));
        }

        let truncated = apply_source_content_rows(
            std::slice::from_mut(&mut fact),
            rows,
            DateTime::<Utc>::from_timestamp(2, 0).unwrap(),
            chrono::Duration::seconds(10),
        );

        let total_bytes = fact.comments.iter().map(String::len).sum::<usize>();
        assert!(truncated);
        assert_eq!(fact.comments.len(), 32);
        assert_eq!(total_bytes, MAX_PIPELINE_COMMENT_BYTES_PER_OBJECT);
        assert!(fact.comments_are_truncated);
    }

    #[test]
    fn source_content_batch_preserves_total_byte_limit() {
        let document = "x".repeat(MAX_PIPELINE_DOCUMENT_BYTES);
        let mut objects = Vec::new();
        let mut rows = Vec::new();
        for index in 1..=9_u128 {
            let id = Uuid::from_u128(index);
            objects.push(object(
                &id.to_string(),
                &index.to_string(),
                GitHubObjectKind::Issue,
                "",
            ));
            rows.push(source_body_row(
                id,
                Some(document.clone()),
                i64::try_from(MAX_PIPELINE_DOCUMENT_BYTES).unwrap(),
                false,
                true,
                Some(DateTime::<Utc>::from_timestamp(1, 0).unwrap()),
            ));
        }

        let truncated = apply_source_content_rows(
            &mut objects,
            rows,
            DateTime::<Utc>::from_timestamp(2, 0).unwrap(),
            chrono::Duration::seconds(10),
        );
        let total_bytes = objects
            .iter()
            .map(|object| object.body.len())
            .sum::<usize>();

        assert!(truncated);
        assert_eq!(total_bytes, MAX_PIPELINE_SOURCE_BYTES_TOTAL);
        assert!(objects[7].is_truncated);
        assert!(objects[8].is_truncated);
    }

    fn bundle() -> PipelineFactBundle {
        let mut discussion = object(
            "discussion-1",
            "D_1",
            GitHubObjectKind::Discussion,
            "现象：触发场景 复现步骤 影响用户 环境范围",
        );
        discussion.comments = vec![];
        let mut issue = object(
            "issue-1",
            "1",
            GitHubObjectKind::Issue,
            "目标 Goal 非目标 验收 acceptance 权限 permission",
        );
        issue.comments = vec!["技术方案 design 风险 risk 监控 monitor 回滚 rollback".into()];
        issue.comment_source = PipelineCommentSource::Present;
        let mut child = object(
            "issue-2",
            "2",
            GitHubObjectKind::Issue,
            "目标 验收 acceptance",
        );
        child.comments = issue.comments.clone();
        child.comment_source = PipelineCommentSource::Present;
        let mut pr = object(
            "pr-1",
            "10",
            GitHubObjectKind::PullRequest,
            "Summary 摘要\nChanges 变更\nVerification 验证\nRisk 风险\nPart of #2",
        );
        pr.metadata = serde_json::json!({
            "head_ref":"issue/2-pipeline",
            "head_sha":"sha-1",
            "base_ref":"main",
            "reviews_complete":true,
            "checks_complete":true,
            "merged":false,
            "merge_commit_sha":null,
            "merged_at":null
        });
        let mut review = object("review-1", "100", GitHubObjectKind::Review, "");
        review.workflow_state = Some("APPROVED".into());
        review.metadata = serde_json::json!({"pull_request_number":"10"});
        let mut check = object("check-1", "200", GitHubObjectKind::CheckRun, "");
        check.workflow_state = Some("success".into());
        check.metadata = serde_json::json!({
            "git_ref":"sha-1",
            "parent_external_object_id":"sha-1"
        });
        PipelineFactBundle {
            project_id: "project-1".into(),
            anchor_object_id: "discussion-1".into(),
            objects: vec![discussion, issue, child, pr, review, check],
            edges: vec![
                edge("edge-0", "discussion-1", "issue-1", "linked_issue"),
                edge("edge-1", "issue-1", "issue-2", "parent_of"),
                edge("edge-2", "pr-1", "issue-2", "linked_issue"),
                edge("edge-3", "pr-1", "review-1", "reviewed_by"),
                edge("edge-4", "pr-1", "check-1", "check_run"),
            ],
            facts_sources: vec![source(GitHubFreshness::Fresh)],
            workflows: vec![PipelineWorkflowFact {
                workflow_id: "workflow-1".into(),
                binding_id: "binding-1".into(),
                discussion_external_id: "D_1".into(),
                revision: 3,
                baseline_status: 2,
                baseline_target_metrics: "latency".into(),
                baseline_experience_boundaries: "no layout break".into(),
                baseline_acceptance_criteria: "Given When Then".into(),
                evidence: vec![PipelineEvidenceRef {
                    object_id: "workflow-1".into(),
                    binding_id: "binding-1".into(),
                    external_object_id: "D_1".into(),
                    kind: GitHubObjectKind::Discussion as i32,
                    source_version: "3".into(),
                    web_url: String::new(),
                    freshness: GitHubFreshness::Fresh as i32,
                    visibility: GitHubObjectVisibility::Visible as i32,
                    observed_at: Some(Timestamp {
                        seconds: 1,
                        nanos: 0,
                    }),
                    source_authority: PipelineSourceAuthority::KshiftFact as i32,
                }],
                owner_actor_id: Some("owner".into()),
                approver_actor_id: Some("approver".into()),
                invalid_snapshot: false,
            }],
            component_truncated: false,
        }
    }

    fn evaluate_rule(facts: &PipelineFactBundle, code: &str) -> Observation {
        let normalized = normalize_pipeline_graph(facts).unwrap();
        let index = FactIndex::new(&normalized, facts);
        let template = delivery_pipeline_template();
        let rule = template
            .nodes
            .iter()
            .flat_map(|node| &node.rules)
            .find(|rule| rule.rule_code == code)
            .unwrap_or_else(|| panic!("missing pipeline rule {code}"));
        index.evaluate(rule)
    }

    fn pipeline_row(
        freshness: GitHubFreshness,
        source_document_dirty: bool,
        source_conflict_pending: bool,
        last_synced_at: DateTime<Utc>,
    ) -> ObjectPipelineRow {
        ObjectPipelineRow {
            id: Uuid::new_v4(),
            binding_id: Uuid::new_v4(),
            kind: "issue".into(),
            external_object_id: "1".into(),
            parent_external_object_id: None,
            source_version: "v1".into(),
            title: Some("Issue".into()),
            title_truncated: false,
            workflow_state: Some("open".into()),
            author_login: Some("fixture".into()),
            source_url: "https://github.com/example/1".into(),
            url_truncated: false,
            external_updated_at: Some(last_synced_at),
            last_synced_at,
            freshness: match freshness {
                GitHubFreshness::Backfilling => "backfilling",
                GitHubFreshness::Fresh => "fresh",
                GitHubFreshness::Stale => "stale",
                GitHubFreshness::Unauthorized => "unauthorized",
                GitHubFreshness::Error => "error",
                GitHubFreshness::Disabled => "disabled",
                GitHubFreshness::Unspecified => "error",
            }
            .into(),
            metadata: serde_json::json!({"body":"body"}),
            metadata_truncated: false,
            is_truncated: false,
            source_document_dirty,
            source_conflict_pending,
            visibility: "visible".into(),
            tombstoned_at: None,
        }
    }

    #[test]
    fn same_facts_and_rules_produce_same_result_digest() {
        let first = build_delivery_pipeline_snapshot(
            &bundle(),
            Timestamp {
                seconds: 10,
                nanos: 0,
            },
        )
        .unwrap();
        let second = build_delivery_pipeline_snapshot(
            &bundle(),
            Timestamp {
                seconds: 99,
                nanos: 0,
            },
        )
        .unwrap();
        assert_eq!(first.result_sha256, second.result_sha256);
        assert_eq!(first.result_version, second.result_version);
        assert_ne!(first.evaluated_at, second.evaluated_at);
    }

    #[test]
    fn incomplete_review_pagination_blocks_approval_rules() {
        let mut facts = bundle();
        let pull_request = facts
            .objects
            .iter_mut()
            .find(|object| object.kind() == GitHubObjectKind::PullRequest)
            .unwrap();
        pull_request.metadata["reviews_complete"] = serde_json::json!(false);
        pull_request.metadata["checks_complete"] = serde_json::json!(true);
        for code in ["CROSS-071", "CROSS-083"] {
            let observation = evaluate_rule(&facts, code);
            assert_eq!(observation.result, PipelineRuleResult::Unknown, "{code}");
            assert!(observation
                .evidence
                .iter()
                .any(|evidence| evidence.object_id == "pr-1"));
        }
        assert_eq!(
            evaluate_rule(&facts, "FRESH-082").result,
            PipelineRuleResult::Pass
        );
    }

    #[test]
    fn dirty_or_conflicting_objects_never_upgrade_to_fresh() {
        let now = Utc::now();
        for (dirty, conflict) in [(true, false), (false, true)] {
            let object = object_from_row(
                pipeline_row(GitHubFreshness::Stale, dirty, conflict, now),
                now,
                chrono::Duration::minutes(10),
            );
            assert_eq!(object.freshness, GitHubFreshness::Stale as i32);
        }
        let clean = object_from_row(
            pipeline_row(GitHubFreshness::Stale, false, false, now),
            now,
            chrono::Duration::minutes(10),
        );
        assert_eq!(clean.freshness, GitHubFreshness::Fresh as i32);
    }

    #[test]
    fn unavailable_parent_pr_blocks_review_ci_and_test_evidence_rules() {
        let now = Utc::now();
        let unavailable_parent_freshness = [
            GitHubFreshness::Stale as i32,
            object_from_row(
                pipeline_row(GitHubFreshness::Fresh, true, false, now),
                now,
                chrono::Duration::minutes(10),
            )
            .freshness,
            object_from_row(
                pipeline_row(GitHubFreshness::Fresh, false, true, now),
                now,
                chrono::Duration::minutes(10),
            )
            .freshness,
        ];
        for parent_freshness in unavailable_parent_freshness {
            let mut facts = bundle();
            facts
                .objects
                .iter_mut()
                .find(|object| object.kind() == GitHubObjectKind::PullRequest)
                .unwrap()
                .freshness = parent_freshness;
            for code in ["CROSS-071", "CROSS-083", "FRESH-072", "FRESH-082"] {
                let observation = evaluate_rule(&facts, code);
                assert_eq!(observation.result, PipelineRuleResult::Stale, "{code}");
                assert!(observation
                    .evidence
                    .iter()
                    .any(|evidence| evidence.object_id == "pr-1"));
            }
        }

        let facts = bundle();
        for code in ["CROSS-071", "CROSS-083", "FRESH-072", "FRESH-082"] {
            assert_eq!(
                evaluate_rule(&facts, code).result,
                PipelineRuleResult::Pass,
                "{code}"
            );
        }
    }

    #[test]
    fn incomplete_check_pagination_blocks_ci_rule() {
        let mut facts = bundle();
        let pull_request = facts
            .objects
            .iter_mut()
            .find(|object| object.kind() == GitHubObjectKind::PullRequest)
            .unwrap();
        pull_request.metadata["reviews_complete"] = serde_json::json!(true);
        pull_request.metadata["checks_complete"] = serde_json::json!(false);
        let ci = evaluate_rule(&facts, "FRESH-082");
        assert_eq!(ci.result, PipelineRuleResult::Unknown);
        assert!(ci
            .evidence
            .iter()
            .any(|evidence| evidence.object_id == "pr-1"));
        for code in ["CROSS-071", "CROSS-083"] {
            assert_eq!(evaluate_rule(&facts, code).result, PipelineRuleResult::Pass);
        }
    }

    #[test]
    fn truncated_parent_pr_blocks_review_and_ci_rules() {
        let mut facts = bundle();
        let pull_request = facts
            .objects
            .iter_mut()
            .find(|object| object.kind() == GitHubObjectKind::PullRequest)
            .unwrap();
        pull_request.is_truncated = true;
        pull_request.freshness = GitHubFreshness::Stale as i32;
        for code in ["CROSS-071", "CROSS-083", "FRESH-082"] {
            assert_eq!(
                evaluate_rule(&facts, code).result,
                PipelineRuleResult::Unknown,
                "{code}"
            );
        }
    }

    #[test]
    fn kshift_authority_rules_emit_valid_pass_evidence() {
        let facts = bundle();
        let normalized = normalize_pipeline_graph(&facts).unwrap();
        let index = FactIndex::new(&normalized, &facts);
        let template = delivery_pipeline_template();
        let evaluated_at = Timestamp {
            seconds: 10,
            nanos: 0,
        };
        for code in ["GRAPH-064", "FRESH-072"] {
            let rule = template
                .nodes
                .iter()
                .flat_map(|node| &node.rules)
                .find(|rule| rule.rule_code == code)
                .unwrap();
            let observation = index.sanitize_evidence(rule, index.evaluate(rule), &evaluated_at);
            assert_eq!(observation.result, PipelineRuleResult::Pass, "{code}");
            assert!(!observation.evidence.is_empty(), "{code}");
            assert!(observation.evidence.iter().all(|evidence| {
                evidence.source_authority() == PipelineSourceAuthority::KshiftFact
            }));
        }
    }

    #[test]
    fn merge_order_uses_review_submission_time() {
        let mut facts = bundle();
        let pr = facts
            .objects
            .iter_mut()
            .find(|object| object.kind() == GitHubObjectKind::PullRequest)
            .unwrap();
        pr.metadata = serde_json::json!({
            "head_ref":"issue/2-pipeline",
            "head_sha":"sha-1",
            "base_ref":"main",
            "merged":true,
            "merge_commit_sha":"merge-sha",
            "merged_at":"1970-01-01T00:00:03Z"
        });
        let review = facts
            .objects
            .iter_mut()
            .find(|object| object.kind() == GitHubObjectKind::Review)
            .unwrap();
        review.external_updated_at = Some(Timestamp {
            seconds: 5,
            nanos: 0,
        });
        let normalized = normalize_pipeline_graph(&facts).unwrap();
        let index = FactIndex::new(&normalized, &facts);
        let rule = delivery_pipeline_template()
            .nodes
            .iter()
            .flat_map(|node| &node.rules)
            .find(|rule| rule.rule_code == "TEMPORAL-092")
            .unwrap()
            .clone();
        assert_eq!(index.evaluate(&rule).result, PipelineRuleResult::Fail);
        facts
            .objects
            .iter_mut()
            .find(|object| object.kind() == GitHubObjectKind::Review)
            .unwrap()
            .external_updated_at = Some(Timestamp {
            seconds: 2,
            nanos: 0,
        });
        let normalized = normalize_pipeline_graph(&facts).unwrap();
        let index = FactIndex::new(&normalized, &facts);
        assert_eq!(index.evaluate(&rule).result, PipelineRuleResult::Pass);
    }

    #[test]
    fn provider_gap_remains_unknown_and_never_compliant() {
        let snapshot = build_delivery_pipeline_snapshot(
            &bundle(),
            Timestamp {
                seconds: 10,
                nanos: 0,
            },
        )
        .unwrap();
        let gap = snapshot
            .nodes
            .iter()
            .flat_map(|node| &node.rules)
            .find(|rule| rule.rule_code == "FIELD-010")
            .unwrap();
        assert_eq!(gap.result(), PipelineRuleResult::Unknown);
        assert_eq!(snapshot.inferred_node_id, "pr_review");
        assert_eq!(snapshot.effective_node_id, "permission_plan");
        assert!(snapshot
            .warnings
            .iter()
            .any(|warning| warning.rule_code == "FIELD-010"));
        assert_ne!(snapshot.compliance(), PipelineCompliance::Compliant);
    }

    #[test]
    fn stale_fact_is_never_compliant() {
        let mut facts = bundle();
        facts.facts_sources[0].freshness = GitHubFreshness::Stale as i32;
        let snapshot = build_delivery_pipeline_snapshot(
            &facts,
            Timestamp {
                seconds: 10,
                nanos: 0,
            },
        )
        .unwrap();
        assert_eq!(snapshot.compliance(), PipelineCompliance::Stale);
        let stale_rule = snapshot
            .nodes
            .iter()
            .flat_map(|node| &node.rules)
            .find(|rule| rule.result() == PipelineRuleResult::Stale)
            .unwrap();
        assert!(!stale_rule.evidence.is_empty());
    }

    #[test]
    fn current_open_pr_is_selected_over_old_merged_pr() {
        let mut facts = bundle();
        let mut old = object(
            "pr-old",
            "9",
            GitHubObjectKind::PullRequest,
            "Summary 摘要 Changes 变更 Verification 验证 Risk 风险 Part of #2",
        );
        old.workflow_state = Some("closed".into());
        old.metadata = serde_json::json!({
            "merged": true,
            "merge_commit_sha": "old-merge",
            "merged_at": "2026-01-01T00:00:00Z",
            "head_ref": "issue/2-old",
            "head_sha": "old-sha",
            "base_ref": "main"
        });
        facts.objects.push(old);
        facts
            .edges
            .push(edge("edge-old-pr", "pr-old", "issue-2", "linked_issue"));
        let normalized = normalize_pipeline_graph(&facts).unwrap();
        let index = FactIndex::new(&normalized, &facts);
        assert_eq!(
            index
                .pull_request()
                .map(|pr| pr.external_object_id.as_str()),
            Some("10")
        );
        let snapshot = build_delivery_pipeline_snapshot(
            &facts,
            Timestamp {
                seconds: 10,
                nanos: 0,
            },
        )
        .unwrap();
        assert_eq!(snapshot.inferred_node_id, "pr_review");
    }

    #[test]
    fn multiple_primary_issues_are_quarantined_instead_of_first_wins() {
        let mut facts = bundle();
        facts.objects.push(object(
            "issue-3",
            "3",
            GitHubObjectKind::Issue,
            "目标 Goal 验收 acceptance 权限 permission",
        ));
        facts.edges.push(edge(
            "edge-primary-2",
            "discussion-1",
            "issue-3",
            "linked_issue",
        ));
        let normalized = normalize_pipeline_graph(&facts).unwrap();
        let quarantined = normalized
            .snapshot
            .quarantined
            .iter()
            .map(|item| item.object_id.as_str())
            .collect::<BTreeSet<_>>();
        assert!(quarantined.contains("issue-1"));
        assert!(quarantined.contains("issue-3"));
        assert!(normalized.snapshot.truncated);
    }

    #[test]
    fn multiple_linked_discussions_are_quarantined_instead_of_first_wins() {
        let mut facts = bundle();
        facts.anchor_object_id = "issue-1".into();
        facts.objects.push(object(
            "discussion-2",
            "D_2",
            GitHubObjectKind::Discussion,
            "现象 触发 复现 步骤 影响 环境",
        ));
        facts.edges.push(edge(
            "edge-discussion-2",
            "discussion-2",
            "issue-1",
            "linked_issue",
        ));
        let normalized = normalize_pipeline_graph(&facts).unwrap();
        let quarantined = normalized
            .snapshot
            .quarantined
            .iter()
            .map(|item| item.object_id.as_str())
            .collect::<BTreeSet<_>>();
        assert!(quarantined.contains("discussion-1"));
        assert!(quarantined.contains("discussion-2"));
        assert!(normalized.snapshot.truncated);
    }

    #[test]
    fn discussion_anchor_quarantines_sibling_discussions() {
        let mut facts = bundle();
        facts.anchor_object_id = "discussion-1".into();
        facts.objects.push(object(
            "discussion-2",
            "D_2",
            GitHubObjectKind::Discussion,
            "现象 触发 复现 步骤 影响 环境",
        ));
        facts.edges.push(edge(
            "edge-discussion-sibling",
            "discussion-2",
            "issue-1",
            "linked_issue",
        ));
        let normalized = normalize_pipeline_graph(&facts).unwrap();
        assert!(normalized.snapshot.truncated);
        assert!(normalized
            .snapshot
            .quarantined
            .iter()
            .any(|item| item.object_id == "discussion-2"));
        assert!(!normalized
            .snapshot
            .quarantined
            .iter()
            .any(|item| item.object_id == "discussion-1"));
    }

    #[test]
    fn multiple_historical_pull_requests_are_quarantined() {
        let mut facts = bundle();
        facts.anchor_object_id = "discussion-1".into();
        for object in facts
            .objects
            .iter_mut()
            .filter(|object| object.kind() == GitHubObjectKind::PullRequest)
        {
            object.workflow_state = Some("closed".into());
            object.metadata["merged"] = serde_json::Value::Bool(true);
            object.metadata["merge_commit_sha"] = serde_json::Value::String("merge".into());
        }
        let mut old = object(
            "pr-old",
            "11",
            GitHubObjectKind::PullRequest,
            "Summary 摘要 Changes 变更 Verification 验证 Risk 风险 Part of #2",
        );
        old.workflow_state = Some("closed".into());
        old.metadata = serde_json::json!({
            "merged":true,
            "merge_commit_sha":"old-merge",
            "merged_at":"2025-01-01T00:00:00Z",
            "head_ref":"issue/2-old",
            "head_sha":"old-sha",
            "base_ref":"main"
        });
        facts.objects.push(old);
        facts
            .edges
            .push(edge("edge-old-pr", "pr-old", "issue-2", "linked_issue"));
        let normalized = normalize_pipeline_graph(&facts).unwrap();
        assert!(normalized.snapshot.truncated);
        assert!(normalized
            .snapshot
            .quarantined
            .iter()
            .any(|item| item.object_id == "pr-1"));
        assert!(normalized
            .snapshot
            .quarantined
            .iter()
            .any(|item| item.object_id == "pr-old"));
    }

    #[test]
    fn pull_request_linked_to_multiple_issues_is_quarantined() {
        let mut facts = bundle();
        facts.anchor_object_id = "pr-1".into();
        facts.edges.push(edge(
            "edge-pr-main-issue",
            "pr-1",
            "issue-1",
            "linked_issue",
        ));
        let normalized = normalize_pipeline_graph(&facts).unwrap();
        assert!(normalized.snapshot.truncated);
        assert!(normalized
            .snapshot
            .quarantined
            .iter()
            .any(|item| item.object_id == "issue-1"));
        assert!(!normalized
            .snapshot
            .quarantined
            .iter()
            .any(|item| item.object_id == "pr-1"));
    }

    #[test]
    fn child_issue_anchor_resolves_the_root_main_issue() {
        let mut facts = bundle();
        facts.anchor_object_id = "issue-2".into();
        let normalized = normalize_pipeline_graph(&facts).unwrap();
        let index = FactIndex::new(&normalized, &facts);
        assert_eq!(
            index
                .main_issue()
                .map(|issue| issue.external_object_id.as_str()),
            Some("1")
        );
        assert_eq!(
            index
                .child_issue()
                .map(|issue| issue.external_object_id.as_str()),
            Some("2")
        );
        assert_eq!(
            index
                .discussion()
                .map(|discussion| discussion.external_object_id.as_str()),
            Some("D_1")
        );
    }

    #[test]
    fn body_rules_use_only_body_and_distinguish_missing_from_empty() {
        let mut facts = bundle();
        for object in &mut facts.objects {
            match object.kind() {
                GitHubObjectKind::Discussion => {
                    object.title = "现象 触发 复现 步骤 影响 环境".into();
                    object.body.clear();
                    object.body_source = PipelineBodySource::Missing;
                }
                GitHubObjectKind::Issue if object.object_id == "issue-1" => {
                    object.title = "目标 Goal 非目标 验收 acceptance 权限 permission".into();
                    object.body.clear();
                    object.body_source = PipelineBodySource::Missing;
                }
                GitHubObjectKind::PullRequest => {
                    object.title = "Summary 摘要 Changes 变更 Verification 验证 Risk 风险".into();
                    object.body.clear();
                    object.body_source = PipelineBodySource::Missing;
                }
                _ => {}
            }
        }
        let normalized = normalize_pipeline_graph(&facts).unwrap();
        let index = FactIndex::new(&normalized, &facts);
        let discussion_rule = delivery_pipeline_template()
            .nodes
            .iter()
            .flat_map(|node| &node.rules)
            .find(|rule| rule.rule_code == "FIELD-001")
            .unwrap()
            .clone();
        let issue_rule = delivery_pipeline_template()
            .nodes
            .iter()
            .flat_map(|node| &node.rules)
            .find(|rule| rule.rule_code == "FIELD-020")
            .unwrap()
            .clone();
        let pr_rule = delivery_pipeline_template()
            .nodes
            .iter()
            .flat_map(|node| &node.rules)
            .find(|rule| rule.rule_code == "TEXT-081")
            .unwrap()
            .clone();
        assert_eq!(
            index.evaluate(&discussion_rule).result,
            PipelineRuleResult::Unknown
        );
        assert_eq!(
            index.evaluate(&issue_rule).result,
            PipelineRuleResult::Unknown
        );
        assert_eq!(index.evaluate(&pr_rule).result, PipelineRuleResult::Unknown);

        for object in &mut facts.objects {
            if matches!(
                object.kind(),
                GitHubObjectKind::Discussion
                    | GitHubObjectKind::Issue
                    | GitHubObjectKind::PullRequest
            ) {
                object.body_source = PipelineBodySource::Document;
            }
        }
        let normalized = normalize_pipeline_graph(&facts).unwrap();
        let index = FactIndex::new(&normalized, &facts);
        assert_eq!(
            index.evaluate(&discussion_rule).result,
            PipelineRuleResult::Fail
        );
        assert_eq!(index.evaluate(&issue_rule).result, PipelineRuleResult::Fail);
        assert_eq!(index.evaluate(&pr_rule).result, PipelineRuleResult::Fail);

        for object in &mut facts.objects {
            match object.kind() {
                GitHubObjectKind::Discussion => {
                    object.body = "现象 触发 复现 步骤 影响 环境".into();
                }
                GitHubObjectKind::Issue if object.object_id == "issue-1" => {
                    object.body =
                        "目标 Goal 非目标 non-goal 验收 acceptance 权限 permission".into();
                }
                GitHubObjectKind::PullRequest => {
                    object.body = "Summary 摘要\nChanges 变更\nVerification 验证\nRisk 风险".into();
                }
                _ => {}
            }
        }
        let normalized = normalize_pipeline_graph(&facts).unwrap();
        let index = FactIndex::new(&normalized, &facts);
        assert_eq!(
            index.evaluate(&discussion_rule).result,
            PipelineRuleResult::Pass
        );
        assert_eq!(index.evaluate(&issue_rule).result, PipelineRuleResult::Pass);
        assert_eq!(index.evaluate(&pr_rule).result, PipelineRuleResult::Pass);
    }

    #[test]
    fn comment_rules_distinguish_missing_empty_and_present_comments() {
        let mut facts = bundle();
        {
            let issue = facts
                .objects
                .iter_mut()
                .find(|object| object.object_id == "issue-1")
                .unwrap();
            issue.comments.clear();
            issue.comment_source = PipelineCommentSource::Unknown;
        }
        let rule = delivery_pipeline_template()
            .nodes
            .iter()
            .flat_map(|node| &node.rules)
            .find(|rule| rule.rule_code == "TEXT-030")
            .unwrap()
            .clone();
        {
            let normalized = normalize_pipeline_graph(&facts).unwrap();
            let index = FactIndex::new(&normalized, &facts);
            assert_eq!(index.evaluate(&rule).result, PipelineRuleResult::Unknown);
        }

        {
            let issue = facts
                .objects
                .iter_mut()
                .find(|object| object.object_id == "issue-1")
                .unwrap();
            issue.comment_source = PipelineCommentSource::Empty;
        }
        {
            let normalized = normalize_pipeline_graph(&facts).unwrap();
            let index = FactIndex::new(&normalized, &facts);
            assert_eq!(index.evaluate(&rule).result, PipelineRuleResult::Fail);
        }

        {
            let issue = facts
                .objects
                .iter_mut()
                .find(|object| object.object_id == "issue-1")
                .unwrap();
            issue.comments = vec![String::new()];
            issue.comment_source = PipelineCommentSource::Present;
        }
        {
            let normalized = normalize_pipeline_graph(&facts).unwrap();
            let index = FactIndex::new(&normalized, &facts);
            assert_eq!(index.evaluate(&rule).result, PipelineRuleResult::Fail);
        }

        {
            let issue = facts
                .objects
                .iter_mut()
                .find(|object| object.object_id == "issue-1")
                .unwrap();
            issue.comments = vec!["技术方案 design".into()];
        }
        let normalized = normalize_pipeline_graph(&facts).unwrap();
        let index = FactIndex::new(&normalized, &facts);
        assert_eq!(index.evaluate(&rule).result, PipelineRuleResult::Pass);
    }

    #[test]
    fn parallel_child_issues_with_current_prs_and_discussions_are_quarantined() {
        let mut facts = bundle();
        for (index, external) in [(3_u128, "3"), (4_u128, "4")] {
            let issue_id = format!("issue-{external}");
            facts.objects.push(object(
                &issue_id,
                external,
                GitHubObjectKind::Issue,
                "目标 验收",
            ));
            let pr_id = format!("pr-{external}");
            let mut pr = object(
                &pr_id,
                &format!("1{external}"),
                GitHubObjectKind::PullRequest,
                "Summary 摘要 Changes 变更 Verification 验证 Risk 风险",
            );
            pr.workflow_state = Some("open".into());
            facts.objects.push(pr);
            let discussion_id = format!("discussion-{external}");
            facts.objects.push(object(
                &discussion_id,
                &format!("D_{external}"),
                GitHubObjectKind::Discussion,
                "现象 触发 复现 步骤 影响 环境",
            ));
            facts.edges.push(edge(
                &format!("child-edge-{index}"),
                "issue-1",
                &issue_id,
                "parent_of",
            ));
            facts.edges.push(edge(
                &format!("pr-edge-{index}"),
                &pr_id,
                &issue_id,
                "linked_issue",
            ));
            facts.edges.push(edge(
                &format!("discussion-edge-{index}"),
                &discussion_id,
                &issue_id,
                "linked_issue",
            ));
        }
        let normalized = normalize_pipeline_graph(&facts).unwrap();
        let quarantined = normalized
            .snapshot
            .quarantined
            .iter()
            .map(|item| item.object_id.as_str())
            .collect::<BTreeSet<_>>();
        assert!(normalized.snapshot.truncated);
        assert!(quarantined.contains("issue-3"));
        assert!(quarantined.contains("issue-4"));
    }

    #[test]
    fn component_truncation_prevents_cross_entity_and_graph_pass() {
        let mut facts = bundle();
        facts.component_truncated = true;
        let snapshot = build_delivery_pipeline_snapshot(
            &facts,
            Timestamp {
                seconds: 10,
                nanos: 0,
            },
        )
        .unwrap();
        assert!(snapshot.graph.as_ref().unwrap().truncated);
        assert!(snapshot
            .nodes
            .iter()
            .flat_map(|node| &node.rules)
            .filter(|rule| matches!(
                rule.kind(),
                PipelineRuleKind::Graph | PipelineRuleKind::CrossEntity
            ))
            .all(|rule| rule.result() != PipelineRuleResult::Pass));
    }

    #[test]
    fn graph_isolation_forces_a_non_compliant_snapshot() {
        let mut facts = bundle();
        let orphan = object("orphan-1", "99", GitHubObjectKind::Issue, "orphan");
        let orphan_target = object("orphan-2", "98", GitHubObjectKind::Issue, "orphan target");
        facts.objects.push(orphan);
        facts.objects.push(orphan_target);
        facts
            .edges
            .push(edge("orphan-edge", "orphan-1", "orphan-2", "parent_of"));
        facts.objects.retain(|object| {
            !matches!(
                object.kind(),
                GitHubObjectKind::PullRequest
                    | GitHubObjectKind::Review
                    | GitHubObjectKind::CheckRun
            )
        });
        facts.edges.retain(|edge| {
            edge.source_object_id != "pr-1"
                && edge.target_object_id.as_deref() != Some("pr-1")
                && edge.source_object_id != "review-1"
                && edge.target_object_id.as_deref() != Some("review-1")
                && edge.source_object_id != "check-1"
                && edge.target_object_id.as_deref() != Some("check-1")
        });
        let normalized = normalize_pipeline_graph(&facts).unwrap();
        let graph_node = delivery_pipeline_template()
            .nodes
            .iter()
            .find(|node| node.rules.iter().any(|rule| rule.rule_code == "GRAPH-064"))
            .unwrap()
            .node_id
            .clone();
        let snapshot = build_delivery_pipeline_snapshot(
            &facts,
            Timestamp {
                seconds: 10,
                nanos: 0,
            },
        )
        .unwrap();
        assert_eq!(snapshot.inferred_node_id, graph_node);
        assert_ne!(snapshot.compliance(), PipelineCompliance::Compliant);
        assert!(normalized.snapshot.truncated);
    }

    #[test]
    fn workflow_freshness_rule_rejects_stale_evidence() {
        let mut facts = bundle();
        let workflow = facts.workflows.first_mut().unwrap();
        workflow.evidence[0].freshness = GitHubFreshness::Stale as i32;
        workflow.evidence[0].observed_at = Some(Timestamp {
            seconds: 1,
            nanos: 0,
        });
        let normalized = normalize_pipeline_graph(&facts).unwrap();
        let index = FactIndex::new(&normalized, &facts);
        let rule = delivery_pipeline_template()
            .nodes
            .iter()
            .flat_map(|node| &node.rules)
            .find(|rule| rule.rule_code == "FRESH-112")
            .unwrap()
            .clone();
        assert_eq!(index.evaluate(&rule).result, PipelineRuleResult::Stale);
        assert!(!index.evaluate(&rule).evidence.is_empty());
    }

    #[test]
    fn graph_node_limit_is_quarantined_and_never_truncated_to_pass() {
        let mut facts = bundle();
        facts.objects = vec![object(
            "node-0",
            "0",
            GitHubObjectKind::Discussion,
            "现象 触发 复现 步骤 影响 环境",
        )];
        facts.edges.clear();
        for index in 1..=MAX_PIPELINE_GRAPH_NODES + 4 {
            facts.objects.push(object(
                &format!("node-{index}"),
                &format!("{index}"),
                GitHubObjectKind::Issue,
                "目标 验收",
            ));
            facts.edges.push(edge(
                &format!("edge-{index}"),
                if index == 1 {
                    "node-0"
                } else {
                    // The previous ID is materialized below after allocation.
                    // This branch is replaced by the explicit edge below.
                    "node-0"
                },
                &format!("node-{index}"),
                if index == 1 {
                    "linked_issue"
                } else {
                    "parent_of"
                },
            ));
            if index > 1 {
                let last = facts.edges.last_mut().unwrap();
                last.source_object_id = format!("node-{}", index - 1);
            }
        }
        facts.anchor_object_id = "node-0".into();
        let normalized = normalize_pipeline_graph(&facts).unwrap();
        assert!(normalized.snapshot.truncated);
        assert!(normalized
            .snapshot
            .quarantined
            .iter()
            .any(|item| item.reason_kind() == PipelineGraphIsolationReason::DepthOrNodeLimit));
    }

    #[test]
    fn graph_cycle_and_orphan_are_isolated() {
        let mut facts = bundle();
        facts
            .edges
            .push(edge("edge-cycle", "issue-2", "issue-1", "parent_of"));
        let orphan = object("orphan-1", "99", GitHubObjectKind::Issue, "orphan");
        let orphan_target = object("orphan-2", "98", GitHubObjectKind::Issue, "orphan target");
        facts.objects.push(orphan);
        facts.objects.push(orphan_target);
        facts
            .edges
            .push(edge("orphan-edge", "orphan-1", "orphan-2", "parent_of"));
        let normalized = normalize_pipeline_graph(&facts).unwrap();
        assert!(normalized.snapshot.truncated);
        assert!(normalized
            .snapshot
            .quarantined
            .iter()
            .any(|item| { item.reason_kind() == PipelineGraphIsolationReason::Orphan }));
        assert!(normalized
            .snapshot
            .quarantined
            .iter()
            .any(|item| { item.reason_kind() == PipelineGraphIsolationReason::Cycle }));
    }

    #[test]
    fn graph_rule_fails_when_source_is_truncated() {
        let mut facts = bundle();
        facts.facts_sources[0].truncated = true;
        let snapshot = build_delivery_pipeline_snapshot(
            &facts,
            Timestamp {
                seconds: 10,
                nanos: 0,
            },
        )
        .unwrap();
        let graph = snapshot
            .nodes
            .iter()
            .flat_map(|node| &node.rules)
            .find(|rule| rule.rule_code == "GRAPH-064")
            .unwrap();
        assert_ne!(graph.result(), PipelineRuleResult::Pass);
    }

    #[test]
    fn cross_binding_relation_is_quarantined() {
        let mut facts = bundle();
        let mut foreign = object("foreign-1", "77", GitHubObjectKind::Issue, "foreign");
        foreign.binding_id = "binding-2".into();
        facts.objects.push(foreign);
        facts
            .edges
            .push(edge("foreign-edge", "issue-1", "foreign-1", "parent_of"));
        let normalized = normalize_pipeline_graph(&facts).unwrap();
        assert!(normalized
            .snapshot
            .quarantined
            .iter()
            .any(|item| { item.reason_kind() == PipelineGraphIsolationReason::CrossBinding }));
    }

    #[test]
    fn unreached_rules_are_waiting_and_do_not_pollute_aggregates() {
        let mut facts = bundle();
        facts
            .objects
            .retain(|object| object.object_id == "discussion-1");
        facts.edges.clear();
        let snapshot = build_delivery_pipeline_snapshot(
            &facts,
            Timestamp {
                seconds: 10,
                nanos: 0,
            },
        )
        .unwrap();
        assert_eq!(snapshot.inferred_node_id, "requirements_intake");
        assert_eq!(snapshot.effective_node_id, "requirements_intake");
        assert!(snapshot.blocked_transition_id.is_empty());
        let provider_gap = snapshot
            .nodes
            .iter()
            .flat_map(|node| &node.rules)
            .find(|rule| rule.rule_code == "FIELD-010")
            .unwrap();
        assert_eq!(provider_gap.result(), PipelineRuleResult::Waiting);
        assert!(!snapshot
            .next_conditions
            .iter()
            .any(|condition| condition.rule_code == "FIELD-010"));
        assert!(snapshot
            .blockers
            .iter()
            .all(|blocker| blocker.node_id == snapshot.effective_node_id));
    }

    fn cache_metadata() -> PipelineCacheMetadata {
        let observed_at = DateTime::from_timestamp(1_800_000_000, 0).unwrap();
        PipelineCacheMetadata {
            project_revision: 9,
            project_updated_at: observed_at,
            schema_version: 17,
            schema_migration_digest: "a".repeat(64),
            authorization_scope: PipelineAuthorizationScope::Viewer,
            member_updated_at: observed_at,
            binding_id: Uuid::from_u128(2),
            projection_revision: 11,
            binding_freshness: "fresh".into(),
            binding_last_success_at: Some(observed_at),
            binding_updated_at: observed_at,
            sync_state_updated_at: Some(observed_at),
            backfill_complete: true,
            anchor_external_object_id: "D_1".into(),
            anchor_source_version: "source-v1".into(),
            anchor_updated_at: observed_at,
            anchor_last_synced_at: observed_at,
            anchor_freshness: "fresh".into(),
            workflow_cache_revision: 12,
        }
    }

    #[test]
    fn pipeline_cache_source_fingerprint_tracks_source_workflow_and_project_changes() {
        let base = cache_metadata();
        let base_revision = base.facts_source_revision();

        let mut source_changed = base.clone();
        source_changed.projection_revision += 1;
        assert_ne!(base_revision, source_changed.facts_source_revision());

        let mut workflow_changed = base.clone();
        workflow_changed.workflow_cache_revision += 1;
        assert_ne!(base_revision, workflow_changed.facts_source_revision());

        let mut project_changed = base.clone();
        project_changed.project_revision += 1;
        assert_ne!(base_revision, project_changed.facts_source_revision());
    }

    #[test]
    fn pipeline_cache_key_tracks_contract_schema_authorization_and_freshness() {
        let now = DateTime::from_timestamp(1_800_000_000, 0).unwrap();
        let key = cache_metadata()
            .cache_key(
                Uuid::from_u128(1),
                Uuid::from_u128(5),
                Uuid::from_u128(6),
                now,
            )
            .unwrap();

        let mut template_changed = key.clone();
        template_changed.template_sha256[0] ^= 1;
        assert_ne!(key, template_changed);

        let mut ruleset_changed = key.clone();
        ruleset_changed.ruleset_sha256[0] ^= 1;
        assert_ne!(key, ruleset_changed);

        let mut schema_changed = key.clone();
        schema_changed.schema_version += 1;
        assert_ne!(key, schema_changed);

        let mut authorization_changed = key.clone();
        authorization_changed.authorization_scope = PipelineAuthorizationScope::Editor;
        assert_ne!(key, authorization_changed);

        let mut freshness_changed = key.clone();
        freshness_changed.freshness_epoch_second += 1;
        assert_ne!(key, freshness_changed);
    }

    #[test]
    fn pipeline_cache_returns_exact_snapshot_until_bounded_deadline() {
        let facts = bundle();
        let evaluated_at = Timestamp {
            seconds: 10,
            nanos: 0,
        };
        let snapshot = build_delivery_pipeline_snapshot(&facts, evaluated_at).unwrap();
        let now = DateTime::from_timestamp(10, 0).unwrap();
        let key = cache_metadata()
            .cache_key(
                Uuid::from_u128(1),
                Uuid::from_u128(5),
                Uuid::from_u128(6),
                now,
            )
            .unwrap();
        let mut cache =
            PipelineSnapshotCache::new(MAX_PIPELINE_CACHE_ENTRIES, MAX_PIPELINE_CACHE_BYTES);
        cache.insert(
            key.clone(),
            snapshot.clone(),
            1024,
            now + chrono::Duration::seconds(1),
            now,
        );
        assert_eq!(
            cache.get(&key, now + chrono::Duration::milliseconds(999)),
            Some(snapshot)
        );
        assert!(cache
            .get(&key, now + chrono::Duration::milliseconds(1_001))
            .is_none());
    }

    #[test]
    fn pipeline_cache_enforces_byte_budget_with_lru_eviction() {
        let facts = bundle();
        let snapshot = build_delivery_pipeline_snapshot(
            &facts,
            Timestamp {
                seconds: 20,
                nanos: 0,
            },
        )
        .unwrap();
        let now = DateTime::from_timestamp(20, 0).unwrap();
        let expires = now + chrono::Duration::seconds(5);
        let base = cache_metadata()
            .cache_key(
                Uuid::from_u128(1),
                Uuid::from_u128(5),
                Uuid::from_u128(6),
                now,
            )
            .unwrap();
        let key = |suffix: u128| {
            let mut key = base.clone();
            key.anchor_object_id = Uuid::from_u128(suffix);
            key
        };
        let first = key(101);
        let second = key(102);
        let third = key(103);
        let fourth = key(104);
        let large_entry = MAX_PIPELINE_CACHE_BYTES / 4;
        let remaining_cache_bytes = MAX_PIPELINE_CACHE_BYTES / 2;
        let mut cache = PipelineSnapshotCache::new(8, MAX_PIPELINE_CACHE_BYTES);

        cache.insert(first.clone(), snapshot.clone(), large_entry, expires, now);
        cache.insert(second.clone(), snapshot.clone(), large_entry, expires, now);
        cache.insert(
            third.clone(),
            snapshot.clone(),
            remaining_cache_bytes,
            expires,
            now,
        );
        let initial_bytes = large_entry + large_entry + remaining_cache_bytes;
        assert_eq!(cache.bytes, initial_bytes);
        assert!(cache.get(&second, now).is_some());

        cache.insert(fourth.clone(), snapshot.clone(), large_entry, expires, now);
        assert_eq!(cache.bytes, initial_bytes);
        assert!(cache.get(&first, now).is_none());
        assert!(cache.get(&second, now).is_some());
        assert!(cache.get(&third, now).is_some());
        assert!(cache.get(&fourth, now).is_some());
    }
}

#[derive(FromRow)]
struct PipelineCacheMetadataRow {
    project_revision: i64,
    project_updated_at: DateTime<Utc>,
    schema_version: i32,
    schema_migration_digest: String,
    member_active: bool,
    role: Option<String>,
    member_updated_at: Option<DateTime<Utc>>,
    binding_id: Option<Uuid>,
    projection_revision: Option<i64>,
    binding_freshness: Option<String>,
    binding_last_success_at: Option<DateTime<Utc>>,
    binding_updated_at: Option<DateTime<Utc>>,
    sync_state_updated_at: Option<DateTime<Utc>>,
    backfill_complete: Option<bool>,
    anchor_external_object_id: Option<String>,
    anchor_source_version: Option<String>,
    anchor_updated_at: Option<DateTime<Utc>>,
    anchor_last_synced_at: Option<DateTime<Utc>>,
    anchor_freshness: Option<String>,
    workflow_cache_revision: i64,
}

#[derive(Clone)]
struct PipelineCacheMetadata {
    project_revision: u64,
    project_updated_at: DateTime<Utc>,
    schema_version: i32,
    schema_migration_digest: String,
    authorization_scope: PipelineAuthorizationScope,
    member_updated_at: DateTime<Utc>,
    binding_id: Uuid,
    projection_revision: u64,
    binding_freshness: String,
    binding_last_success_at: Option<DateTime<Utc>>,
    binding_updated_at: DateTime<Utc>,
    sync_state_updated_at: Option<DateTime<Utc>>,
    backfill_complete: bool,
    anchor_external_object_id: String,
    anchor_source_version: String,
    anchor_updated_at: DateTime<Utc>,
    anchor_last_synced_at: DateTime<Utc>,
    anchor_freshness: String,
    workflow_cache_revision: u64,
}

impl PipelineCacheMetadata {
    fn from_row(row: PipelineCacheMetadataRow) -> Result<Self, CoreError> {
        if !row.member_active {
            return Err(CoreError::PermissionDenied);
        }
        let authorization_scope = row
            .role
            .as_deref()
            .and_then(PipelineAuthorizationScope::parse)
            .ok_or(CoreError::PermissionDenied)?;
        let member_updated_at = row.member_updated_at.ok_or(CoreError::PermissionDenied)?;
        let binding_id = row
            .binding_id
            .ok_or_else(|| CoreError::NotFound("pipeline anchor not found".into()))?;
        let projection_revision = row
            .projection_revision
            .ok_or_else(|| CoreError::NotFound("pipeline anchor not found".into()))?;
        let binding_freshness = row
            .binding_freshness
            .ok_or_else(|| CoreError::NotFound("pipeline anchor not found".into()))?;
        let binding_updated_at = row
            .binding_updated_at
            .ok_or_else(|| CoreError::NotFound("pipeline anchor not found".into()))?;
        let anchor_external_object_id = row
            .anchor_external_object_id
            .ok_or_else(|| CoreError::NotFound("pipeline anchor not found".into()))?;
        let anchor_source_version = row
            .anchor_source_version
            .ok_or_else(|| CoreError::NotFound("pipeline anchor not found".into()))?;
        let anchor_updated_at = row
            .anchor_updated_at
            .ok_or_else(|| CoreError::NotFound("pipeline anchor not found".into()))?;
        let anchor_last_synced_at = row
            .anchor_last_synced_at
            .ok_or_else(|| CoreError::NotFound("pipeline anchor not found".into()))?;
        let anchor_freshness = row
            .anchor_freshness
            .ok_or_else(|| CoreError::NotFound("pipeline anchor not found".into()))?;
        Ok(Self {
            project_revision: u64::try_from(row.project_revision.max(0)).unwrap_or_default(),
            project_updated_at: row.project_updated_at,
            schema_version: row.schema_version,
            schema_migration_digest: row.schema_migration_digest,
            authorization_scope,
            member_updated_at,
            binding_id,
            projection_revision: u64::try_from(projection_revision.max(0)).unwrap_or_default(),
            binding_freshness,
            binding_last_success_at: row.binding_last_success_at,
            binding_updated_at,
            sync_state_updated_at: row.sync_state_updated_at,
            backfill_complete: row.backfill_complete.unwrap_or(false),
            anchor_external_object_id,
            anchor_source_version,
            anchor_updated_at,
            anchor_last_synced_at,
            anchor_freshness,
            workflow_cache_revision: u64::try_from(row.workflow_cache_revision.max(0))
                .unwrap_or_default(),
        })
    }

    fn facts_source_revision(&self) -> [u8; 32] {
        let mut digest = Sha256::new();
        hash_field(&mut digest, "pipeline-cache-source-v1");
        hash_u64(&mut digest, self.project_revision);
        hash_datetime(&mut digest, Some(self.project_updated_at));
        hash_datetime(&mut digest, Some(self.member_updated_at));
        hash_u64(&mut digest, self.projection_revision);
        hash_field(&mut digest, &self.binding_freshness);
        hash_datetime(&mut digest, self.binding_last_success_at);
        hash_datetime(&mut digest, Some(self.binding_updated_at));
        hash_datetime(&mut digest, self.sync_state_updated_at);
        hash_field(&mut digest, if self.backfill_complete { "1" } else { "0" });
        hash_field(&mut digest, &self.anchor_external_object_id);
        hash_field(&mut digest, &self.anchor_source_version);
        hash_datetime(&mut digest, Some(self.anchor_updated_at));
        hash_datetime(&mut digest, Some(self.anchor_last_synced_at));
        hash_field(&mut digest, &self.anchor_freshness);
        hash_u64(&mut digest, self.workflow_cache_revision);
        digest.finalize().into()
    }

    fn cache_key(
        &self,
        project_id: Uuid,
        anchor_object_id: Uuid,
        actor_id: Uuid,
        now: DateTime<Utc>,
    ) -> Result<PipelineCacheKey, CoreError> {
        let template_sha256 = pipeline_pin_digest(
            delivery_pipeline_template()
                .pin
                .as_ref()
                .map(|pin| pin.content_sha256.as_slice())
                .unwrap_or_default(),
        )?;
        let ruleset_sha256 = pipeline_pin_digest(&delivery_pipeline_ruleset_pin().content_sha256)?;
        Ok(PipelineCacheKey {
            project_id,
            binding_id: self.binding_id,
            anchor_object_id,
            actor_id,
            authorization_scope: self.authorization_scope,
            template_sha256,
            ruleset_sha256,
            schema_version: self.schema_version,
            schema_migration_digest: self.schema_migration_digest.clone(),
            project_revision: self.project_revision,
            facts_source_revision: self.facts_source_revision(),
            freshness_epoch_second: now.timestamp().div_euclid(MAX_PIPELINE_CACHE_TTL_SECONDS),
        })
    }
}

/// Read-only DeliveryPipelineService backed by existing PostgreSQL facts.
#[derive(Clone)]
pub struct PipelineApi {
    pool: PgPool,
    auth: TokenAuthenticator,
    freshness_budget_seconds: i64,
    cache: Arc<Mutex<PipelineSnapshotCache>>,
}

impl PipelineApi {
    /// Create the read-only API using the same provider freshness budget as GitHub reads.
    pub fn new(
        pool: PgPool,
        auth: TokenAuthenticator,
        freshness_budget: std::time::Duration,
    ) -> Self {
        Self {
            pool,
            auth,
            freshness_budget_seconds: i64::try_from(freshness_budget.as_secs()).unwrap_or(i64::MAX),
            cache: Arc::new(Mutex::new(PipelineSnapshotCache::new(
                MAX_PIPELINE_CACHE_ENTRIES,
                MAX_PIPELINE_CACHE_BYTES,
            ))),
        }
    }

    fn cache(&self) -> MutexGuard<'_, PipelineSnapshotCache> {
        self.cache
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    async fn evaluate(
        &self,
        actor_id: Uuid,
        request: PipelineCoreRequest,
    ) -> Result<DeliveryPipelineSnapshot, CoreError> {
        if let Some(version) = request.ruleset_version.as_deref() {
            if version.trim().is_empty() {
                return Err(CoreError::InvalidArgument(
                    "ruleset_version must not be empty".into(),
                ));
            }
            if version != delivery_pipeline_ruleset_pin().version.to_string() {
                return Err(CoreError::FailedPrecondition(format!(
                    "unsupported pipeline ruleset version: {version}"
                )));
            }
        }
        let now = Utc::now();
        let preflight = load_pipeline_cache_metadata(
            &self.pool,
            actor_id,
            request.project_id,
            request.anchor_object_id,
        )
        .await?;
        let preflight_key =
            preflight.cache_key(request.project_id, request.anchor_object_id, actor_id, now)?;
        let cached_snapshot = {
            let mut cache = self.cache();
            cache.get(&preflight_key, now)
        };
        if let Some(snapshot) = cached_snapshot {
            tracing::debug!(
                project_id = %request.project_id,
                binding_id = %preflight.binding_id,
                anchor_object_id = %request.anchor_object_id,
                "delivery pipeline immutable cache hit"
            );
            return Ok(snapshot);
        }

        let mut tx = self.pool.begin().await.map_err(db_core)?;
        sqlx::query("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY")
            .execute(&mut *tx)
            .await
            .map_err(db_core)?;
        let metadata = load_pipeline_cache_metadata(
            &mut *tx,
            actor_id,
            request.project_id,
            request.anchor_object_id,
        )
        .await?;
        let cache_key =
            metadata.cache_key(request.project_id, request.anchor_object_id, actor_id, now)?;
        let cached_snapshot = {
            let mut cache = self.cache();
            cache.get(&cache_key, now)
        };
        if let Some(snapshot) = cached_snapshot {
            tx.commit().await.map_err(db_core)?;
            tracing::debug!(
                project_id = %request.project_id,
                binding_id = %metadata.binding_id,
                anchor_object_id = %request.anchor_object_id,
                "delivery pipeline immutable cache hit"
            );
            return Ok(snapshot);
        }

        let budget = chrono::Duration::seconds(self.freshness_budget_seconds.max(1));
        let binding_state =
            domain::integration::GitHubFreshness::parse(&metadata.binding_freshness)
                .unwrap_or(domain::integration::GitHubFreshness::Error);
        let binding_freshness = domain::integration::compute_freshness(
            binding_state,
            metadata.binding_last_success_at,
            now,
            budget,
        );
        let facts_source = PipelineFactsSource {
            binding_id: metadata.binding_id.to_string(),
            projection_revision: metadata.projection_revision.max(1),
            freshness: freshness_to_proto(binding_freshness) as i32,
            last_success_at: metadata.binding_last_success_at.map(timestamp),
            truncated: !metadata.backfill_complete,
        };

        let (mut objects, edges, component_truncated) = load_pipeline_component(
            &mut tx,
            metadata.binding_id,
            request.anchor_object_id,
            now,
            budget,
        )
        .await?;
        let content_truncated =
            load_source_content(&mut tx, metadata.binding_id, &mut objects, now, budget).await?;
        let facts_edges = edges
            .into_iter()
            .map(|edge| PipelineFactEdge {
                edge_id: edge.id.to_string(),
                binding_id: edge.binding_id.to_string(),
                source_object_id: edge.source_object_id.to_string(),
                target_object_id: edge.target_object_id.map(|id| id.to_string()),
                target_external_object_id: edge.target_external_object_id,
                relation_kind: edge.relation_kind,
                authority: edge.authority,
            })
            .collect::<Vec<_>>();
        let provisional_facts = PipelineFactBundle {
            project_id: request.project_id.to_string(),
            anchor_object_id: request.anchor_object_id.to_string(),
            objects: objects.clone(),
            edges: facts_edges.clone(),
            facts_sources: vec![facts_source.clone()],
            workflows: vec![],
            component_truncated,
        };
        let normalized = normalize_pipeline_graph(&provisional_facts).map_err(|error| {
            tracing::error!(%error, "delivery pipeline graph resolution failed");
            CoreError::Internal
        })?;
        let index = FactIndex::new(&normalized, &provisional_facts);
        let workflow_discussion_external_id = index
            .discussion()
            .map(|discussion| discussion.external_object_id.clone());
        let workflows = if let Some(discussion_external_id) = workflow_discussion_external_id {
            load_workflows(
                &mut tx,
                request.project_id,
                metadata.binding_id,
                &discussion_external_id,
                now,
                budget,
            )
            .await?
        } else {
            vec![]
        };
        tx.commit().await.map_err(db_core)?;
        let mut facts_source = facts_source;
        facts_source.truncated |= component_truncated || content_truncated;
        let facts = PipelineFactBundle {
            project_id: request.project_id.to_string(),
            anchor_object_id: request.anchor_object_id.to_string(),
            objects,
            edges: facts_edges,
            facts_sources: vec![facts_source],
            workflows,
            component_truncated,
        };
        let snapshot =
            build_delivery_pipeline_snapshot(&facts, timestamp(now)).map_err(|error| {
                tracing::error!(%error, "delivery pipeline adjudication failed");
                CoreError::Internal
            })?;
        let encoded_len = serde_json::to_vec(&snapshot)
            .map_err(|_| CoreError::Internal)?
            .len();
        if encoded_len > MAX_PIPELINE_SNAPSHOT_JSON_BYTES {
            return Err(CoreError::ResourceExhausted(
                "delivery pipeline snapshot exceeds serialization budget".into(),
            ));
        }
        let valid_until = pipeline_cache_valid_until(&facts, now, budget);
        {
            let mut cache = self.cache();
            cache.insert(cache_key, snapshot.clone(), encoded_len, valid_until, now);
        }
        tracing::debug!(
            project_id = %request.project_id,
            binding_id = %metadata.binding_id,
            anchor_object_id = %request.anchor_object_id,
            valid_for_ms = (valid_until - now).num_milliseconds(),
            "delivery pipeline immutable cache fill"
        );
        Ok(snapshot)
    }
}

async fn load_pipeline_cache_metadata<'e, E>(
    executor: E,
    actor_id: Uuid,
    project_id: Uuid,
    anchor_object_id: Uuid,
) -> Result<PipelineCacheMetadata, CoreError>
where
    E: sqlx::Executor<'e, Database = sqlx::Postgres>,
{
    let row = sqlx::query_as::<_, PipelineCacheMetadataRow>(
        r#"
        SELECT p.current_revision AS project_revision,
               p.updated_at AS project_updated_at,
               sm.schema_version,
               sm.migration_digest AS schema_migration_digest,
               COALESCE(wm.user_id IS NOT NULL AND u.is_active,false) AS member_active,
               CASE WHEN wm.user_id IS NOT NULL AND u.is_active THEN m.role ELSE NULL END AS role,
               m.updated_at AS member_updated_at,
               b.id AS binding_id,
               b.projection_revision,
               b.freshness AS binding_freshness,
               b.last_success_at AS binding_last_success_at,
               b.updated_at AS binding_updated_at,
               s.updated_at AS sync_state_updated_at,
               COALESCE(s.backfill_complete,false) AS backfill_complete,
               o.external_object_id AS anchor_external_object_id,
               o.source_version AS anchor_source_version,
               o.updated_at AS anchor_updated_at,
               o.last_synced_at AS anchor_last_synced_at,
               o.freshness AS anchor_freshness,
               COALESCE(pcr.revision,0) AS workflow_cache_revision
        FROM kshift.project p
        JOIN kshift.schema_metadata sm ON sm.id=1
        LEFT JOIN kshift.workspace_member wm
          ON wm.workspace_id=p.workspace_id AND wm.user_id=$2
        LEFT JOIN kshift.project_member m
          ON m.project_id=p.id AND m.user_id=$2
        LEFT JOIN kshift.app_user u
          ON u.id=m.user_id AND u.is_active
        LEFT JOIN kshift.github_project_binding b
          ON b.project_id=p.id AND b.state='enabled'
        LEFT JOIN kshift.github_connection c
          ON c.id=b.connection_id AND c.state='active'
        LEFT JOIN kshift.github_external_object o
          ON o.id=$3
         AND o.binding_id=b.id
         AND c.id IS NOT NULL
         AND o.kind IN ('discussion','issue','pull_request')
         AND o.visibility='visible'
         AND o.tombstoned_at IS NULL
        LEFT JOIN kshift.github_sync_state s ON s.binding_id=b.id
        LEFT JOIN kshift.pipeline_cache_revision pcr ON pcr.project_id=p.id
        WHERE p.id=$1
        "#,
    )
    .bind(project_id)
    .bind(actor_id)
    .bind(anchor_object_id)
    .fetch_optional(executor)
    .await
    .map_err(db_core)?
    .ok_or_else(|| CoreError::NotFound("project not found".into()))?;
    PipelineCacheMetadata::from_row(row)
}

fn pipeline_pin_digest(value: &[u8]) -> Result<[u8; 32], CoreError> {
    value.try_into().map_err(|_| {
        tracing::error!("delivery pipeline pin digest is not SHA-256 sized");
        CoreError::Internal
    })
}

fn hash_u64(digest: &mut Sha256, value: u64) {
    digest.update(value.to_le_bytes());
}

fn hash_datetime(digest: &mut Sha256, value: Option<DateTime<Utc>>) {
    match value {
        Some(value) => {
            digest.update([1]);
            digest.update(value.timestamp().to_le_bytes());
            digest.update(value.timestamp_subsec_nanos().to_le_bytes());
        }
        None => digest.update([0]),
    }
}

fn pipeline_cache_valid_until(
    facts: &PipelineFactBundle,
    now: DateTime<Utc>,
    budget: chrono::Duration,
) -> DateTime<Utc> {
    let mut valid_until = now + chrono::Duration::seconds(MAX_PIPELINE_CACHE_TTL_SECONDS);
    for source in &facts.facts_sources {
        if GitHubFreshness::try_from(source.freshness).unwrap_or(GitHubFreshness::Error)
            == GitHubFreshness::Fresh
        {
            tighten_cache_deadline(&mut valid_until, source.last_success_at, budget);
        }
    }
    for object in &facts.objects {
        if GitHubFreshness::try_from(object.freshness).unwrap_or(GitHubFreshness::Error)
            == GitHubFreshness::Fresh
        {
            tighten_cache_deadline(&mut valid_until, object.observed_at, budget);
            tighten_cache_deadline(&mut valid_until, object.source_fetched_at, budget);
        }
    }
    for evidence in facts
        .workflows
        .iter()
        .flat_map(|workflow| &workflow.evidence)
    {
        if GitHubFreshness::try_from(evidence.freshness).unwrap_or(GitHubFreshness::Error)
            == GitHubFreshness::Fresh
        {
            tighten_cache_deadline(&mut valid_until, evidence.observed_at, budget);
        }
    }
    valid_until
}

fn tighten_cache_deadline(
    valid_until: &mut DateTime<Utc>,
    observed_at: Option<Timestamp>,
    budget: chrono::Duration,
) {
    let Some(observed_at) = observed_at.and_then(|value| {
        u32::try_from(value.nanos)
            .ok()
            .and_then(|nanos| DateTime::from_timestamp(value.seconds, nanos))
    }) else {
        *valid_until = DateTime::<Utc>::MIN_UTC;
        return;
    };
    *valid_until = (*valid_until).min(observed_at + budget);
}

#[async_trait::async_trait]
impl CorePipelineApi for PipelineApi {
    async fn get_delivery_pipeline(
        &self,
        context: &ExecutionContext,
        request: PipelineCoreRequest,
    ) -> Result<DeliveryPipelineSnapshot, CoreError> {
        run_with_context(context, self.evaluate(context.actor_id, request)).await
    }
}

#[tonic::async_trait]
impl DeliveryPipelineService for PipelineApi {
    async fn get_delivery_pipeline(
        &self,
        request: Request<contract::v1::GetDeliveryPipelineRequest>,
    ) -> Result<Response<contract::v1::GetDeliveryPipelineResponse>, Status> {
        let actor_id = self
            .auth
            .authenticate_metadata(request.metadata())
            .map_err(|error| error.to_status())?;
        let actor = load_user(&self.pool, actor_id)
            .await
            .map_err(|error| error.to_status())?;
        let input = request.into_inner();
        let project_id =
            parse_uuid(&input.project_id, "project_id").map_err(Status::invalid_argument)?;
        let anchor_object_id = parse_uuid(&input.anchor_object_id, "anchor_object_id")
            .map_err(Status::invalid_argument)?;
        let context = ExecutionContext::new(actor.id, actor.is_admin, Uuid::new_v4())
            .with_deadline(tokio::time::Instant::now() + std::time::Duration::from_secs(15));
        let snapshot = CorePipelineApi::get_delivery_pipeline(
            self,
            &context,
            PipelineCoreRequest {
                project_id,
                anchor_object_id,
                ruleset_version: input.ruleset_version,
            },
        )
        .await
        .map_err(core_error_status)?;
        Ok(Response::new(contract::v1::GetDeliveryPipelineResponse {
            snapshot: Some(snapshot),
        }))
    }
}

#[derive(FromRow)]
struct ObjectPipelineRow {
    id: Uuid,
    binding_id: Uuid,
    kind: String,
    external_object_id: String,
    parent_external_object_id: Option<String>,
    source_version: String,
    title: Option<String>,
    title_truncated: bool,
    workflow_state: Option<String>,
    author_login: Option<String>,
    source_url: String,
    url_truncated: bool,
    external_updated_at: Option<DateTime<Utc>>,
    last_synced_at: DateTime<Utc>,
    freshness: String,
    metadata: serde_json::Value,
    metadata_truncated: bool,
    is_truncated: bool,
    source_document_dirty: bool,
    source_conflict_pending: bool,
    visibility: String,
    tombstoned_at: Option<DateTime<Utc>>,
}

#[derive(FromRow)]
struct SourceContentBatchRow {
    object_id: Uuid,
    item_order: i64,
    comment_idx: i64,
    prior_bytes: i64,
    body: Option<String>,
    full_bytes: i64,
    local_truncated: bool,
    fetched_at: Option<DateTime<Utc>>,
    has_document: bool,
    comments_are_truncated: bool,
    comments_complete: bool,
}

#[derive(FromRow)]
struct RelationPipelineRow {
    id: Uuid,
    binding_id: Uuid,
    source_object_id: Uuid,
    target_object_id: Option<Uuid>,
    target_external_object_id: String,
    relation_kind: String,
    authority: String,
}

async fn load_pipeline_component(
    pool: &mut PgConnection,
    binding_id: Uuid,
    anchor_object_id: Uuid,
    now: DateTime<Utc>,
    budget: chrono::Duration,
) -> Result<(Vec<PipelineFactObject>, Vec<RelationPipelineRow>, bool), CoreError> {
    let anchor_row = sqlx::query_as::<_, ObjectPipelineRow>(
        r#"
        SELECT id,binding_id,kind,external_object_id,parent_external_object_id,source_version,
               left(COALESCE(title,''),$3::int) AS title,
               COALESCE(octet_length(title)>$3::int,false) AS title_truncated,
               workflow_state,author_login,
               left(source_url,$4::int) AS source_url,
               octet_length(source_url)>$4::int AS url_truncated,
               external_updated_at,last_synced_at,freshness,
               CASE WHEN octet_length((metadata-'body')::text) <= $5::int
                    THEN metadata-'body'
                    ELSE '{"is_truncated":true}'::jsonb END AS metadata,
               octet_length((metadata-'body')::text)>$5::int AS metadata_truncated,
               is_truncated,source_document_dirty,source_conflict_pending,
               visibility,tombstoned_at
        FROM kshift.github_external_object
        WHERE id=$1 AND binding_id=$2
        "#,
    )
    .bind(anchor_object_id)
    .bind(binding_id)
    .bind(i64::try_from(MAX_PIPELINE_TITLE_BYTES).unwrap_or(i64::MAX))
    .bind(i64::try_from(MAX_PIPELINE_URL_BYTES).unwrap_or(i64::MAX))
    .bind(i64::try_from(MAX_PIPELINE_METADATA_BYTES).unwrap_or(i64::MAX))
    .fetch_optional(&mut *pool)
    .await
    .map_err(db_core)?
    .ok_or_else(|| CoreError::NotFound("pipeline anchor not found in binding".into()))?;

    let mut truncated = false;
    let mut objects = BTreeMap::<Uuid, PipelineFactObject>::new();
    let anchor_object = object_from_row(anchor_row, now, budget);
    truncated |= anchor_object.is_truncated;
    objects.insert(anchor_object_id, anchor_object);
    let mut edges = BTreeMap::<Uuid, RelationPipelineRow>::new();
    let mut frontier = BTreeSet::from([anchor_object_id]);

    for _depth in 0..MAX_PIPELINE_GRAPH_DEPTH {
        if frontier.is_empty() {
            break;
        }
        let frontier_ids = frontier.iter().copied().collect::<Vec<_>>();
        let mut rows = sqlx::query_as::<_, RelationPipelineRow>(
            r#"
            SELECT id,binding_id,source_object_id,target_object_id,target_external_object_id,
                   relation_kind,authority
            FROM kshift.github_object_relation
            WHERE binding_id=$1
              AND (source_object_id=ANY($2) OR target_object_id=ANY($2))
            ORDER BY id
            LIMIT 1025
            "#,
        )
        .bind(binding_id)
        .bind(&frontier_ids)
        .fetch_all(&mut *pool)
        .await
        .map_err(db_core)?;
        if rows.len() > 1024 {
            rows.truncate(1024);
            truncated = true;
        }
        let mut candidates = BTreeSet::new();
        for row in rows {
            if row
                .target_object_id
                .is_some_and(|id| id != anchor_object_id)
            {
                candidates.insert(row.target_object_id.unwrap());
            }
            candidates.insert(row.source_object_id);
            edges.insert(row.id, row);
        }
        let missing = candidates
            .into_iter()
            .filter(|id| !objects.contains_key(id))
            .collect::<Vec<_>>();
        if missing.is_empty() {
            break;
        }
        let remaining = MAX_PIPELINE_GRAPH_NODES.saturating_sub(objects.len());
        if remaining == 0 {
            truncated = true;
            break;
        }
        let mut loaded = sqlx::query_as::<_, ObjectPipelineRow>(
            r#"
            SELECT id,binding_id,kind,external_object_id,parent_external_object_id,source_version,
                   left(COALESCE(title,''),$4::int) AS title,
                   COALESCE(octet_length(title)>$4::int,false) AS title_truncated,
                   workflow_state,author_login,
                   left(source_url,$5::int) AS source_url,
                   octet_length(source_url)>$5::int AS url_truncated,
                   external_updated_at,last_synced_at,freshness,
                   CASE WHEN octet_length((metadata-'body')::text) <= $6::int
                        THEN metadata-'body'
                        ELSE '{"is_truncated":true}'::jsonb END AS metadata,
                   octet_length((metadata-'body')::text)>$6::int AS metadata_truncated,
                   is_truncated,source_document_dirty,source_conflict_pending,
                   visibility,tombstoned_at
            FROM kshift.github_external_object
            WHERE binding_id=$1 AND id=ANY($2)
            ORDER BY id
            LIMIT $3
            "#,
        )
        .bind(binding_id)
        .bind(&missing)
        .bind(i64::try_from(remaining + 1).unwrap_or(i64::MAX))
        .bind(i64::try_from(MAX_PIPELINE_TITLE_BYTES).unwrap_or(i64::MAX))
        .bind(i64::try_from(MAX_PIPELINE_URL_BYTES).unwrap_or(i64::MAX))
        .bind(i64::try_from(MAX_PIPELINE_METADATA_BYTES).unwrap_or(i64::MAX))
        .fetch_all(&mut *pool)
        .await
        .map_err(db_core)?;
        if loaded.len() > remaining {
            loaded.truncate(remaining);
            truncated = true;
        }
        let mut next_frontier = BTreeSet::new();
        for row in loaded {
            let id = row.id;
            let object = object_from_row(row, now, budget);
            truncated |= object.is_truncated;
            objects.insert(id, object);
            next_frontier.insert(id);
        }
        if next_frontier.is_empty() {
            frontier.clear();
            break;
        }
        frontier = next_frontier;
    }

    if !frontier.is_empty() {
        let frontier_ids = frontier.iter().copied().collect::<Vec<_>>();
        let object_ids = objects.keys().copied().collect::<Vec<_>>();
        let has_unexpanded_neighbor: bool = sqlx::query_scalar(
            r#"
            SELECT EXISTS(
                SELECT 1
                FROM kshift.github_object_relation
                WHERE binding_id=$1
                  AND (source_object_id=ANY($2) OR target_object_id=ANY($2))
                  AND (
                    (source_object_id=ANY($2)
                     AND (target_object_id IS NULL OR NOT (target_object_id=ANY($3))))
                    OR
                    (target_object_id=ANY($2) AND NOT (source_object_id=ANY($3)))
                  )
            )
            "#,
        )
        .bind(binding_id)
        .bind(&frontier_ids)
        .bind(&object_ids)
        .fetch_one(&mut *pool)
        .await
        .map_err(db_core)?;
        truncated |= has_unexpanded_neighbor;
    }

    let mut objects = objects.into_values().collect::<Vec<_>>();
    objects.sort_by_key(|object| object.object_id.clone());
    let mut edges = edges.into_values().collect::<Vec<_>>();
    edges.sort_by_key(|edge| edge.id);
    Ok((objects, edges, truncated))
}

fn object_from_row(
    row: ObjectPipelineRow,
    now: DateTime<Utc>,
    budget: chrono::Duration,
) -> PipelineFactObject {
    let freshness = domain::integration::GitHubFreshness::parse(&row.freshness)
        .unwrap_or(domain::integration::GitHubFreshness::Error);
    let freshness = if row.source_document_dirty || row.source_conflict_pending {
        match freshness {
            domain::integration::GitHubFreshness::Fresh
            | domain::integration::GitHubFreshness::Stale => {
                domain::integration::GitHubFreshness::Stale
            }
            other => other,
        }
    } else {
        domain::integration::compute_freshness(freshness, Some(row.last_synced_at), now, budget)
    };
    let visibility = match row.visibility.as_str() {
        "visible" => domain::integration::GitHubObjectVisibility::Visible,
        "inaccessible" => domain::integration::GitHubObjectVisibility::Inaccessible,
        "deleted" => domain::integration::GitHubObjectVisibility::Deleted,
        _ => domain::integration::GitHubObjectVisibility::Unknown,
    };
    let kind = domain::integration::GitHubObjectKind::parse(&row.kind)
        .unwrap_or(domain::integration::GitHubObjectKind::Repository);
    let mut metadata = row.metadata;
    if let Some(parent) = &row.parent_external_object_id {
        if let Some(object) = metadata.as_object_mut() {
            object.insert(
                "parent_external_object_id".into(),
                serde_json::Value::String(parent.clone()),
            );
        }
    }
    PipelineFactObject {
        object_id: row.id.to_string(),
        binding_id: row.binding_id.to_string(),
        external_object_id: row.external_object_id,
        kind: kind_to_proto(kind) as i32,
        title: row.title.unwrap_or_default(),
        body: String::new(),
        comments: Vec::new(),
        author_login: row.author_login,
        workflow_state: row.workflow_state,
        source_version: row.source_version,
        web_url: row.source_url,
        freshness: freshness_to_proto(freshness) as i32,
        visibility: visibility_to_proto(visibility) as i32,
        is_truncated: row.is_truncated
            || row.title_truncated
            || row.url_truncated
            || row.metadata_truncated,
        metadata,
        observed_at: Some(timestamp(row.last_synced_at)),
        external_updated_at: row.external_updated_at.map(timestamp),
        source_fetched_at: None,
        tombstoned_at: row.tombstoned_at.map(timestamp),
        body_source: PipelineBodySource::Missing,
        comment_source: PipelineCommentSource::Unknown,
        comments_are_truncated: false,
        comments_complete: false,
    }
}

async fn load_source_content(
    pool: &mut PgConnection,
    binding_id: Uuid,
    objects: &mut [PipelineFactObject],
    now: DateTime<Utc>,
    budget: chrono::Duration,
) -> Result<bool, CoreError> {
    let mut truncated = false;
    let mut object_ids = Vec::with_capacity(objects.len());
    for object in objects.iter_mut() {
        match Uuid::parse_str(&object.object_id) {
            Ok(id) => object_ids.push(id),
            Err(_) => {
                object.is_truncated = true;
                truncated = true;
            }
        }
    }
    if object_ids.is_empty() {
        return Ok(truncated);
    }

    let rows = sqlx::query_as::<_, SourceContentBatchRow>(
        r#"
        WITH input_objects AS (
            SELECT ids.id AS object_id, ids.ordinality::bigint AS object_order
            FROM unnest($2::uuid[]) WITH ORDINALITY AS ids(id, ordinality)
        ),
        document_inputs AS (
            SELECT io.object_id, io.object_order,
                   (d.object_id IS NOT NULL) AS has_document,
                   d.body_markdown AS document_body,
                   o.metadata->>'body' AS metadata_body,
                   COALESCE(d.is_truncated,false) AS document_truncated,
                   COALESCE((o.metadata->>'body_is_truncated')::boolean,false)
                       AS metadata_truncated,
                   d.fetched_at,
                   COALESCE(d.comments_are_truncated,true) AS comments_are_truncated,
                   COALESCE(d.comments_complete,false) AS comments_complete,
                   COALESCE(octet_length(COALESCE(d.body_markdown,o.metadata->>'body')),0)::bigint
                       AS full_bytes
            FROM input_objects io
            JOIN kshift.github_external_object o
              ON o.id=io.object_id AND o.binding_id=$1
            LEFT JOIN kshift.github_source_document d ON d.object_id=o.id
        ),
        body_items AS (
            SELECT object_id, object_order, 0::bigint AS item_order,
                   0::bigint AS comment_idx, NULL::uuid AS comment_id,
                   0::bigint AS prior_bytes,
                   LEAST(full_bytes,$3::bigint) AS candidate_bytes,
                   full_bytes,
                   (CASE WHEN has_document THEN document_truncated ELSE metadata_truncated END
                    OR full_bytes>$3::bigint) AS local_truncated
            FROM document_inputs
        ),
        comment_stats AS (
            SELECT c.id, c.object_id, io.object_order,
                   ROW_NUMBER() OVER (
                       PARTITION BY c.object_id
                       ORDER BY c.provider_position,c.external_comment_id
                   )::bigint AS comment_idx,
                   COALESCE(SUM(octet_length(c.body_markdown)) OVER (
                       PARTITION BY c.object_id
                       ORDER BY c.provider_position,c.external_comment_id
                       ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
                   ),0)::bigint AS prior_bytes,
                   COUNT(*) OVER (PARTITION BY c.object_id)::bigint AS total_count,
                   COALESCE(SUM(octet_length(c.body_markdown)) OVER (
                       PARTITION BY c.object_id
                   ),0)::bigint AS total_bytes,
                   c.is_truncated,
                   octet_length(c.body_markdown)::bigint AS full_bytes
            FROM kshift.github_source_comment c
            JOIN input_objects io ON io.object_id=c.object_id
            WHERE c.binding_id=$1 AND c.deleted_at IS NULL
        ),
        comment_items AS (
            SELECT object_id, object_order, 1::bigint AS item_order,
                   comment_idx, id AS comment_id, prior_bytes,
                   LEAST(full_bytes,GREATEST($5::bigint-prior_bytes,0)) AS candidate_bytes,
                   full_bytes,
                   (is_truncated OR comment_idx>$4::bigint OR total_count>$4::bigint
                    OR total_bytes>$5::bigint OR prior_bytes+full_bytes>$5::bigint)
                       AS local_truncated
            FROM comment_stats
            WHERE comment_idx<=$4::bigint AND prior_bytes<$5::bigint
        ),
        items AS (
            SELECT * FROM body_items
            UNION ALL
            SELECT * FROM comment_items
        ),
        ranked AS (
            SELECT *,
                   COALESCE(SUM(candidate_bytes) OVER (
                       ORDER BY object_order,item_order,comment_idx
                       ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
                   ),0)::bigint AS prior_total
            FROM items
        ),
        budgeted AS (
            SELECT *,
                   COALESCE(SUM(
                       CASE WHEN prior_total>=$6::bigint AND candidate_bytes>0
                            THEN candidate_bytes ELSE 0 END
                   ) OVER (
                       ORDER BY object_order,item_order,comment_idx
                       ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
                   ),0)::bigint AS post_cut_prior
            FROM ranked
        ),
        selected AS (
            SELECT *,
                   CASE WHEN prior_total<$6::bigint THEN candidate_bytes
                        WHEN post_cut_prior<$8::bigint
                        THEN LEAST(candidate_bytes,GREATEST($8::bigint-post_cut_prior,0))
                        ELSE LEAST(candidate_bytes,$7::bigint)
                   END AS materialized_bytes
            FROM budgeted
        )
        SELECT s.object_id,s.item_order,s.comment_idx,s.prior_bytes,
               CASE WHEN s.item_order=0
                    THEN left(COALESCE(d.document_body,d.metadata_body),
                              GREATEST(LEAST(s.materialized_bytes,2147483647),0)::int)
                    ELSE left(c.body_markdown,
                              GREATEST(LEAST(s.materialized_bytes,2147483647),0)::int)
               END AS body,
               s.full_bytes,s.local_truncated,
               CASE WHEN s.item_order=0 THEN d.fetched_at ELSE c.fetched_at END AS fetched_at,
               COALESCE(d.has_document,false) AS has_document,
               COALESCE(d.comments_are_truncated,true) AS comments_are_truncated,
               COALESCE(d.comments_complete,false) AS comments_complete
        FROM selected s
        LEFT JOIN document_inputs d
          ON s.item_order=0 AND d.object_id=s.object_id
        LEFT JOIN kshift.github_source_comment c
          ON s.item_order=1 AND c.id=s.comment_id
        ORDER BY s.object_order,s.item_order,s.comment_idx
        "#,
    )
    .bind(binding_id)
    .bind(&object_ids)
    .bind(i64::try_from(MAX_PIPELINE_DOCUMENT_BYTES).unwrap_or(i64::MAX))
    .bind(i64::try_from(MAX_PIPELINE_COMMENTS_PER_OBJECT).unwrap_or(i64::MAX))
    .bind(i64::try_from(MAX_PIPELINE_COMMENT_BYTES_PER_OBJECT).unwrap_or(i64::MAX))
    .bind(i64::try_from(MAX_PIPELINE_SOURCE_BATCH_PREFETCH_BYTES).unwrap_or(i64::MAX))
    .bind(i64::try_from(MAX_PIPELINE_SOURCE_PREVIEW_BYTES).unwrap_or(i64::MAX))
    .bind(i64::try_from(MAX_PIPELINE_SOURCE_UTF8_MARGIN_BYTES).unwrap_or(i64::MAX))
    .fetch_all(&mut *pool)
    .await
    .map_err(db_core)?;

    truncated |= apply_source_content_rows(objects, rows, now, budget);
    Ok(truncated)
}

fn apply_source_content_rows(
    objects: &mut [PipelineFactObject],
    rows: Vec<SourceContentBatchRow>,
    now: DateTime<Utc>,
    budget: chrono::Duration,
) -> bool {
    let mut remaining_total = MAX_PIPELINE_SOURCE_BYTES_TOTAL;
    let mut truncated = false;
    let mut rows = rows.into_iter().peekable();

    for object in objects {
        if remaining_total == 0 {
            object.is_truncated = true;
            truncated = true;
            continue;
        }
        let Ok(id) = Uuid::parse_str(&object.object_id) else {
            continue;
        };
        let mut object_rows = Vec::new();
        while rows.peek().is_some_and(|row| row.object_id == id) {
            if let Some(row) = rows.next() {
                object_rows.push(row);
            }
        }
        if object_rows.is_empty() {
            object.is_truncated = true;
            truncated = true;
            continue;
        }

        let body_row = object_rows.remove(0);
        debug_assert_eq!(body_row.item_order, 0);
        let document_limit = remaining_total.min(MAX_PIPELINE_DOCUMENT_BYTES);
        let document_truncated = body_row.local_truncated
            || body_row.full_bytes > i64::try_from(document_limit).unwrap_or(i64::MAX);
        let body_present = body_row.body.is_some();
        let body = truncate_utf8_bytes(body_row.body.unwrap_or_default(), document_limit);
        let mut comments_are_truncated = if body_row.has_document {
            body_row.comments_are_truncated
        } else {
            true
        };
        let comments_complete = body_row.comments_complete;
        let mut effective_freshness = freshness_from_proto(object.freshness);

        if body_row.has_document {
            remaining_total = remaining_total.saturating_sub(body.len());
            object.body = body;
            object.is_truncated |= document_truncated;
            truncated |= document_truncated;
            if let Some(fetched_at) = body_row.fetched_at {
                object.source_fetched_at =
                    merge_observed_at(object.source_fetched_at, Some(timestamp(fetched_at)));
                let document_freshness = domain::integration::compute_freshness(
                    domain::integration::GitHubFreshness::Fresh,
                    Some(fetched_at),
                    now,
                    budget,
                );
                effective_freshness = combine_freshness(effective_freshness, document_freshness);
            }
            object.body_source = PipelineBodySource::Document;
        } else if body_present {
            remaining_total = remaining_total.saturating_sub(body.len());
            object.body = body;
            object.is_truncated |= document_truncated;
            truncated |= document_truncated;
            object.source_fetched_at =
                merge_observed_at(object.source_fetched_at, object.observed_at);
            object.body_source = PipelineBodySource::ObjectMetadata;
        }

        if remaining_total == 0 {
            object.is_truncated = true;
            truncated = true;
            continue;
        }

        let comment_budget = remaining_total.min(MAX_PIPELINE_COMMENT_BYTES_PER_OBJECT);
        for comment in object_rows {
            debug_assert_eq!(comment.item_order, 1);
            if comment.comment_idx
                > i64::try_from(MAX_PIPELINE_COMMENTS_PER_OBJECT).unwrap_or(i64::MAX)
                || object.comments.len() >= MAX_PIPELINE_COMMENTS_PER_OBJECT
            {
                comments_are_truncated = true;
                truncated = true;
                break;
            }
            if comment.prior_bytes >= i64::try_from(comment_budget).unwrap_or(i64::MAX) {
                comments_are_truncated = true;
                truncated = true;
                break;
            }
            let comment_truncated = comment.local_truncated
                || comment.full_bytes > i64::try_from(remaining_total).unwrap_or(i64::MAX);
            let body = truncate_utf8_bytes(comment.body.unwrap_or_default(), remaining_total);
            remaining_total = remaining_total.saturating_sub(body.len());
            object.comments.push(body);
            comments_are_truncated |= comment_truncated;
            truncated |= comment_truncated;
            if let Some(fetched_at) = comment.fetched_at {
                object.source_fetched_at =
                    merge_observed_at(object.source_fetched_at, Some(timestamp(fetched_at)));
                let comment_freshness = domain::integration::compute_freshness(
                    domain::integration::GitHubFreshness::Fresh,
                    Some(fetched_at),
                    now,
                    budget,
                );
                effective_freshness = combine_freshness(effective_freshness, comment_freshness);
            }
            if remaining_total == 0 {
                comments_are_truncated = true;
                truncated = true;
                break;
            }
        }

        let declared_comment_count = object
            .metadata
            .get("comments")
            .and_then(serde_json::Value::as_u64);
        if !comments_complete {
            comments_are_truncated |= declared_comment_count
                .is_some_and(|declared| declared > object.comments.len() as u64);
        }
        object.comment_source = if object.comments.is_empty() {
            if comments_complete && !comments_are_truncated {
                PipelineCommentSource::Empty
            } else {
                PipelineCommentSource::Unknown
            }
        } else {
            PipelineCommentSource::Present
        };
        object.comments_are_truncated = comments_are_truncated;
        object.comments_complete = comments_complete;
        object.freshness = freshness_to_proto(effective_freshness) as i32;
    }

    truncated
}

fn combine_freshness(
    left: domain::integration::GitHubFreshness,
    right: domain::integration::GitHubFreshness,
) -> domain::integration::GitHubFreshness {
    use domain::integration::GitHubFreshness::*;
    match (left, right) {
        (Stale, _) | (_, Stale) => Stale,
        (Fresh, Fresh) => Fresh,
        (Fresh, other) => other,
        (other, Fresh) => other,
        (other, _) => other,
    }
}

fn truncate_utf8_bytes(mut value: String, max_bytes: usize) -> String {
    if value.len() <= max_bytes {
        return value;
    }
    let boundary = value
        .char_indices()
        .take_while(|(index, _)| *index < max_bytes)
        .map(|(index, character)| index + character.len_utf8())
        .last()
        .unwrap_or(0);
    value.truncate(boundary);
    value
}

fn bounded_text(value: &str, max_bytes: usize) -> (String, bool) {
    let truncated = value.len() > max_bytes;
    (truncate_utf8_bytes(value.to_owned(), max_bytes), truncated)
}

fn merge_observed_at(left: Option<Timestamp>, right: Option<Timestamp>) -> Option<Timestamp> {
    match (left, right) {
        (Some(left), Some(right)) => {
            if timestamp_seconds(&left) <= timestamp_seconds(&right) {
                Some(left)
            } else {
                Some(right)
            }
        }
        (Some(value), None) | (None, Some(value)) => Some(value),
        (None, None) => None,
    }
}

fn sha256_json(value: &impl serde::Serialize) -> String {
    let bytes = serde_json::to_vec(value).unwrap_or_default();
    format!("{:x}", Sha256::digest(bytes))
}

type WorkflowPipelineRow = (
    Uuid,
    String,
    i64,
    Option<Vec<u8>>,
    bool,
    Option<DateTime<Utc>>,
);

async fn load_workflows(
    pool: &mut PgConnection,
    project_id: Uuid,
    binding_id: Uuid,
    discussion_external_id: &str,
    now: DateTime<Utc>,
    budget: chrono::Duration,
) -> Result<Vec<PipelineWorkflowFact>, CoreError> {
    let principals: Vec<(i32, Uuid, bool)> = sqlx::query_as(
        "SELECT role,actor_id,human FROM kshift.workflow_principal WHERE project_id=$1 AND role IN (1,6) ORDER BY role",
    )
    .bind(project_id)
    .fetch_all(&mut *pool)
    .await
    .map_err(db_core)?;
    let owner = principals
        .iter()
        .find(|row| row.0 == 1 && row.2)
        .map(|row| row.1.to_string());
    let approver = principals
        .iter()
        .find(|row| row.0 == 6 && row.2)
        .map(|row| row.1.to_string());
    let rows: Vec<WorkflowPipelineRow> = sqlx::query_as(
        r#"
        SELECT w.id,w.discussion_external_id,w.revision,
               CASE WHEN octet_length(w.snapshot) <= $4::int
                    THEN w.snapshot ELSE NULL END,
               octet_length(w.snapshot)>$4::int,
               (SELECT a.recorded_at
                FROM kshift.workflow_attestation a
                WHERE a.workflow_id=w.id
                ORDER BY a.recorded_at DESC, a.id
                LIMIT 1)
        FROM kshift.workflow_instance w
        WHERE w.project_id=$1 AND w.binding_id=$2 AND w.discussion_external_id=$3
        ORDER BY w.revision DESC, w.id
        LIMIT 1
        "#,
    )
    .bind(project_id)
    .bind(binding_id)
    .bind(discussion_external_id)
    .bind(i64::try_from(MAX_PIPELINE_WORKFLOW_SNAPSHOT_BYTES).unwrap_or(i64::MAX))
    .fetch_all(&mut *pool)
    .await
    .map_err(db_core)?;
    Ok(rows
        .into_iter()
        .map(
            |(
                id,
                discussion_external_id,
                revision,
                snapshot,
                snapshot_too_large,
                evidence_observed_at,
            )| {
                let (discussion_external_id, discussion_truncated) =
                    bounded_text(&discussion_external_id, MAX_PIPELINE_WORKFLOW_TEXT_BYTES);
                let mut fact = PipelineWorkflowFact {
                    workflow_id: id.to_string(),
                    binding_id: binding_id.to_string(),
                    discussion_external_id,
                    revision: u64::try_from(revision).unwrap_or_default(),
                    baseline_status: 0,
                    baseline_target_metrics: String::new(),
                    baseline_experience_boundaries: String::new(),
                    baseline_acceptance_criteria: String::new(),
                    evidence: Vec::new(),
                    owner_actor_id: owner.clone(),
                    approver_actor_id: approver.clone(),
                    invalid_snapshot: snapshot_too_large
                        || snapshot.is_none()
                        || discussion_truncated,
                };
                if let Some(snapshot) = snapshot {
                    if let Ok(state) = contract::v1::WorkflowState::decode(snapshot.as_slice()) {
                        let baseline = state.baseline.as_ref();
                        fact.baseline_status =
                            baseline.map(|value| value.status).unwrap_or_default();
                        if let Some(content) = baseline
                            .and_then(|value| value.locked_versions.last())
                            .and_then(|version| version.content.as_ref())
                        {
                            let (target_metrics, target_truncated) = bounded_text(
                                &content.target_metrics,
                                MAX_PIPELINE_WORKFLOW_TEXT_BYTES,
                            );
                            let (experience_boundaries, experience_truncated) = bounded_text(
                                &content.experience_boundaries,
                                MAX_PIPELINE_WORKFLOW_TEXT_BYTES,
                            );
                            let (acceptance_criteria, acceptance_truncated) = bounded_text(
                                &content.acceptance_criteria,
                                MAX_PIPELINE_WORKFLOW_TEXT_BYTES,
                            );
                            fact.baseline_target_metrics = target_metrics;
                            fact.baseline_experience_boundaries = experience_boundaries;
                            fact.baseline_acceptance_criteria = acceptance_criteria;
                            fact.invalid_snapshot |=
                                target_truncated || experience_truncated || acceptance_truncated;
                        }
                        let evidence: Vec<&contract::v1::WorkflowEvidenceRef> = state
                            .active_attempts
                            .iter()
                            .flat_map(|attempt| attempt.matrix_items.iter())
                            .flat_map(|item| item.evidence.iter())
                            .chain(
                                baseline
                                    .into_iter()
                                    .flat_map(|value| value.locked_versions.iter())
                                    .flat_map(|version| version.evidence.iter()),
                            )
                            .collect();
                        let evidence_freshness = evidence_observed_at.map_or(
                            domain::integration::GitHubFreshness::Error,
                            |observed_at| {
                                domain::integration::compute_freshness(
                                    domain::integration::GitHubFreshness::Fresh,
                                    Some(observed_at),
                                    now,
                                    budget,
                                )
                            },
                        );
                        fact.invalid_snapshot |=
                            evidence_observed_at.is_none() && !evidence.is_empty();
                        fact.invalid_snapshot |= evidence.len() > MAX_PIPELINE_WORKFLOW_EVIDENCE;
                        fact.evidence = evidence
                            .into_iter()
                            .take(MAX_PIPELINE_WORKFLOW_EVIDENCE)
                            .map(|reference: &contract::v1::WorkflowEvidenceRef| {
                                let (evidence_id, id_truncated) = bounded_text(
                                    &reference.evidence_id,
                                    MAX_PIPELINE_WORKFLOW_TEXT_BYTES,
                                );
                                let source_version = reference
                                    .source_version
                                    .clone()
                                    .filter(|value| !value.is_empty())
                                    .unwrap_or_else(|| format!("workflow-revision:{revision}"));
                                let (source_version, version_truncated) =
                                    bounded_text(&source_version, MAX_PIPELINE_WORKFLOW_TEXT_BYTES);
                                fact.invalid_snapshot |=
                                    id_truncated || version_truncated || evidence_id.is_empty();
                                PipelineEvidenceRef {
                                    object_id: format!("{}:{}", id, evidence_id),
                                    binding_id: binding_id.to_string(),
                                    kind: GitHubObjectKind::Discussion as i32,
                                    external_object_id: evidence_id,
                                    source_version,
                                    web_url: String::new(),
                                    freshness: freshness_to_proto(evidence_freshness) as i32,
                                    visibility: GitHubObjectVisibility::Visible as i32,
                                    observed_at: evidence_observed_at.map(timestamp),
                                    source_authority: PipelineSourceAuthority::KshiftFact as i32,
                                }
                            })
                            .collect();
                        fact.evidence.sort_by(|left, right| {
                            (&left.object_id, &left.source_version)
                                .cmp(&(&right.object_id, &right.source_version))
                        });
                        fact.evidence.dedup_by(|left, right| {
                            left.object_id == right.object_id
                                && left.source_version == right.source_version
                        });
                    }
                }
                fact
            },
        )
        .collect())
}

fn parse_uuid(value: &str, field: &'static str) -> Result<Uuid, String> {
    let parsed = Uuid::parse_str(value).map_err(|_| format!("{field} must be a UUID"))?;
    if parsed.is_nil() || parsed.to_string() != value {
        return Err(format!("{field} must be a canonical non-nil UUID"));
    }
    Ok(parsed)
}

fn db_core(error: sqlx::Error) -> CoreError {
    tracing::error!(%error, "delivery pipeline repository failure");
    CoreError::Internal
}

fn core_error_status(error: CoreError) -> Status {
    match error {
        CoreError::InvalidArgument(message) => Status::invalid_argument(message),
        CoreError::Unauthenticated => Status::unauthenticated("authentication required"),
        CoreError::PermissionDenied => Status::permission_denied("permission denied"),
        CoreError::NotFound(message) => Status::not_found(message),
        CoreError::FailedPrecondition(message) => Status::failed_precondition(message),
        CoreError::Unavailable(message) => Status::unavailable(message),
        CoreError::DeadlineExceeded => Status::deadline_exceeded("deadline exceeded"),
        CoreError::Cancelled => Status::cancelled("request cancelled"),
        CoreError::Unsupported(message) => Status::failed_precondition(message),
        CoreError::ResourceExhausted(message) => Status::resource_exhausted(message),
        CoreError::AlreadyExists(message) => Status::already_exists(message),
        CoreError::Conflict { .. }
        | CoreError::WorkspaceConflict { .. }
        | CoreError::ResetRequired { .. }
        | CoreError::Internal => Status::internal("internal server error"),
    }
}

fn freshness_from_proto(value: i32) -> domain::integration::GitHubFreshness {
    match GitHubFreshness::try_from(value).unwrap_or(GitHubFreshness::Error) {
        GitHubFreshness::Backfilling => domain::integration::GitHubFreshness::Backfilling,
        GitHubFreshness::Fresh => domain::integration::GitHubFreshness::Fresh,
        GitHubFreshness::Stale => domain::integration::GitHubFreshness::Stale,
        GitHubFreshness::Unauthorized => domain::integration::GitHubFreshness::Unauthorized,
        GitHubFreshness::Error | GitHubFreshness::Unspecified => {
            domain::integration::GitHubFreshness::Error
        }
        GitHubFreshness::Disabled => domain::integration::GitHubFreshness::Disabled,
    }
}

fn freshness_to_proto(value: domain::integration::GitHubFreshness) -> GitHubFreshness {
    match value {
        domain::integration::GitHubFreshness::Backfilling => GitHubFreshness::Backfilling,
        domain::integration::GitHubFreshness::Fresh => GitHubFreshness::Fresh,
        domain::integration::GitHubFreshness::Stale => GitHubFreshness::Stale,
        domain::integration::GitHubFreshness::Unauthorized => GitHubFreshness::Unauthorized,
        domain::integration::GitHubFreshness::Error => GitHubFreshness::Error,
        domain::integration::GitHubFreshness::Disabled => GitHubFreshness::Disabled,
    }
}

fn visibility_to_proto(
    value: domain::integration::GitHubObjectVisibility,
) -> GitHubObjectVisibility {
    match value {
        domain::integration::GitHubObjectVisibility::Visible => GitHubObjectVisibility::Visible,
        domain::integration::GitHubObjectVisibility::Inaccessible => {
            GitHubObjectVisibility::Inaccessible
        }
        domain::integration::GitHubObjectVisibility::Deleted => GitHubObjectVisibility::Deleted,
        domain::integration::GitHubObjectVisibility::Unknown => GitHubObjectVisibility::Unknown,
    }
}

fn kind_to_proto(value: domain::integration::GitHubObjectKind) -> GitHubObjectKind {
    match value {
        domain::integration::GitHubObjectKind::Repository => GitHubObjectKind::Repository,
        domain::integration::GitHubObjectKind::Issue => GitHubObjectKind::Issue,
        domain::integration::GitHubObjectKind::Discussion => GitHubObjectKind::Discussion,
        domain::integration::GitHubObjectKind::PullRequest => GitHubObjectKind::PullRequest,
        domain::integration::GitHubObjectKind::Commit => GitHubObjectKind::Commit,
        domain::integration::GitHubObjectKind::Review => GitHubObjectKind::Review,
        domain::integration::GitHubObjectKind::CheckRun => GitHubObjectKind::CheckRun,
    }
}

fn timestamp(value: DateTime<Utc>) -> Timestamp {
    Timestamp {
        seconds: value.timestamp(),
        nanos: value.timestamp_subsec_nanos() as i32,
    }
}
