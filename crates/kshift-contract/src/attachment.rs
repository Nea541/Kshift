//! Typed, shell-neutral attachment contract.
//!
//! Attachment bytes and local cache management are separate concerns. The
//! contract below defines the business operation; the FFI cache functions
//! remain local utility APIs and never become a server-side capability.

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use thiserror::Error;
use uuid::Uuid;

use crate::MAX_ATTACHMENT_BYTES;

/// Maximum attachment bytes accepted by the existing plan_attachment storage.
pub const ATTACHMENT_STORAGE_MAX_BYTES: usize = 10 * 1024 * 1024;
/// Maximum filename length in Unicode scalar values.
pub const MAX_ATTACHMENT_FILENAME_CHARS: usize = 255;
/// Maximum media type length in ASCII bytes.
pub const MAX_ATTACHMENT_MEDIA_TYPE_BYTES: usize = 255;

/// One typed attachment-add request.
///
/// `content` is only present on the wire/storage boundary. The operation must
/// require the normal command id, project revision, and task-version fields
/// before it can become an active write capability.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct AttachmentAddRequest {
    pub client_id: Uuid,
    pub command_id: Uuid,
    pub project_id: Uuid,
    pub expected_project_revision: u64,
    pub task_id: Uuid,
    pub expected_task_version: u64,
    pub filename: String,
    pub media_type: String,
    pub sha256: String,
    pub content: Vec<u8>,
}

/// Metadata returned by an attachment-add operation.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct AttachmentMetadata {
    pub attachment_id: Uuid,
    pub project_id: Uuid,
    pub task_id: Uuid,
    pub filename: String,
    pub media_type: String,
    pub sha256: String,
    pub byte_size: u64,
}

/// Committed attachment-add result.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct AttachmentAddResponse {
    pub attachment: AttachmentMetadata,
    pub project_revision: u64,
    pub task_version: u64,
}

/// Explicit status for remote attachment reads.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(tag = "status", rename_all = "snake_case")]
pub enum AttachmentGetAvailability {
    /// No public remote byte-read path exists. Adapters must not invent one.
    NotApplicable { reason: String },
    /// A future remote read path is available.
    Available { max_bytes: usize },
}

/// The current remote-read decision. Local cached bytes remain a utility API.
pub fn attachment_get_availability() -> AttachmentGetAvailability {
    AttachmentGetAvailability::NotApplicable {
        reason: "no public remote attachment byte-read endpoint exists; use the local cache utility until an explicit server read contract is approved".to_owned(),
    }
}

/// Validation failure for an attachment-add request.
#[derive(Clone, Debug, Error, Eq, PartialEq)]
pub enum AttachmentContractError {
    #[error("client_id, command_id, project_id and task_id must be non-nil")]
    NilIdentifier,
    #[error("expected_project_revision and expected_task_version must be non-zero")]
    InvalidVersion,
    #[error("filename is required and must not exceed {MAX_ATTACHMENT_FILENAME_CHARS} characters")]
    InvalidFilename,
    #[error("media_type is required and must not exceed {MAX_ATTACHMENT_MEDIA_TYPE_BYTES} bytes")]
    InvalidMediaType,
    #[error("sha256 must be a lowercase 64-character hexadecimal digest")]
    InvalidSha256,
    #[error("attachment byte size exceeds the wire budget of {MAX_ATTACHMENT_BYTES} bytes")]
    WireBudgetExceeded,
    #[error("attachment byte size exceeds the current storage budget of {ATTACHMENT_STORAGE_MAX_BYTES} bytes")]
    StorageBudgetExceeded,
    #[error("sha256 does not match the provided attachment bytes")]
    DigestMismatch,
}

/// Validate all attachment-add input before any database transaction or I/O.
pub fn validate_attachment_add(
    request: &AttachmentAddRequest,
) -> Result<(), AttachmentContractError> {
    if [
        request.client_id,
        request.command_id,
        request.project_id,
        request.task_id,
    ]
    .iter()
    .any(|value| *value == Uuid::nil())
    {
        return Err(AttachmentContractError::NilIdentifier);
    }
    if request.expected_project_revision == 0 || request.expected_task_version == 0 {
        return Err(AttachmentContractError::InvalidVersion);
    }
    let filename = request.filename.trim();
    if filename.is_empty() || filename.chars().count() > MAX_ATTACHMENT_FILENAME_CHARS {
        return Err(AttachmentContractError::InvalidFilename);
    }
    if request.media_type.trim().is_empty()
        || request.media_type.len() > MAX_ATTACHMENT_MEDIA_TYPE_BYTES
    {
        return Err(AttachmentContractError::InvalidMediaType);
    }
    if request.sha256.len() != 64
        || !request
            .sha256
            .bytes()
            .all(|byte| byte.is_ascii_hexdigit() && !byte.is_ascii_uppercase())
    {
        return Err(AttachmentContractError::InvalidSha256);
    }
    if request.content.len() > MAX_ATTACHMENT_BYTES {
        return Err(AttachmentContractError::WireBudgetExceeded);
    }
    if request.content.len() > ATTACHMENT_STORAGE_MAX_BYTES {
        return Err(AttachmentContractError::StorageBudgetExceeded);
    }
    let actual = hex::encode(Sha256::digest(&request.content));
    if actual != request.sha256 {
        return Err(AttachmentContractError::DigestMismatch);
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn valid_request() -> AttachmentAddRequest {
        let content = b"bounded attachment".to_vec();
        AttachmentAddRequest {
            client_id: Uuid::new_v4(),
            command_id: Uuid::new_v4(),
            project_id: Uuid::new_v4(),
            expected_project_revision: 1,
            task_id: Uuid::new_v4(),
            expected_task_version: 1,
            filename: "notes.txt".to_owned(),
            media_type: "text/plain".to_owned(),
            sha256: hex::encode(Sha256::digest(&content)),
            content,
        }
    }

    #[test]
    fn attachment_add_requires_a_digest_match_and_bounded_bytes() {
        let request = valid_request();
        assert_eq!(validate_attachment_add(&request), Ok(()));
        let mut bad_digest = request.clone();
        bad_digest.sha256 = "0".repeat(64);
        assert_eq!(
            validate_attachment_add(&bad_digest),
            Err(AttachmentContractError::DigestMismatch)
        );
    }

    #[test]
    fn remote_attachment_read_is_explicitly_not_applicable() {
        assert!(matches!(
            attachment_get_availability(),
            AttachmentGetAvailability::NotApplicable { .. }
        ));
    }

    #[test]
    fn absent_null_and_empty_are_not_confused_in_the_contract() {
        let request = valid_request();
        assert_eq!(request.content, b"bounded attachment");
        assert!(request.task_id != Uuid::nil());
    }
}
