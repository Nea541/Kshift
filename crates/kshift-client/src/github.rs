use std::time::{Duration, Instant};

use contract::v1;
use tonic::Request;

use crate::{ClientError, KshiftClient};

impl KshiftClient {
    /// Configure a server-side GitHub App connection by secret references.
    pub async fn configure_github_connection(
        &self,
        message: v1::ConfigureGitHubConnectionRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::ConfigureGitHubConnectionResponse, ClientError> {
        let (request, _) = self.github_request(message, deadline).await?;
        self.github_service
            .clone()
            .configure_git_hub_connection(request)
            .await
            .map(|response| response.into_inner())
            .map_err(ClientError::from)
    }

    /// Register user GitHub authorization references after server-side OAuth.
    pub async fn register_github_user_authorization(
        &self,
        message: v1::RegisterGitHubUserAuthorizationRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::RegisterGitHubUserAuthorizationResponse, ClientError> {
        let (request, _) = self.github_request(message, deadline).await?;
        self.github_service
            .clone()
            .register_git_hub_user_authorization(request)
            .await
            .map(|response| response.into_inner())
            .map_err(ClientError::from)
    }

    /// List server-side GitHub App connections visible to an administrator.
    pub async fn list_github_connections(
        &self,
        message: v1::ListGitHubConnectionsRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::ListGitHubConnectionsResponse, ClientError> {
        let (request, _) = self.github_request(message, deadline).await?;
        self.github_service
            .clone()
            .list_git_hub_connections(request)
            .await
            .map(|response| response.into_inner())
            .map_err(ClientError::from)
    }

    /// Read the current user's GitHub authorization status for one connection.
    pub async fn get_github_authorization_status(
        &self,
        message: v1::GetGitHubAuthorizationStatusRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::GetGitHubAuthorizationStatusResponse, ClientError> {
        let (request, _) = self.github_request(message, deadline).await?;
        self.github_service
            .clone()
            .get_git_hub_authorization_status(request)
            .await
            .map(|response| response.into_inner())
            .map_err(ClientError::from)
    }

    /// List bounded repositories visible to one installation.
    pub async fn list_github_repositories(
        &self,
        message: v1::ListGitHubRepositoriesRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::ListGitHubRepositoriesResponse, ClientError> {
        let (request, _) = self.github_request(message, deadline).await?;
        self.github_service
            .clone()
            .list_git_hub_repositories(request)
            .await
            .map(|response| response.into_inner())
            .map_err(ClientError::from)
    }

    /// List a project's GitHub bindings.
    pub async fn list_github_bindings(
        &self,
        message: v1::ListGitHubBindingsRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::ListGitHubBindingsResponse, ClientError> {
        let (request, _) = self.github_request(message, deadline).await?;
        self.github_service
            .clone()
            .list_git_hub_bindings(request)
            .await
            .map(|response| response.into_inner())
            .map_err(ClientError::from)
    }

    /// Bind one repository to a project.
    pub async fn bind_github_repository(
        &self,
        message: v1::BindGitHubRepositoryRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::BindGitHubRepositoryResponse, ClientError> {
        let (request, _) = self.github_request(message, deadline).await?;
        self.github_service
            .clone()
            .bind_git_hub_repository(request)
            .await
            .map(|response| response.into_inner())
            .map_err(ClientError::from)
    }

    /// Import one installation repository into a project, reusing the stable
    /// repository binding and existing project when it was already imported.
    pub async fn import_github_repository(
        &self,
        message: v1::ImportGitHubRepositoryRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::ImportGitHubRepositoryResponse, ClientError> {
        let (request, _) = self.github_request(message, deadline).await?;
        self.github_service
            .clone()
            .import_git_hub_repository(request)
            .await
            .map(|response| response.into_inner())
            .map_err(ClientError::from)
    }

    /// List bounded GitHub projection objects for one project.
    pub async fn list_github_objects(
        &self,
        message: v1::ListGitHubObjectsRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::ListGitHubObjectsResponse, ClientError> {
        let (request, _) = self.github_request(message, deadline).await?;
        self.github_service
            .clone()
            .list_git_hub_objects(request)
            .await
            .map(|response| response.into_inner())
            .map_err(ClientError::from)
    }

    /// Read raw source body and one page of comments.
    pub async fn get_github_source_document(
        &self,
        message: v1::GetGitHubSourceDocumentRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::GetGitHubSourceDocumentResponse, ClientError> {
        let (request, _) = self.github_request(message, deadline).await?;
        self.github_service
            .clone()
            .get_git_hub_source_document(request)
            .await
            .map(|response| response.into_inner())
            .map_err(ClientError::from)
    }

    /// Read GitHub binding synchronization status.
    pub async fn get_github_sync_status(
        &self,
        message: v1::GetGitHubSyncStatusRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::GetGitHubSyncStatusResponse, ClientError> {
        let (request, _) = self.github_request(message, deadline).await?;
        self.github_service
            .clone()
            .get_git_hub_sync_status(request)
            .await
            .map(|response| response.into_inner())
            .map_err(ClientError::from)
    }

    /// Request a full GitHub reconciliation.
    pub async fn trigger_github_reconcile(
        &self,
        message: v1::TriggerGitHubReconcileRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::TriggerGitHubReconcileResponse, ClientError> {
        let (request, _) = self.github_request(message, deadline).await?;
        self.github_service
            .clone()
            .trigger_git_hub_reconcile(request)
            .await
            .map(|response| response.into_inner())
            .map_err(ClientError::from)
    }

    /// Open the binding-local GitHub projection change stream.
    pub async fn watch_github_changes(
        &self,
        message: v1::WatchGitHubChangesRequest,
    ) -> Result<tonic::Streaming<v1::WatchGitHubChangesResponse>, ClientError> {
        let token = self.required_token().await?;
        let mut request = Request::new(message);
        request
            .metadata_mut()
            .insert("authorization", token.authorization_value()?);
        self.github_service
            .clone()
            .watch_git_hub_changes(request)
            .await
            .map(|response| response.into_inner())
            .map_err(ClientError::from)
    }

    /// Submit one idempotent GitHub mutation operation.
    pub async fn submit_github_mutation(
        &self,
        message: v1::SubmitGitHubMutationRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::SubmitGitHubMutationResponse, ClientError> {
        let (request, _) = self.github_request(message, deadline).await?;
        self.github_service
            .clone()
            .submit_git_hub_mutation(request)
            .await
            .map(|response| response.into_inner())
            .map_err(ClientError::from)
    }

    /// Read one GitHub mutation operation.
    pub async fn get_github_operation(
        &self,
        message: v1::GetGitHubOperationRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::GetGitHubOperationResponse, ClientError> {
        let (request, _) = self.github_request(message, deadline).await?;
        self.github_service
            .clone()
            .get_git_hub_operation(request)
            .await
            .map(|response| response.into_inner())
            .map_err(ClientError::from)
    }

    /// List bounded GitHub mutation operations for one project.
    pub async fn list_github_operations(
        &self,
        message: v1::ListGitHubOperationsRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::ListGitHubOperationsResponse, ClientError> {
        let (request, _) = self.github_request(message, deadline).await?;
        self.github_service
            .clone()
            .list_git_hub_operations(request)
            .await
            .map(|response| response.into_inner())
            .map_err(ClientError::from)
    }

    /// Request read-only reconciliation for an unknown GitHub operation.
    pub async fn reconcile_github_operation(
        &self,
        message: v1::ReconcileGitHubOperationRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::ReconcileGitHubOperationResponse, ClientError> {
        let (request, _) = self.github_request(message, deadline).await?;
        self.github_service
            .clone()
            .reconcile_git_hub_operation(request)
            .await
            .map(|response| response.into_inner())
            .map_err(ClientError::from)
    }

    /// Retry a definitely failed operation whose failure was retryable.
    pub async fn retry_github_operation(
        &self,
        message: v1::RetryGitHubOperationRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::RetryGitHubOperationResponse, ClientError> {
        let (request, _) = self.github_request(message, deadline).await?;
        self.github_service
            .clone()
            .retry_git_hub_operation(request)
            .await
            .map(|response| response.into_inner())
            .map_err(ClientError::from)
    }

    /// Explicitly abandon an unknown or failed operation without reissuing it.
    pub async fn abandon_github_operation(
        &self,
        message: v1::AbandonGitHubOperationRequest,
        deadline: Option<Duration>,
    ) -> Result<v1::AbandonGitHubOperationResponse, ClientError> {
        let (request, _) = self.github_request(message, deadline).await?;
        self.github_service
            .clone()
            .abandon_git_hub_operation(request)
            .await
            .map(|response| response.into_inner())
            .map_err(ClientError::from)
    }

    async fn github_request<T>(
        &self,
        message: T,
        deadline: Option<Duration>,
    ) -> Result<(Request<T>, Instant), ClientError> {
        let token = self.required_token().await?;
        let effective_deadline = self.config.effective_deadline(deadline);
        let deadline_at = Instant::now()
            .checked_add(effective_deadline)
            .ok_or(ClientError::DeadlineExceeded)?;
        let mut request = Request::new(message);
        request.set_timeout(effective_deadline);
        request
            .metadata_mut()
            .insert("authorization", token.authorization_value()?);
        Ok((request, deadline_at))
    }
}
