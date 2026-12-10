use contract::v1;
use serde::Deserialize;
use serde_json::{json, Value};
use uuid::Uuid;

use crate::{McpBackend, McpError};

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct PipelineInput {
    project_id: Uuid,
    anchor_object_id: Uuid,
    #[serde(default)]
    ruleset_version: Option<String>,
}

/// Read the unified pipeline snapshot through the shared Rust client.
pub(crate) async fn get_delivery_pipeline(
    backend: &impl McpBackend,
    input: Value,
) -> Result<Value, McpError> {
    let input: PipelineInput = serde_json::from_value(input)
        .map_err(|_| McpError::InvalidArgument("invalid pipeline request".into()))?;
    if input.project_id.is_nil()
        || input.anchor_object_id.is_nil()
        || input
            .ruleset_version
            .as_ref()
            .is_some_and(|version| version.is_empty() || version.len() > 64)
    {
        return Err(McpError::InvalidArgument("invalid pipeline request".into()));
    }
    let response = backend
        .get_delivery_pipeline(v1::GetDeliveryPipelineRequest {
            project_id: input.project_id.to_string(),
            anchor_object_id: input.anchor_object_id.to_string(),
            ruleset_version: input.ruleset_version,
        })
        .await?;
    Ok(json!(response))
}
