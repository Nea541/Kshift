use kshift_client::{ClientError, ClientErrorView};
use kshift_core::{MindMapError, ProjectionError};

/// Adapter error normalized for CLI rendering and exit-code selection.
#[derive(Clone, Debug, Eq, PartialEq)]
pub(crate) struct CliError {
    pub(crate) code: String,
    pub(crate) message: String,
    pub(crate) retryable: bool,
    pub(crate) exit_code: u8,
    pub(crate) current_revision: Option<u64>,
    pub(crate) entity_id: Option<String>,
    pub(crate) entity_version: Option<u64>,
}

impl CliError {
    pub(crate) fn new(
        code: impl Into<String>,
        message: impl Into<String>,
        retryable: bool,
        exit_code: u8,
    ) -> Self {
        Self {
            code: code.into(),
            message: message.into(),
            retryable,
            exit_code,
            current_revision: None,
            entity_id: None,
            entity_version: None,
        }
    }

    pub(crate) fn usage(message: impl Into<String>) -> Self {
        Self::new("invalid_argument", message, false, 2)
    }

    pub(crate) fn invalid_config(message: impl Into<String>) -> Self {
        Self::new("invalid_config", message, false, 2)
    }

    pub(crate) fn unknown_capability(capability: &str) -> Self {
        Self::new(
            "unknown_capability",
            format!("unknown capability: {capability}"),
            false,
            2,
        )
    }

    pub(crate) fn not_exposed(capability: &str) -> Self {
        Self::new(
            "not_exposed",
            format!("capability is not enabled for CLI: {capability}"),
            false,
            2,
        )
    }

    pub(crate) fn read_only(capability: &str) -> Self {
        Self::new(
            "read_only",
            format!("capability is not read-only: {capability}"),
            false,
            2,
        )
    }

    pub(crate) fn confirmation_required(capability: &str) -> Self {
        Self::new(
            "confirmation_required",
            format!("write capability requires --confirm: {capability}"),
            false,
            2,
        )
    }

    pub(crate) fn not_found(message: impl Into<String>) -> Self {
        Self::new("not_found", message, false, 5)
    }
}

impl From<ClientError> for CliError {
    fn from(error: ClientError) -> Self {
        let view = error.view();
        let (code, exit_code) = match &error {
            ClientError::InvalidConfig(_) => ("invalid_config".to_owned(), 2),
            ClientError::Domain(_) => ("invalid_argument".to_owned(), 2),
            _ => (view.code.clone(), exit_code_for_code(&view.code)),
        };
        Self {
            code,
            message: view.message,
            retryable: view.retryable,
            exit_code,
            current_revision: view.current_revision,
            entity_id: view.entity_id,
            entity_version: view.entity_version,
        }
    }
}

impl From<ProjectionError> for CliError {
    fn from(error: ProjectionError) -> Self {
        match error {
            ProjectionError::TaskNotFound(task_id) => {
                Self::not_found(format!("task {task_id} was not found in project"))
            }
            other => Self::usage(other.to_string()),
        }
    }
}

impl From<MindMapError> for CliError {
    fn from(error: MindMapError) -> Self {
        Self::usage(error.to_string())
    }
}

impl From<ClientErrorView> for CliError {
    fn from(view: ClientErrorView) -> Self {
        let exit_code = exit_code_for_code(&view.code);
        Self {
            code: view.code,
            message: view.message,
            retryable: view.retryable,
            exit_code,
            current_revision: view.current_revision,
            entity_id: view.entity_id,
            entity_version: view.entity_version,
        }
    }
}

fn exit_code_for_code(code: &str) -> u8 {
    match code {
        "invalid_argument"
        | "invalid_config"
        | "unknown_capability"
        | "not_exposed"
        | "read_only"
        | "confirmation_required" => 2,
        "unauthenticated" => 3,
        "permission_denied" => 4,
        "not_found" => 5,
        "conflict" | "reset_required" | "already_exists" | "failed_precondition" => 6,
        "unavailable" | "resource_exhausted" | "deadline_exceeded" => 7,
        "cancelled" => 130,
        _ => 8,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn deadline_and_cancellation_have_stable_exit_codes() {
        assert_eq!(CliError::from(ClientError::DeadlineExceeded).exit_code, 7);
        assert_eq!(CliError::from(ClientError::Cancelled).exit_code, 130);
    }

    #[test]
    fn invalid_config_is_not_reported_as_argument_failure() {
        let error = CliError::from(ClientError::InvalidConfig("missing endpoint".to_owned()));
        assert_eq!(error.code, "invalid_config");
        assert_eq!(error.exit_code, 2);
    }
}
