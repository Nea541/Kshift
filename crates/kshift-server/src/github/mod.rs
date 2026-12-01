//! Server-only GitHub integration adapter and projection.

pub mod client;
pub mod model;
pub mod repository;
pub mod secret;
pub mod service;
pub mod sync_worker;
pub mod write_client;
pub mod write_repository;
pub mod write_worker;

pub use client::ReqwestGitHubSource;
pub use service::GitHubApi;
pub use sync_worker::{spawn, AppInstallationTokenSource, GitHubSyncWorker};
