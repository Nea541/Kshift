//! Backend boundary used by the MCP protocol adapter.

use std::{env, fs, future::Future, time::Duration};

use async_trait::async_trait;
use contract::v1;
use domain::ProjectSnapshot;
use kshift_client::{
    AuthToken, ClientConfig, ClientError, KshiftClient, ProjectSummary, WorkspaceList,
    WorkspaceProjects, DEFAULT_DEADLINE, MAX_RESPONSE_BYTES,
};
use kshift_core::{ProjectOverviewProjection, TaskSummaryProjection};
use thiserror::Error;
use tokio_util::sync::CancellationToken;
use uuid::Uuid;

/// Stable, bounded error taxonomy exposed to MCP tool callers.
#[derive(Clone, Debug, Error, Eq, PartialEq)]
pub enum McpError {
    /// Tool input is malformed or out of range.
    #[error("{0}")]
    InvalidArgument(String),
    /// Authentication is required or rejected.
    #[error("authentication is required")]
    Unauthenticated,
    /// The caller cannot access the requested project.
    #[error("permission denied")]
    PermissionDenied,
    /// The requested entity does not exist.
    #[error("{0}")]
    NotFound(String),
    /// The operation is not available in read-only mode.
    #[error("{0}")]
    ReadOnly(String),
    /// The projected result exceeds the adapter envelope budget.
    #[error("{0}")]
    ResourceExhausted(String),
    /// The shared client is temporarily unavailable.
    #[error("{0}")]
    Unavailable(String),
    /// A workflow prerequisite was not satisfied at the RPC boundary.
    #[error("{0}")]
    FailedPrecondition(String),
    /// The workflow RPC reached its deadline.
    #[error("request deadline exceeded")]
    DeadlineExceeded,
    /// The request was cancelled.
    #[error("request cancelled")]
    Cancelled,
    /// An unexpected adapter failure occurred.
    #[error("internal MCP adapter error")]
    Internal,
}

impl McpError {
    /// Stable machine-readable error code.
    pub fn code(&self) -> &'static str {
        match self {
            Self::InvalidArgument(_) => "invalid_argument",
            Self::Unauthenticated => "unauthenticated",
            Self::PermissionDenied => "permission_denied",
            Self::NotFound(_) => "not_found",
            Self::ReadOnly(_) => "read_only",
            Self::ResourceExhausted(_) => "resource_exhausted",
            Self::Unavailable(_) => "unavailable",
            Self::FailedPrecondition(_) => "failed_precondition",
            Self::DeadlineExceeded => "deadline_exceeded",
            Self::Cancelled => "cancelled",
            Self::Internal => "internal",
        }
    }

    /// Whether a read-only client may retry the request.
    pub fn retryable(&self) -> bool {
        matches!(self, Self::Unavailable(_) | Self::DeadlineExceeded)
    }
}

impl From<ClientError> for McpError {
    fn from(value: ClientError) -> Self {
        match value {
            ClientError::InvalidConfig(message) | ClientError::InvalidArgument(message) => {
                Self::InvalidArgument(message)
            }
            ClientError::AuthenticationRequired | ClientError::Unauthenticated => {
                Self::Unauthenticated
            }
            ClientError::PermissionDenied => Self::PermissionDenied,
            ClientError::NotFound(message) => Self::NotFound(message),
            ClientError::Unavailable(message) => Self::Unavailable(message),
            ClientError::ResourceExhausted(message) => Self::ResourceExhausted(message),
            ClientError::ResponseTooLarge { .. } => {
                Self::Unavailable("response exceeded MCP output budget".to_owned())
            }
            ClientError::DeadlineExceeded => {
                Self::Unavailable("request deadline exceeded".to_owned())
            }
            ClientError::Cancelled => Self::Cancelled,
            ClientError::Conflict(_)
            | ClientError::ResetRequired { .. }
            | ClientError::AlreadyExists(_)
            | ClientError::FailedPrecondition(_)
            | ClientError::CacheMiss(_)
            | ClientError::Domain(_)
            | ClientError::Protocol(_)
            | ClientError::Internal(_)
            | ClientError::WorkspaceInvite { .. } => Self::Internal,
        }
    }
}

/// Read-only backend contract used by the MCP protocol layer.
#[async_trait]
pub trait McpBackend: Send + Sync {
    /// List projects visible to the authenticated Kshift identity.
    async fn list_projects(&self) -> Result<Vec<ProjectSummary>, McpError>;

    /// List workspaces visible to the authenticated Kshift identity.
    async fn list_workspaces(&self) -> Result<WorkspaceList, McpError> {
        Err(McpError::FailedPrecondition(
            "workspace listing is unavailable for this backend".to_owned(),
        ))
    }

    /// List projects strictly within one explicit Workspace.
    async fn list_workspace_projects(
        &self,
        _workspace_id: Uuid,
    ) -> Result<WorkspaceProjects, McpError> {
        Err(McpError::FailedPrecondition(
            "workspace project listing is unavailable for this backend".to_owned(),
        ))
    }

    /// Read one authorized project snapshot.
    async fn get_snapshot(&self, project_id: Uuid) -> Result<ProjectSnapshot, McpError>;

    /// Read one compact authorized project overview.
    async fn get_project_overview(
        &self,
        project_id: Uuid,
    ) -> Result<ProjectOverviewProjection, McpError>;

    /// Read one compact authorized task summary.
    async fn get_task(
        &self,
        project_id: Uuid,
        task_id: Uuid,
    ) -> Result<TaskSummaryProjection, McpError> {
        let snapshot = self.get_snapshot(project_id).await?;
        let task = snapshot
            .tasks
            .iter()
            .find(|task| task.id == task_id)
            .ok_or_else(|| {
                McpError::NotFound(format!("task {task_id} was not found in project"))
            })?;
        Ok(kshift_core::task_summary(task))
    }

    /// Read the unified delivery-pipeline verdict over authorized GitHub facts.
    async fn get_delivery_pipeline(
        &self,
        _: v1::GetDeliveryPipelineRequest,
    ) -> Result<v1::GetDeliveryPipelineResponse, McpError> {
        Err(McpError::FailedPrecondition(
            "delivery pipeline is unavailable for this backend".into(),
        ))
    }

    /// Read the published WorkflowService template and pin.
    async fn get_workflow_template(&self) -> Result<v1::GetWorkflowTemplateResponse, McpError>;

    /// Read the workflow prefix and optionally look up one writeback event.
    async fn get_workflow(
        &self,
        request: v1::GetWorkflowRequest,
    ) -> Result<v1::GetWorkflowResponse, McpError>;

    /// Read the server's current workflow gate explanations.
    async fn explain_workflow_gates(
        &self,
        request: v1::ExplainWorkflowGatesRequest,
    ) -> Result<v1::ExplainWorkflowGatesResponse, McpError>;

    /// Preview a versioned workflow action without writing.
    async fn preview_workflow_transition(
        &self,
        request: v1::PreviewWorkflowTransitionRequest,
    ) -> Result<v1::PreviewWorkflowTransitionResponse, McpError>;
    /// Validate a read-only draft through Core, with no confirmation channel.
    async fn draft_workflow_transition(
        &self,
        _: v1::DraftWorkflowTransitionRequest,
    ) -> Result<v1::DraftWorkflowTransitionResponse, McpError> {
        Err(McpError::ReadOnly(
            "S3 drafts unavailable for this backend".into(),
        ))
    }
}

/// Shared-client backend for the real stdio MCP process.
pub struct KshiftBackend {
    client: KshiftClient,
    cancellation: CancellationToken,
}

impl KshiftBackend {
    /// Build a read-only MCP backend around an existing shared client.
    pub fn new(client: KshiftClient) -> Self {
        Self {
            client,
            cancellation: CancellationToken::new(),
        }
    }

    /// Build a backend from the standard Kshift MCP environment variables.
    ///
    /// Required: `KSHIFT_ENDPOINT`, `KSHIFT_CA_PATH`, `KSHIFT_TOKEN`.
    /// Optional: `KSHIFT_TLS_DOMAIN`, `KSHIFT_MCP_DEADLINE_SECS`.
    pub async fn from_env() -> anyhow::Result<Self> {
        let endpoint = env::var("KSHIFT_ENDPOINT")
            .map_err(|_| anyhow::anyhow!("KSHIFT_ENDPOINT is required"))?;
        let ca_path = env::var("KSHIFT_CA_PATH")
            .map_err(|_| anyhow::anyhow!("KSHIFT_CA_PATH is required"))?;
        let ca_pem = fs::read(&ca_path)
            .map_err(|error| anyhow::anyhow!("failed to read KSHIFT_CA_PATH: {error}"))?;
        let token =
            env::var("KSHIFT_TOKEN").map_err(|_| anyhow::anyhow!("KSHIFT_TOKEN is required"))?;
        let tls_domain = env::var("KSHIFT_TLS_DOMAIN").ok();
        let deadline = env::var("KSHIFT_MCP_DEADLINE_SECS")
            .ok()
            .and_then(|value| value.parse::<u64>().ok())
            .map(Duration::from_secs)
            .unwrap_or(DEFAULT_DEADLINE);
        let config = ClientConfig::new(endpoint, ca_pem, tls_domain, deadline, MAX_RESPONSE_BYTES)?;
        let client = KshiftClient::new(config)?;
        client.set_token(AuthToken::new(token)?).await;
        Ok(Self {
            client,
            cancellation: CancellationToken::new(),
        })
    }

    async fn workflow_read<T>(
        &self,
        request: impl Future<Output = Result<T, ClientError>>,
    ) -> Result<T, McpError> {
        tokio::select! {
            biased;
            _ = self.cancellation.cancelled() => Err(McpError::Cancelled),
            result = request => result.map_err(|error| match error {
                ClientError::FailedPrecondition(message) => McpError::FailedPrecondition(message),
                ClientError::DeadlineExceeded => McpError::DeadlineExceeded,
                error => McpError::from(error),
            }),
        }
    }

    /// Cancel any in-flight backend request.
    pub fn cancel(&self) {
        self.cancellation.cancel();
    }
}

#[async_trait]
impl McpBackend for KshiftBackend {
    async fn list_projects(&self) -> Result<Vec<ProjectSummary>, McpError> {
        self.client
            .list_projects(None, &self.cancellation)
            .await
            .map_err(McpError::from)
    }

    async fn list_workspaces(&self) -> Result<WorkspaceList, McpError> {
        self.client
            .list_workspaces(None, &self.cancellation)
            .await
            .map_err(McpError::from)
    }

    async fn list_workspace_projects(
        &self,
        workspace_id: Uuid,
    ) -> Result<WorkspaceProjects, McpError> {
        self.client
            .list_workspace_projects(workspace_id, None, &self.cancellation)
            .await
            .map_err(McpError::from)
    }

    async fn get_snapshot(&self, project_id: Uuid) -> Result<ProjectSnapshot, McpError> {
        self.client
            .get_snapshot(project_id, None, &self.cancellation)
            .await
            .map_err(McpError::from)
    }

    async fn get_project_overview(
        &self,
        project_id: Uuid,
    ) -> Result<ProjectOverviewProjection, McpError> {
        self.client
            .get_project_overview(project_id, None, &self.cancellation)
            .await
            .map_err(McpError::from)
    }

    async fn get_task(
        &self,
        project_id: Uuid,
        task_id: Uuid,
    ) -> Result<TaskSummaryProjection, McpError> {
        self.client
            .get_task(project_id, task_id, None, &self.cancellation)
            .await
            .map_err(McpError::from)
    }

    async fn get_delivery_pipeline(
        &self,
        request: v1::GetDeliveryPipelineRequest,
    ) -> Result<v1::GetDeliveryPipelineResponse, McpError> {
        self.workflow_read(self.client.get_delivery_pipeline(request, None))
            .await
    }

    async fn get_workflow_template(&self) -> Result<v1::GetWorkflowTemplateResponse, McpError> {
        self.workflow_read(
            self.client
                .get_workflow_template(v1::GetWorkflowTemplateRequest {}, None),
        )
        .await
    }

    async fn get_workflow(
        &self,
        request: v1::GetWorkflowRequest,
    ) -> Result<v1::GetWorkflowResponse, McpError> {
        self.workflow_read(self.client.get_workflow(request, None))
            .await
    }

    async fn explain_workflow_gates(
        &self,
        request: v1::ExplainWorkflowGatesRequest,
    ) -> Result<v1::ExplainWorkflowGatesResponse, McpError> {
        self.workflow_read(self.client.explain_workflow_gates(request, None))
            .await
    }

    async fn preview_workflow_transition(
        &self,
        request: v1::PreviewWorkflowTransitionRequest,
    ) -> Result<v1::PreviewWorkflowTransitionResponse, McpError> {
        self.workflow_read(self.client.preview_workflow_transition(request, None))
            .await
    }
    async fn draft_workflow_transition(
        &self,
        request: v1::DraftWorkflowTransitionRequest,
    ) -> Result<v1::DraftWorkflowTransitionResponse, McpError> {
        self.workflow_read(self.client.draft_workflow_transition(request, None))
            .await
    }
}
