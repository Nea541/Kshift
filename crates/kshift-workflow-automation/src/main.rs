//! Dedicated non-interactive executor for `WorkflowAutomationService`.
//!
//! This is intentionally not a generic CLI: it accepts only prepare/execute/recover
//! for one journaled automation command and never exposes policy mutation.
use std::{
    env, fs,
    io::Write,
    path::{Path, PathBuf},
    time::Duration,
};

use anyhow::{bail, Context};
use contract::v1::{WorkflowAutomationCommand, *};
use kshift_client::{AuthToken, ClientConfig, KshiftClient};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

const JOURNAL_SCHEMA: u32 = 1;

#[derive(Debug, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Journal {
    schema_version: u32,
    command: WorkflowAutomationCommand,
    impact_sha256: Option<Vec<u8>>,
    state: String,
}

fn usage() -> &'static str {
    "usage: kshift-workflow-automation <prepare|execute|recover> --journal <path> [--command <json>]"
}

fn arg_value(args: &[String], name: &str) -> anyhow::Result<Option<String>> {
    Ok(args
        .iter()
        .position(|arg| arg == name)
        .and_then(|index| args.get(index + 1))
        .cloned())
}

fn secure_read(path: &Path) -> anyhow::Result<String> {
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        let metadata = fs::metadata(path)?;
        if !metadata.is_file() || metadata.mode() & 0o7777 != 0o600 {
            bail!("executor auth file must be a regular 0600 file");
        }
        if metadata.uid() != 0 {
            bail!("executor auth file must be root-owned");
        }
    }
    let value = fs::read_to_string(path)?;
    if value.trim().is_empty() || value.len() > 8192 {
        bail!("executor bearer must be non-empty and at most 8192 bytes");
    }
    Ok(value.trim().to_owned())
}

fn read_command(path: &Path) -> anyhow::Result<WorkflowAutomationCommand> {
    #[derive(Deserialize)]
    struct Envelope {
        schema_version: u32,
        command: WorkflowAutomationCommand,
    }
    let value = fs::read_to_string(path)?;
    let envelope: Envelope = serde_json::from_str(&value)?;
    if envelope.schema_version != 1 {
        bail!("unsupported automation command schema");
    }
    Ok(envelope.command)
}

fn read_journal(path: &Path) -> anyhow::Result<Option<Journal>> {
    match fs::read_to_string(path) {
        Ok(value) => {
            let journal: Journal = serde_json::from_str(&value)?;
            if journal.schema_version != JOURNAL_SCHEMA {
                bail!("unsupported journal schema");
            }
            Ok(Some(journal))
        }
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(error) => Err(error.into()),
    }
}

fn write_journal(path: &Path, journal: &Journal) -> anyhow::Result<()> {
    let parent = path.parent().context("journal path needs a parent")?;
    fs::create_dir_all(parent)?;
    let temp = parent.join(format!(
        ".{}.{}.tmp",
        path.file_name().unwrap_or_default().to_string_lossy(),
        Uuid::new_v4()
    ));
    let mut file = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&temp)?;
    file.write_all(serde_json::to_vec_pretty(journal)?.as_slice())?;
    file.sync_all()?;
    fs::rename(&temp, path)?;
    #[cfg(unix)]
    if let Ok(directory) = fs::File::open(parent) {
        directory.sync_all()?;
    }
    Ok(())
}

fn client_config() -> anyhow::Result<ClientConfig> {
    let endpoint =
        env::var("KSHIFT_AUTOMATION_ENDPOINT").context("KSHIFT_AUTOMATION_ENDPOINT is required")?;
    let ca = fs::read(
        env::var("KSHIFT_AUTOMATION_CA_PATH").context("KSHIFT_AUTOMATION_CA_PATH is required")?,
    )?;
    let domain = env::var("KSHIFT_AUTOMATION_TLS_DOMAIN").ok();
    ClientConfig::new(
        endpoint,
        ca,
        domain,
        Duration::from_secs(15),
        contract::MAX_UNARY_RESPONSE_BYTES,
    )
    .map_err(Into::into)
}

async fn client() -> anyhow::Result<KshiftClient> {
    let path = PathBuf::from(
        env::var("KSHIFT_AUTOMATION_EXECUTOR_AUTH_FILE")
            .context("KSHIFT_AUTOMATION_EXECUTOR_AUTH_FILE is required")?,
    );
    let token = AuthToken::new(secure_read(&path)?)?;
    let client = KshiftClient::new(client_config()?).map_err(|error| anyhow::anyhow!(error))?;
    client.set_token(token).await;
    Ok(client)
}

async fn run() -> anyhow::Result<()> {
    let args: Vec<String> = env::args().skip(1).collect();
    let operation = args.first().context(usage())?;
    let journal_path = arg_value(&args, "--journal")?.context("--journal is required")?;
    let journal_path = PathBuf::from(journal_path);
    let mut journal = read_journal(&journal_path)?;
    let client = client().await?;
    match operation.as_str() {
        "prepare" => {
            let command_path = arg_value(&args, "--command")?.context("--command is required")?;
            let command = read_command(Path::new(&command_path))?;
            if let Some(existing) = &journal {
                if existing.command != command {
                    bail!("journal command collision");
                }
            } else {
                journal = Some(Journal {
                    schema_version: JOURNAL_SCHEMA,
                    command: command.clone(),
                    impact_sha256: None,
                    state: "pending_prepare".into(),
                });
                write_journal(&journal_path, journal.as_ref().unwrap())?;
            }
            let response = client
                .prepare_automated_workflow_transition(
                    PrepareAutomatedWorkflowTransitionRequest {
                        command: Some(command),
                    },
                    None,
                )
                .await
                .map_err(|error| anyhow::anyhow!(error))?;
            let current = journal.as_mut().unwrap();
            current.impact_sha256 = Some(response.impact_sha256.clone());
            current.state = if response.intent.is_some() {
                "prepared"
            } else {
                "observed"
            }
            .into();
            write_journal(&journal_path, current)?;
            println!("{}", serde_json::to_string(&response)?);
        }
        "execute" => {
            let current = journal
                .as_mut()
                .context("journal is required for execute")?;
            let impact = current
                .impact_sha256
                .clone()
                .context("journal has no prepared impact")?;
            let response = client
                .execute_automated_workflow_transition(
                    ExecuteAutomatedWorkflowTransitionRequest {
                        command: Some(current.command.clone()),
                        impact_sha256: impact,
                    },
                    None,
                )
                .await
                .map_err(|error| anyhow::anyhow!(error))?;
            if let Some(receipt) = &response.receipt {
                current.impact_sha256 = Some(receipt.impact_sha256.clone());
            }
            current.state = "committed".into();
            write_journal(&journal_path, current)?;
            println!("{}", serde_json::to_string(&response)?);
        }
        "recover" => {
            let current = journal
                .as_mut()
                .context("journal is required for recover")?;
            let response = client
                .recover_automated_workflow_transition(
                    RecoverAutomatedWorkflowTransitionRequest {
                        command: Some(current.command.clone()),
                    },
                    None,
                )
                .await
                .map_err(|error| anyhow::anyhow!(error))?;
            current.state = match response.recovery_state {
                1 => "pending_unknown",
                2 => "committed",
                3 => "closed_uncommitted",
                _ => "invalid_recovery_state",
            }
            .into();
            if let Some(observation) = &response.observation {
                current.impact_sha256 = None;
                current.state = if observation.state == 1 {
                    "observation_pending"
                } else {
                    "closed_uncommitted"
                }
                .into();
            }
            write_journal(&journal_path, current)?;
            println!("{}", serde_json::to_string(&response)?);
        }
        _ => bail!(usage()),
    }
    Ok(())
}

#[tokio::main]
async fn main() {
    if let Err(error) = run().await {
        eprintln!("{error:#}");
        std::process::exit(1);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn journal_is_persisted_before_network_and_replayed_without_new_identity() {
        let directory =
            env::temp_dir().join(format!("kshift-automation-journal-{}", Uuid::new_v4()));
        fs::create_dir_all(&directory).unwrap();
        let path = directory.join("journal.json");
        let command = WorkflowAutomationCommand {
            project_id: Uuid::new_v4().to_string(),
            workflow_id: Uuid::new_v4().to_string(),
            binding_id: Uuid::new_v4().to_string(),
            intent_id: Uuid::new_v4().to_string(),
            client_id: Uuid::new_v4().to_string(),
            command_id: Uuid::new_v4().to_string(),
            expected_revision: 0,
            source: Some(WorkflowAttemptRef {
                stage: WorkflowStage::RequirementsIntake.into(),
                attempt: 1,
            }),
            action: WorkflowAction::Start.into(),
            expected_source_version: "source-v1".into(),
            expected_policy_id: Uuid::new_v4().to_string(),
            expected_policy_epoch: 1,
            intent_ttl_seconds: 120,
        };
        let journal = Journal {
            schema_version: JOURNAL_SCHEMA,
            command,
            impact_sha256: None,
            state: "pending_prepare".into(),
        };
        write_journal(&path, &journal).unwrap();
        let restored = read_journal(&path).unwrap().unwrap();
        assert_eq!(restored.command, journal.command);
        assert_eq!(restored.state, "pending_prepare");
        assert_eq!(restored.impact_sha256, None);
        fs::remove_dir_all(directory).unwrap();
    }
}
