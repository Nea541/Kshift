use std::{ffi::c_void, future::Future};

use contract::{mutation_to_proto, v1};
use domain::github_write::GitHubMutation;
use serde::Deserialize;
use serde_json::{json, Value};
use tokio_util::sync::CancellationToken;

use crate::{
    buffer::KshiftBuffer, client_slot, deadline, read_utf8, resolve_cancel, run,
    write_bounded_json, FfiError, KshiftSlice, KshiftStatus, MAX_EXECUTE_BYTES,
};

#[derive(Deserialize)]
struct SubmitInput {
    client_id: String,
    command_id: String,
    project_id: String,
    binding_id: String,
    expected_projection_revision: Option<u64>,
    mutation: GitHubMutation,
}

#[derive(Deserialize)]
struct ListInput {
    project_id: String,
    binding_id: Option<String>,
    page_size: u32,
    page_token: Option<String>,
}

#[derive(Deserialize)]
struct SourceDocumentInput {
    project_id: String,
    object_id: String,
    #[serde(default)]
    comment_page_size: u32,
    comment_page_token: Option<String>,
}

#[derive(Deserialize)]
struct RepositoryListInput {
    connection_id: String,
    #[serde(default)]
    page_size: u32,
    page_token: Option<String>,
}

#[derive(Deserialize)]
struct ImportRepositoryInput {
    connection_id: String,
    repository_id: i64,
    project_id: String,
    project_name: String,
    time_zone: String,
    client_id: String,
    command_id: String,
}

#[derive(Deserialize)]
struct SyncStatusInput {
    project_id: String,
    binding_id: String,
}

#[derive(Deserialize)]
struct ReconcileInput {
    project_id: String,
    binding_id: String,
    request_id: String,
}

/// Read one paginated raw GitHub source document through the shared Rust client.
#[no_mangle]
pub extern "C" fn kshift_client_get_github_source_document(
    client: *mut c_void,
    input_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let input = read_json::<SourceDocumentInput>(input_json, "github_source_document")?;
        let cancel = resolve_cancel(cancel)?;
        let response = block_on_cancel(
            &slot.runtime,
            cancel,
            slot.core.get_github_source_document(
                v1::GetGitHubSourceDocumentRequest {
                    project_id: input.project_id,
                    object_id: input.object_id,
                    comment_page_size: input.comment_page_size,
                    comment_page_token: input.comment_page_token,
                },
                Some(deadline(deadline_ms)),
            ),
        )?;
        write_source_document(&response, out_json)
    })
}

/// Submit one controlled GitHub mutation. Input and output are bounded JSON.
#[no_mangle]
pub extern "C" fn kshift_client_submit_github_mutation(
    client: *mut c_void,
    input_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let input = read_json::<SubmitInput>(input_json, "github_mutation")?;
        let cancel = resolve_cancel(cancel)?;
        let request = v1::SubmitGitHubMutationRequest {
            client_id: input.client_id,
            command_id: input.command_id,
            project_id: input.project_id,
            binding_id: input.binding_id,
            expected_projection_revision: input.expected_projection_revision,
            mutation: Some(mutation_to_proto(&input.mutation)),
        };
        let response = block_on_cancel(
            &slot.runtime,
            cancel,
            slot.core
                .submit_github_mutation(request, Some(deadline(deadline_ms))),
        )?;
        write_operation(&response.operation, out_json)
    })
}

/// Read one GitHub operation by project and operation ID.
#[no_mangle]
pub extern "C" fn kshift_client_get_github_operation(
    client: *mut c_void,
    project_id_utf8: KshiftSlice,
    operation_id_utf8: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let project_id = read_string(project_id_utf8, "project_id")?;
        let operation_id = read_string(operation_id_utf8, "operation_id")?;
        let cancel = resolve_cancel(cancel)?;
        let response = block_on_cancel(
            &slot.runtime,
            cancel,
            slot.core.get_github_operation(
                v1::GetGitHubOperationRequest {
                    project_id,
                    operation_id,
                },
                Some(deadline(deadline_ms)),
            ),
        )?;
        write_operation(&response.operation, out_json)
    })
}

/// List bounded GitHub operations for one project.
#[no_mangle]
pub extern "C" fn kshift_client_list_github_operations(
    client: *mut c_void,
    input_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let input = read_json::<ListInput>(input_json, "github_operations_query")?;
        let cancel = resolve_cancel(cancel)?;
        let response = block_on_cancel(
            &slot.runtime,
            cancel,
            slot.core.list_github_operations(
                v1::ListGitHubOperationsRequest {
                    project_id: input.project_id,
                    binding_id: input.binding_id,
                    page_size: input.page_size,
                    page_token: input.page_token,
                },
                Some(deadline(deadline_ms)),
            ),
        )?;
        write_bounded_json(
            &json!({
                "operations": response.operations.iter().map(operation_json).collect::<Vec<_>>(),
                "next_page_token": response.next_page_token,
            }),
            out_json,
            MAX_EXECUTE_BYTES,
        )
    })
}

/// Request reconciliation for one unknown GitHub operation.
#[no_mangle]
pub extern "C" fn kshift_client_reconcile_github_operation(
    client: *mut c_void,
    project_id_utf8: KshiftSlice,
    operation_id_utf8: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let project_id = read_string(project_id_utf8, "project_id")?;
        let operation_id = read_string(operation_id_utf8, "operation_id")?;
        let cancel = resolve_cancel(cancel)?;
        let response = block_on_cancel(
            &slot.runtime,
            cancel,
            slot.core.reconcile_github_operation(
                v1::ReconcileGitHubOperationRequest {
                    project_id,
                    operation_id,
                },
                Some(deadline(deadline_ms)),
            ),
        )?;
        write_operation(&response.operation, out_json)
    })
}

/// Retry a definitively failed GitHub operation when marked retryable.
#[no_mangle]
pub extern "C" fn kshift_client_retry_github_operation(
    client: *mut c_void,
    project_id_utf8: KshiftSlice,
    operation_id_utf8: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let project_id = read_string(project_id_utf8, "project_id")?;
        let operation_id = read_string(operation_id_utf8, "operation_id")?;
        let cancel = resolve_cancel(cancel)?;
        let response = block_on_cancel(
            &slot.runtime,
            cancel,
            slot.core.retry_github_operation(
                v1::RetryGitHubOperationRequest {
                    project_id,
                    operation_id,
                },
                Some(deadline(deadline_ms)),
            ),
        )?;
        write_operation(&response.operation, out_json)
    })
}

/// Abandon an unknown or failed GitHub operation without repeating it.
#[no_mangle]
pub extern "C" fn kshift_client_abandon_github_operation(
    client: *mut c_void,
    project_id_utf8: KshiftSlice,
    operation_id_utf8: KshiftSlice,
    reason_utf8: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let project_id = read_string(project_id_utf8, "project_id")?;
        let operation_id = read_string(operation_id_utf8, "operation_id")?;
        let reason = read_string(reason_utf8, "reason")?;
        let cancel = resolve_cancel(cancel)?;
        let response = block_on_cancel(
            &slot.runtime,
            cancel,
            slot.core.abandon_github_operation(
                v1::AbandonGitHubOperationRequest {
                    project_id,
                    operation_id,
                    reason,
                },
                Some(deadline(deadline_ms)),
            ),
        )?;
        write_operation(&response.operation, out_json)
    })
}

/// List GitHub App connections available to an administrator.
#[no_mangle]
pub extern "C" fn kshift_client_list_github_connections(
    client: *mut c_void,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let cancel = resolve_cancel(cancel)?;
        let response = block_on_cancel(
            &slot.runtime,
            cancel,
            slot.core.list_github_connections(
                v1::ListGitHubConnectionsRequest {},
                Some(deadline(deadline_ms)),
            ),
        )?;
        write_bounded_json(
            &json!({
                "connections": response.connections.iter().map(connection_json).collect::<Vec<_>>(),
            }),
            out_json,
            MAX_EXECUTE_BYTES,
        )
    })
}

/// Read the current user's authorization status for one GitHub connection.
#[no_mangle]
pub extern "C" fn kshift_client_get_github_authorization_status(
    client: *mut c_void,
    connection_id_utf8: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let connection_id = read_string(connection_id_utf8, "connection_id")?;
        let cancel = resolve_cancel(cancel)?;
        let response = block_on_cancel(
            &slot.runtime,
            cancel,
            slot.core.get_github_authorization_status(
                v1::GetGitHubAuthorizationStatusRequest { connection_id },
                Some(deadline(deadline_ms)),
            ),
        )?;
        let status = response.status.as_ref().ok_or_else(|| {
            FfiError::InvalidArgument("authorization status is required".to_owned())
        })?;
        write_bounded_json(
            &authorization_status_json(status),
            out_json,
            MAX_EXECUTE_BYTES,
        )
    })
}

/// List repositories visible to both the installation and current user.
#[no_mangle]
pub extern "C" fn kshift_client_list_github_repositories(
    client: *mut c_void,
    input_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let input = read_json::<RepositoryListInput>(input_json, "github_repositories_query")?;
        let cancel = resolve_cancel(cancel)?;
        let response = block_on_cancel(
            &slot.runtime,
            cancel,
            slot.core.list_github_repositories(
                v1::ListGitHubRepositoriesRequest {
                    connection_id: input.connection_id,
                    page_size: input.page_size,
                    page_token: input.page_token,
                },
                Some(deadline(deadline_ms)),
            ),
        )?;
        write_bounded_json(
            &json!({
                "repositories": response.repositories.iter().map(repository_json).collect::<Vec<_>>(),
                "next_page_token": response.next_page_token,
            }),
            out_json,
            MAX_EXECUTE_BYTES,
        )
    })
}

/// List GitHub bindings for one Kshift project.
#[no_mangle]
pub extern "C" fn kshift_client_list_github_bindings(
    client: *mut c_void,
    project_id_utf8: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let project_id = read_string(project_id_utf8, "project_id")?;
        let cancel = resolve_cancel(cancel)?;
        let response = block_on_cancel(
            &slot.runtime,
            cancel,
            slot.core.list_github_bindings(
                v1::ListGitHubBindingsRequest { project_id },
                Some(deadline(deadline_ms)),
            ),
        )?;
        write_bounded_json(
            &json!({
                "bindings": response.bindings.iter().map(binding_json).collect::<Vec<_>>(),
                "permission": response.permission.as_ref().map(permission_json),
            }),
            out_json,
            MAX_EXECUTE_BYTES,
        )
    })
}

/// Import or reuse one repository binding and project.
#[no_mangle]
pub extern "C" fn kshift_client_import_github_repository(
    client: *mut c_void,
    input_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let input = read_json::<ImportRepositoryInput>(input_json, "github_import")?;
        let cancel = resolve_cancel(cancel)?;
        let response = block_on_cancel(
            &slot.runtime,
            cancel,
            slot.core.import_github_repository(
                v1::ImportGitHubRepositoryRequest {
                    connection_id: input.connection_id,
                    repository_id: input.repository_id,
                    project_id: input.project_id,
                    project_name: input.project_name,
                    time_zone: input.time_zone,
                    client_id: input.client_id,
                    command_id: input.command_id,
                },
                Some(deadline(deadline_ms)),
            ),
        )?;
        let project = response
            .project
            .as_ref()
            .ok_or_else(|| FfiError::InvalidArgument("project is required".to_owned()))?;
        let binding = response
            .binding
            .as_ref()
            .ok_or_else(|| FfiError::InvalidArgument("binding is required".to_owned()))?;
        write_bounded_json(
            &json!({
                "project": project_json(project),
                "binding": binding_json(binding),
                "reused_existing": response.reused_existing,
            }),
            out_json,
            MAX_EXECUTE_BYTES,
        )
    })
}

/// Read backfill checkpoints and freshness for one GitHub binding.
#[no_mangle]
pub extern "C" fn kshift_client_get_github_sync_status(
    client: *mut c_void,
    input_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let input = read_json::<SyncStatusInput>(input_json, "github_sync_status")?;
        let cancel = resolve_cancel(cancel)?;
        let response = block_on_cancel(
            &slot.runtime,
            cancel,
            slot.core.get_github_sync_status(
                v1::GetGitHubSyncStatusRequest {
                    project_id: input.project_id,
                    binding_id: input.binding_id,
                },
                Some(deadline(deadline_ms)),
            ),
        )?;
        let binding = response
            .binding
            .as_ref()
            .ok_or_else(|| FfiError::InvalidArgument("binding is required".to_owned()))?;
        write_bounded_json(
            &json!({
                "binding": binding_json(binding),
                "rate_limit": response.rate_limit.as_ref().map(|rate| json!({
                    "remaining": rate.remaining,
                    "reset_at": rate.reset_at.as_ref().and_then(timestamp_json),
                    "retry_after_seconds": rate.retry_after_seconds,
                })),
                "scan_generation": response.scan_generation,
                "backfill_complete": response.backfill_complete,
                "completed_streams": response.completed_streams,
                "total_streams": response.total_streams,
                "pending_streams": response.pending_streams,
                "run_state": response.run_state,
                "pages_seen": response.pages_seen,
                "objects_seen": response.objects_seen,
                "objects_changed": response.objects_changed,
                "run_started_at": response.run_started_at.as_ref().and_then(timestamp_json),
                "last_error_class": response.last_error_class,
                "last_error_summary": response.last_error_summary,
            }),
            out_json,
            MAX_EXECUTE_BYTES,
        )
    })
}

/// Queue a GitHub reconciliation using an idempotent request identity.
#[no_mangle]
pub extern "C" fn kshift_client_trigger_github_reconcile(
    client: *mut c_void,
    input_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let input = read_json::<ReconcileInput>(input_json, "github_reconcile")?;
        let cancel = resolve_cancel(cancel)?;
        let response = block_on_cancel(
            &slot.runtime,
            cancel,
            slot.core.trigger_github_reconcile(
                v1::TriggerGitHubReconcileRequest {
                    project_id: input.project_id,
                    binding_id: input.binding_id,
                    request_id: input.request_id,
                },
                Some(deadline(deadline_ms)),
            ),
        )?;
        write_bounded_json(
            &json!({
                "binding_id": response.binding_id,
                "scan_generation": response.scan_generation,
                "already_running": response.already_running,
            }),
            out_json,
            MAX_EXECUTE_BYTES,
        )
    })
}

fn connection_json(connection: &v1::GitHubConnection) -> Value {
    json!({
        "connection_id": connection.connection_id,
        "host": connection.host,
        "state": connection_state_name(connection.state),
        "app_id": connection.app_id,
        "installation_id": connection.installation_id,
        "provider_version": connection.provider_version,
        "capability_profile": connection.capability_profile,
        "client_id": connection.client_id,
    })
}

fn authorization_status_json(status: &v1::GitHubAuthorizationStatus) -> Value {
    json!({
        "connection_id": status.connection_id,
        "state": authorization_state_name(status.state),
        "github_user_id": status.github_user_id,
        "login": status.login,
        "checked_at": status.checked_at.as_ref().and_then(timestamp_json),
        "action_url": status.action_url,
        "message": status.message,
    })
}

fn repository_json(repository: &v1::GitHubRepositorySummary) -> Value {
    json!({
        "repository_id": repository.repository_id,
        "full_name": repository.full_name,
        "visibility": repository.visibility,
        "default_branch": repository.default_branch,
        "archived": repository.archived,
        "source_url": repository.source_url,
        "external_updated_at": repository.external_updated_at.as_ref().and_then(timestamp_json),
        "last_synced_at": repository.last_synced_at.as_ref().and_then(timestamp_json),
    })
}

fn binding_json(binding: &v1::GitHubBinding) -> Value {
    json!({
        "binding_id": binding.binding_id,
        "project_id": binding.project_id,
        "connection_id": binding.connection_id,
        "repository": binding.repository.as_ref().map(repository_json),
        "role": binding.role,
        "is_primary": binding.is_primary,
        "freshness": freshness_name(binding.freshness),
        "projection_revision": binding.projection_revision,
        "version": binding.version,
        "last_success_at": binding.last_success_at.as_ref().and_then(timestamp_json),
        "last_attempt_at": binding.last_attempt_at.as_ref().and_then(timestamp_json),
        "next_poll_at": binding.next_poll_at.as_ref().and_then(timestamp_json),
        "error_class": binding.error_class,
        "error_summary": binding.error_summary,
    })
}

fn permission_json(permission: &v1::GitHubPermissionInfo) -> Value {
    json!({
        "allowed": permission.allowed,
        "effective_access": effective_access_name(permission.effective_access),
        "reason": permission_reason_name(permission.reason),
        "checked_at": permission.checked_at.as_ref().and_then(timestamp_json),
        "source_version": permission.source_version,
        "github_user_id": permission.github_user_id,
    })
}

fn project_json(project: &v1::Project) -> Value {
    json!({
        "id": project.id,
        "name": project.name,
        "time_zone": project.time_zone,
        "current_revision": project.revision,
        "created_at": project.created_at.as_ref().and_then(timestamp_json),
        "updated_at": project.updated_at.as_ref().and_then(timestamp_json),
    })
}

fn connection_state_name(value: i32) -> &'static str {
    match v1::GitHubConnectionState::try_from(value) {
        Ok(v1::GitHubConnectionState::Configuring) => "configuring",
        Ok(v1::GitHubConnectionState::Active) => "active",
        Ok(v1::GitHubConnectionState::Unauthorized) => "unauthorized",
        Ok(v1::GitHubConnectionState::Disabled) => "disabled",
        Ok(v1::GitHubConnectionState::Error) => "error",
        _ => "unspecified",
    }
}

fn authorization_state_name(value: i32) -> &'static str {
    match v1::GitHubUserAuthorizationState::try_from(value) {
        Ok(v1::GitHubUserAuthorizationState::Active) => "active",
        Ok(v1::GitHubUserAuthorizationState::ReauthRequired) => "reauth_required",
        Ok(v1::GitHubUserAuthorizationState::Revoked) => "revoked",
        Ok(v1::GitHubUserAuthorizationState::Missing) => "missing",
        _ => "unspecified",
    }
}

fn read_string(slice: KshiftSlice, field: &'static str) -> Result<String, FfiError> {
    read_utf8(slice, field, 1024, false)
}

pub(crate) fn block_on_cancel<T, F>(
    runtime: &tokio::runtime::Runtime,
    cancel: CancellationToken,
    future: F,
) -> Result<T, FfiError>
where
    F: Future<Output = Result<T, kshift_client::ClientError>>,
{
    runtime.block_on(async {
        tokio::select! {
            _ = cancel.cancelled() => Err(FfiError::Client(kshift_client::ClientError::Cancelled)),
            result = future => result.map_err(FfiError::Client),
        }
    })
}

fn read_json<T: for<'de> Deserialize<'de>>(
    slice: KshiftSlice,
    field: &'static str,
) -> Result<T, FfiError> {
    let bytes = unsafe { crate::buffer::copy_slice(slice, field, crate::MAX_COMMAND_BYTES)? };
    serde_json::from_slice(&bytes)
        .map_err(|_| FfiError::InvalidArgument(format!("{field} must be valid JSON")))
}

fn write_operation(
    operation: &Option<v1::GitHubOperation>,
    out_json: *mut KshiftBuffer,
) -> Result<(), FfiError> {
    let operation = operation
        .as_ref()
        .ok_or_else(|| FfiError::InvalidArgument("operation is required".to_owned()))?;
    write_bounded_json(&operation_json(operation), out_json, MAX_EXECUTE_BYTES)
}

fn write_source_document(
    response: &v1::GetGitHubSourceDocumentResponse,
    out_json: *mut KshiftBuffer,
) -> Result<(), FfiError> {
    let object = response
        .object
        .as_ref()
        .ok_or_else(|| FfiError::InvalidArgument("object is required".to_owned()))?;
    let permission = response
        .permission
        .as_ref()
        .ok_or_else(|| FfiError::InvalidArgument("permission is required".to_owned()))?;
    write_bounded_json(
        &json!({
            "object": source_object_json(object),
            "body_markdown": response.body_markdown,
            "body_is_truncated": response.body_is_truncated,
            "comments_are_truncated": response.comments_are_truncated,
            "comments": response.comments.iter().map(source_comment_json).collect::<Vec<_>>(),
            "next_comment_page_token": response.next_comment_page_token,
            "permission": {
                "allowed": permission.allowed,
                "effective_access": effective_access_name(permission.effective_access),
                "reason": permission_reason_name(permission.reason),
                "checked_at": permission.checked_at.as_ref().and_then(timestamp_json),
                "source_version": permission.source_version,
                "github_user_id": permission.github_user_id,
            },
        }),
        out_json,
        MAX_EXECUTE_BYTES,
    )
}

fn source_object_json(object: &v1::GitHubObject) -> Value {
    json!({
        "object_id": object.object_id,
        "binding_id": object.binding_id,
        "kind": object_kind_name(object.kind),
        "external_object_id": object.external_object_id,
        "parent_external_object_id": object.parent_external_object_id,
        "source_version": object.source_version,
        "title": object.title,
        "workflow_state": object.workflow_state,
        "author_login": object.author_login,
        "source_url": object.source_url,
        "external_updated_at": object.external_updated_at.as_ref().and_then(timestamp_json),
        "last_synced_at": object.last_synced_at.as_ref().and_then(timestamp_json),
        "freshness": freshness_name(object.freshness),
        "metadata": parse_json(&object.metadata_json),
        "is_truncated": object.is_truncated,
        "visibility": visibility_name(object.visibility),
        "tombstoned_at": object.tombstoned_at.as_ref().and_then(timestamp_json),
    })
}

fn source_comment_json(comment: &v1::GitHubSourceComment) -> Value {
    json!({
        "comment_id": comment.comment_id,
        "external_comment_id": comment.external_comment_id,
        "parent_external_comment_id": comment.parent_external_comment_id,
        "author_login": comment.author_login,
        "body_markdown": comment.body_markdown,
        "is_truncated": comment.is_truncated,
        "source_created_at": comment.source_created_at.as_ref().and_then(timestamp_json),
        "source_updated_at": comment.source_updated_at.as_ref().and_then(timestamp_json),
        "provider_position": comment.provider_position,
        "source_url": comment.source_url,
    })
}

fn operation_json(operation: &v1::GitHubOperation) -> Value {
    json!({
        "operation_id": operation.operation_id,
        "command_id": operation.command_id,
        "project_id": operation.project_id,
        "binding_id": operation.binding_id,
        "kind": mutation_kind_name(operation.kind),
        "state": operation_state_name(operation.state),
        "target_object_id": operation.target_object_id,
        "expected_projection_revision": operation.expected_projection_revision,
        "expected_source_version": operation.expected_source_version,
        "request_summary": parse_json(&operation.request_summary_json),
        "attempt_count": operation.attempt_count,
        "retryable": operation.retryable,
        "requires_reconciliation": operation.requires_reconciliation,
        "error_class": operation.error_class.map(operation_error_name),
        "error_message": operation.error_message,
        "result": operation.result.as_ref().map(|result| json!({
            "external_object_id": result.external_object_id,
            "external_number": result.external_number,
            "source_url": result.source_url,
            "source_version": result.source_version,
            "summary": parse_json(&result.summary_json),
            "response_sha256": result.response_sha256,
        })),
        "created_at": operation.created_at.as_ref().and_then(timestamp_json),
        "updated_at": operation.updated_at.as_ref().and_then(timestamp_json),
        "completed_at": operation.completed_at.as_ref().and_then(timestamp_json),
        "github_actor_id": operation.github_actor_id,
        "github_actor_login": operation.github_actor_login,
    })
}

fn parse_json(value: &str) -> Value {
    serde_json::from_str(value).unwrap_or(Value::Null)
}

fn timestamp_json(value: &prost_types::Timestamp) -> Option<String> {
    let value = chrono::DateTime::from_timestamp(value.seconds, u32::try_from(value.nanos).ok()?)?;
    Some(value.to_rfc3339())
}

fn operation_state_name(value: i32) -> &'static str {
    match v1::GitHubOperationState::try_from(value) {
        Ok(v1::GitHubOperationState::Pending) => "pending",
        Ok(v1::GitHubOperationState::Confirmed) => "confirmed",
        Ok(v1::GitHubOperationState::Failed) => "failed",
        Ok(v1::GitHubOperationState::Unknown) => "unknown",
        _ => "unspecified",
    }
}

fn mutation_kind_name(value: i32) -> &'static str {
    match v1::GitHubMutationKind::try_from(value) {
        Ok(v1::GitHubMutationKind::CreateIssue) => "create_issue",
        Ok(v1::GitHubMutationKind::CreateDiscussion) => "create_discussion",
        Ok(v1::GitHubMutationKind::AddComment) => "add_comment",
        Ok(v1::GitHubMutationKind::SetLabels) => "set_labels",
        Ok(v1::GitHubMutationKind::SetAssignees) => "set_assignees",
        Ok(v1::GitHubMutationKind::SetMilestone) => "set_milestone",
        Ok(v1::GitHubMutationKind::SetState) => "set_state",
        Ok(v1::GitHubMutationKind::CreatePullRequest) => "create_pull_request",
        _ => "unspecified",
    }
}

fn operation_error_name(value: i32) -> &'static str {
    match v1::GitHubOperationErrorClass::try_from(value) {
        Ok(v1::GitHubOperationErrorClass::PermissionDenied) => "permission_denied",
        Ok(v1::GitHubOperationErrorClass::AuthorizationRequired) => "authorization_required",
        Ok(v1::GitHubOperationErrorClass::RateLimited) => "rate_limited",
        Ok(v1::GitHubOperationErrorClass::Transient) => "transient",
        Ok(v1::GitHubOperationErrorClass::Validation) => "validation",
        Ok(v1::GitHubOperationErrorClass::Conflict) => "conflict",
        Ok(v1::GitHubOperationErrorClass::Ambiguous) => "ambiguous",
        Ok(v1::GitHubOperationErrorClass::InvalidResponse) => "invalid_response",
        Ok(v1::GitHubOperationErrorClass::Unknown) => "unknown",
        Ok(v1::GitHubOperationErrorClass::Abandoned) => "abandoned",
        _ => "unspecified",
    }
}

fn object_kind_name(value: i32) -> &'static str {
    match v1::GitHubObjectKind::try_from(value) {
        Ok(v1::GitHubObjectKind::Repository) => "repository",
        Ok(v1::GitHubObjectKind::Issue) => "issue",
        Ok(v1::GitHubObjectKind::Discussion) => "discussion",
        Ok(v1::GitHubObjectKind::PullRequest) => "pull_request",
        Ok(v1::GitHubObjectKind::Commit) => "commit",
        Ok(v1::GitHubObjectKind::Review) => "review",
        Ok(v1::GitHubObjectKind::CheckRun) => "check_run",
        _ => "unknown",
    }
}

fn freshness_name(value: i32) -> &'static str {
    match v1::GitHubFreshness::try_from(value) {
        Ok(v1::GitHubFreshness::Backfilling) => "backfilling",
        Ok(v1::GitHubFreshness::Fresh) => "fresh",
        Ok(v1::GitHubFreshness::Stale) => "stale",
        Ok(v1::GitHubFreshness::Unauthorized) => "unauthorized",
        Ok(v1::GitHubFreshness::Error) => "error",
        Ok(v1::GitHubFreshness::Disabled) => "disabled",
        _ => "unknown",
    }
}

fn visibility_name(value: i32) -> &'static str {
    match v1::GitHubObjectVisibility::try_from(value) {
        Ok(v1::GitHubObjectVisibility::Visible) => "visible",
        Ok(v1::GitHubObjectVisibility::Inaccessible) => "inaccessible",
        Ok(v1::GitHubObjectVisibility::Deleted) => "deleted",
        _ => "unknown",
    }
}

fn effective_access_name(value: i32) -> &'static str {
    match v1::GitHubEffectiveAccess::try_from(value) {
        Ok(v1::GitHubEffectiveAccess::None) => "none",
        Ok(v1::GitHubEffectiveAccess::Read) => "read",
        Ok(v1::GitHubEffectiveAccess::Write) => "write",
        Ok(v1::GitHubEffectiveAccess::Admin) => "admin",
        _ => "unknown",
    }
}

fn permission_reason_name(value: i32) -> &'static str {
    match v1::GitHubPermissionReason::try_from(value) {
        Ok(v1::GitHubPermissionReason::Allowed) => "allowed",
        Ok(v1::GitHubPermissionReason::KshiftProjectDenied) => "kshift_project_denied",
        Ok(v1::GitHubPermissionReason::GithubRepoDenied) => "github_repo_denied",
        Ok(v1::GitHubPermissionReason::AppPermissionDenied) => "app_permission_denied",
        Ok(v1::GitHubPermissionReason::AuthorizationMissing) => "authorization_missing",
        Ok(v1::GitHubPermissionReason::PermissionUnverified) => "permission_unverified",
        Ok(v1::GitHubPermissionReason::ConnectionUnauthorized) => "connection_unauthorized",
        _ => "unknown",
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn import_support_projection_keeps_authorization_binding_and_progress_fields() {
        let authorization = v1::GitHubAuthorizationStatus {
            connection_id: "connection-1".to_owned(),
            state: v1::GitHubUserAuthorizationState::ReauthRequired as i32,
            github_user_id: Some(9001),
            login: Some("octocat".to_owned()),
            checked_at: Some(prost_types::Timestamp {
                seconds: 1_797_000_000,
                nanos: 0,
            }),
            action_url: Some(
                "https://github.com/settings/connections/applications/client-1".to_owned(),
            ),
            message: "renew authorization".to_owned(),
        };
        let binding = v1::GitHubBinding {
            binding_id: "binding-1".to_owned(),
            project_id: "project-1".to_owned(),
            connection_id: "connection-1".to_owned(),
            repository: Some(v1::GitHubRepositorySummary {
                repository_id: 42,
                full_name: "wyz541/Kshift".to_owned(),
                visibility: "private".to_owned(),
                default_branch: "main".to_owned(),
                archived: false,
                source_url: "https://github.com/wyz541/Kshift".to_owned(),
                external_updated_at: None,
                last_synced_at: None,
            }),
            role: "read".to_owned(),
            is_primary: true,
            freshness: v1::GitHubFreshness::Backfilling as i32,
            projection_revision: 3,
            version: 1,
            last_success_at: None,
            last_attempt_at: None,
            next_poll_at: None,
            error_class: None,
            error_summary: None,
        };
        let authorization = authorization_status_json(&authorization);
        let binding = binding_json(&binding);
        assert_eq!(authorization["state"], "reauth_required");
        assert_eq!(authorization["github_user_id"], 9001);
        assert_eq!(binding["repository"]["full_name"], "wyz541/Kshift");
        assert_eq!(binding["freshness"], "backfilling");
        assert_eq!(binding["projection_revision"], 3);
    }

    #[test]
    fn source_projection_preserves_identity_freshness_and_order_fields() {
        let object = v1::GitHubObject {
            object_id: "github-object-211".to_owned(),
            binding_id: "binding-kshift".to_owned(),
            kind: v1::GitHubObjectKind::Discussion as i32,
            external_object_id: "211".to_owned(),
            parent_external_object_id: None,
            source_version: "2026-12-01T14:20:00Z".to_owned(),
            title: Some("RFC".to_owned()),
            workflow_state: Some("open".to_owned()),
            author_login: Some("wyz541".to_owned()),
            source_url: "https://github.com/wyz541/Kshift/discussions/211".to_owned(),
            external_updated_at: None,
            last_synced_at: None,
            freshness: v1::GitHubFreshness::Stale as i32,
            metadata_json: "{}".to_owned(),
            is_truncated: false,
            visibility: v1::GitHubObjectVisibility::Visible as i32,
            tombstoned_at: None,
        };
        let comment = v1::GitHubSourceComment {
            comment_id: "comment-1".to_owned(),
            external_comment_id: "IC_1".to_owned(),
            parent_external_comment_id: None,
            author_login: Some("mia".to_owned()),
            body_markdown: "raw".to_owned(),
            is_truncated: false,
            source_created_at: None,
            source_updated_at: None,
            provider_position: 7,
            source_url: Some("https://github.com/o/r/discussions/1#discussioncomment-1".to_owned()),
        };

        let projection = source_object_json(&object);
        let comment_projection = source_comment_json(&comment);

        assert_eq!(projection["kind"], "discussion");
        assert_eq!(projection["freshness"], "stale");
        assert_eq!(projection["visibility"], "visible");
        assert_eq!(comment_projection["provider_position"], 7);
        assert_eq!(comment_projection["body_markdown"], "raw");
        assert_eq!(
            comment_projection["source_url"],
            "https://github.com/o/r/discussions/1#discussioncomment-1"
        );
        assert_eq!(freshness_name(99), "unknown");
        assert_eq!(permission_reason_name(99), "unknown");
    }
}
