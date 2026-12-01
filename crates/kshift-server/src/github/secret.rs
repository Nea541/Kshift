use std::{collections::HashMap, env, fmt, fs, path::PathBuf, sync::Arc};

use aes_gcm::{aead::Aead, Aes256Gcm, KeyInit, Nonce};
use anyhow::{bail, Context};
use async_trait::async_trait;
use tokio::sync::RwLock;
use zeroize::Zeroizing;

/// Secret value that never renders its contents through Debug or Display.
pub type SecretValue = Zeroizing<String>;

/// Resolves an opaque secret reference in the server process only.
#[async_trait]
pub trait SecretResolver: Send + Sync {
    async fn resolve(&self, secret_ref: &str) -> anyhow::Result<SecretValue>;

    async fn replace(&self, secret_ref: &str, value: &str) -> anyhow::Result<()>;
}

/// File-backed secret resolver for service-owned `0600` files.
///
/// References use the explicit `file:` scheme and an absolute path. URL-like
/// or arbitrary provider schemes are rejected so configuration cannot silently
/// turn the resolver into an HTTP client.
#[derive(Clone, Debug, Default)]
pub struct FileSecretResolver;

impl FileSecretResolver {
    /// Create a file-backed resolver.
    pub const fn new() -> Self {
        Self
    }
}

/// Envelope-encrypted file resolver for user OAuth tokens.
#[derive(Clone)]
pub struct EnvelopeFileSecretResolver {
    cipher: Aes256Gcm,
}

impl fmt::Debug for EnvelopeFileSecretResolver {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter
            .debug_struct("EnvelopeFileSecretResolver")
            .field("key", &"redacted")
            .finish()
    }
}

impl EnvelopeFileSecretResolver {
    /// Load a 32-byte KEK from a service-owned `0600` file.
    pub fn from_key_file(path: &std::path::Path) -> anyhow::Result<Self> {
        reject_unsafe_permissions(path)?;
        let bytes = fs::read(path)
            .with_context(|| format!("failed to read secret KEK {}", path.display()))?;
        let key = if bytes.len() == 32 {
            bytes
        } else {
            let text =
                String::from_utf8(bytes).context("secret KEK must be 32 raw bytes or hex")?;
            hex::decode(text.trim()).context("secret KEK is not valid hex")?
        };
        if key.len() != 32 {
            bail!("secret KEK must decode to 32 bytes");
        }
        Ok(Self {
            cipher: Aes256Gcm::new_from_slice(&key)
                .map_err(|_| anyhow::anyhow!("invalid secret KEK"))?,
        })
    }
}

#[async_trait]
impl SecretResolver for EnvelopeFileSecretResolver {
    async fn resolve(&self, secret_ref: &str) -> anyhow::Result<SecretValue> {
        let path = envelope_path(secret_ref)?;
        reject_unsafe_permissions(&path)?;
        let bytes = fs::read(&path)
            .with_context(|| format!("failed to read encrypted secret {}", path.display()))?;
        if bytes.len() < 7 + 12 || &bytes[..7] != b"KSHIFT1" {
            bail!("encrypted secret has an invalid envelope");
        }
        let nonce = Nonce::from_slice(&bytes[7..19]);
        let plaintext = self
            .cipher
            .decrypt(nonce, &bytes[19..])
            .map_err(|_| anyhow::anyhow!("encrypted secret authentication failed"))?;
        let value = String::from_utf8(plaintext).context("encrypted secret must be UTF-8")?;
        Ok(Zeroizing::new(value))
    }

    async fn replace(&self, secret_ref: &str, value: &str) -> anyhow::Result<()> {
        let path = envelope_path(secret_ref)?;
        let parent = path
            .parent()
            .context("encrypted secret path must have a parent")?;
        let nonce_bytes: [u8; 12] = rand::random();
        let nonce = Nonce::from_slice(&nonce_bytes);
        let ciphertext = self
            .cipher
            .encrypt(nonce, value.as_bytes())
            .map_err(|_| anyhow::anyhow!("failed to encrypt user token"))?;
        let mut envelope = Vec::with_capacity(7 + nonce_bytes.len() + ciphertext.len());
        envelope.extend_from_slice(b"KSHIFT1");
        envelope.extend_from_slice(&nonce_bytes);
        envelope.extend_from_slice(&ciphertext);
        let temporary = parent.join(format!(".kshift-secret-{}.tmp", uuid::Uuid::new_v4()));
        write_private_file(&temporary, &envelope)?;
        fs::rename(&temporary, &path).with_context(|| {
            format!(
                "failed to atomically replace encrypted secret {}",
                path.display()
            )
        })?;
        Ok(())
    }
}

/// Routes plaintext service secrets and encrypted user tokens by scheme.
#[derive(Debug, Clone)]
pub struct CompositeSecretResolver {
    plain: FileSecretResolver,
    envelope: Option<EnvelopeFileSecretResolver>,
}

impl CompositeSecretResolver {
    /// Create a resolver with an optional user-token KEK backend.
    pub const fn new(envelope: Option<EnvelopeFileSecretResolver>) -> Self {
        Self {
            plain: FileSecretResolver::new(),
            envelope,
        }
    }
}

#[async_trait]
impl SecretResolver for CompositeSecretResolver {
    async fn resolve(&self, secret_ref: &str) -> anyhow::Result<SecretValue> {
        if secret_ref.starts_with("envelope:") {
            self.envelope
                .as_ref()
                .context("encrypted user-token KEK is not configured")?
                .resolve(secret_ref)
                .await
        } else {
            self.plain.resolve(secret_ref).await
        }
    }

    async fn replace(&self, secret_ref: &str, value: &str) -> anyhow::Result<()> {
        if secret_ref.starts_with("envelope:") {
            self.envelope
                .as_ref()
                .context("encrypted user-token KEK is not configured")?
                .replace(secret_ref, value)
                .await
        } else {
            self.plain.replace(secret_ref, value).await
        }
    }
}

/// Build the server resolver from environment configuration.
pub fn server_secret_resolver() -> anyhow::Result<Arc<dyn SecretResolver>> {
    let envelope = env::var_os("KSHIFT_GITHUB_SECRET_KEK_FILE")
        .map(PathBuf::from)
        .map(|path| EnvelopeFileSecretResolver::from_key_file(&path))
        .transpose()?;
    Ok(Arc::new(CompositeSecretResolver::new(envelope)))
}

fn envelope_path(secret_ref: &str) -> anyhow::Result<PathBuf> {
    let path = PathBuf::from(
        secret_ref
            .strip_prefix("envelope:")
            .context("encrypted secret reference must use envelope:/absolute/path")?,
    );
    if !path.is_absolute() {
        bail!("encrypted secret reference path must be absolute");
    }
    Ok(path)
}

#[async_trait]
impl SecretResolver for FileSecretResolver {
    async fn resolve(&self, secret_ref: &str) -> anyhow::Result<SecretValue> {
        let path = secret_ref
            .strip_prefix("file:")
            .context("secret reference must use file:/absolute/path")?;
        let path = PathBuf::from(path);
        if !path.is_absolute() {
            bail!("secret reference path must be absolute");
        }
        reject_unsafe_permissions(&path)?;
        let bytes = fs::read(&path)
            .with_context(|| format!("failed to read secret reference {}", path.display()))?;
        let value = String::from_utf8(bytes).context("secret file must be UTF-8")?;
        let value = value.trim_end_matches(['\r', '\n']).to_owned();
        if value.is_empty() {
            bail!("secret file must not be empty");
        }
        Ok(Zeroizing::new(value))
    }

    async fn replace(&self, secret_ref: &str, value: &str) -> anyhow::Result<()> {
        let path = secret_ref
            .strip_prefix("file:")
            .context("secret reference must use file:/absolute/path")?;
        let path = PathBuf::from(path);
        if !path.is_absolute() {
            bail!("secret reference path must be absolute");
        }
        let parent = path.parent().context("secret path must have a parent")?;
        let temporary = parent.join(format!(".kshift-secret-{}.tmp", uuid::Uuid::new_v4()));
        write_private_file(&temporary, value.as_bytes())?;
        fs::rename(&temporary, &path)
            .with_context(|| format!("failed to atomically replace secret {}", path.display()))?;
        Ok(())
    }
}

/// In-memory secret resolver for unit and integration tests.
#[derive(Clone, Default)]
pub struct InMemorySecretResolver {
    values: Arc<RwLock<HashMap<String, SecretValue>>>,
}

impl fmt::Debug for InMemorySecretResolver {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter
            .debug_struct("InMemorySecretResolver")
            .field("configured", &"redacted")
            .finish_non_exhaustive()
    }
}

impl InMemorySecretResolver {
    /// Build a resolver from references and values.
    pub async fn new(entries: impl IntoIterator<Item = (String, String)>) -> Self {
        let values = entries
            .into_iter()
            .map(|(key, value)| (key, Zeroizing::new(value)))
            .collect();
        Self {
            values: Arc::new(RwLock::new(values)),
        }
    }

    /// Replace one test secret.
    pub async fn insert(&self, key: impl Into<String>, value: impl Into<String>) {
        self.values
            .write()
            .await
            .insert(key.into(), Zeroizing::new(value.into()));
    }
}

#[async_trait]
impl SecretResolver for InMemorySecretResolver {
    async fn resolve(&self, secret_ref: &str) -> anyhow::Result<SecretValue> {
        self.values
            .read()
            .await
            .get(secret_ref)
            .cloned()
            .with_context(|| format!("secret reference {secret_ref} is not configured"))
    }

    async fn replace(&self, secret_ref: &str, value: &str) -> anyhow::Result<()> {
        self.values
            .write()
            .await
            .insert(secret_ref.to_owned(), Zeroizing::new(value.to_owned()));
        Ok(())
    }
}

#[cfg(unix)]
fn write_private_file(path: &std::path::Path, bytes: &[u8]) -> anyhow::Result<()> {
    use std::io::Write;
    use std::os::unix::fs::OpenOptionsExt;

    let mut file = fs::OpenOptions::new()
        .create_new(true)
        .write(true)
        .mode(0o600)
        .open(path)
        .with_context(|| format!("failed to create secret file {}", path.display()))?;
    file.write_all(bytes)?;
    file.sync_all()?;
    Ok(())
}

#[cfg(not(unix))]
fn write_private_file(path: &std::path::Path, bytes: &[u8]) -> anyhow::Result<()> {
    use std::io::Write;

    let mut file = fs::OpenOptions::new()
        .create_new(true)
        .write(true)
        .open(path)
        .with_context(|| format!("failed to create secret file {}", path.display()))?;
    file.write_all(bytes)?;
    file.sync_all()?;
    Ok(())
}

#[cfg(unix)]
fn reject_unsafe_permissions(path: &std::path::Path) -> anyhow::Result<()> {
    use std::os::unix::fs::PermissionsExt;

    let metadata = fs::metadata(path)
        .with_context(|| format!("failed to inspect secret file {}", path.display()))?;
    if !metadata.is_file() {
        bail!("secret reference must point to a regular file");
    }
    let mode = metadata.permissions().mode() & 0o777;
    if mode != 0o600 {
        bail!(
            "secret file {} must have mode 0600, found {:03o}",
            path.display(),
            mode
        );
    }
    Ok(())
}

#[cfg(not(unix))]
fn reject_unsafe_permissions(path: &std::path::Path) -> anyhow::Result<()> {
    let metadata = fs::metadata(path)
        .with_context(|| format!("failed to inspect secret file {}", path.display()))?;
    if !metadata.is_file() {
        bail!("secret reference must point to a regular file");
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn in_memory_secret_does_not_render_value() {
        let resolver =
            InMemorySecretResolver::new([("token".to_owned(), "super-secret-value".to_owned())])
                .await;
        let value = resolver.resolve("token").await.unwrap();
        assert_eq!(value.as_str(), "super-secret-value");
        assert!(!format!("{resolver:?}").contains("super-secret-value"));
    }

    #[tokio::test]
    async fn envelope_file_encrypts_and_authenticates_user_tokens() {
        let root = std::env::temp_dir().join(format!("kshift-secret-{}", uuid::Uuid::new_v4()));
        fs::create_dir(&root).unwrap();
        let key_path = root.join("kek");
        let secret_path = root.join("user-token");
        write_private_file(&key_path, &[7_u8; 32]).unwrap();
        let resolver = EnvelopeFileSecretResolver::from_key_file(&key_path).unwrap();
        let reference = format!("envelope:{}", secret_path.display());
        resolver
            .replace(&reference, "user-token-value")
            .await
            .unwrap();
        let stored = fs::read(&secret_path).unwrap();
        assert!(!String::from_utf8_lossy(&stored).contains("user-token-value"));
        assert_eq!(
            resolver.resolve(&reference).await.unwrap().as_str(),
            "user-token-value"
        );
        fs::remove_dir_all(root).unwrap();
    }
}
