//! Shell-neutral attachment business boundary.
//!
//! The current local attachment cache remains an FFI utility concern. The
//! business `attachment.add` operation has a typed contract and a Core port so
//! a later task can implement persistence without exposing bytes through an
//! adapter-private path. Remote `attachment.get` is explicitly not applicable
//! until a server read endpoint exists.

use async_trait::async_trait;
use contract::{
    AttachmentAddRequest, AttachmentAddResponse, AttachmentGetAvailability, AttachmentMetadata,
    ATTACHMENT_STORAGE_MAX_BYTES,
};
use uuid::Uuid;

use crate::core_api::{CoreError, ExecutionContext};

/// Shell-neutral attachment Core Runtime port.
#[async_trait]
pub trait CoreAttachmentApi: Send + Sync {
    /// Add one attachment through the shared revision/audit transaction.
    async fn add_attachment(
        &self,
        context: &ExecutionContext,
        request: AttachmentAddRequest,
    ) -> Result<AttachmentAddResponse, CoreError>;

    /// Report whether a remote attachment byte-read path is available.
    fn get_attachment_availability(&self) -> AttachmentGetAvailability;
}

/// Contract-only implementation used until #247 selects the persistence path.
///
/// It deliberately returns `Unsupported` instead of silently routing bytes
/// through the local FFI cache.
#[derive(Clone, Copy, Debug, Default)]
pub struct ContractOnlyAttachmentApi;

#[async_trait]
impl CoreAttachmentApi for ContractOnlyAttachmentApi {
    async fn add_attachment(
        &self,
        _context: &ExecutionContext,
        request: AttachmentAddRequest,
    ) -> Result<AttachmentAddResponse, CoreError> {
        contract::validate_attachment_add(&request)
            .map_err(|error| CoreError::InvalidArgument(error.to_string()))?;
        Err(CoreError::Unsupported(
            "attachment.add persistence is not enabled".to_owned(),
        ))
    }

    fn get_attachment_availability(&self) -> AttachmentGetAvailability {
        contract::attachment_get_availability()
    }
}

/// Validate and normalize attachment metadata without performing I/O.
pub fn attachment_metadata_from_request(
    request: &AttachmentAddRequest,
    attachment_id: Uuid,
    project_revision: u64,
    task_version: u64,
) -> Result<AttachmentAddResponse, CoreError> {
    contract::validate_attachment_add(request).map_err(|error| {
        CoreError::InvalidArgument(format!(
            "{error}; storage budget is {ATTACHMENT_STORAGE_MAX_BYTES} bytes"
        ))
    })?;
    Ok(AttachmentAddResponse {
        attachment: AttachmentMetadata {
            attachment_id,
            project_id: request.project_id,
            task_id: request.task_id,
            filename: request.filename.trim().to_owned(),
            media_type: request.media_type.trim().to_owned(),
            sha256: request.sha256.clone(),
            byte_size: request.content.len() as u64,
        },
        project_revision,
        task_version,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use contract::ATTACHMENT_STORAGE_MAX_BYTES;
    use sha2::{Digest, Sha256};

    fn request() -> AttachmentAddRequest {
        let content = b"core attachment".to_vec();
        AttachmentAddRequest {
            client_id: Uuid::new_v4(),
            command_id: Uuid::new_v4(),
            project_id: Uuid::new_v4(),
            expected_project_revision: 1,
            task_id: Uuid::new_v4(),
            expected_task_version: 1,
            filename: "core.txt".to_owned(),
            media_type: "text/plain".to_owned(),
            sha256: hex::encode(Sha256::digest(&content)),
            content,
        }
    }

    #[tokio::test]
    async fn contract_only_api_does_not_pretend_to_persist() {
        let context = ExecutionContext::new(Uuid::new_v4(), false, Uuid::new_v4());
        let error = ContractOnlyAttachmentApi
            .add_attachment(&context, request())
            .await
            .unwrap_err();
        assert!(matches!(error, CoreError::Unsupported(_)));
        assert!(matches!(
            ContractOnlyAttachmentApi.get_attachment_availability(),
            AttachmentGetAvailability::NotApplicable { .. }
        ));
    }

    #[test]
    fn metadata_projection_preserves_validated_bytes_budget() {
        let request = request();
        let response = attachment_metadata_from_request(&request, Uuid::new_v4(), 2, 3).unwrap();
        assert_eq!(response.attachment.byte_size, request.content.len() as u64);
        assert!(response.attachment.byte_size <= ATTACHMENT_STORAGE_MAX_BYTES as u64);
        let mut bad = request;
        bad.sha256 = "0".repeat(64);
        assert!(matches!(
            attachment_metadata_from_request(&bad, Uuid::new_v4(), 2, 3),
            Err(CoreError::InvalidArgument(_))
        ));
    }
}
