use crate::{ClientError, KshiftClient};
use contract::v1;
use std::{future::Future, time::Duration};
use tonic::{Request, Response, Status};

impl KshiftClient {
    async fn workflow_unary<I, O, F: Future<Output = Result<Response<O>, Status>>>(
        &self,
        input: I,
        deadline: Option<Duration>,
        operation: impl FnOnce(Request<I>) -> F,
    ) -> Result<O, ClientError> {
        let token = self.required_token().await?;
        let timeout = self.config.effective_deadline(deadline);
        let request = self.request(input, timeout, &token)?;
        // On uncertainty callers explicitly replay the exact command identity.
        let response = tokio::time::timeout(timeout, operation(request))
            .await
            .map_err(|_| ClientError::DeadlineExceeded)??;
        Ok(response.into_inner())
    }

    /// Read the published workflow template and pin.
    pub async fn get_workflow_template(
        &self,
        input: v1::GetWorkflowTemplateRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::GetWorkflowTemplateResponse, ClientError> {
        let mut client = self.workflow_service.clone();
        self.workflow_unary(input, deadline, |request| async move {
            client.get_workflow_template(request).await
        })
        .await
    }

    /// Register a new Discussion workflow as its configured owner.
    pub async fn create_workflow(
        &self,
        input: v1::CreateWorkflowRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::CreateWorkflowResponse, ClientError> {
        let mut client = self.workflow_service.clone();
        self.workflow_unary(input, deadline, |request| async move {
            client.create_workflow(request).await
        })
        .await
    }

    /// Read the active workflow prefix, locks and inherited platforms.
    pub async fn get_workflow(
        &self,
        input: v1::GetWorkflowRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::GetWorkflowResponse, ClientError> {
        let mut client = self.workflow_service.clone();
        self.workflow_unary(input, deadline, |request| async move {
            client.get_workflow(request).await
        })
        .await
    }

    /// Submit an explicit, attempt-bound DRI attestation.
    pub async fn record_workflow_evidence(
        &self,
        input: v1::RecordWorkflowEvidenceRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::RecordWorkflowEvidenceResponse, ClientError> {
        let mut client = self.workflow_service.clone();
        self.workflow_unary(input, deadline, |request| async move {
            client.record_workflow_evidence(request).await
        })
        .await
    }

    /// Read server-evaluated gates and effective requirements.
    pub async fn explain_workflow_gates(
        &self,
        input: v1::ExplainWorkflowGatesRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::ExplainWorkflowGatesResponse, ClientError> {
        let mut client = self.workflow_service.clone();
        self.workflow_unary(input, deadline, |request| async move {
            client.explain_workflow_gates(request).await
        })
        .await
    }

    /// Preview the server's transition decision without changing state.
    pub async fn preview_workflow_transition(
        &self,
        input: v1::PreviewWorkflowTransitionRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::PreviewWorkflowTransitionResponse, ClientError> {
        let mut client = self.workflow_service.clone();
        self.workflow_unary(input, deadline, |request| async move {
            client.preview_workflow_transition(request).await
        })
        .await
    }

    /// Execute or replay one versioned workflow transition.
    pub async fn execute_workflow_transition(
        &self,
        input: v1::ExecuteWorkflowTransitionRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::ExecuteWorkflowTransitionResponse, ClientError> {
        let mut client = self.workflow_service.clone();
        self.workflow_unary(input, deadline, |request| async move {
            client.execute_workflow_transition(request).await
        })
        .await
    }
}
