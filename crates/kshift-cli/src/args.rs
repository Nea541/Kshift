use std::path::PathBuf;
use std::time::Duration;

use kshift_client::MAX_DEADLINE;

use crate::CliError;

pub(crate) const USAGE: &str = "\
kshift-cli [--read-only] capabilities [--compact]
kshift-cli [--read-only] call <capability> [--input <json> | --input-file <path>] [--confirm] [--deadline-ms <1..300000>]
kshift-cli --help
kshift-cli --version";

#[derive(Clone, Debug, Eq, PartialEq)]
pub(crate) enum InputSource {
    Inline(String),
    File(PathBuf),
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub(crate) enum Command {
    Capabilities {
        compact: bool,
    },
    Call {
        capability: String,
        input: Option<InputSource>,
        confirm: bool,
        deadline: Option<Duration>,
    },
    Help,
    Version,
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub(crate) struct ParsedArgs {
    pub(crate) read_only: bool,
    pub(crate) command: Command,
}

impl ParsedArgs {
    pub(crate) fn parse(args: Vec<String>) -> Result<Self, CliError> {
        let mut read_only = false;
        let mut tokens = Vec::with_capacity(args.len());
        for arg in args {
            if arg == "--read-only" {
                read_only = true;
            } else {
                tokens.push(arg);
            }
        }

        if tokens.iter().any(|arg| arg == "--help" || arg == "-h") {
            return Ok(Self {
                read_only,
                command: Command::Help,
            });
        }
        if tokens.iter().any(|arg| arg == "--version" || arg == "-V") {
            return Ok(Self {
                read_only,
                command: Command::Version,
            });
        }

        let Some(command) = tokens.first().map(String::as_str) else {
            return Err(CliError::usage(USAGE));
        };
        let command = match command {
            "capabilities" => parse_capabilities(&tokens[1..])?,
            "call" => parse_call(&tokens[1..])?,
            other => {
                return Err(CliError::usage(format!(
                    "unknown command: {other}\n{USAGE}"
                )));
            }
        };
        Ok(Self { read_only, command })
    }
}

fn parse_capabilities(args: &[String]) -> Result<Command, CliError> {
    let mut compact = false;
    for arg in args {
        match arg.as_str() {
            "--compact" if !compact => compact = true,
            "--compact" => return Err(CliError::usage("--compact may only be specified once")),
            other => return Err(CliError::usage(format!("unknown option: {other}"))),
        }
    }
    Ok(Command::Capabilities { compact })
}

fn parse_call(args: &[String]) -> Result<Command, CliError> {
    let capability = args
        .first()
        .filter(|value| !value.starts_with("--"))
        .ok_or_else(|| CliError::usage("call requires a capability id"))?
        .clone();
    let mut input = None;
    let mut input_file = None;
    let mut confirm = false;
    let mut deadline = None;
    let mut index = 1;
    while index < args.len() {
        let option = &args[index];
        if option == "--confirm" {
            if confirm {
                return Err(CliError::usage("--confirm may only be specified once"));
            }
            confirm = true;
            index += 1;
            continue;
        }
        let value = args
            .get(index + 1)
            .ok_or_else(|| CliError::usage(format!("{option} requires a value")))?;
        match option.as_str() {
            "--input" if input.is_none() => input = Some(InputSource::Inline(value.clone())),
            "--input" => return Err(CliError::usage("--input may only be specified once")),
            "--input-file" if input_file.is_none() => {
                input_file = Some(InputSource::File(PathBuf::from(value)));
            }
            "--input-file" => {
                return Err(CliError::usage("--input-file may only be specified once"));
            }
            "--deadline-ms" if deadline.is_none() => {
                let millis = value.parse::<u64>().map_err(|_| {
                    CliError::usage("--deadline-ms must be an integer between 1 and 300000")
                })?;
                let requested = Duration::from_millis(millis);
                if requested.is_zero() || requested > MAX_DEADLINE {
                    return Err(CliError::usage(
                        "--deadline-ms must be between 1 and 300000",
                    ));
                }
                deadline = Some(requested);
            }
            "--deadline-ms" => {
                return Err(CliError::usage("--deadline-ms may only be specified once"));
            }
            other => return Err(CliError::usage(format!("unknown option: {other}"))),
        }
        index += 2;
    }
    if input.is_some() && input_file.is_some() {
        return Err(CliError::usage(
            "--input and --input-file are mutually exclusive",
        ));
    }
    Ok(Command::Call {
        capability,
        input: input.or(input_file),
        confirm,
        deadline,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_global_read_only_and_compact_capabilities() {
        let parsed = ParsedArgs::parse(vec![
            "capabilities".to_owned(),
            "--compact".to_owned(),
            "--read-only".to_owned(),
        ])
        .unwrap();
        assert!(parsed.read_only);
        assert_eq!(parsed.command, Command::Capabilities { compact: true });
    }

    #[test]
    fn parses_call_input_and_deadline() {
        let parsed = ParsedArgs::parse(vec![
            "call".to_owned(),
            "task.search".to_owned(),
            "--input".to_owned(),
            r#"{"project_id":"11111111-2222-4333-8444-555555555555"}"#.to_owned(),
            "--deadline-ms".to_owned(),
            "250".to_owned(),
        ])
        .unwrap();
        assert_eq!(
            parsed.command,
            Command::Call {
                capability: "task.search".to_owned(),
                input: Some(InputSource::Inline(
                    r#"{"project_id":"11111111-2222-4333-8444-555555555555"}"#.to_owned()
                )),
                confirm: false,
                deadline: Some(Duration::from_millis(250)),
            }
        );
    }

    #[test]
    fn rejects_mutually_exclusive_input_sources() {
        let error = ParsedArgs::parse(vec![
            "call".to_owned(),
            "project.overview".to_owned(),
            "--input".to_owned(),
            "{}".to_owned(),
            "--input-file".to_owned(),
            "input.json".to_owned(),
        ])
        .unwrap_err();
        assert_eq!(error.code, "invalid_argument");
    }

    #[test]
    fn parses_explicit_write_confirmation() {
        let parsed = ParsedArgs::parse(vec![
            "call".to_owned(),
            "task.update".to_owned(),
            "--confirm".to_owned(),
        ])
        .unwrap();
        assert!(matches!(
            parsed.command,
            Command::Call { confirm: true, .. }
        ));
    }

    #[test]
    fn rejects_out_of_range_deadline() {
        let error = ParsedArgs::parse(vec![
            "call".to_owned(),
            "project.list".to_owned(),
            "--deadline-ms".to_owned(),
            "0".to_owned(),
        ])
        .unwrap_err();
        assert_eq!(error.exit_code, 2);
    }
}
