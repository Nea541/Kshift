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

fn read_string(slice: KshiftSlice, field: &'static str) -> Result<String, FfiError> {
    read_utf8(slice, field, 1024, false)
}

fn block_on_cancel<T, F>(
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
