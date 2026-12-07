//! Dedicated non-interactive executor for `WorkflowAutomationService`.
//!
//! This is intentionally not a generic CLI: it accepts only prepare/execute/recover
//! for one journaled automation command and never exposes policy mutation.
use std::{
    env, fs,
    io::{Read, Write},
    path::{Path, PathBuf},
    time::Duration,
};

use anyhow::{bail, Context};
use contract::v1::{WorkflowAutomationCommand, *};
use kshift_client::{AuthToken, ClientConfig, KshiftClient};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[cfg(unix)]
use std::os::fd::{FromRawFd, RawFd};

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

fn token_fd(value: Option<&str>) -> anyhow::Result<i32> {
    let value = value.context("KSHIFT_AUTOMATION_TOKEN_FD is required")?;
    let fd = value
        .parse::<i32>()
        .context("KSHIFT_AUTOMATION_TOKEN_FD must be an integer")?;
    if fd < 3 {
        bail!("KSHIFT_AUTOMATION_TOKEN_FD must be an inherited descriptor >= 3");
    }
    Ok(fd)
}

#[cfg(unix)]
fn read_token_fd(fd: RawFd) -> anyhow::Result<String> {
    // The trusted launcher owns opening and permission checks. The executor only
    // consumes the already-open descriptor and never reopens a path.
    let mut file = unsafe { fs::File::from_raw_fd(fd) };
    let mut bytes = Vec::new();
    file.read_to_end(&mut bytes)
        .context("failed to read inherited automation token descriptor")?;
    let value = String::from_utf8(bytes).context("automation token descriptor is not UTF-8")?;
    if value.trim().is_empty() || value.trim().len() > 8192 {
        bail!("automation token must be non-empty and at most 8192 bytes");
    }
    Ok(value.trim().to_owned())
}

#[cfg(not(unix))]
fn read_token_fd(_fd: i32) -> anyhow::Result<String> {
    bail!("inherited automation token descriptor requires a Unix executor host")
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
    let mut options = fs::OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let mut file = options.open(&temp)?;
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
    let fd = token_fd(env::var("KSHIFT_AUTOMATION_TOKEN_FD").ok().as_deref())?;
    let token = AuthToken::new(read_token_fd(fd)?)?;
    let client = KshiftClient::new(client_config()?).map_err(|error| anyhow::anyhow!(error))?;
    client.set_token(token).await;
    Ok(client)
}

fn record_prepare_outcome(
    journal: &mut Journal,
    response: &PrepareAutomatedWorkflowTransitionResponse,
) {
    if response.intent.is_some() {
        journal.state = "prepared".into();
        return;
    }
    let allowed_observe = response.impact.as_ref().is_some_and(|impact| {
        impact.policy_mode == WorkflowAutomationPolicyMode::Observe as i32
            && impact
                .decision
                .as_ref()
                .is_some_and(|decision| decision.allowed)
    });
    journal.state = if allowed_observe {
        "observed"
    } else {
        "denied"
    }
    .into();
}

fn execute_impact(journal: &Journal) -> anyhow::Result<Vec<u8>> {
    if journal.state != "prepared" {
        bail!(
            "execute requires a journal in prepared state, current state is {}",
            journal.state
        );
    }
    journal
        .impact_sha256
        .clone()
        .context("journal has no prepared impact")
}

fn record_execute_outcome(
    journal: &mut Journal,
    response: &ExecuteAutomatedWorkflowTransitionResponse,
) {
    let explicit_success = response
        .decision
        .as_ref()
        .is_some_and(|decision| decision.allowed)
        && response.state.is_some()
        && response.record.is_some()
        && response.receipt.is_some();
    if explicit_success {
        if let Some(receipt) = &response.receipt {
            journal.impact_sha256 = Some(receipt.impact_sha256.clone());
        }
        journal.state = "committed".into();
    } else if response
        .decision
        .as_ref()
        .is_some_and(|decision| decision.allowed)
    {
        journal.state = "pending_unknown".into();
    } else {
        journal.state = "denied".into();
    }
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
            record_prepare_outcome(current, &response);
            write_journal(&journal_path, current)?;
            println!("{}", serde_json::to_string(&response)?);
        }
        "execute" => {
            let current = journal
                .as_mut()
                .context("journal is required for execute")?;
            let impact = execute_impact(current)?;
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
            record_execute_outcome(current, &response);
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
    fn token_descriptor_is_required_and_must_not_use_stdio() {
        assert!(token_fd(None).is_err());
        assert!(token_fd(Some("2")).is_err());
        assert!(token_fd(Some("not-a-number")).is_err());
        assert_eq!(token_fd(Some("3")).unwrap(), 3);
    }

    #[cfg(unix)]
    #[test]
    fn inherited_token_descriptor_is_read_without_path_reopen() {
        use std::{io::Write, os::fd::AsRawFd, os::unix::net::UnixStream};

        let (mut writer, reader) = UnixStream::pair().unwrap();
        writer.write_all(b"inherited-token\n").unwrap();
        writer.shutdown(std::net::Shutdown::Write).unwrap();
        let fd = reader.as_raw_fd();
        let token = read_token_fd(fd).unwrap();
        std::mem::forget(reader);
        assert_eq!(token, "inherited-token");
    }

    #[cfg(unix)]
    #[test]
    fn journal_is_created_with_exact_0600() {
        use std::os::unix::fs::PermissionsExt;

        let directory = env::temp_dir().join(format!("kshift-automation-mode-{}", Uuid::new_v4()));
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
        let mode = fs::metadata(&path).unwrap().permissions().mode() & 0o777;
        assert_eq!(mode, 0o600);
        fs::remove_dir_all(directory).unwrap();
    }

    #[test]
    fn prepare_journal_distinguishes_observe_from_enforce_denial() {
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
        let mut journal = Journal {
            schema_version: JOURNAL_SCHEMA,
            command,
            impact_sha256: Some(vec![1; 32]),
            state: "pending_prepare".into(),
        };
        let observe_allowed = PrepareAutomatedWorkflowTransitionResponse {
            impact: Some(WorkflowAutomationImpact {
                decision: Some(WorkflowTransitionDecision {
                    allowed: true,
                    ..Default::default()
                }),
                policy_mode: WorkflowAutomationPolicyMode::Observe as i32,
                ..Default::default()
            }),
            impact_sha256: vec![1; 32],
            intent: None,
        };
        record_prepare_outcome(&mut journal, &observe_allowed);
        assert_eq!(journal.state, "observed");
        assert!(execute_impact(&journal).is_err());

        let enforce_denied = PrepareAutomatedWorkflowTransitionResponse {
            impact: Some(WorkflowAutomationImpact {
                decision: Some(WorkflowTransitionDecision {
                    allowed: false,
                    ..Default::default()
                }),
                policy_mode: WorkflowAutomationPolicyMode::Enforce as i32,
                ..Default::default()
            }),
            impact_sha256: vec![2; 32],
            intent: None,
        };
        record_prepare_outcome(&mut journal, &enforce_denied);
        assert_eq!(journal.state, "denied");
        assert!(execute_impact(&journal).is_err());

        let enforce_allowed_without_intent = PrepareAutomatedWorkflowTransitionResponse {
            impact: Some(WorkflowAutomationImpact {
                decision: Some(WorkflowTransitionDecision {
                    allowed: true,
                    ..Default::default()
                }),
                policy_mode: WorkflowAutomationPolicyMode::Enforce as i32,
                ..Default::default()
            }),
            impact_sha256: vec![3; 32],
            intent: None,
        };
        record_prepare_outcome(&mut journal, &enforce_allowed_without_intent);
        assert_eq!(journal.state, "denied");
        assert!(execute_impact(&journal).is_err());

        let prepared = PrepareAutomatedWorkflowTransitionResponse {
            intent: Some(WorkflowAutomationIntent::default()),
            impact_sha256: vec![4; 32],
            ..Default::default()
        };
        record_prepare_outcome(&mut journal, &prepared);
        assert_eq!(journal.state, "prepared");
        assert_eq!(execute_impact(&journal).unwrap(), vec![1; 32]);
    }

    #[test]
    fn execute_journal_only_commits_with_receipt_and_explicit_success() {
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
        let mut journal = Journal {
            schema_version: JOURNAL_SCHEMA,
            command,
            impact_sha256: Some(vec![1; 32]),
            state: "prepared".into(),
        };
        let denied = ExecuteAutomatedWorkflowTransitionResponse {
            decision: Some(WorkflowTransitionDecision {
                allowed: false,
                ..Default::default()
            }),
            ..Default::default()
        };
        record_execute_outcome(&mut journal, &denied);
        assert_eq!(journal.state, "denied");
        assert_eq!(journal.impact_sha256, Some(vec![1; 32]));

        let successful = ExecuteAutomatedWorkflowTransitionResponse {
            decision: Some(WorkflowTransitionDecision {
                allowed: true,
                ..Default::default()
            }),
            state: Some(WorkflowState::default()),
            record: Some(WorkflowTransitionRecord::default()),
            receipt: Some(WorkflowAutomationReceipt {
                impact_sha256: vec![2; 32],
                ..Default::default()
            }),
            ..Default::default()
        };
        record_execute_outcome(&mut journal, &successful);
        assert_eq!(journal.state, "committed");
        assert_eq!(journal.impact_sha256, Some(vec![2; 32]));
    }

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
