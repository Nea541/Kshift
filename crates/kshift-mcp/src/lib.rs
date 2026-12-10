//! Kshift MCP stdio adapter.
//!
//! The adapter uses the shared Rust client for read-only operations,
//! including WorkflowService queries and transition previews.

mod backend;
mod pipeline;
mod protocol;
mod workflow;

pub use backend::{KshiftBackend, McpBackend, McpError};
pub use protocol::{run_stdio, McpServer};
