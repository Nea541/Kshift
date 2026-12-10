use std::{env, fmt, net::SocketAddr, path::PathBuf, str::FromStr, time::Duration};

use anyhow::{bail, Context};

#[derive(Clone)]
pub struct DatabaseConfig {
    pub url: String,
    pub min_connections: u32,
    pub max_connections: u32,
    pub acquire_timeout: Duration,
    pub statement_timeout: Duration,
    pub lock_timeout: Duration,
    pub idle_in_transaction_timeout: Duration,
}

impl fmt::Debug for DatabaseConfig {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter
            .debug_struct("DatabaseConfig")
            .field("url", &"[REDACTED]")
            .field("min_connections", &self.min_connections)
            .field("max_connections", &self.max_connections)
            .field("acquire_timeout", &self.acquire_timeout)
            .field("statement_timeout", &self.statement_timeout)
            .field("lock_timeout", &self.lock_timeout)
            .field(
                "idle_in_transaction_timeout",
                &self.idle_in_transaction_timeout,
            )
            .finish()
    }
}

impl DatabaseConfig {
    pub fn from_env() -> anyhow::Result<Self> {
        let url = env::var("KSHIFT_DATABASE_URL").context("KSHIFT_DATABASE_URL is required")?;
        let config = Self {
            url,
            min_connections: env_u32("KSHIFT_DB_MIN_CONNECTIONS", 4)?,
            max_connections: env_u32("KSHIFT_DB_MAX_CONNECTIONS", 20)?,
            acquire_timeout: Duration::from_secs(env_u64("KSHIFT_DB_ACQUIRE_TIMEOUT_SECONDS", 5)?),
            statement_timeout: Duration::from_secs(env_u64(
                "KSHIFT_DB_STATEMENT_TIMEOUT_SECONDS",
                15,
            )?),
            lock_timeout: Duration::from_secs(env_u64("KSHIFT_DB_LOCK_TIMEOUT_SECONDS", 5)?),
            idle_in_transaction_timeout: Duration::from_secs(env_u64(
                "KSHIFT_DB_IDLE_TRANSACTION_TIMEOUT_SECONDS",
                30,
            )?),
        };
        config.validate()?;
        Ok(config)
    }

    pub fn validate(&self) -> anyhow::Result<()> {
        if self.min_connections > self.max_connections {
            bail!("KSHIFT_DB_MIN_CONNECTIONS must not exceed KSHIFT_DB_MAX_CONNECTIONS");
        }
        if self.max_connections == 0 {
            bail!("KSHIFT_DB_MAX_CONNECTIONS must be greater than zero");
        }
        if self.statement_timeout.is_zero()
            || self.lock_timeout.is_zero()
            || self.idle_in_transaction_timeout.is_zero()
        {
            bail!("database timeouts must be greater than zero");
        }
        Ok(())
    }
}

#[derive(Clone)]
pub struct TlsConfig {
    pub certificate_path: PathBuf,
    pub private_key_path: PathBuf,
}

#[derive(Clone)]
pub struct ServerConfig {
    pub bind_address: String,
    pub database: DatabaseConfig,
    pub auth_file: PathBuf,
    pub workflow_automation_enabled: bool,
    pub workflow_automation_auth_file: Option<PathBuf>,
    pub workflow_automation_bot_write_enabled: bool,
    pub tls: Option<TlsConfig>,
    pub allow_insecure: bool,
    pub limits: ApiLimits,
    pub timeouts: ApiTimeouts,
    pub heartbeat_interval: Duration,
    pub event_batch_size: i64,
    pub event_channel_capacity: usize,
    pub notification_channel_capacity: usize,
    pub retention_days: i32,
    pub github: GitHubIntegrationConfig,
    pub log_filter: String,
}

impl fmt::Debug for ServerConfig {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter
            .debug_struct("ServerConfig")
            .field("bind_address", &self.bind_address)
            .field("database", &self.database)
            .field("auth_file", &self.auth_file)
            .field(
                "workflow_automation_enabled",
                &self.workflow_automation_enabled,
            )
            .field(
                "workflow_automation_auth_file",
                &self.workflow_automation_auth_file,
            )
            .field(
                "workflow_automation_bot_write_enabled",
                &self.workflow_automation_bot_write_enabled,
            )
            .field(
                "tls",
                &self.tls.as_ref().map(|value| {
                    (
                        value.certificate_path.clone(),
                        value.private_key_path.clone(),
                    )
                }),
            )
            .field("allow_insecure", &self.allow_insecure)
            .field("limits", &self.limits)
            .field("timeouts", &self.timeouts)
            .field("heartbeat_interval", &self.heartbeat_interval)
            .field("event_batch_size", &self.event_batch_size)
            .field("event_channel_capacity", &self.event_channel_capacity)
            .field(
                "notification_channel_capacity",
                &self.notification_channel_capacity,
            )
            .field("retention_days", &self.retention_days)
            .field("github", &self.github)
            .field("log_filter", &self.log_filter)
            .finish()
    }
}

impl ServerConfig {
    pub fn from_env() -> anyhow::Result<Self> {
        let certificate_path = env::var_os("KSHIFT_TLS_CERT_PATH").map(PathBuf::from);
        let private_key_path = env::var_os("KSHIFT_TLS_KEY_PATH").map(PathBuf::from);
        let tls = match (certificate_path, private_key_path) {
            (Some(certificate_path), Some(private_key_path)) => Some(TlsConfig {
                certificate_path,
                private_key_path,
            }),
            (None, None) => None,
            _ => bail!("KSHIFT_TLS_CERT_PATH and KSHIFT_TLS_KEY_PATH must be set together"),
        };

        let config = Self {
            bind_address: env::var("KSHIFT_BIND_ADDR")
                .unwrap_or_else(|_| "127.0.0.1:7443".to_owned()),
            database: DatabaseConfig::from_env()?,
            auth_file: PathBuf::from(
                env::var("KSHIFT_AUTH_FILE").context("KSHIFT_AUTH_FILE is required")?,
            ),
            workflow_automation_enabled: env_bool("KSHIFT_WORKFLOW_AUTOMATION_ENABLED", false)?,
            workflow_automation_auth_file: env::var_os("KSHIFT_WORKFLOW_AUTOMATION_AUTH_FILE")
                .map(PathBuf::from),
            workflow_automation_bot_write_enabled: env_bool(
                "KSHIFT_WORKFLOW_AUTOMATION_BOT_WRITE_ENABLED",
                false,
            )?,
            tls,
            allow_insecure: env_bool("KSHIFT_ALLOW_INSECURE", false)?,
            limits: ApiLimits::from_env()?,
            timeouts: ApiTimeouts::from_env()?,
            heartbeat_interval: Duration::from_secs(env_u64("KSHIFT_EVENT_HEARTBEAT_SECONDS", 15)?),
            event_batch_size: env_i64("KSHIFT_EVENT_BATCH_SIZE", 128)?,
            event_channel_capacity: env_usize("KSHIFT_EVENT_CHANNEL_CAPACITY", 64)?,
            notification_channel_capacity: env_usize("KSHIFT_NOTIFICATION_CHANNEL_CAPACITY", 256)?,
            retention_days: env_i32("KSHIFT_RETENTION_DAYS", 7)?,
            github: GitHubIntegrationConfig::from_env()?,
            log_filter: env::var("RUST_LOG")
                .unwrap_or_else(|_| "kshift_server=info,tower_http=info".to_owned()),
        };
        config.validate()?;
        Ok(config)
    }

    pub fn validate(&self) -> anyhow::Result<()> {
        self.database.validate()?;
        if self.tls.is_none() && !self.allow_insecure {
            bail!(
                "TLS is required. Set KSHIFT_TLS_CERT_PATH and KSHIFT_TLS_KEY_PATH, or explicitly set KSHIFT_ALLOW_INSECURE=true for local testing"
            );
        }
        if self.workflow_automation_enabled {
            if self.tls.is_none() {
                bail!("Workflow Automation requires TLS");
            }
            if self.workflow_automation_auth_file.is_none() {
                bail!(
                    "KSHIFT_WORKFLOW_AUTOMATION_AUTH_FILE is required when automation is enabled"
                );
            }
        }
        if self.workflow_automation_bot_write_enabled {
            if !self.workflow_automation_enabled {
                bail!("Workflow Automation bot writeback requires automation enabled");
            }
            if !self.github.enabled || !self.github.writes_enabled {
                bail!("Workflow Automation bot writeback requires GitHub writes enabled");
            }
        }
        if self.heartbeat_interval.is_zero() {
            bail!("KSHIFT_EVENT_HEARTBEAT_SECONDS must be greater than zero");
        }
        if self.event_batch_size <= 0 || self.event_batch_size > 1_000 {
            bail!("KSHIFT_EVENT_BATCH_SIZE must be between 1 and 1000");
        }
        if self.event_channel_capacity == 0 || self.event_channel_capacity > 4_096 {
            bail!("KSHIFT_EVENT_CHANNEL_CAPACITY must be between 1 and 4096");
        }
        if self.notification_channel_capacity == 0 || self.notification_channel_capacity > 65_536 {
            bail!("KSHIFT_NOTIFICATION_CHANNEL_CAPACITY must be between 1 and 65536");
        }
        if self.retention_days < 1 {
            bail!("KSHIFT_RETENTION_DAYS must be at least 1");
        }
        self.github.validate()?;
        if self.github.webhook_relay_enabled {
            let grpc_address = SocketAddr::from_str(&self.bind_address)
                .context("KSHIFT_BIND_ADDR must be an IP address and port")?;
            let webhook_address = SocketAddr::from_str(&self.github.webhook_bind_address)
                .context("KSHIFT_GITHUB_WEBHOOK_BIND_ADDR must be an IP address and port")?;
            if grpc_address == webhook_address {
                bail!("GitHub webhook and gRPC listeners must use different addresses");
            }
            validate_webhook_transport(
                self.tls.is_some(),
                self.allow_insecure,
                grpc_address,
                webhook_address,
            )?;
        }
        self.limits.validate()?;
        self.timeouts.validate()?;
        Ok(())
    }
}

fn validate_webhook_transport(
    tls_present: bool,
    allow_insecure: bool,
    grpc_address: SocketAddr,
    webhook_address: SocketAddr,
) -> anyhow::Result<()> {
    if tls_present {
        return Ok(());
    }
    if !allow_insecure || !grpc_address.ip().is_loopback() || !webhook_address.ip().is_loopback() {
        bail!("GitHub webhook listener requires TLS unless both listeners are explicitly insecure loopback endpoints");
    }
    Ok(())
}

/// GitHub outbound integration worker configuration.
#[derive(Clone, Debug)]
pub struct GitHubIntegrationConfig {
    pub enabled: bool,
    pub writes_enabled: bool,
    pub webhook_relay_enabled: bool,
    pub webhook_bind_address: String,
    pub webhook_max_payload_bytes: usize,
    pub poll_interval: Duration,
    pub reconcile_interval: Duration,
    pub freshness_budget: Duration,
    pub request_timeout: Duration,
    pub page_size: u32,
    pub max_pages_per_run: u32,
    pub max_concurrent_requests: usize,
    pub retry_max_attempts: u32,
    pub retry_initial_delay: Duration,
    pub retry_max_delay: Duration,
    pub user_agent: String,
}

impl Default for GitHubIntegrationConfig {
    fn default() -> Self {
        Self {
            enabled: false,
            writes_enabled: false,
            webhook_relay_enabled: false,
            webhook_bind_address: "127.0.0.1:7444".to_owned(),
            webhook_max_payload_bytes: 1024 * 1024,
            poll_interval: Duration::from_secs(300),
            reconcile_interval: Duration::from_secs(86_400),
            freshness_budget: Duration::from_secs(600),
            request_timeout: Duration::from_secs(30),
            page_size: 50,
            max_pages_per_run: 100,
            max_concurrent_requests: 4,
            retry_max_attempts: 6,
            retry_initial_delay: Duration::from_secs(1),
            retry_max_delay: Duration::from_secs(300),
            user_agent: "Kshift-GitHub-Integration/1.0".to_owned(),
        }
    }
}

impl GitHubIntegrationConfig {
    fn from_env() -> anyhow::Result<Self> {
        let config = Self {
            enabled: env_bool("KSHIFT_GITHUB_ENABLED", false)?,
            writes_enabled: env_bool("KSHIFT_GITHUB_WRITE_ENABLED", false)?,
            webhook_relay_enabled: env_bool("KSHIFT_GITHUB_WEBHOOK_RELAY_ENABLED", false)?,
            webhook_bind_address: env::var("KSHIFT_GITHUB_WEBHOOK_BIND_ADDR")
                .unwrap_or_else(|_| "127.0.0.1:7444".to_owned()),
            webhook_max_payload_bytes: env_usize(
                "KSHIFT_GITHUB_WEBHOOK_MAX_PAYLOAD_BYTES",
                1024 * 1024,
            )?,
            poll_interval: Duration::from_secs(env_u64(
                "KSHIFT_GITHUB_POLL_INTERVAL_SECONDS",
                300,
            )?),
            reconcile_interval: Duration::from_secs(env_u64(
                "KSHIFT_GITHUB_RECONCILE_INTERVAL_SECONDS",
                86_400,
            )?),
            freshness_budget: Duration::from_secs(env_u64(
                "KSHIFT_GITHUB_FRESHNESS_BUDGET_SECONDS",
                600,
            )?),
            request_timeout: Duration::from_secs(env_u64(
                "KSHIFT_GITHUB_REQUEST_TIMEOUT_SECONDS",
                30,
            )?),
            page_size: env_u32("KSHIFT_GITHUB_PAGE_SIZE", 50)?,
            max_pages_per_run: env_u32("KSHIFT_GITHUB_MAX_PAGES_PER_RUN", 100)?,
            max_concurrent_requests: env_usize("KSHIFT_GITHUB_MAX_CONCURRENT_REQUESTS", 4)?,
            retry_max_attempts: env_u32("KSHIFT_GITHUB_RETRY_MAX_ATTEMPTS", 6)?,
            retry_initial_delay: Duration::from_secs(env_u64(
                "KSHIFT_GITHUB_RETRY_INITIAL_DELAY_SECONDS",
                1,
            )?),
            retry_max_delay: Duration::from_secs(env_u64(
                "KSHIFT_GITHUB_RETRY_MAX_DELAY_SECONDS",
                300,
            )?),
            user_agent: env::var("KSHIFT_GITHUB_USER_AGENT")
                .unwrap_or_else(|_| "Kshift-GitHub-Integration/1.0".to_owned()),
        };
        config.validate()?;
        Ok(config)
    }

    fn validate(&self) -> anyhow::Result<()> {
        if self.poll_interval.is_zero()
            || self.reconcile_interval.is_zero()
            || self.freshness_budget.is_zero()
            || self.request_timeout.is_zero()
        {
            bail!("GitHub integration durations must be greater than zero");
        }
        if self.reconcile_interval < self.poll_interval {
            bail!("KSHIFT_GITHUB_RECONCILE_INTERVAL_SECONDS must not be shorter than the poll interval");
        }
        if !(1..=100).contains(&self.page_size) {
            bail!("KSHIFT_GITHUB_PAGE_SIZE must be between 1 and 100");
        }
        if !(1..=100).contains(&self.max_pages_per_run) {
            bail!("KSHIFT_GITHUB_MAX_PAGES_PER_RUN must be between 1 and 100");
        }
        if !(1..=4).contains(&self.max_concurrent_requests) {
            bail!("KSHIFT_GITHUB_MAX_CONCURRENT_REQUESTS must be between 1 and 4");
        }
        if !(1..=6).contains(&self.retry_max_attempts) {
            bail!("KSHIFT_GITHUB_RETRY_MAX_ATTEMPTS must be between 1 and 6");
        }
        if self.retry_initial_delay.is_zero() || self.retry_max_delay < self.retry_initial_delay {
            bail!("GitHub retry delays must satisfy 0 < initial <= max");
        }
        if self.user_agent.trim().is_empty() || self.user_agent.len() > 256 {
            bail!("KSHIFT_GITHUB_USER_AGENT must contain 1 to 256 bytes");
        }
        if self.webhook_relay_enabled && !self.enabled {
            bail!("KSHIFT_GITHUB_WEBHOOK_RELAY_ENABLED requires KSHIFT_GITHUB_ENABLED=true");
        }
        if self.webhook_bind_address.parse::<SocketAddr>().is_err() {
            bail!("KSHIFT_GITHUB_WEBHOOK_BIND_ADDR must be an IP address and port");
        }
        if !(1_024..=26_214_400).contains(&self.webhook_max_payload_bytes) {
            bail!("KSHIFT_GITHUB_WEBHOOK_MAX_PAYLOAD_BYTES must be between 1024 and 26214400");
        }
        if self.writes_enabled && !self.enabled {
            bail!("KSHIFT_GITHUB_WRITE_ENABLED requires KSHIFT_GITHUB_ENABLED=true");
        }
        Ok(())
    }
}

#[derive(Clone, Debug)]
pub struct ApiLimits {
    pub unary_rpc: usize,
    pub write_transactions: usize,
    pub event_streams: usize,
    pub streams_per_user: usize,
}

impl ApiLimits {
    fn from_env() -> anyhow::Result<Self> {
        let limits = Self {
            unary_rpc: env_usize("KSHIFT_MAX_CONCURRENT_RPC", 100)?,
            write_transactions: env_usize("KSHIFT_MAX_CONCURRENT_WRITES", 8)?,
            event_streams: env_usize("KSHIFT_MAX_CONCURRENT_STREAMS", 32)?,
            streams_per_user: env_usize("KSHIFT_MAX_STREAMS_PER_USER", 1)?,
        };
        limits.validate()?;
        Ok(limits)
    }

    fn validate(&self) -> anyhow::Result<()> {
        if self.unary_rpc == 0
            || self.write_transactions == 0
            || self.event_streams == 0
            || self.streams_per_user == 0
        {
            bail!("concurrency limits must be greater than zero");
        }
        Ok(())
    }
}

#[derive(Clone, Debug)]
pub struct ApiTimeouts {
    pub unary_request: Duration,
    pub write_transaction: Duration,
}

impl ApiTimeouts {
    fn from_env() -> anyhow::Result<Self> {
        let timeouts = Self {
            unary_request: Duration::from_secs(env_u64("KSHIFT_UNARY_TIMEOUT_SECONDS", 15)?),
            write_transaction: Duration::from_secs(env_u64("KSHIFT_WRITE_TIMEOUT_SECONDS", 10)?),
        };
        timeouts.validate()?;
        Ok(timeouts)
    }

    fn validate(&self) -> anyhow::Result<()> {
        if self.unary_request.is_zero() || self.write_transaction.is_zero() {
            bail!("RPC timeouts must be greater than zero");
        }
        if self.write_transaction >= self.unary_request {
            bail!("KSHIFT_WRITE_TIMEOUT_SECONDS must be less than KSHIFT_UNARY_TIMEOUT_SECONDS");
        }
        Ok(())
    }
}

fn env_bool(name: &str, default: bool) -> anyhow::Result<bool> {
    match env::var(name) {
        Ok(value) => match value.to_ascii_lowercase().as_str() {
            "1" | "true" | "yes" => Ok(true),
            "0" | "false" | "no" => Ok(false),
            _ => bail!("{name} must be true or false"),
        },
        Err(env::VarError::NotPresent) => Ok(default),
        Err(error) => Err(error).with_context(|| format!("failed to read {name}")),
    }
}

fn env_u64(name: &str, default: u64) -> anyhow::Result<u64> {
    match env::var(name) {
        Ok(value) => value
            .parse()
            .with_context(|| format!("{name} must be an unsigned integer")),
        Err(env::VarError::NotPresent) => Ok(default),
        Err(error) => Err(error).with_context(|| format!("failed to read {name}")),
    }
}

fn env_u32(name: &str, default: u32) -> anyhow::Result<u32> {
    let value = env_u64(name, u64::from(default))?;
    u32::try_from(value).with_context(|| format!("{name} is too large"))
}

fn env_i64(name: &str, default: i64) -> anyhow::Result<i64> {
    match env::var(name) {
        Ok(value) => value
            .parse()
            .with_context(|| format!("{name} must be an integer")),
        Err(env::VarError::NotPresent) => Ok(default),
        Err(error) => Err(error).with_context(|| format!("failed to read {name}")),
    }
}

fn env_i32(name: &str, default: i32) -> anyhow::Result<i32> {
    let value = env_i64(name, i64::from(default))?;
    i32::try_from(value).with_context(|| format!("{name} is out of range"))
}

fn env_usize(name: &str, default: usize) -> anyhow::Result<usize> {
    let value = env_u64(name, default as u64)?;
    usize::try_from(value).with_context(|| format!("{name} is too large"))
}

#[cfg(test)]
mod tests {
    use super::GitHubIntegrationConfig;

    #[test]
    fn insecure_webhook_transport_is_loopback_and_explicit_only() {
        use std::net::SocketAddr;

        let local: SocketAddr = "127.0.0.1:7443".parse().unwrap();
        let other_local: SocketAddr = "127.0.0.1:7444".parse().unwrap();
        let public: SocketAddr = "0.0.0.0:7444".parse().unwrap();
        assert!(super::validate_webhook_transport(false, true, local, other_local).is_ok());
        assert!(super::validate_webhook_transport(false, false, local, other_local).is_err());
        assert!(super::validate_webhook_transport(false, true, local, public).is_err());
        assert!(super::validate_webhook_transport(true, false, local, public).is_ok());
    }

    #[test]
    fn webhook_configuration_is_bounded_and_requires_github_integration() {
        let mut config = GitHubIntegrationConfig {
            webhook_relay_enabled: true,
            ..GitHubIntegrationConfig::default()
        };
        assert!(config.validate().is_err());

        config.enabled = true;
        assert!(config.validate().is_ok());

        config.webhook_bind_address = "not-an-address".to_owned();
        assert!(config.validate().is_err());

        config.webhook_bind_address = "127.0.0.1:7444".to_owned();
        config.webhook_max_payload_bytes = 1;
        assert!(config.validate().is_err());

        config.webhook_max_payload_bytes = 25 * 1024 * 1024 + 1;
        assert!(config.validate().is_err());
    }
}
