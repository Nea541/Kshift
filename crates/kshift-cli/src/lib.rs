#![forbid(unsafe_code)]
#![deny(missing_docs)]

//! Typed, read-only Kshift command-line adapter.
//!
//! The CLI consumes the canonical capability catalog, dispatches only through
//! `kshift-client`, and reuses `kshift-core` read projections shared with MCP.

mod args;
mod dispatch;
mod error;
mod output;
mod runtime;

pub(crate) use error::CliError;
pub use output::CliOutcome;
pub use runtime::{execute, run, write_outcome, write_outcome_async};
