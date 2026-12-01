use serde::Serialize;
use serde_json::{json, Value};

use crate::CliError;

/// Result of one CLI invocation, rendered without writing to process streams.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct CliOutcome {
    /// JSON or text destined for stdout.
    pub stdout: String,
    /// Structured JSON error destined for stderr.
    pub stderr: String,
    /// Stable process exit code.
    pub exit_code: u8,
}

impl CliOutcome {
    pub(crate) fn success(value: &str) -> Self {
        Self {
            stdout: format!("{value}\n"),
            stderr: String::new(),
            exit_code: 0,
        }
    }

    pub(crate) fn error(capability: Option<&str>, error: &CliError) -> Self {
        let payload = ErrorEnvelope {
            ok: false,
            capability,
            error: ErrorBody {
                code: &error.code,
                message: &error.message,
                retryable: error.retryable,
                current_revision: error.current_revision,
                entity_id: error.entity_id.as_deref(),
                entity_version: error.entity_version,
            },
        };
        Self {
            stdout: String::new(),
            stderr: format!(
                "{}\n",
                serde_json::to_string(&payload).expect("CLI error envelope must serialize")
            ),
            exit_code: error.exit_code,
        }
    }
}

#[derive(Serialize)]
struct SuccessEnvelope<'a> {
    ok: bool,
    capability: &'a str,
    catalog_version: u64,
    result: &'a Value,
}

#[derive(Serialize)]
struct ErrorEnvelope<'a> {
    ok: bool,
    capability: Option<&'a str>,
    error: ErrorBody<'a>,
}

#[derive(Serialize)]
struct ErrorBody<'a> {
    code: &'a str,
    message: &'a str,
    retryable: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    current_revision: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    entity_id: Option<&'a str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    entity_version: Option<u64>,
}

pub(crate) fn capability_success(capability: &str, catalog_version: u64, result: &Value) -> String {
    serde_json::to_string(&SuccessEnvelope {
        ok: true,
        capability,
        catalog_version,
        result,
    })
    .expect("CLI success envelope must serialize")
}

pub(crate) fn command_success(command: &str, usage: &str) -> String {
    json!({
        "ok": true,
        "command": command,
        "result": {"usage": usage}
    })
    .to_string()
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[test]
    fn success_envelope_is_machine_readable() {
        let value = capability_success("project.list", 1, &json!([]));
        let decoded: Value = serde_json::from_str(&value).unwrap();
        assert_eq!(decoded["ok"], true);
        assert_eq!(decoded["capability"], "project.list");
        assert_eq!(decoded["result"], json!([]));
    }

    #[test]
    fn error_envelope_keeps_stdout_empty() {
        let outcome = CliOutcome::error(
            Some("project.list"),
            &CliError::new("unavailable", "temporarily unavailable", true, 7),
        );
        assert!(outcome.stdout.is_empty());
        let decoded: Value = serde_json::from_str(outcome.stderr.trim()).unwrap();
        assert_eq!(decoded["error"]["code"], "unavailable");
        assert_eq!(decoded["error"]["retryable"], true);
    }
}
