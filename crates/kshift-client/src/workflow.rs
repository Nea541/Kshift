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

    /// Prepare an automation intent or observe-only impact.
    pub async fn prepare_automated_workflow_transition(
        &self,
        input: v1::PrepareAutomatedWorkflowTransitionRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::PrepareAutomatedWorkflowTransitionResponse, ClientError> {
        let mut client = self.automation_service.clone();
        self.workflow_unary(input, deadline, |request| async move {
            client.prepare_automated_workflow_transition(request).await
        })
        .await
    }

    /// Execute or exactly replay an automation intent.
    pub async fn execute_automated_workflow_transition(
        &self,
        input: v1::ExecuteAutomatedWorkflowTransitionRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::ExecuteAutomatedWorkflowTransitionResponse, ClientError> {
        let mut client = self.automation_service.clone();
        self.workflow_unary(input, deadline, |request| async move {
            client.execute_automated_workflow_transition(request).await
        })
        .await
    }

    /// Recover the exact automation outcome, Pending observation, or terminal tombstone.
    pub async fn recover_automated_workflow_transition(
        &self,
        input: v1::RecoverAutomatedWorkflowTransitionRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::RecoverAutomatedWorkflowTransitionResponse, ClientError> {
        let mut client = self.automation_service.clone();
        self.workflow_unary(input, deadline, |request| async move {
            client.recover_automated_workflow_transition(request).await
        })
        .await
    }
    async fn workflow_binding_unary<I, O, F: Future<Output = Result<Response<O>, Status>>>(
        &self,
        input: I,
        session: &str,
        deadline: Option<Duration>,
        operation: impl FnOnce(Request<I>) -> F,
    ) -> Result<O, ClientError> {
        let token = self.required_token().await?;
        let timeout = self.config.effective_deadline(deadline);
        let mut request = self.request(input, timeout, &token)?;
        if session.len() != 64
            || !session
                .bytes()
                .all(|x| x.is_ascii_digit() || (b'a'..=b'f').contains(&x))
        {
            return Err(ClientError::InvalidArgument(
                "invalid macOS binding session credential".into(),
            ));
        }
        let mut credential = session
            .parse::<tonic::metadata::MetadataValue<_>>()
            .map_err(|_| {
                ClientError::InvalidArgument("invalid macOS binding session credential".into())
            })?;
        credential.set_sensitive(true);
        request
            .metadata_mut()
            .insert("kshift-workflow-binding-session", credential);
        let response = tokio::time::timeout(timeout, operation(request))
            .await
            .map_err(|_| ClientError::DeadlineExceeded)??;
        Ok(response.into_inner())
    }

    /// macOS binding transport only; requires a separate operator session credential.
    pub async fn list_workflow_binding_sources(
        &self,
        input: v1::ListWorkflowBindingSourcesRequest,
        session: &str,
        deadline: Option<Duration>,
    ) -> Result<v1::ListWorkflowBindingSourcesResponse, ClientError> {
        let mut client = self.workflow_service.clone();
        self.workflow_binding_unary(input, session, deadline, |request| async move {
            client.list_workflow_binding_sources(request).await
        })
        .await
    }

    /// macOS binding transport only; requires a separate operator session credential.
    pub async fn preview_workflow_binding(
        &self,
        input: v1::PreviewWorkflowBindingRequest,
        session: &str,
        deadline: Option<Duration>,
    ) -> Result<v1::PreviewWorkflowBindingResponse, ClientError> {
        let mut client = self.workflow_service.clone();
        self.workflow_binding_unary(input, session, deadline, |request| async move {
            client.preview_workflow_binding(request).await
        })
        .await
    }

    /// macOS binding transport only; requires a separate operator session credential.
    pub async fn commit_workflow_binding(
        &self,
        input: v1::CommitWorkflowBindingRequest,
        session: &str,
        deadline: Option<Duration>,
    ) -> Result<v1::CommitWorkflowBindingResponse, ClientError> {
        let mut client = self.workflow_service.clone();
        self.workflow_binding_unary(input, session, deadline, |request| async move {
            client.commit_workflow_binding(request).await
        })
        .await
    }
    /// Call the S3 DraftWorkflowTransition boundary without automatic retries.
    pub async fn draft_workflow_transition(
        &self,
        input: v1::DraftWorkflowTransitionRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::DraftWorkflowTransitionResponse, ClientError> {
        let mut client = self.workflow_service.clone();
        self.workflow_unary(input, deadline, |request| async move {
            client.draft_workflow_transition(request).await
        })
        .await
    }
    /// Call the S3 PreviewS3WorkflowTransition boundary without automatic retries.
    pub async fn preview_s3_workflow_transition(
        &self,
        input: v1::PreviewS3WorkflowTransitionRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::PreviewS3WorkflowTransitionResponse, ClientError> {
        let mut client = self.workflow_service.clone();
        self.workflow_unary(input, deadline, |request| async move {
            client.preview_s3_workflow_transition(request).await
        })
        .await
    }
    /// Call the S3 IssueWorkflowTransitionChallenge boundary without automatic retries.
    pub async fn issue_workflow_transition_challenge(
        &self,
        input: v1::IssueWorkflowTransitionChallengeRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::IssueWorkflowTransitionChallengeResponse, ClientError> {
        let mut client = self.workflow_service.clone();
        self.workflow_unary(input, deadline, |request| async move {
            client.issue_workflow_transition_challenge(request).await
        })
        .await
    }
    /// Call the S3 CommitS3WorkflowTransition boundary without automatic retries.
    pub async fn commit_s3_workflow_transition(
        &self,
        input: v1::CommitS3WorkflowTransitionRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::CommitS3WorkflowTransitionResponse, ClientError> {
        let mut client = self.workflow_service.clone();
        self.workflow_unary(input, deadline, |request| async move {
            client.commit_s3_workflow_transition(request).await
        })
        .await
    }
}
