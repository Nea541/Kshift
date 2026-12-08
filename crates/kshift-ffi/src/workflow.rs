use crate::{
    client_slot, copy_slice, deadline, github::block_on_cancel, resolve_cancel, run,
    write_bounded_json, FfiError, KshiftBuffer, KshiftSlice, KshiftStatus, MAX_COMMAND_BYTES,
    MAX_EXECUTE_BYTES,
};
use contract::v1;
use kshift_client::{ClientError, KshiftClient};
use serde::{de::DeserializeOwned, Serialize};
use std::{ffi::c_void, future::Future, sync::Arc, time::Duration};

unsafe fn call<I: DeserializeOwned, O: Serialize, F: Future<Output = Result<O, ClientError>>>(
    client: *mut c_void,
    request_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
    operation: impl FnOnce(Arc<KshiftClient>, I, Duration) -> F,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let bytes =
            unsafe { copy_slice(request_json, "workflow request JSON", MAX_COMMAND_BYTES)? };
        let request = serde_json::from_slice(&bytes)
            .map_err(|_| FfiError::InvalidArgument("invalid workflow request JSON".into()))?;
        let cancel = resolve_cancel(cancel)?;
        let response = block_on_cancel(
            &slot.runtime,
            cancel,
            operation(slot.core.clone(), request, deadline(deadline_ms)),
        )?;
        write_bounded_json(&response, out_json, MAX_EXECUTE_BYTES)
    })
}

/// Read the published workflow template and pin. Uses bounded UTF-8 JSON.
///
/// # Safety
/// The input slice and output pointer must be valid for the duration of the call.
#[no_mangle]
pub unsafe extern "C" fn kshift_client_get_workflow_template(
    client: *mut c_void,
    request_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    unsafe {
        call(
            client,
            request_json,
            deadline_ms,
            cancel,
            out_json,
            |core, request: v1::GetWorkflowTemplateRequest, timeout| async move {
                core.get_workflow_template(request, Some(timeout)).await
            },
        )
    }
}

/// Register a new Discussion workflow as its configured owner. Uses bounded UTF-8 JSON.
///
/// # Safety
/// The input slice and output pointer must be valid for the duration of the call.
#[no_mangle]
pub unsafe extern "C" fn kshift_client_create_workflow(
    client: *mut c_void,
    request_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    unsafe {
        call(
            client,
            request_json,
            deadline_ms,
            cancel,
            out_json,
            |core, request: v1::CreateWorkflowRequest, timeout| async move {
                core.create_workflow(request, Some(timeout)).await
            },
        )
    }
}

/// Read the unified delivery-pipeline verdict. Uses bounded UTF-8 JSON.
///
/// # Safety
/// The input slice and output pointer must be valid for the duration of the call.
#[no_mangle]
pub unsafe extern "C" fn kshift_client_get_delivery_pipeline(
    client: *mut c_void,
    request_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    unsafe {
        call(
            client,
            request_json,
            deadline_ms,
            cancel,
            out_json,
            |core, request: v1::GetDeliveryPipelineRequest, timeout| async move {
                core.get_delivery_pipeline(request, Some(timeout)).await
            },
        )
    }
}

/// Read the active workflow prefix, locks and inherited platforms. Uses bounded UTF-8 JSON.
///
/// # Safety
/// The input slice and output pointer must be valid for the duration of the call.
#[no_mangle]
pub unsafe extern "C" fn kshift_client_get_workflow(
    client: *mut c_void,
    request_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    unsafe {
        call(
            client,
            request_json,
            deadline_ms,
            cancel,
            out_json,
            |core, request: v1::GetWorkflowRequest, timeout| async move {
                core.get_workflow(request, Some(timeout)).await
            },
        )
    }
}

/// Submit an explicit, attempt-bound DRI attestation. Uses bounded UTF-8 JSON.
///
/// # Safety
/// The input slice and output pointer must be valid for the duration of the call.
#[no_mangle]
pub unsafe extern "C" fn kshift_client_record_workflow_evidence(
    client: *mut c_void,
    request_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    unsafe {
        call(
            client,
            request_json,
            deadline_ms,
            cancel,
            out_json,
            |core, request: v1::RecordWorkflowEvidenceRequest, timeout| async move {
                core.record_workflow_evidence(request, Some(timeout)).await
            },
        )
    }
}

/// Read server-evaluated gates and effective requirements. Uses bounded UTF-8 JSON.
///
/// # Safety
/// The input slice and output pointer must be valid for the duration of the call.
#[no_mangle]
pub unsafe extern "C" fn kshift_client_explain_workflow_gates(
    client: *mut c_void,
    request_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    unsafe {
        call(
            client,
            request_json,
            deadline_ms,
            cancel,
            out_json,
            |core, request: v1::ExplainWorkflowGatesRequest, timeout| async move {
                core.explain_workflow_gates(request, Some(timeout)).await
            },
        )
    }
}

/// Preview the server's transition decision without changing state. Uses bounded UTF-8 JSON.
///
/// # Safety
/// The input slice and output pointer must be valid for the duration of the call.
#[no_mangle]
pub unsafe extern "C" fn kshift_client_preview_workflow_transition(
    client: *mut c_void,
    request_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    unsafe {
        call(
            client,
            request_json,
            deadline_ms,
            cancel,
            out_json,
            |core, request: v1::PreviewWorkflowTransitionRequest, timeout| async move {
                core.preview_workflow_transition(request, Some(timeout))
                    .await
            },
        )
    }
}

/// Execute or replay one versioned workflow transition. Uses bounded UTF-8 JSON.
///
/// # Safety
/// The input slice and output pointer must be valid for the duration of the call.
#[no_mangle]
pub unsafe extern "C" fn kshift_client_execute_workflow_transition(
    client: *mut c_void,
    request_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    unsafe {
        call(
            client,
            request_json,
            deadline_ms,
            cancel,
            out_json,
            |core, request: v1::ExecuteWorkflowTransitionRequest, timeout| async move {
                core.execute_workflow_transition(request, Some(timeout))
                    .await
            },
        )
    }
}

/// macOS binding RPC; the separate operator credential is never in the JSON body.
///
/// # Safety
/// Input slices and the output pointer must remain valid for the duration of the call.
#[no_mangle]
pub unsafe extern "C" fn kshift_client_list_workflow_binding_sources(
    client: *mut c_void,
    request_json: KshiftSlice,
    session: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    unsafe {
        call(
            client,
            request_json,
            deadline_ms,
            cancel,
            out_json,
            |core, request: v1::ListWorkflowBindingSourcesRequest, timeout| async move {
                if session.len != 64 || session.data.is_null() {
                    return Err(ClientError::InvalidArgument(
                        "invalid macOS binding session credential".into(),
                    ));
                }
                let secret =
                    std::str::from_utf8(std::slice::from_raw_parts(session.data, session.len))
                        .map_err(|_| {
                            ClientError::InvalidArgument(
                                "invalid macOS binding session credential".into(),
                            )
                        })?;
                core.list_workflow_binding_sources(request, secret, Some(timeout))
                    .await
            },
        )
    }
}

/// macOS binding RPC; the separate operator credential is never in the JSON body.
///
/// # Safety
/// Input slices and the output pointer must remain valid for the duration of the call.
#[no_mangle]
pub unsafe extern "C" fn kshift_client_preview_workflow_binding(
    client: *mut c_void,
    request_json: KshiftSlice,
    session: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    unsafe {
        call(
            client,
            request_json,
            deadline_ms,
            cancel,
            out_json,
            |core, request: v1::PreviewWorkflowBindingRequest, timeout| async move {
                if session.len != 64 || session.data.is_null() {
                    return Err(ClientError::InvalidArgument(
                        "invalid macOS binding session credential".into(),
                    ));
                }
                let secret =
                    std::str::from_utf8(std::slice::from_raw_parts(session.data, session.len))
                        .map_err(|_| {
                            ClientError::InvalidArgument(
                                "invalid macOS binding session credential".into(),
                            )
                        })?;
                core.preview_workflow_binding(request, secret, Some(timeout))
                    .await
            },
        )
    }
}

/// macOS binding RPC; the separate operator credential is never in the JSON body.
///
/// # Safety
/// Input slices and the output pointer must remain valid for the duration of the call.
#[no_mangle]
pub unsafe extern "C" fn kshift_client_commit_workflow_binding(
    client: *mut c_void,
    request_json: KshiftSlice,
    session: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    unsafe {
        call(
            client,
            request_json,
            deadline_ms,
            cancel,
            out_json,
            |core, request: v1::CommitWorkflowBindingRequest, timeout| async move {
                if session.len != 64 || session.data.is_null() {
                    return Err(ClientError::InvalidArgument(
                        "invalid macOS binding session credential".into(),
                    ));
                }
                let secret =
                    std::str::from_utf8(std::slice::from_raw_parts(session.data, session.len))
                        .map_err(|_| {
                            ClientError::InvalidArgument(
                                "invalid macOS binding session credential".into(),
                            )
                        })?;
                core.commit_workflow_binding(request, secret, Some(timeout))
                    .await
            },
        )
    }
}

/// S3 workflow PreviewS3WorkflowTransition. Uses bounded UTF-8 JSON.
///
/// # Safety
/// Input/output pointers must be valid for the duration of this call.
#[no_mangle]
pub unsafe extern "C" fn kshift_client_preview_s3_workflow_transition(
    client: *mut c_void,
    request_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    unsafe {
        call(
            client,
            request_json,
            deadline_ms,
            cancel,
            out_json,
            |core, request: v1::PreviewS3WorkflowTransitionRequest, timeout| async move {
                core.preview_s3_workflow_transition(request, Some(timeout))
                    .await
            },
        )
    }
}

/// S3 workflow IssueWorkflowTransitionChallenge. Uses bounded UTF-8 JSON.
///
/// # Safety
/// Input/output pointers must be valid for the duration of this call.
#[no_mangle]
pub unsafe extern "C" fn kshift_client_issue_workflow_transition_challenge(
    client: *mut c_void,
    request_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    unsafe {
        call(
            client,
            request_json,
            deadline_ms,
            cancel,
            out_json,
            |core, request: v1::IssueWorkflowTransitionChallengeRequest, timeout| async move {
                core.issue_workflow_transition_challenge(request, Some(timeout))
                    .await
            },
        )
    }
}

/// S3 workflow CommitS3WorkflowTransition. Uses bounded UTF-8 JSON.
///
/// # Safety
/// Input/output pointers must be valid for the duration of this call.
#[no_mangle]
pub unsafe extern "C" fn kshift_client_commit_s3_workflow_transition(
    client: *mut c_void,
    request_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    unsafe {
        call(
            client,
            request_json,
            deadline_ms,
            cancel,
            out_json,
            |core, request: v1::CommitS3WorkflowTransitionRequest, timeout| async move {
                core.commit_s3_workflow_transition(request, Some(timeout))
                    .await
            },
        )
    }
}
