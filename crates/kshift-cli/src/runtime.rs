use std::env;
use std::io::{Read, Write};
use std::time::Duration;

use contract::{
    capability_catalog, compact_capability_catalog_json, CapabilityEffect, CapabilityStatus,
    ExposureState,
};
use kshift_client::{
    AuthToken, ClientConfig, KshiftClient, DEFAULT_DEADLINE, MAX_DEADLINE, MAX_RESPONSE_BYTES,
};
use serde_json::Value;
use tokio::io::AsyncWriteExt;
use tokio_util::sync::CancellationToken;

use crate::args::{Command, InputSource, ParsedArgs, USAGE};
use crate::dispatch;
use crate::output::{capability_success, command_success, CliOutcome};
use crate::CliError;

const MAX_CLI_INPUT_BYTES: usize = 1024 * 1024;

/// Execute one CLI invocation using process environment and the supplied cancellation token.
pub async fn execute(args: Vec<String>, cancellation: &CancellationToken) -> CliOutcome {
    let parsed = match ParsedArgs::parse(args) {
        Ok(parsed) => parsed,
        Err(error) => return CliOutcome::error(None, &error),
    };

    match parsed.command {
        Command::Help => CliOutcome::success(&command_success("help", USAGE)),
        Command::Version => CliOutcome::success(
            &serde_json::json!({
                "ok": true,
                "command": "version",
                "result": {"version": env!("CARGO_PKG_VERSION")}
            })
            .to_string(),
        ),
        Command::Capabilities { compact } => execute_capabilities(parsed.read_only, compact),
        Command::Call {
            capability,
            input,
            deadline,
        } => execute_call(parsed.read_only, &capability, input, deadline, cancellation).await,
    }
}

fn execute_capabilities(read_only: bool, compact: bool) -> CliOutcome {
    let catalog = capability_catalog();
    let encoded = if read_only {
        let mut filtered = catalog.clone();
        filtered
            .capabilities
            .retain(|capability| capability.effect == CapabilityEffect::Read);
        if compact {
            serde_json::to_string(&filtered)
        } else {
            serde_json::to_string_pretty(&filtered)
        }
    } else if compact {
        Ok(compact_capability_catalog_json())
    } else {
        serde_json::to_string_pretty(catalog)
    };
    match encoded {
        Ok(value) => CliOutcome::success(&value),
        Err(error) => CliOutcome::error(
            None,
            &CliError::new("internal", error.to_string(), false, 8),
        ),
    }
}

async fn execute_call(
    read_only: bool,
    capability_id: &str,
    input: Option<InputSource>,
    deadline: Option<Duration>,
    cancellation: &CancellationToken,
) -> CliOutcome {
    let result = execute_call_inner(read_only, capability_id, input, deadline, cancellation).await;
    match result {
        Ok(value) => CliOutcome::success(&capability_success(
            capability_id,
            capability_catalog().catalog_version,
            &value,
        )),
        Err(error) => CliOutcome::error(Some(capability_id), &error),
    }
}

async fn execute_call_inner(
    read_only: bool,
    capability_id: &str,
    input: Option<InputSource>,
    deadline: Option<Duration>,
    cancellation: &CancellationToken,
) -> Result<Value, CliError> {
    let catalog = capability_catalog();
    let capability = catalog
        .capability(capability_id)
        .ok_or_else(|| CliError::unknown_capability(capability_id))?;

    if read_only && capability.effect != CapabilityEffect::Read {
        return Err(CliError::read_only(capability_id));
    }
    if capability.status != CapabilityStatus::Active
        || capability.exposure.cli != ExposureState::Active
    {
        return Err(CliError::not_exposed(capability_id));
    }
    let cli_dispatch = capability
        .bindings
        .cli_dispatch
        .as_deref()
        .ok_or_else(|| CliError::not_exposed(capability_id))?;

    let input = read_input(input, cancellation).await?;
    let request = dispatch::prepare(capability_id, cli_dispatch, &input)?;
    let deadline = selected_deadline(deadline)?;
    let client = client_from_env(deadline).await?;
    dispatch::call(&client, request, deadline, cancellation).await
}

fn selected_deadline(argument: Option<Duration>) -> Result<Duration, CliError> {
    if let Some(deadline) = argument {
        return Ok(deadline);
    }
    let Some(value) = env::var_os("KSHIFT_CLI_DEADLINE_MS") else {
        return Ok(DEFAULT_DEADLINE);
    };
    let value = value
        .to_str()
        .ok_or_else(|| CliError::invalid_config("KSHIFT_CLI_DEADLINE_MS must be ASCII"))?;
    let millis = value
        .parse::<u64>()
        .map_err(|_| CliError::invalid_config("KSHIFT_CLI_DEADLINE_MS must be an integer"))?;
    let deadline = Duration::from_millis(millis);
    if deadline.is_zero() || deadline > MAX_DEADLINE {
        return Err(CliError::invalid_config(
            "KSHIFT_CLI_DEADLINE_MS must be between 1 and 300000",
        ));
    }
    Ok(deadline)
}

async fn client_from_env(deadline: Duration) -> Result<KshiftClient, CliError> {
    let endpoint = required_env("KSHIFT_ENDPOINT")?;
    let ca_path = required_env("KSHIFT_CA_PATH")?;
    let ca_pem = std::fs::read(&ca_path).map_err(|error| {
        CliError::invalid_config(format!("failed to read KSHIFT_CA_PATH: {error}"))
    })?;
    let tls_domain = env::var("KSHIFT_TLS_DOMAIN").ok();
    let token = required_env("KSHIFT_TOKEN")?;

    let config = ClientConfig::new(endpoint, ca_pem, tls_domain, deadline, MAX_RESPONSE_BYTES)?;
    let client = KshiftClient::new(config)?;
    client.set_token(AuthToken::new(token)?).await;
    Ok(client)
}

fn required_env(name: &str) -> Result<String, CliError> {
    env::var(name).map_err(|_| CliError::invalid_config(format!("{name} is required")))
}

async fn read_input(
    input: Option<InputSource>,
    cancellation: &CancellationToken,
) -> Result<Value, CliError> {
    let Some(input) = input else {
        return Ok(Value::Object(serde_json::Map::new()));
    };
    let bytes = match input {
        InputSource::Inline(value) => value.into_bytes(),
        InputSource::File(path) if path == std::path::Path::new("-") => {
            let (sender, receiver) = tokio::sync::oneshot::channel();
            std::thread::spawn(move || {
                let mut bytes = Vec::new();
                let result = std::io::stdin()
                    .lock()
                    .take((MAX_CLI_INPUT_BYTES + 1) as u64)
                    .read_to_end(&mut bytes)
                    .map(|_| bytes);
                let _ = sender.send(result);
            });
            tokio::select! {
                result = receiver => {
                    result
                        .map_err(|error| {
                            CliError::usage(format!(
                                "failed to receive CLI input from stdin: {error}"
                            ))
                        })?
                        .map_err(|error| {
                            CliError::usage(format!("failed to read CLI input from stdin: {error}"))
                        })?
                }
                _ = cancellation.cancelled() => {
                    return Err(kshift_client::ClientError::Cancelled.into());
                }
            }
        }
        InputSource::File(path) => {
            let file = std::fs::File::open(&path).map_err(|error| {
                CliError::usage(format!(
                    "failed to open input file {}: {error}",
                    path.display()
                ))
            })?;
            let metadata = file.metadata().map_err(|error| {
                CliError::usage(format!(
                    "failed to inspect input file {}: {error}",
                    path.display()
                ))
            })?;
            if metadata.len() > MAX_CLI_INPUT_BYTES as u64 {
                return Err(CliError::usage(format!(
                    "input file {} exceeds {} bytes",
                    path.display(),
                    MAX_CLI_INPUT_BYTES
                )));
            }
            let mut bytes = Vec::new();
            let mut reader = file.take((MAX_CLI_INPUT_BYTES + 1) as u64);
            reader.read_to_end(&mut bytes).map_err(|error| {
                CliError::usage(format!(
                    "failed to read input file {}: {error}",
                    path.display()
                ))
            })?;
            bytes
        }
    };
    if bytes.len() > MAX_CLI_INPUT_BYTES {
        return Err(CliError::usage(format!(
            "input exceeds {MAX_CLI_INPUT_BYTES} bytes"
        )));
    }
    serde_json::from_slice(&bytes)
        .map_err(|error| CliError::usage(format!("input must be valid JSON: {error}")))
}

/// Run the CLI, installing Ctrl-C as a cancellation source for in-flight calls.
pub async fn run(args: Vec<String>) -> CliOutcome {
    let cancellation = CancellationToken::new();
    let signal_cancellation = cancellation.clone();
    let signal = tokio::spawn(async move {
        if tokio::signal::ctrl_c().await.is_ok() {
            signal_cancellation.cancel();
        }
    });
    let outcome = execute(args, &cancellation).await;
    signal.abort();
    outcome
}

/// Write one CLI outcome to process streams.
pub fn write_outcome(outcome: &CliOutcome) -> std::io::Result<()> {
    if !outcome.stdout.is_empty() {
        let mut stdout = std::io::stdout().lock();
        stdout.write_all(outcome.stdout.as_bytes())?;
        stdout.flush()?;
    }
    if !outcome.stderr.is_empty() {
        let mut stderr = std::io::stderr().lock();
        stderr.write_all(outcome.stderr.as_bytes())?;
        stderr.flush()?;
    }
    Ok(())
}

/// Asynchronous variant used by tests and embedders that already own Tokio IO.
pub async fn write_outcome_async(outcome: &CliOutcome) -> std::io::Result<()> {
    if !outcome.stdout.is_empty() {
        let mut stdout = tokio::io::stdout();
        stdout.write_all(outcome.stdout.as_bytes()).await?;
        stdout.flush().await?;
    }
    if !outcome.stderr.is_empty() {
        let mut stderr = tokio::io::stderr();
        stderr.write_all(outcome.stderr.as_bytes()).await?;
        stderr.flush().await?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use contract::capability_catalog;
    use serde_json::Value;

    use super::*;

    fn json_value(outcome: &CliOutcome) -> Value {
        serde_json::from_str(outcome.stdout.trim()).expect("stdout must be one JSON document")
    }

    fn error_value(outcome: &CliOutcome) -> Value {
        serde_json::from_str(outcome.stderr.trim()).expect("stderr must be one JSON document")
    }

    #[tokio::test]
    async fn compact_capabilities_match_canonical_catalog() {
        let outcome = execute(
            vec!["capabilities".to_owned(), "--compact".to_owned()],
            &CancellationToken::new(),
        )
        .await;
        assert_eq!(outcome.exit_code, 0);
        assert!(outcome.stderr.is_empty());
        assert_eq!(
            json_value(&outcome),
            serde_json::to_value(capability_catalog()).unwrap()
        );
    }

    #[tokio::test]
    async fn read_only_capabilities_contain_only_read_effects() {
        let outcome = execute(
            vec![
                "--read-only".to_owned(),
                "capabilities".to_owned(),
                "--compact".to_owned(),
            ],
            &CancellationToken::new(),
        )
        .await;
        let catalog = json_value(&outcome);
        let capabilities = catalog["capabilities"].as_array().unwrap();
        assert!(!capabilities.is_empty());
        assert!(capabilities
            .iter()
            .all(|capability| capability["effect"] == "read"));
    }

    #[tokio::test]
    async fn read_only_write_and_unknown_capability_fail_closed_without_config() {
        let cancellation = CancellationToken::new();
        let write = execute(
            vec![
                "--read-only".to_owned(),
                "call".to_owned(),
                "task.update".to_owned(),
            ],
            &cancellation,
        )
        .await;
        assert_eq!(write.exit_code, 2);
        assert!(write.stdout.is_empty());
        assert_eq!(error_value(&write)["error"]["code"], "read_only");

        let unknown = execute(
            vec![
                "call".to_owned(),
                "project.missing".to_owned(),
                "--input".to_owned(),
                "{}".to_owned(),
            ],
            &cancellation,
        )
        .await;
        assert_eq!(unknown.exit_code, 2);
        assert_eq!(error_value(&unknown)["error"]["code"], "unknown_capability");

        let not_exposed = execute(
            vec!["call".to_owned(), "task.update".to_owned()],
            &cancellation,
        )
        .await;
        assert_eq!(not_exposed.exit_code, 2);
        assert_eq!(error_value(&not_exposed)["error"]["code"], "not_exposed");
    }

    #[tokio::test]
    async fn invalid_input_is_rejected_before_network_configuration() {
        let outcome = execute(
            vec![
                "call".to_owned(),
                "project.overview".to_owned(),
                "--input".to_owned(),
                r#"{"project_id":"not-a-uuid"}"#.to_owned(),
            ],
            &CancellationToken::new(),
        )
        .await;
        assert_eq!(outcome.exit_code, 2);
        assert!(outcome.stdout.is_empty());
        assert_eq!(error_value(&outcome)["error"]["code"], "invalid_argument");
    }

    #[tokio::test]
    async fn oversized_input_file_is_rejected_before_configuration() {
        let path =
            std::env::temp_dir().join(format!("kshift-cli-input-{}.json", uuid::Uuid::new_v4()));
        let file = std::fs::File::create(&path).unwrap();
        file.set_len((MAX_CLI_INPUT_BYTES + 1) as u64).unwrap();
        drop(file);

        let outcome = execute(
            vec![
                "call".to_owned(),
                "project.list".to_owned(),
                "--input-file".to_owned(),
                path.to_string_lossy().into_owned(),
            ],
            &CancellationToken::new(),
        )
        .await;
        std::fs::remove_file(&path).unwrap();

        assert_eq!(outcome.exit_code, 2);
        assert_eq!(error_value(&outcome)["error"]["code"], "invalid_argument");
    }

    #[test]
    fn cancellation_maps_to_shell_convention() {
        let error = CliError::from(kshift_client::ClientError::Cancelled);
        assert_eq!(error.exit_code, 130);
        assert_eq!(error.code, "cancelled");
    }
}
