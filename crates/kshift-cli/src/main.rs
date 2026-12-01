use std::process::ExitCode;

use kshift_cli::{run, write_outcome};

#[tokio::main]
async fn main() -> ExitCode {
    let outcome = run(std::env::args().skip(1).collect()).await;
    if let Err(error) = write_outcome(&outcome) {
        eprintln!("failed to write CLI output: {error}");
        return ExitCode::from(8);
    }
    ExitCode::from(outcome.exit_code)
}
