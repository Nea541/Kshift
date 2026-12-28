#![deny(missing_docs)]
#![allow(unsafe_code)]

//! Bounded C ABI for the Kshift Rust client.
//!
//! Opaque handle values are registry identifiers. The C caller must never
//! dereference them. All exported functions catch panics and return a status
//! code. JSON buffers are owned by Rust and released with `kshift_buffer_free`.

mod buffer;
mod command;
mod error;
mod github;
mod queue;
mod registry;
mod workflow;
pub use workflow::*;

pub mod host;

use std::ffi::{c_char, c_void};
use std::ptr;
use std::sync::Arc;
use std::time::Duration;

use contract::{v1, MAX_ATTACHMENT_BYTES, MAX_UNARY_REQUEST_BYTES, MAX_UNARY_RESPONSE_BYTES};
use domain::CommandEnvelope;
use kshift_client::{
    AuthToken, ClientConfig, ClientEvent, KshiftClient, ReconnectNotice, ResetNotice,
    DEFAULT_DEADLINE, MAX_RESPONSE_BYTES,
};
use serde::Serialize;
use serde_json::json;
use tokio::sync::mpsc;
use tokio_util::sync::CancellationToken;
use uuid::Uuid;

use buffer::{copy_slice, free_buffer, write_buffer};
pub use buffer::{KshiftBuffer, KshiftSlice};
use error::{run, FfiError, KshiftStatus};
use queue::ByteQueue;
use registry::{ClientSlot, SubscriptionSlot};

const MAX_ENDPOINT_BYTES: usize = 2048;
const MAX_CA_BYTES: usize = 1024 * 1024;
const MAX_TOKEN_BYTES: usize = 8192;
const MAX_COMMAND_BYTES: usize = MAX_UNARY_REQUEST_BYTES;
const MAX_SNAPSHOT_BYTES: usize = MAX_UNARY_RESPONSE_BYTES;
const MAX_LIST_BYTES: usize = MAX_UNARY_RESPONSE_BYTES;
const MAX_EXECUTE_BYTES: usize = MAX_UNARY_RESPONSE_BYTES;
const MAX_PLAN_DEPTH_BYTES: usize = MAX_UNARY_RESPONSE_BYTES;
const MAX_PLAN_REPORT_BYTES: usize = MAX_UNARY_RESPONSE_BYTES;
const MAX_GITHUB_WORK_ITEMS_BYTES: usize = MAX_UNARY_RESPONSE_BYTES;
const GITHUB_WORK_ITEM_PAGE_LIMIT: usize = 10;
const MAX_STREAM_ITEM_BYTES: usize = MAX_UNARY_RESPONSE_BYTES;
const EVENT_QUEUE_ITEMS: usize = 64;
const EVENT_QUEUE_BYTES: usize = 32 * 1024 * 1024;

/// Client configuration passed by value. Slices are borrowed only for this call.
#[repr(C)]
pub struct KshiftClientConfig {
    endpoint_utf8: KshiftSlice,
    ca_pem: KshiftSlice,
    tls_domain_utf8: KshiftSlice,
    default_deadline_ms: u64,
    max_response_bytes: usize,
}

/// Create a client handle. The first RPC establishes the TLS connection.
#[no_mangle]
pub extern "C" fn kshift_client_create(
    config: *const KshiftClientConfig,
    out_client: *mut *mut c_void,
) -> KshiftStatus {
    run(|| {
        let out_client = checked_output(out_client)?;
        unsafe {
            out_client.write(ptr::null_mut());
        }
        let config = read_config(config)?;
        let runtime = registry::new_runtime()?;
        let core = Arc::new(runtime.block_on(async { KshiftClient::new(config) })?);
        let slot = Arc::new(ClientSlot {
            runtime,
            core,
            shutdown: CancellationToken::new(),
        });
        let id = registry::insert_client(slot);
        unsafe {
            out_client.write(registry::id_handle(id));
        }
        Ok(())
    })
}

/// Destroy a client and all subscriptions owned by that client.
#[no_mangle]
pub extern "C" fn kshift_client_destroy(client: *mut c_void) -> KshiftStatus {
    run(|| {
        let id = registry::handle_id(client).ok_or(FfiError::InvalidHandle)?;
        let slot = registry::remove_client(id)?;
        slot.shutdown.cancel();
        for subscription in registry::remove_subscriptions_for_client(id) {
            subscription.shutdown();
        }
        Ok(())
    })
}

/// Replace the client bearer token.
#[no_mangle]
pub extern "C" fn kshift_client_update_token(
    client: *mut c_void,
    token_utf8: KshiftSlice,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let token = read_utf8(token_utf8, "token", MAX_TOKEN_BYTES, false)?;
        let token = AuthToken::new(token)?;
        slot.runtime.block_on(slot.core.set_token(token));
        Ok(())
    })
}

/// Clear the token and all business caches.
#[no_mangle]
pub extern "C" fn kshift_client_clear_token(client: *mut c_void) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        slot.runtime.block_on(slot.core.clear_token());
        Ok(())
    })
}

/// Clear every project snapshot and attachment cache.
#[no_mangle]
pub extern "C" fn kshift_client_clear_caches(client: *mut c_void) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        slot.core.clear_caches();
        Ok(())
    })
}

/// Clear one project's snapshot cache.
#[no_mangle]
pub extern "C" fn kshift_client_clear_project_cache(
    client: *mut c_void,
    project_id_utf8: KshiftSlice,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let project_id = read_project_id(project_id_utf8)?;
        slot.core.clear_project(project_id);
        Ok(())
    })
}

/// Cache one attachment by SHA-256 key.
#[no_mangle]
pub extern "C" fn kshift_client_cache_attachment(
    client: *mut c_void,
    sha256_hex_utf8: KshiftSlice,
    bytes: KshiftSlice,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let key = read_utf8(sha256_hex_utf8, "sha256_hex", 64, false)?;
        let bytes = unsafe { copy_slice(bytes, "attachment", MAX_ATTACHMENT_BYTES)? };
        slot.core.cache_attachment(&key, &bytes)?;
        Ok(())
    })
}

/// Read one cached attachment by SHA-256 key.
///
/// # Safety
/// `out_bytes` must be null or writable storage for one output buffer.
#[no_mangle]
pub unsafe extern "C" fn kshift_client_get_cached_attachment(
    client: *mut c_void,
    sha256_hex_utf8: KshiftSlice,
    out_bytes: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let key = read_utf8(sha256_hex_utf8, "sha256_hex", 64, false)?;
        let bytes = slot
            .core
            .cached_attachment(&key)
            .ok_or_else(|| FfiError::Client(kshift_client::ClientError::CacheMiss(key.clone())))?;
        write_buffer(bytes, out_bytes)
    })
}

/// Clear the attachment cache.
#[no_mangle]
pub extern "C" fn kshift_client_clear_attachment_cache(client: *mut c_void) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        slot.core.clear_attachment_cache();
        Ok(())
    })
}

/// List projects visible to the current identity.
#[no_mangle]
pub extern "C" fn kshift_client_list_projects(
    client: *mut c_void,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let deadline = deadline(deadline_ms);
        let cancel = resolve_cancel(cancel)?;
        let projects = slot
            .runtime
            .block_on(slot.core.list_projects(Some(deadline), &cancel))?;
        write_bounded_json(&projects, out_json, MAX_LIST_BYTES)
    })
}

/// List every Workspace visible to the current identity as JSON.
#[no_mangle]
pub extern "C" fn kshift_client_list_workspaces(
    client: *mut c_void,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let cancel = resolve_cancel(cancel)?;
        let workspaces = slot.runtime.block_on(
            slot.core
                .list_workspaces(Some(deadline(deadline_ms)), &cancel),
        )?;
        write_bounded_json(&workspaces, out_json, MAX_LIST_BYTES)
    })
}

/// List projects strictly inside one explicit Workspace as JSON.
#[no_mangle]
pub extern "C" fn kshift_client_list_workspace_projects(
    client: *mut c_void,
    workspace_id_utf8: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let workspace_id = read_workspace_id(workspace_id_utf8)?;
        let cancel = resolve_cancel(cancel)?;
        let projects = slot.runtime.block_on(slot.core.list_workspace_projects(
            workspace_id,
            Some(deadline(deadline_ms)),
            &cancel,
        ))?;
        write_bounded_json(&projects, out_json, MAX_LIST_BYTES)
    })
}

/// Fetch one Workspace snapshot as JSON.
#[no_mangle]
pub extern "C" fn kshift_client_get_workspace_snapshot(
    client: *mut c_void,
    workspace_id_utf8: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let workspace_id = read_workspace_id(workspace_id_utf8)?;
        let cancel = resolve_cancel(cancel)?;
        let snapshot = slot.runtime.block_on(slot.core.get_workspace_snapshot(
            workspace_id,
            Some(deadline(deadline_ms)),
            &cancel,
        ))?;
        write_bounded_json(&snapshot, out_json, MAX_SNAPSHOT_BYTES)
    })
}

/// Search candidate Workspace members using strict snake_case JSON input.
#[no_mangle]
pub extern "C" fn kshift_client_search_workspace_member_candidates(
    client: *mut c_void,
    input_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let bytes = unsafe { copy_slice(input_json, "input_json", MAX_COMMAND_BYTES)? };
        let input = command::workspace_member_search_from_json(&bytes)?;
        let cancel = resolve_cancel(cancel)?;
        let candidates = slot
            .runtime
            .block_on(slot.core.search_workspace_member_candidates(
                input.workspace_id,
                &input.query,
                input.limit,
                Some(deadline(deadline_ms)),
                &cancel,
            ))?;
        write_bounded_json(&candidates, out_json, MAX_LIST_BYTES)
    })
}

/// Execute one typed, idempotent Workspace command.
#[no_mangle]
pub extern "C" fn kshift_client_execute_workspace_command(
    client: *mut c_void,
    command_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let bytes = unsafe { copy_slice(command_json, "command_json", MAX_COMMAND_BYTES)? };
        let command = command::workspace_command_from_json(&bytes)?;
        let cancel = resolve_cancel(cancel)?;
        let result = slot.runtime.block_on(slot.core.execute_workspace_command(
            &command,
            Some(deadline(deadline_ms)),
            &cancel,
        ))?;
        let bytes = serde_json::to_vec(&result).map_err(|_| FfiError::Internal)?;
        write_bounded_owned_bytes(bytes, out_json, MAX_EXECUTE_BYTES)
    })
}

/// Create one single-use Workspace invite link; the raw URL is returned once.
#[no_mangle]
pub extern "C" fn kshift_client_create_workspace_invite_link(
    client: *mut c_void,
    request_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let bytes = unsafe { copy_slice(request_json, "request_json", MAX_COMMAND_BYTES)? };
        let request = command::workspace_invite_create_from_json(&bytes)?;
        let cancel = resolve_cancel(cancel)?;
        let result = slot
            .runtime
            .block_on(slot.core.create_workspace_invite_link(
                &request,
                Some(deadline(deadline_ms)),
                &cancel,
            ))?;
        write_bounded_json(&result, out_json, MAX_EXECUTE_BYTES)
    })
}

/// List Workspace invite metadata without exposing raw invitation secrets.
#[no_mangle]
pub extern "C" fn kshift_client_list_workspace_invite_links(
    client: *mut c_void,
    workspace_id_utf8: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let workspace_id = read_workspace_id(workspace_id_utf8)?;
        let cancel = resolve_cancel(cancel)?;
        let invites = slot
            .runtime
            .block_on(slot.core.list_workspace_invite_links(
                workspace_id,
                Some(deadline(deadline_ms)),
                &cancel,
            ))?;
        write_bounded_json(&invites, out_json, MAX_LIST_BYTES)
    })
}

/// Revoke one unaccepted Workspace invite link.
#[no_mangle]
pub extern "C" fn kshift_client_revoke_workspace_invite_link(
    client: *mut c_void,
    request_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let bytes = unsafe { copy_slice(request_json, "request_json", MAX_COMMAND_BYTES)? };
        let request = command::workspace_invite_revoke_from_json(&bytes)?;
        let cancel = resolve_cancel(cancel)?;
        let result = slot
            .runtime
            .block_on(slot.core.revoke_workspace_invite_link(
                &request,
                Some(deadline(deadline_ms)),
                &cancel,
            ))?;
        write_bounded_json(&result, out_json, MAX_EXECUTE_BYTES)
    })
}

/// Accept one Workspace invite for the authenticated app_user.
#[no_mangle]
pub extern "C" fn kshift_client_accept_workspace_invite_link(
    client: *mut c_void,
    request_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let bytes = unsafe { copy_slice(request_json, "request_json", MAX_COMMAND_BYTES)? };
        let request = command::workspace_invite_accept_from_json(&bytes)?;
        let cancel = resolve_cancel(cancel)?;
        let result = slot
            .runtime
            .block_on(slot.core.accept_workspace_invite_link(
                &request,
                Some(deadline(deadline_ms)),
                &cancel,
            ))?;
        write_bounded_json(&result, out_json, MAX_EXECUTE_BYTES)
    })
}

/// Sign in with an Apple assertion selected by the native host.
#[no_mangle]
pub extern "C" fn kshift_client_sign_in_with_apple(
    client: *mut c_void,
    request_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let bytes = unsafe { copy_slice(request_json, "request_json", MAX_COMMAND_BYTES)? };
        let request = command::sign_in_with_apple_from_json(&bytes)?;
        let cancel = resolve_cancel(cancel)?;
        let result = slot.runtime.block_on(slot.core.sign_in_with_apple(
            &request,
            Some(deadline(deadline_ms)),
            &cancel,
        ))?;
        write_bounded_json(&result, out_json, MAX_EXECUTE_BYTES)
    })
}

/// Fetch a fresh project snapshot and update the memory cache.
#[no_mangle]
pub extern "C" fn kshift_client_get_snapshot(
    client: *mut c_void,
    project_id_utf8: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let project_id = read_project_id(project_id_utf8)?;
        let cancel = resolve_cancel(cancel)?;
        let snapshot_json = slot.runtime.block_on(slot.core.get_snapshot_json(
            project_id,
            Some(deadline(deadline_ms)),
            &cancel,
        ))?;
        write_bounded_bytes(&snapshot_json, out_json, MAX_SNAPSHOT_BYTES)
    })
}

/// Fetch one R3 plan-depth snapshot and the caller role.
#[no_mangle]
pub extern "C" fn kshift_client_get_plan_depth_snapshot(
    client: *mut c_void,
    project_id_utf8: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let project_id = read_project_id(project_id_utf8)?;
        let cancel = resolve_cancel(cancel)?;
        let session = slot.runtime.block_on(slot.core.get_plan_depth_snapshot(
            project_id,
            Some(deadline(deadline_ms)),
            &cancel,
        ))?;
        write_bounded_json(&session, out_json, MAX_PLAN_DEPTH_BYTES)
    })
}

/// List bounded GitHub projection objects for one project.
///
/// Up to ten provider pages are fetched so the shared work list can render a
/// useful initial projection without putting GitHub objects into the project
/// snapshot. The caller receives only provider identities, normalized list
/// metadata and freshness; raw bodies remain Source Reader RPCs.
#[no_mangle]
pub extern "C" fn kshift_client_list_github_work_items(
    client: *mut c_void,
    project_id_utf8: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let project_id = read_project_id(project_id_utf8)?;
        let cancel = resolve_cancel(cancel)?;
        let budget = deadline(deadline_ms);
        let started = std::time::Instant::now();
        let result = slot.runtime.block_on(async {
            let mut objects = Vec::new();
            let mut page_token = None;
            let mut permission = None;
            let mut has_more = false;
            for _ in 0..GITHUB_WORK_ITEM_PAGE_LIMIT {
                if cancel.is_cancelled() {
                    return Err(kshift_client::ClientError::Cancelled);
                }
                let remaining = budget
                    .checked_sub(started.elapsed())
                    .filter(|remaining| !remaining.is_zero())
                    .ok_or(kshift_client::ClientError::DeadlineExceeded)?;
                let response = slot
                    .core
                    .list_github_objects(
                        v1::ListGitHubObjectsRequest {
                            project_id: project_id.to_string(),
                            binding_id: None,
                            kinds: Vec::new(),
                            page_size: 100,
                            page_token: page_token.clone(),
                            include_tombstoned: false,
                        },
                        Some(remaining),
                    )
                    .await?;
                objects.extend(response.objects);
                permission = response.permission;
                page_token = response.next_page_token;
                has_more = page_token.is_some();
                if !has_more {
                    break;
                }
            }
            Ok::<_, kshift_client::ClientError>(GitHubWorkItemsJson {
                objects: objects.iter().map(github_object_json).collect(),
                permission: permission.as_ref().map(github_permission_json),
                next_page_token: page_token,
                truncated: has_more,
            })
        })?;
        write_bounded_json(&result, out_json, MAX_GITHUB_WORK_ITEMS_BYTES)
    })
}

/// Return a cached project snapshot without a network request.
#[no_mangle]
pub extern "C" fn kshift_client_get_cached_snapshot(
    client: *mut c_void,
    project_id_utf8: KshiftSlice,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let project_id = read_project_id(project_id_utf8)?;
        let snapshot_json = slot.core.cached_snapshot_json(project_id).ok_or(
            kshift_client::ClientError::CacheMiss(project_id.to_string()),
        )?;
        write_bounded_bytes(&snapshot_json, out_json, MAX_SNAPSHOT_BYTES)
    })
}

/// Execute one typed command.
///
/// # Safety
/// `command_json` must describe readable bytes for the call duration and
/// `out_json` must be null or writable storage for one output buffer.
#[no_mangle]
pub unsafe extern "C" fn kshift_client_execute_command(
    client: *mut c_void,
    command_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let bytes = unsafe { copy_slice(command_json, "command_json", MAX_COMMAND_BYTES)? };
        std::str::from_utf8(&bytes).map_err(|_| FfiError::InvalidUtf8)?;
        let command = command::command_from_json(&bytes)?;
        let entity_id = command_entity_id(&command);
        let cancel = resolve_cancel(cancel)?;
        let outcome = slot.runtime.block_on(slot.core.execute_command(
            &command,
            Some(deadline(deadline_ms)),
            &cancel,
        ))?;
        let bytes = command_outcome_json(&outcome, entity_id)?;
        if bytes.len() > MAX_EXECUTE_BYTES {
            return Err(FfiError::MessageTooLarge {
                field: "execute_response",
                actual: bytes.len(),
                limit: MAX_EXECUTE_BYTES,
            });
        }
        unsafe { write_buffer(bytes, out_json) }
    })
}

/// Execute one typed R3 command.
///
/// # Safety
/// `command_json` must describe readable bytes for the call duration and
/// `out_json` must be null or writable storage for one output buffer.
#[no_mangle]
pub unsafe extern "C" fn kshift_client_execute_plan_depth_command(
    client: *mut c_void,
    command_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let bytes = unsafe { copy_slice(command_json, "command_json", MAX_COMMAND_BYTES)? };
        std::str::from_utf8(&bytes).map_err(|_| FfiError::InvalidUtf8)?;
        let command = command::plan_depth_command_from_json(&bytes)?;
        let cancel = resolve_cancel(cancel)?;
        let session = slot.runtime.block_on(slot.core.execute_plan_depth_command(
            &command,
            Some(deadline(deadline_ms)),
            &cancel,
        ))?;
        write_bounded_json(&session, out_json, MAX_PLAN_DEPTH_BYTES)
    })
}

/// Preview a linked date change without persisting changes.
///
/// # Safety
/// `request_json` and `out_json` must point to valid input/output storage for the call.
#[no_mangle]
pub unsafe extern "C" fn kshift_client_preview_linked_reschedule(
    client: *mut c_void,
    request_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let bytes =
            unsafe { copy_slice(request_json, "scheduling request JSON", MAX_COMMAND_BYTES)? };
        let request =
            serde_json::from_slice::<contract::v1::PreviewLinkedRescheduleRequest>(&bytes)
                .map_err(|error| {
                    FfiError::InvalidArgument(format!("invalid scheduling request JSON: {error}"))
                })?;
        let cancel = resolve_cancel(cancel)?;
        let result = slot.runtime.block_on(slot.core.preview_linked_reschedule(
            &request,
            Some(deadline(deadline_ms)),
            &cancel,
        ))?;
        write_bounded_json(&result, out_json, MAX_PLAN_DEPTH_BYTES)
    })
}

/// Execute an explicitly confirmed linked date change.
///
/// # Safety
/// `request_json` and `out_json` must point to valid input/output storage for the call.
#[no_mangle]
pub unsafe extern "C" fn kshift_client_execute_linked_reschedule(
    client: *mut c_void,
    request_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let bytes =
            unsafe { copy_slice(request_json, "scheduling request JSON", MAX_COMMAND_BYTES)? };
        let request = command::linked_reschedule_from_json(&bytes)?;
        let cancel = resolve_cancel(cancel)?;
        let result = slot.runtime.block_on(slot.core.execute_linked_reschedule(
            &request,
            Some(deadline(deadline_ms)),
            &cancel,
        ))?;
        write_bounded_json(&result, out_json, MAX_PLAN_DEPTH_BYTES)
    })
}

/// Read revision-pinned project predictions.
///
/// # Safety
/// `request_json` and `out_json` must point to valid input/output storage for the call.
#[no_mangle]
pub unsafe extern "C" fn kshift_client_get_plan_predictions(
    client: *mut c_void,
    request_json: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let bytes =
            unsafe { copy_slice(request_json, "scheduling request JSON", MAX_COMMAND_BYTES)? };
        let request = serde_json::from_slice::<contract::v1::GetPlanPredictionsRequest>(&bytes)
            .map_err(|error| {
                FfiError::InvalidArgument(format!("invalid scheduling request JSON: {error}"))
            })?;
        let cancel = resolve_cancel(cancel)?;
        let result = slot.runtime.block_on(slot.core.get_plan_predictions(
            &request,
            Some(deadline(deadline_ms)),
            &cancel,
        ))?;
        write_bounded_json(&result, out_json, MAX_PLAN_DEPTH_BYTES)
    })
}

/// Build one revision-pinned R3 work report.
#[no_mangle]
pub extern "C" fn kshift_client_get_plan_depth_report(
    client: *mut c_void,
    project_id_utf8: KshiftSlice,
    starts_on_utf8: KshiftSlice,
    ends_on_utf8: KshiftSlice,
    today_utf8: KshiftSlice,
    deadline_ms: u64,
    cancel: *mut c_void,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let slot = client_slot(client)?;
        let project_id = read_project_id(project_id_utf8)?;
        let starts_on = read_date("starts_on", starts_on_utf8)?;
        let ends_on = read_date("ends_on", ends_on_utf8)?;
        let today = read_date("today", today_utf8)?;
        let range = kshift_core::ReportRange { starts_on, ends_on };
        let cancel = resolve_cancel(cancel)?;
        let report = slot.runtime.block_on(slot.core.get_plan_depth_report(
            project_id,
            &range,
            today,
            Some(deadline(deadline_ms)),
            &cancel,
        ))?;
        let value = PlanReportJson {
            report: &report,
            html: kshift_core::build_report_html(&report),
        };
        write_bounded_json(&value, out_json, MAX_PLAN_REPORT_BYTES)
    })
}

/// Start a bounded event subscription for one project.
#[no_mangle]
pub extern "C" fn kshift_client_watch_project(
    client: *mut c_void,
    project_id_utf8: KshiftSlice,
    since_revision: u64,
    cancel: *mut c_void,
    out_subscription: *mut *mut c_void,
) -> KshiftStatus {
    run(|| {
        let out_subscription = checked_output(out_subscription)?;
        unsafe {
            out_subscription.write(ptr::null_mut());
        }
        let client_id = registry::handle_id(client).ok_or(FfiError::InvalidHandle)?;
        let slot = client_slot(client)?;
        let project_id = read_project_id(project_id_utf8)?;
        let parent = resolve_cancel(cancel)?;
        let watch_cancel = parent.child_token();
        let queue = Arc::new(ByteQueue::new(EVENT_QUEUE_ITEMS, EVENT_QUEUE_BYTES));
        let (tx, mut rx) = mpsc::channel::<ClientEvent>(8);

        let encoder_queue = queue.clone();
        let encoder_cancel = watch_cancel.clone();
        let encoder = slot.runtime.spawn(async move {
            while let Some(event) = rx.recv().await {
                match client_event_json(&event) {
                    Ok(bytes) if bytes.len() <= MAX_STREAM_ITEM_BYTES => {
                        if !encoder_queue.push(bytes).await {
                            encoder_cancel.cancel();
                            break;
                        }
                    }
                    _ => {
                        encoder_cancel.cancel();
                        break;
                    }
                }
            }
            encoder_queue.close();
        });

        let watch_queue = queue.clone();
        let core = slot.core.clone();
        let subscription_cancel = watch_cancel.clone();
        let watch = slot.runtime.spawn(async move {
            let initial_revision = (since_revision > 0).then_some(since_revision);
            let _ = core
                .watch_project(project_id, initial_revision, watch_cancel, tx)
                .await;
            watch_queue.close();
        });

        let subscription = Arc::new(SubscriptionSlot::new(
            client_id,
            slot.runtime.clone(),
            subscription_cancel,
            queue,
            vec![encoder, watch],
        ));
        let id = registry::insert_subscription(subscription);
        unsafe {
            out_subscription.write(registry::id_handle(id));
        }
        Ok(())
    })
}

/// Poll one JSON client event. A zero timeout polls without waiting.
///
/// # Safety
/// `subscription` must be a live handle and `out_json` must point to writable
/// storage initialized to zero or to a previously freed buffer.
#[no_mangle]
pub unsafe extern "C" fn kshift_subscription_next(
    subscription: *mut c_void,
    timeout_ms: u64,
    out_json: *mut KshiftBuffer,
) -> KshiftStatus {
    run(|| {
        let id = registry::handle_id(subscription).ok_or(FfiError::InvalidHandle)?;
        let slot = registry::subscription(id)?;
        let timeout = Some(Duration::from_millis(timeout_ms));
        match slot.runtime.block_on(slot.queue.pop(timeout)) {
            Ok(Some(bytes)) => unsafe { write_buffer(bytes, out_json) },
            Ok(None) => Err(FfiError::Client(
                kshift_client::ClientError::DeadlineExceeded,
            )),
            Err(()) => Err(FfiError::InvalidState(
                "subscription is closed and has no pending events".to_owned(),
            )),
        }
    })
}

/// Destroy a subscription and cancel its worker tasks.
#[no_mangle]
pub extern "C" fn kshift_subscription_destroy(subscription: *mut c_void) -> KshiftStatus {
    run(|| {
        let id = registry::handle_id(subscription).ok_or(FfiError::InvalidHandle)?;
        let slot = registry::remove_subscription(id)?;
        slot.shutdown();
        Ok(())
    })
}

/// Create a cancel token.
#[no_mangle]
pub extern "C" fn kshift_cancel_token_create(out_cancel: *mut *mut c_void) -> KshiftStatus {
    run(|| {
        let out_cancel = checked_output(out_cancel)?;
        unsafe {
            out_cancel.write(ptr::null_mut());
        }
        let id = registry::insert_cancel(CancellationToken::new());
        unsafe {
            out_cancel.write(registry::id_handle(id));
        }
        Ok(())
    })
}

/// Cancel a cancel token and all child operations.
#[no_mangle]
pub extern "C" fn kshift_cancel_token_cancel(cancel: *mut c_void) -> KshiftStatus {
    run(|| {
        let id = registry::handle_id(cancel).ok_or(FfiError::InvalidHandle)?;
        registry::cancel_token(id)?.cancel();
        Ok(())
    })
}

/// Destroy a cancel token.
#[no_mangle]
pub extern "C" fn kshift_cancel_token_destroy(cancel: *mut c_void) -> KshiftStatus {
    run(|| {
        let id = registry::handle_id(cancel).ok_or(FfiError::InvalidHandle)?;
        registry::remove_cancel(id)?;
        Ok(())
    })
}

/// Copy the last error JSON for the current thread.
///
/// # Safety
/// `out_json` must point to writable storage initialized to zero or to a
/// previously freed buffer.
#[no_mangle]
pub unsafe extern "C" fn kshift_last_error_json(out_json: *mut KshiftBuffer) -> KshiftStatus {
    match error::take_last_error_json() {
        Some(bytes) => match unsafe { write_buffer(bytes, out_json) } {
            Ok(()) => KshiftStatus::Ok,
            Err(error) => error.status(),
        },
        None => KshiftStatus::InvalidState,
    }
}

/// Free one JSON buffer. The caller must not reuse the buffer after this call.
///
/// # Safety
/// `buffer` must point to a valid `KshiftBuffer` owned by this library and must
/// be freed at most once.
#[no_mangle]
pub unsafe extern "C" fn kshift_buffer_free(buffer: *mut KshiftBuffer) -> KshiftStatus {
    match unsafe { free_buffer(buffer) } {
        Ok(()) => KshiftStatus::Ok,
        Err(error) => error.status(),
    }
}

/// Return a stable status name without allocating.
#[no_mangle]
pub extern "C" fn kshift_status_name(status: KshiftStatus) -> *const c_char {
    error::status_name(status)
}

fn checked_output<T>(output: *mut T) -> Result<*mut T, FfiError> {
    if output.is_null() {
        Err(FfiError::InvalidArgument(
            "output pointer is null".to_owned(),
        ))
    } else {
        Ok(output)
    }
}

fn client_slot(client: *mut c_void) -> Result<Arc<ClientSlot>, FfiError> {
    let id = registry::handle_id(client).ok_or(FfiError::InvalidHandle)?;
    registry::client(id)
}

fn resolve_cancel(cancel: *mut c_void) -> Result<CancellationToken, FfiError> {
    let Some(id) = registry::handle_id(cancel) else {
        return Ok(CancellationToken::new());
    };
    registry::cancel_token(id)
}

fn read_config(config: *const KshiftClientConfig) -> Result<ClientConfig, FfiError> {
    if config.is_null() {
        return Err(FfiError::InvalidArgument("config is null".to_owned()));
    }
    let config = unsafe { &*config };
    let endpoint = read_utf8(config.endpoint_utf8, "endpoint", MAX_ENDPOINT_BYTES, false)?;
    let ca_pem = unsafe { copy_slice(config.ca_pem, "ca_pem", MAX_CA_BYTES)? };
    let tls_domain = read_utf8(config.tls_domain_utf8, "tls_domain", 255, true)?;
    let tls_domain = (!tls_domain.is_empty()).then_some(tls_domain);
    let default_deadline = if config.default_deadline_ms == 0 {
        DEFAULT_DEADLINE
    } else {
        Duration::from_millis(config.default_deadline_ms)
    };
    let max_response_bytes = if config.max_response_bytes == 0 {
        MAX_RESPONSE_BYTES
    } else {
        config.max_response_bytes
    };
    Ok(ClientConfig::new(
        endpoint,
        ca_pem,
        tls_domain,
        default_deadline,
        max_response_bytes,
    )?)
}

fn read_utf8(
    slice: KshiftSlice,
    field: &'static str,
    max_bytes: usize,
    allow_empty: bool,
) -> Result<String, FfiError> {
    let bytes = unsafe { copy_slice(slice, field, max_bytes)? };
    let value = String::from_utf8(bytes).map_err(|_| FfiError::InvalidUtf8)?;
    if !allow_empty && value.is_empty() {
        return Err(FfiError::InvalidArgument(format!(
            "{field} must not be empty"
        )));
    }
    Ok(value)
}

fn read_project_id(slice: KshiftSlice) -> Result<Uuid, FfiError> {
    let value = read_utf8(slice, "project_id", 128, false)?;
    Uuid::parse_str(&value)
        .map_err(|_| FfiError::InvalidArgument("project_id must be a UUID".to_owned()))
}

fn read_workspace_id(slice: KshiftSlice) -> Result<Uuid, FfiError> {
    let value = read_utf8(slice, "workspace_id", 128, false)?;
    Uuid::parse_str(&value)
        .map_err(|_| FfiError::InvalidArgument("workspace_id must be a UUID".to_owned()))
}

fn read_date(field: &'static str, slice: KshiftSlice) -> Result<chrono::NaiveDate, FfiError> {
    let value = read_utf8(slice, field, 10, false)?;
    chrono::NaiveDate::parse_from_str(&value, "%Y-%m-%d")
        .map_err(|_| FfiError::InvalidArgument(format!("{field} must use YYYY-MM-DD")))
}

fn deadline(value: u64) -> Duration {
    if value == 0 {
        DEFAULT_DEADLINE
    } else {
        Duration::from_millis(value)
    }
}

fn write_bounded_json<T: serde::Serialize>(
    value: &T,
    output: *mut KshiftBuffer,
    limit: usize,
) -> Result<(), FfiError> {
    let bytes = serde_json::to_vec(value).map_err(|_| FfiError::Internal)?;
    write_bounded_owned_bytes(bytes, output, limit)
}

fn write_bounded_bytes(
    bytes: &[u8],
    output: *mut KshiftBuffer,
    limit: usize,
) -> Result<(), FfiError> {
    validate_bounded_bytes(bytes.len(), limit)?;
    unsafe { write_buffer(bytes.to_vec(), output) }
}

fn write_bounded_owned_bytes(
    bytes: Vec<u8>,
    output: *mut KshiftBuffer,
    limit: usize,
) -> Result<(), FfiError> {
    validate_bounded_bytes(bytes.len(), limit)?;
    unsafe { write_buffer(bytes, output) }
}

fn validate_bounded_bytes(actual: usize, limit: usize) -> Result<(), FfiError> {
    if actual > limit {
        return Err(FfiError::MessageTooLarge {
            field: "json_response",
            actual,
            limit,
        });
    }
    Ok(())
}

#[derive(Serialize)]
struct PlanReportJson<'a> {
    #[serde(flatten)]
    report: &'a kshift_core::WorkReport,
    html: String,
}

#[derive(Serialize)]
struct GitHubWorkItemsJson {
    objects: Vec<GitHubObjectJson>,
    permission: Option<GitHubPermissionJson>,
    next_page_token: Option<String>,
    truncated: bool,
}

#[derive(Serialize)]
struct GitHubObjectJson {
    object_id: String,
    binding_id: String,
    kind: &'static str,
    external_object_id: String,
    parent_external_object_id: Option<String>,
    source_version: String,
    title: Option<String>,
    workflow_state: Option<String>,
    author_login: Option<String>,
    source_url: String,
    external_updated_at: Option<String>,
    last_synced_at: Option<String>,
    freshness: &'static str,
    metadata_json: String,
    is_truncated: bool,
    visibility: &'static str,
    tombstoned_at: Option<String>,
}

#[derive(Serialize)]
struct GitHubPermissionJson {
    allowed: bool,
    effective_access: &'static str,
    reason: &'static str,
    checked_at: Option<String>,
    source_version: Option<String>,
    github_user_id: Option<i64>,
}

fn github_object_json(value: &v1::GitHubObject) -> GitHubObjectJson {
    GitHubObjectJson {
        object_id: value.object_id.clone(),
        binding_id: value.binding_id.clone(),
        kind: github_object_kind(value.kind),
        external_object_id: value.external_object_id.clone(),
        parent_external_object_id: value.parent_external_object_id.clone(),
        source_version: value.source_version.clone(),
        title: value.title.clone(),
        workflow_state: value.workflow_state.clone(),
        author_login: value.author_login.clone(),
        source_url: value.source_url.clone(),
        external_updated_at: value
            .external_updated_at
            .as_ref()
            .and_then(timestamp_string),
        last_synced_at: value.last_synced_at.as_ref().and_then(timestamp_string),
        freshness: github_freshness(value.freshness),
        metadata_json: value.metadata_json.clone(),
        is_truncated: value.is_truncated,
        visibility: github_visibility(value.visibility),
        tombstoned_at: value.tombstoned_at.as_ref().and_then(timestamp_string),
    }
}

fn github_permission_json(value: &v1::GitHubPermissionInfo) -> GitHubPermissionJson {
    GitHubPermissionJson {
        allowed: value.allowed,
        effective_access: github_effective_access(value.effective_access),
        reason: github_permission_reason(value.reason),
        checked_at: value.checked_at.as_ref().and_then(timestamp_string),
        source_version: value.source_version.clone(),
        github_user_id: value.github_user_id,
    }
}

fn timestamp_string(value: &prost_types::Timestamp) -> Option<String> {
    chrono::DateTime::<chrono::Utc>::from_timestamp(value.seconds, value.nanos as u32)
        .map(|value| value.to_rfc3339())
}

fn github_object_kind(value: i32) -> &'static str {
    match v1::GitHubObjectKind::try_from(value).unwrap_or(v1::GitHubObjectKind::Unspecified) {
        v1::GitHubObjectKind::Repository => "repository",
        v1::GitHubObjectKind::Issue => "issue",
        v1::GitHubObjectKind::Discussion => "discussion",
        v1::GitHubObjectKind::PullRequest => "pull_request",
        v1::GitHubObjectKind::Commit => "commit",
        v1::GitHubObjectKind::Review => "review",
        v1::GitHubObjectKind::CheckRun => "check_run",
        v1::GitHubObjectKind::Unspecified => "unspecified",
    }
}

fn github_freshness(value: i32) -> &'static str {
    match v1::GitHubFreshness::try_from(value).unwrap_or(v1::GitHubFreshness::Unspecified) {
        v1::GitHubFreshness::Backfilling => "backfilling",
        v1::GitHubFreshness::Fresh => "fresh",
        v1::GitHubFreshness::Stale => "stale",
        v1::GitHubFreshness::Unauthorized => "unauthorized",
        v1::GitHubFreshness::Error => "error",
        v1::GitHubFreshness::Disabled => "disabled",
        v1::GitHubFreshness::Unspecified => "unknown",
    }
}

fn github_visibility(value: i32) -> &'static str {
    match v1::GitHubObjectVisibility::try_from(value)
        .unwrap_or(v1::GitHubObjectVisibility::Unspecified)
    {
        v1::GitHubObjectVisibility::Visible => "visible",
        v1::GitHubObjectVisibility::Inaccessible => "inaccessible",
        v1::GitHubObjectVisibility::Deleted => "deleted",
        v1::GitHubObjectVisibility::Unknown => "unknown",
        v1::GitHubObjectVisibility::Unspecified => "unspecified",
    }
}

fn github_effective_access(value: i32) -> &'static str {
    match v1::GitHubEffectiveAccess::try_from(value)
        .unwrap_or(v1::GitHubEffectiveAccess::Unspecified)
    {
        v1::GitHubEffectiveAccess::None => "none",
        v1::GitHubEffectiveAccess::Read => "read",
        v1::GitHubEffectiveAccess::Write => "write",
        v1::GitHubEffectiveAccess::Admin => "admin",
        v1::GitHubEffectiveAccess::Unspecified => "unspecified",
    }
}

fn github_permission_reason(value: i32) -> &'static str {
    match v1::GitHubPermissionReason::try_from(value)
        .unwrap_or(v1::GitHubPermissionReason::Unspecified)
    {
        v1::GitHubPermissionReason::Allowed => "allowed",
        v1::GitHubPermissionReason::KshiftProjectDenied => "kshift_project_denied",
        v1::GitHubPermissionReason::GithubRepoDenied => "github_repo_denied",
        v1::GitHubPermissionReason::AppPermissionDenied => "app_permission_denied",
        v1::GitHubPermissionReason::AuthorizationMissing => "authorization_missing",
        v1::GitHubPermissionReason::PermissionUnverified => "permission_unverified",
        v1::GitHubPermissionReason::ConnectionUnauthorized => "connection_unauthorized",
        v1::GitHubPermissionReason::Unspecified => "unspecified",
    }
}

fn client_event_json(event: &ClientEvent) -> Result<Vec<u8>, FfiError> {
    let value = match event {
        ClientEvent::Snapshot(snapshot) => json!({"kind": "snapshot", "value": snapshot}),
        ClientEvent::Change(event) => json!({
            "kind": "change",
            "value": contract::change_event_value(event),
        }),
        ClientEvent::ResetRequired(ResetNotice {
            project_id,
            current_revision,
            minimum_retained_revision,
            reason,
        }) => json!({
            "kind": "reset_required",
            "value": {
                "project_id": project_id,
                "current_revision": current_revision,
                "minimum_retained_revision": minimum_retained_revision,
                "reason": reason,
            }
        }),
        ClientEvent::Reconnecting(ReconnectNotice {
            attempt,
            retry_in_ms,
        }) => json!({
            "kind": "reconnecting",
            "value": {"attempt": attempt, "retry_in_ms": retry_in_ms}
        }),
        ClientEvent::Error(error) => json!({"kind": "error", "value": error}),
    };
    serde_json::to_vec(&value).map_err(|_| FfiError::Internal)
}

fn command_entity_id(command: &CommandEnvelope) -> Option<Uuid> {
    match &command.command {
        domain::Command::UpdateTask { task_id, .. }
        | domain::Command::DeleteTask { task_id, .. } => Some(*task_id),
        _ => None,
    }
}

fn command_outcome_json(
    outcome: &kshift_client::CommandOutcome,
    entity_id: Option<Uuid>,
) -> Result<Vec<u8>, FfiError> {
    let value = contract::command_outcome_value(
        outcome.command_id,
        outcome.revision,
        &outcome.event,
        entity_id,
    )
    .map_err(|error| FfiError::Client(kshift_client::ClientError::Protocol(error.to_string())))?;
    serde_json::to_vec(&value).map_err(|_| FfiError::Internal)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::error::{run, KshiftStatus};

    fn config(endpoint: &str, ca: &[u8], domain: &str) -> KshiftClientConfig {
        KshiftClientConfig {
            endpoint_utf8: KshiftSlice {
                data: endpoint.as_ptr(),
                len: endpoint.len(),
            },
            ca_pem: KshiftSlice {
                data: ca.as_ptr(),
                len: ca.len(),
            },
            tls_domain_utf8: KshiftSlice {
                data: domain.as_ptr(),
                len: domain.len(),
            },
            default_deadline_ms: 1000,
            max_response_bytes: 16 * 1024 * 1024,
        }
    }

    #[test]
    fn github_work_item_projection_serializes_stable_list_fields() {
        let object = v1::GitHubObject {
            object_id: "projection-1".to_owned(),
            binding_id: "binding-1".to_owned(),
            kind: v1::GitHubObjectKind::Issue as i32,
            external_object_id: "224".to_owned(),
            parent_external_object_id: Some("223".to_owned()),
            source_version: "v1".to_owned(),
            title: Some("Parent".to_owned()),
            workflow_state: Some("OPEN".to_owned()),
            author_login: Some("wyz541".to_owned()),
            source_url: "https://github.com/wyz541/Kshift/issues/224".to_owned(),
            external_updated_at: Some(prost_types::Timestamp {
                seconds: 1_796_000_000,
                nanos: 0,
            }),
            last_synced_at: Some(prost_types::Timestamp {
                seconds: 1_796_000_120,
                nanos: 0,
            }),
            freshness: v1::GitHubFreshness::Stale as i32,
            metadata_json: "{\"number\":224}".to_owned(),
            is_truncated: false,
            visibility: v1::GitHubObjectVisibility::Visible as i32,
            tombstoned_at: None,
        };
        let value = serde_json::to_value(github_object_json(&object)).unwrap();

        assert_eq!(value["kind"], "issue");
        assert_eq!(value["parent_external_object_id"], "223");
        assert_eq!(value["freshness"], "stale");
        assert_eq!(value["visibility"], "visible");
        assert_eq!(value["metadata_json"], "{\"number\":224}");
        assert!(value["external_updated_at"]
            .as_str()
            .unwrap()
            .contains("2026"));
    }

    #[test]
    fn create_call_destroy_and_stale_handle_are_explicit() {
        let ca = include_bytes!(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../../fixtures/tls/ca.pem"
        ));
        let config = config("https://localhost:65535", ca, "localhost");
        let mut client = std::ptr::null_mut();
        assert_eq!(kshift_client_create(&config, &mut client), KshiftStatus::Ok);
        assert!(!client.is_null());

        let mut cancel = std::ptr::null_mut();
        assert_eq!(kshift_cancel_token_create(&mut cancel), KshiftStatus::Ok);
        assert_eq!(kshift_cancel_token_cancel(cancel), KshiftStatus::Ok);

        let project = project_id().to_string();
        let project_slice = KshiftSlice {
            data: project.as_ptr(),
            len: project.len(),
        };
        let mut buffer = KshiftBuffer::EMPTY;
        let status = kshift_client_get_cached_snapshot(client, project_slice, &mut buffer);
        assert_eq!(status, KshiftStatus::NotFound);

        assert_eq!(kshift_cancel_token_destroy(cancel), KshiftStatus::Ok);
        assert_eq!(
            kshift_cancel_token_destroy(cancel),
            KshiftStatus::InvalidHandle
        );
        assert_eq!(kshift_client_destroy(client), KshiftStatus::Ok);
        assert_eq!(kshift_client_destroy(client), KshiftStatus::InvalidHandle);
    }

    #[test]
    fn invalid_utf8_oversize_json_and_buffer_lifecycle_are_explicit() {
        let ca = include_bytes!(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../../fixtures/tls/ca.pem"
        ));
        let config = config("https://localhost:65535", ca, "localhost");
        let mut client = std::ptr::null_mut();
        assert_eq!(kshift_client_create(&config, &mut client), KshiftStatus::Ok);

        let invalid = [0xff_u8, 0xfe];
        let status = unsafe {
            kshift_client_execute_command(
                client,
                KshiftSlice {
                    data: invalid.as_ptr(),
                    len: invalid.len(),
                },
                1000,
                std::ptr::null_mut(),
                std::ptr::null_mut(),
            )
        };
        assert_eq!(status, KshiftStatus::InvalidUtf8);

        let mut error_buffer = KshiftBuffer::EMPTY;
        assert_eq!(
            unsafe { kshift_last_error_json(&mut error_buffer) },
            KshiftStatus::Ok
        );
        assert!(!error_buffer.data.is_null());
        let error_json =
            unsafe { std::slice::from_raw_parts(error_buffer.data, error_buffer.len).to_vec() };
        assert!(String::from_utf8(error_json)
            .expect("error JSON")
            .contains("invalid_utf8"));
        assert_eq!(
            unsafe { kshift_buffer_free(&mut error_buffer) },
            KshiftStatus::Ok
        );
        assert!(error_buffer.data.is_null());
        assert_eq!(
            unsafe { kshift_buffer_free(&mut error_buffer) },
            KshiftStatus::Ok
        );

        let oversize = KshiftSlice {
            data: std::ptr::null(),
            len: MAX_COMMAND_BYTES + 1,
        };
        let mut output = KshiftBuffer::EMPTY;
        let status = unsafe {
            kshift_client_execute_command(client, oversize, 1000, std::ptr::null_mut(), &mut output)
        };
        assert_eq!(status, KshiftStatus::MessageTooLarge);

        let valid_utf8 = b"{not-json}";
        let status = unsafe {
            kshift_client_execute_command(
                client,
                KshiftSlice {
                    data: valid_utf8.as_ptr(),
                    len: valid_utf8.len(),
                },
                1000,
                std::ptr::null_mut(),
                &mut output,
            )
        };
        assert_eq!(status, KshiftStatus::InvalidArgument);

        let status = kshift_client_execute_workspace_command(
            client,
            KshiftSlice {
                data: valid_utf8.as_ptr(),
                len: valid_utf8.len(),
            },
            1000,
            std::ptr::null_mut(),
            &mut output,
        );
        assert_eq!(status, KshiftStatus::InvalidArgument);

        let status = kshift_client_search_workspace_member_candidates(
            client,
            KshiftSlice {
                data: valid_utf8.as_ptr(),
                len: valid_utf8.len(),
            },
            1000,
            std::ptr::null_mut(),
            &mut output,
        );
        assert_eq!(status, KshiftStatus::InvalidArgument);

        let invalid_workspace = b"not-a-uuid";
        let status = kshift_client_list_workspace_projects(
            client,
            KshiftSlice {
                data: invalid_workspace.as_ptr(),
                len: invalid_workspace.len(),
            },
            1000,
            std::ptr::null_mut(),
            &mut output,
        );
        assert_eq!(status, KshiftStatus::InvalidArgument);
        let status = kshift_client_get_workspace_snapshot(
            client,
            KshiftSlice {
                data: invalid_workspace.as_ptr(),
                len: invalid_workspace.len(),
            },
            1000,
            std::ptr::null_mut(),
            &mut output,
        );
        assert_eq!(status, KshiftStatus::InvalidArgument);

        assert_eq!(kshift_client_destroy(client), KshiftStatus::Ok);
    }

    #[test]
    fn attachment_cache_round_trips_bounded_bytes() {
        let ca = include_bytes!(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../../fixtures/tls/ca.pem"
        ));
        let config = config("https://localhost:65535", ca, "localhost");
        let mut client = std::ptr::null_mut();
        assert_eq!(kshift_client_create(&config, &mut client), KshiftStatus::Ok);

        let key = "a".repeat(64);
        let bytes = b"attachment-bytes";
        let status = kshift_client_cache_attachment(
            client,
            KshiftSlice {
                data: key.as_ptr(),
                len: key.len(),
            },
            KshiftSlice {
                data: bytes.as_ptr(),
                len: bytes.len(),
            },
        );
        assert_eq!(status, KshiftStatus::Ok);

        let mut output = KshiftBuffer::EMPTY;
        let status = unsafe {
            kshift_client_get_cached_attachment(
                client,
                KshiftSlice {
                    data: key.as_ptr(),
                    len: key.len(),
                },
                &mut output,
            )
        };
        assert_eq!(status, KshiftStatus::Ok);
        let copied = unsafe { std::slice::from_raw_parts(output.data, output.len) };
        assert_eq!(copied, bytes);
        assert_eq!(unsafe { kshift_buffer_free(&mut output) }, KshiftStatus::Ok);
        assert_eq!(kshift_client_destroy(client), KshiftStatus::Ok);
    }

    #[test]
    fn plan_report_json_flattens_the_work_report() {
        let report = kshift_core::WorkReport {
            source_revision: 5,
            generated_at: "2026-12-01T04:00:00Z".to_owned(),
            range: kshift_core::ReportRange {
                starts_on: chrono::NaiveDate::from_ymd_opt(2026, 12, 1).unwrap(),
                ends_on: chrono::NaiveDate::from_ymd_opt(2026, 12, 7).unwrap(),
            },
            tasks: Vec::new(),
            statistics: kshift_core::PlanStatistics::default(),
        };
        let value = serde_json::to_value(PlanReportJson {
            report: &report,
            html: "<html></html>".to_owned(),
        })
        .expect("report JSON");
        assert_eq!(value["source_revision"], 5);
        assert_eq!(value["html"], "<html></html>");
        assert!(value.get("report").is_none());
    }

    #[test]
    fn panic_is_contained_at_the_boundary() {
        let status = run(|| panic!("test panic"));
        assert_eq!(status, KshiftStatus::Internal);
        let mut buffer = KshiftBuffer::EMPTY;
        assert_eq!(
            unsafe { kshift_last_error_json(&mut buffer) },
            KshiftStatus::Ok
        );
        let value = unsafe { std::slice::from_raw_parts(buffer.data, buffer.len) };
        assert!(String::from_utf8_lossy(value).contains("FFI panic contained"));
        assert_eq!(unsafe { kshift_buffer_free(&mut buffer) }, KshiftStatus::Ok);
    }

    fn project_id() -> Uuid {
        Uuid::from_u128(0x11111111_2222_4333_8444_555555555555)
    }
}
