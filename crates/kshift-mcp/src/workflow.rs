//! JSON projections for the read-only WorkflowService MCP tools.

use contract::v1;
use serde::{de::DeserializeOwned, Deserialize, Deserializer, Serialize};
use serde_json::{json, Map, Value};
use uuid::Uuid;

use crate::{McpBackend, McpError};

// Unlike the protobuf JSON used by FFI, MCP requires the fields advertised in
// tools/list to be present (not defaulted to a zero revision/enum, for example).
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Empty {}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Selector {
    project_id: Uuid,
    workflow_id: Uuid,
}

impl From<Selector> for v1::WorkflowSelector {
    fn from(input: Selector) -> Self {
        Self {
            project_id: input.project_id.to_string(),
            workflow_id: input.workflow_id.to_string(),
        }
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct GetInput {
    #[serde(deserialize_with = "object")]
    selector: Selector,
    writeback_event_id: Option<Uuid>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct ExplainInput {
    #[serde(deserialize_with = "object")]
    selector: Selector,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct PreviewInput {
    #[serde(deserialize_with = "object")]
    selector: Selector,
    #[serde(deserialize_with = "object")]
    transition: TransitionInput,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct TransitionInput {
    client_id: Uuid,
    command_id: Uuid,
    expected_revision: u64,
    #[serde(deserialize_with = "object")]
    source: AttemptInput,
    action: i32,
    rollback_target: Option<i32>,
    reason: Option<String>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct AttemptInput {
    stage: i32,
    attempt: u64,
}

fn object<'de, D: Deserializer<'de>, T: DeserializeOwned>(deserializer: D) -> Result<T, D::Error> {
    let value = Value::Object(Map::deserialize(deserializer)?);
    serde_json::from_value(value).map_err(serde::de::Error::custom)
}

fn decode<T: DeserializeOwned>(input: Value) -> Result<T, McpError> {
    // Don't echo user-controlled field values or parser diagnostics.
    object(input)
        .map_err(|_| McpError::InvalidArgument("invalid workflow arguments; see tools/list".into()))
}

fn encode(output: impl Serialize) -> Result<Value, McpError> {
    serde_json::to_value(output).map_err(|_| McpError::Internal)
}

pub(crate) async fn get_template(
    backend: &impl McpBackend,
    input: Value,
) -> Result<Value, McpError> {
    let Empty {} = decode(input)?;
    let response = backend.get_workflow_template().await?;
    if response.template.is_none() || response.pin.is_none() {
        return Err(McpError::Internal);
    }
    encode(response)
}

pub(crate) async fn get_instance(
    backend: &impl McpBackend,
    input: Value,
) -> Result<Value, McpError> {
    let input: GetInput = decode(input)?;
    let writeback_event_id = input
        .writeback_event_id
        .map(|event_id| event_id.to_string());
    let response = backend
        .get_workflow(v1::GetWorkflowRequest {
            selector: Some(input.selector.into()),
            writeback_event_id: writeback_event_id.clone(),
            include_recent_history: false,
        })
        .await?;
    if response.writeback_delivery.as_ref().map(|d| &d.event_id) != writeback_event_id.as_ref() {
        return Err(McpError::Internal);
    }
    let current_node = response
        .state
        .as_ref()
        .and_then(|state| state.active_attempts.last())
        .filter(|node| node.attempt.is_some())
        .ok_or(McpError::Internal)?;
    // Keep the established MCP JSON surface explicit; new GUI-only metadata
    // on the shared response must not leak through a flattened protobuf view.
    #[derive(Serialize)]
    struct Instance<'a> {
        state: &'a Option<v1::WorkflowState>,
        locked_stages: &'a [i32],
        inherited_platforms: &'a Option<v1::WorkflowInheritedPlatforms>,
        writeback_delivery: &'a Option<v1::WorkflowWritebackDelivery>,
        recent_history: &'a [v1::WorkflowHistoryEntry],
        active_sources: &'a [v1::WorkflowAttemptSources],
        current_node: &'a v1::WorkflowNodeAttempt,
    }
    encode(Instance {
        state: &response.state,
        locked_stages: &response.locked_stages,
        inherited_platforms: &response.inherited_platforms,
        writeback_delivery: &response.writeback_delivery,
        recent_history: &response.recent_history,
        active_sources: &response.active_sources,
        current_node,
    })
}

pub(crate) async fn explain_gates(
    backend: &impl McpBackend,
    input: Value,
) -> Result<Value, McpError> {
    let input: ExplainInput = decode(input)?;
    let response = backend
        .explain_workflow_gates(v1::ExplainWorkflowGatesRequest {
            selector: Some(input.selector.into()),
        })
        .await?;
    encode(response)
}

pub(crate) async fn preview_transition(
    backend: &impl McpBackend,
    input: Value,
) -> Result<Value, McpError> {
    let PreviewInput {
        selector,
        transition,
    } = decode(input)?;
    let known_stage = |stage| {
        v1::WorkflowStage::try_from(stage)
            .is_ok_and(|stage| stage != v1::WorkflowStage::Unspecified)
    };
    if transition.source.attempt == 0
        || !known_stage(transition.source.stage)
        || !v1::WorkflowAction::try_from(transition.action)
            .is_ok_and(|action| action != v1::WorkflowAction::Unspecified)
    {
        return Err(McpError::InvalidArgument(
            "invalid workflow source stage, attempt or action".into(),
        ));
    }
    let command_id = transition.command_id.to_string();
    let response = backend
        .preview_workflow_transition(v1::PreviewWorkflowTransitionRequest {
            selector: Some(selector.into()),
            transition: Some(v1::WorkflowTransitionRequest {
                client_id: transition.client_id.to_string(),
                command_id: command_id.clone(),
                expected_revision: transition.expected_revision,
                source: Some(v1::WorkflowAttemptRef {
                    stage: transition.source.stage,
                    attempt: transition.source.attempt,
                }),
                action: transition.action,
                rollback_target: transition.rollback_target,
                reason: transition.reason,
            }),
        })
        .await?;
    let decision = response.decision.ok_or(McpError::Internal)?;
    let human_approval_guard = decision.edge.as_ref().map(|edge| {
        edge.guards
            .contains(&i32::from(v1::WorkflowGuard::HumanApproval))
    });
    Ok(json!({
        "decision": decision,
        "command_id": command_id,
        "confirmation": {
            "required": true,
            "channel": "authorized_gui",
            "human_approval_guard": human_approval_guard
        }
    }))
}

// Keep draft JSON's integers exact even when consumed by a JS runner.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct DraftInput {
    schema_version: u8,
    selector: Selector,
    transition: DraftTransition,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct DraftTransition {
    client_id: Uuid,
    command_id: Uuid,
    expected_revision: String,
    source: DraftAttempt,
    action: i32,
    rollback_target: Option<i32>,
    reason: Option<String>,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct DraftAttempt {
    stage: i32,
    attempt: String,
}

fn decimal(value: &str) -> Option<u64> {
    value.parse::<u64>().ok().filter(|v| v.to_string() == value)
}

pub(crate) async fn draft_transition(
    backend: &impl McpBackend,
    input: Value,
) -> Result<Value, McpError> {
    let draft: DraftInput = decode(input)?;
    let t = draft.transition;
    let invalid = || McpError::InvalidArgument("invalid S3 draft".into());
    if draft.schema_version != 1
        || ![1, 2, 3, 4, 5, 7, 8, 9, 10].contains(&t.source.stage)
        || !(1..=7).contains(&t.action)
        || t.rollback_target.is_some() != (t.action == 7)
        || t.rollback_target
            .is_some_and(|t| ![1, 2, 3, 4, 5, 7, 8, 9, 10].contains(&t))
        || [
            draft.selector.project_id,
            draft.selector.workflow_id,
            t.client_id,
            t.command_id,
        ]
        .iter()
        .any(Uuid::is_nil)
        || t.reason
            .as_ref()
            .is_some_and(|r| r.trim().is_empty() || r.len() > 2048 || r.contains('\0'))
    {
        return Err(invalid());
    }
    let selector: v1::WorkflowSelector = draft.selector.into();
    let transition = v1::WorkflowTransitionRequest {
        client_id: t.client_id.to_string(),
        command_id: t.command_id.to_string(),
        expected_revision: decimal(&t.expected_revision).ok_or_else(invalid)?,
        source: Some(v1::WorkflowAttemptRef {
            stage: t.source.stage,
            attempt: decimal(&t.source.attempt)
                .filter(|v| *v > 0)
                .ok_or_else(invalid)?,
        }),
        action: t.action,
        rollback_target: t.rollback_target,
        reason: t.reason,
    };
    let reply = backend
        .draft_workflow_transition(v1::DraftWorkflowTransitionRequest {
            selector: Some(selector.clone()),
            transition: Some(transition.clone()),
        })
        .await?;
    let decision = reply.decision.ok_or(McpError::Internal)?;
    let draft = if decision.allowed {
        let mut value = json!({"client_id":transition.client_id,"command_id":transition.command_id,
            "expected_revision":t.expected_revision,"source":{"stage":t.source.stage,"attempt":t.source.attempt},"action":t.action});
        if let Some(reason) = transition.reason {
            value["reason"] = json!(reason);
        }
        if let Some(rollback) = transition.rollback_target {
            value["rollback_target"] = json!(rollback);
        }
        json!({"schema_version":1,"selector":selector,"transition":value})
    } else {
        Value::Null
    };
    Ok(json!({"decision":decision,"draft":draft}))
}
