//! Shell-neutral project event watch port.
//!
//! The server owns snapshot replay, reset boundaries, heartbeats, and bounded
//! channel backpressure. The gRPC adapter only translates these provider and
//! protobuf-neutral events. Client reconnect policy remains in `kshift-client`
//! and is triggered by reset or transport failure.

use std::pin::Pin;

use async_trait::async_trait;
use chrono::{DateTime, Utc};
use domain::{ChangeEvent, ResetReason};
use futures_util::Stream;
use uuid::Uuid;

use crate::core_api::{CoreError, ExecutionContext};

/// One shell-neutral project event or recovery instruction.
#[derive(Clone, Debug, Eq, PartialEq)]
pub enum CoreWatchEvent {
    /// A durable project change event.
    Change(ChangeEvent),
    /// The caller must fetch a fresh snapshot before continuing.
    ResetRequired(CoreWatchReset),
    /// A liveness marker bound to the current project revision.
    Heartbeat {
        project_revision: u64,
        sent_at: DateTime<Utc>,
    },
}

/// Typed snapshot reset instruction.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct CoreWatchReset {
    pub current_revision: u64,
    pub minimum_retained_revision: u64,
    pub reason: ResetReason,
}

/// Request for a project event stream.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct CoreWatchRequest {
    pub project_id: Uuid,
    pub since_revision: u64,
}

/// A bounded, cancellation-aware project event stream.
pub type CoreWatchStream = Pin<Box<dyn Stream<Item = Result<CoreWatchEvent, CoreError>> + Send>>;

/// Shell-neutral project watch port.
#[async_trait]
pub trait CoreWatchApi: Send + Sync {
    /// Open one project event stream.
    ///
    /// The implementation must honor `context.cancellation`, stop on a closed
    /// receiver, emit a typed reset instead of inventing missing events, and
    /// apply bounded backpressure when the consumer is slow.
    async fn watch(
        &self,
        context: &ExecutionContext,
        request: CoreWatchRequest,
    ) -> Result<CoreWatchStream, CoreError>;
}

/// Stable names used by tests and documentation for reset reasons.
pub const RESET_REASON_SCHEMA_MISMATCH: &str = "schema_mismatch";
pub const RESET_REASON_CORRUPT_STREAM: &str = "corrupt_stream";
pub const RESET_REASON_BACKPRESSURE: &str = "backpressure";
pub const RESET_REASON_RETENTION_GAP: &str = "retention_gap";
pub const RESET_REASON_AHEAD_OF_SERVER: &str = "ahead_of_server";

/// Render a reset reason for diagnostics without changing its domain meaning.
pub fn reset_reason_name(reason: ResetReason) -> &'static str {
    match reason {
        ResetReason::SchemaMismatch => RESET_REASON_SCHEMA_MISMATCH,
        ResetReason::CorruptStream => RESET_REASON_CORRUPT_STREAM,
        ResetReason::Backpressure => RESET_REASON_BACKPRESSURE,
        ResetReason::RetentionGap => RESET_REASON_RETENTION_GAP,
        ResetReason::AheadOfServer => RESET_REASON_AHEAD_OF_SERVER,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reset_reason_names_are_stable() {
        assert_eq!(
            reset_reason_name(ResetReason::SchemaMismatch),
            "schema_mismatch"
        );
        assert_eq!(
            reset_reason_name(ResetReason::CorruptStream),
            "corrupt_stream"
        );
        assert_eq!(reset_reason_name(ResetReason::Backpressure), "backpressure");
        assert_eq!(
            reset_reason_name(ResetReason::RetentionGap),
            "retention_gap"
        );
        assert_eq!(
            reset_reason_name(ResetReason::AheadOfServer),
            "ahead_of_server"
        );
    }
}
