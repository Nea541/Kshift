//! Shell-neutral read-only delivery-pipeline Core boundary.

use async_trait::async_trait;
use contract::v1::DeliveryPipelineSnapshot;
use thiserror::Error;
use uuid::Uuid;

use crate::core_api::{CoreError, ExecutionContext};

/// One bounded delivery-pipeline read.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct PipelineCoreRequest {
    /// Authorized project identity.
    pub project_id: Uuid,
    /// Visible Discussion, Issue, or Pull Request anchor.
    pub anchor_object_id: Uuid,
    /// Explicit ruleset version, or the active frozen version.
    pub ruleset_version: Option<String>,
}

/// Typed lack of a production fact source.
#[derive(Clone, Debug, Error, Eq, PartialEq)]
pub enum PipelineFactGap {
    /// The requested binding has no complete imported projection.
    #[error("GitHub projection is incomplete")]
    ProjectionIncomplete,
    /// A required workflow baseline or evidence snapshot is unavailable.
    #[error("workflow baseline or evidence is unavailable")]
    WorkflowUnavailable,
}

/// Read-only pipeline adjudication implemented by the server Core runtime.
#[async_trait]
pub trait CorePipelineApi: Send + Sync {
    /// Evaluate one authorized anchor without writing GitHub, workflow, rules,
    /// waivers, project state, or acceptance state.
    async fn get_delivery_pipeline(
        &self,
        context: &ExecutionContext,
        request: PipelineCoreRequest,
    ) -> Result<DeliveryPipelineSnapshot, CoreError>;
}
