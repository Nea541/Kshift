use std::{collections::HashSet, path::Path};

use anyhow::{bail, Context};
use contract::ApiError;
use serde::Deserialize;
use sha2::{Digest, Sha256};
use sqlx::PgPool;
use tonic::metadata::MetadataMap;
use uuid::Uuid;

const MAX_TOKEN_BYTES: usize = 4_096;

#[derive(Clone)]
pub struct TokenAuthenticator {
    entries: Vec<TokenEntry>,
}

#[derive(Clone)]
struct TokenEntry {
    digest: [u8; 32],
    user_id: Uuid,
}

#[derive(Deserialize)]
struct AuthFile {
    tokens: Vec<AuthFileEntry>,
}

#[derive(Deserialize)]
struct AuthFileEntry {
    sha256: String,
    user_id: Uuid,
}

#[derive(Clone, Debug)]
pub struct AuthenticatedUser {
    pub id: Uuid,
    pub display_name: String,
    pub is_admin: bool,
}

impl TokenAuthenticator {
    pub fn from_path(path: &Path) -> anyhow::Result<Self> {
        let bytes = read_secure_auth_file(path)?;
        // A parse error can embed an input value. Never send it to the startup log.
        let file: AuthFile = serde_json::from_slice(&bytes)
            .map_err(|_| anyhow::anyhow!("failed to parse auth file {}", path.display()))?;
        let mut entries = Vec::with_capacity(file.tokens.len());
        let mut seen = HashSet::new();
        let mut users = HashSet::new();

        for entry in file.tokens {
            let digest_bytes =
                hex::decode(&entry.sha256).context("auth token sha256 must be hexadecimal")?;
            let digest: [u8; 32] = digest_bytes
                .try_into()
                .map_err(|_| anyhow::anyhow!("auth token sha256 must be 32 bytes"))?;
            if !seen.insert(digest) {
                bail!("auth file contains a duplicate token hash");
            }
            if !users.insert(entry.user_id) {
                bail!("auth file contains multiple tokens for one user");
            }
            entries.push(TokenEntry {
                digest,
                user_id: entry.user_id,
            });
        }

        // An empty list intentionally denies all application credentials.
        Ok(Self { entries })
    }

    pub fn from_entries(entries: impl IntoIterator<Item = (String, Uuid)>) -> anyhow::Result<Self> {
        let mut seen = HashSet::new();
        let mut parsed = Vec::new();
        for (raw_token, user_id) in entries {
            let digest = hash_token(&raw_token);
            if !seen.insert(digest) {
                bail!("duplicate raw token");
            }
            parsed.push(TokenEntry { digest, user_id });
        }
        if parsed.is_empty() {
            bail!("at least one token is required");
        }
        Ok(Self { entries: parsed })
    }

    pub fn authenticate_metadata(&self, metadata: &MetadataMap) -> Result<Uuid, ApiError> {
        let raw_token = bearer_token(metadata)?;
        self.authenticate(raw_token)
    }

    pub fn authenticate(&self, raw_token: &str) -> Result<Uuid, ApiError> {
        if raw_token.is_empty() || raw_token.len() > MAX_TOKEN_BYTES {
            return Err(ApiError::Unauthenticated);
        }
        let digest = hash_token(raw_token);
        let mut matched = None;
        for entry in &self.entries {
            let mut difference = 0_u8;
            for (left, right) in digest.iter().zip(entry.digest.iter()) {
                difference |= left ^ right;
            }
            if difference == 0 {
                matched = Some(entry.user_id);
            }
        }
        matched.ok_or(ApiError::Unauthenticated)
    }
}

#[derive(Clone)]
pub struct AutomationAuthenticator {
    entries: Vec<AutomationEntry>,
}

#[derive(Clone)]
struct AutomationEntry {
    digest: [u8; 32],
    principal_id: Uuid,
}

#[derive(Deserialize)]
struct AutomationAuthFile {
    principals: Vec<AutomationAuthFileEntry>,
}

#[derive(Deserialize)]
struct AutomationAuthFileEntry {
    sha256: String,
    principal_id: Uuid,
}

impl AutomationAuthenticator {
    pub fn from_path(path: &Path) -> anyhow::Result<Self> {
        let bytes = read_secure_auth_file(path)?;
        let file: AutomationAuthFile = serde_json::from_slice(&bytes).map_err(|_| {
            anyhow::anyhow!("failed to parse automation auth file {}", path.display())
        })?;
        let mut entries = Vec::with_capacity(file.principals.len());
        let mut seen = HashSet::new();
        let mut principals = HashSet::new();
        for entry in file.principals {
            let digest_bytes =
                hex::decode(&entry.sha256).context("automation auth sha256 must be hexadecimal")?;
            let digest: [u8; 32] = digest_bytes
                .try_into()
                .map_err(|_| anyhow::anyhow!("automation auth sha256 must be 32 bytes"))?;
            if !seen.insert(digest) || !principals.insert(entry.principal_id) {
                bail!("automation auth file contains duplicate digest or principal");
            }
            entries.push(AutomationEntry {
                digest,
                principal_id: entry.principal_id,
            });
        }
        if entries.is_empty() {
            bail!("automation auth file must contain at least one principal");
        }
        Ok(Self { entries })
    }

    pub fn from_entries(entries: impl IntoIterator<Item = (String, Uuid)>) -> anyhow::Result<Self> {
        let mut seen = HashSet::new();
        let mut principals = HashSet::new();
        let mut parsed = Vec::new();
        for (raw_token, principal_id) in entries {
            let digest = hash_token(&raw_token);
            if !seen.insert(digest) || !principals.insert(principal_id) {
                bail!("duplicate automation token or principal");
            }
            parsed.push(AutomationEntry {
                digest,
                principal_id,
            });
        }
        if parsed.is_empty() {
            bail!("at least one automation token is required");
        }
        Ok(Self { entries: parsed })
    }

    pub fn authenticate_metadata(&self, metadata: &MetadataMap) -> Result<Uuid, ApiError> {
        let raw_token = bearer_token(metadata)?;
        self.authenticate(raw_token)
    }

    pub fn authenticate(&self, raw_token: &str) -> Result<Uuid, ApiError> {
        if raw_token.is_empty() || raw_token.len() > MAX_TOKEN_BYTES {
            return Err(ApiError::Unauthenticated);
        }
        let digest = hash_token(raw_token);
        let mut matched = None;
        for entry in &self.entries {
            let mut difference = 0_u8;
            for (left, right) in digest.iter().zip(entry.digest.iter()) {
                difference |= left ^ right;
            }
            if difference == 0 {
                matched = Some(entry.principal_id);
            }
        }
        matched.ok_or(ApiError::Unauthenticated)
    }
}

pub async fn load_user(pool: &PgPool, user_id: Uuid) -> Result<AuthenticatedUser, ApiError> {
    let row = sqlx::query_as::<_, UserRow>(
        r#"
        SELECT id, display_name, is_admin, is_active
        FROM kshift.app_user
        WHERE id = $1
        "#,
    )
    .bind(user_id)
    .fetch_optional(pool)
    .await
    .map_err(|error| {
        tracing::error!(error = %error, "failed to load authenticated user");
        ApiError::Internal
    })?;

    let row = row.ok_or(ApiError::Unauthenticated)?;
    if !row.is_active {
        return Err(ApiError::Unauthenticated);
    }
    Ok(AuthenticatedUser {
        id: row.id,
        display_name: row.display_name,
        is_admin: row.is_admin,
    })
}

#[derive(sqlx::FromRow)]
struct UserRow {
    id: Uuid,
    display_name: String,
    is_admin: bool,
    is_active: bool,
}

pub fn hash_token(raw_token: &str) -> [u8; 32] {
    Sha256::digest(raw_token.as_bytes()).into()
}

fn bearer_token(metadata: &MetadataMap) -> Result<&str, ApiError> {
    let value = metadata
        .get("authorization")
        .ok_or(ApiError::Unauthenticated)?
        .to_str()
        .map_err(|_| ApiError::Unauthenticated)?;
    let (scheme, token) = value.split_once(' ').ok_or(ApiError::Unauthenticated)?;
    if !scheme.eq_ignore_ascii_case("bearer") || token.is_empty() || token.contains(' ') {
        return Err(ApiError::Unauthenticated);
    }
    Ok(token)
}

#[cfg(unix)]
pub(crate) fn read_secure_auth_file(path: &Path) -> anyhow::Result<Vec<u8>> {
    use std::{fs::File, io::Read, os::unix::fs::MetadataExt, path::Component};

    use rustix::{
        fs::{open, openat, Mode, OFlags},
        process::geteuid,
    };

    let owner = geteuid().as_raw();
    let parent = path
        .parent()
        .context("auth file needs a parent directory")?;
    let name = path.file_name().context("auth file needs a file name")?;
    let mut components = parent.components();
    if components.next() != Some(Component::RootDir) {
        bail!("auth file path must be absolute");
    }
    let directory_flags = OFlags::RDONLY | OFlags::DIRECTORY | OFlags::NOFOLLOW | OFlags::CLOEXEC;
    let mut directory = File::from(open("/", directory_flags, Mode::empty())?);
    let check_directory = |directory: &File| -> anyhow::Result<()> {
        let stat = directory.metadata()?;
        if (stat.uid() != owner && stat.uid() != 0) || stat.mode() & 0o022 != 0 {
            bail!("auth file parent directories must be owned by root or the service user and not writable by group or other users");
        }
        Ok(())
    };
    check_directory(&directory)?;
    // Resolve one directory at a time without following symlinks. Validate and read the
    // opened descriptors, so a stat/read race cannot substitute a different file.
    for component in components {
        let Component::Normal(part) = component else {
            bail!("auth file path must not traverse parent directories with '..'");
        };
        directory = File::from(
            openat(&directory, part, directory_flags, Mode::empty())
                .context("failed to open auth file parent directory")?,
        );
        check_directory(&directory)?;
    }
    let mut file = File::from(
        openat(
            &directory,
            name,
            OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::CLOEXEC | OFlags::NONBLOCK,
            Mode::empty(),
        )
        .context("failed to open auth file")?,
    );
    let stat = file.metadata().context("failed to inspect auth file")?;
    if !stat.is_file() || stat.mode() & 0o7777 != 0o600 || stat.uid() != owner {
        bail!("auth file must be a regular file owned by the service user with mode 0600");
    }
    let mut bytes = Vec::new();
    file.read_to_end(&mut bytes)
        .context("failed to read auth file")?;
    Ok(bytes)
}

#[cfg(not(unix))]
pub(crate) fn read_secure_auth_file(_path: &Path) -> anyhow::Result<Vec<u8>> {
    bail!("auth file ownership and permissions require a Unix server")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bearer_authentication_accepts_valid_token() {
        let user_id = Uuid::new_v4();
        let auth = TokenAuthenticator::from_entries([("secret-token".to_owned(), user_id)])
            .expect("auth should build");

        assert_eq!(auth.authenticate("secret-token").unwrap(), user_id);
        assert!(matches!(
            auth.authenticate("wrong-token"),
            Err(ApiError::Unauthenticated)
        ));
    }

    #[cfg(unix)]
    #[test]
    fn auth_file_requires_exact_0600_and_service_user_owner() {
        use std::{fs, os::unix::fs::PermissionsExt};

        let target = std::path::PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("../../target")
            .canonicalize()
            .unwrap();
        let directory = target.join(format!("kshift-auth-{}", Uuid::new_v4()));
        fs::create_dir(&directory).unwrap();
        fs::set_permissions(&directory, fs::Permissions::from_mode(0o700)).unwrap();
        let path = directory.join("auth.json");
        fs::write(&path, b"{}").unwrap();
        fs::set_permissions(&path, fs::Permissions::from_mode(0o644)).unwrap();
        let error = read_secure_auth_file(&path)
            .expect_err("0644 auth file must be rejected")
            .to_string();
        assert!(error.contains("mode 0600"), "{error}");
        fs::set_permissions(&path, fs::Permissions::from_mode(0o600)).unwrap();
        assert_eq!(read_secure_auth_file(&path).unwrap(), b"{}");
        fs::remove_dir_all(directory).unwrap();
    }

    #[test]
    fn bearer_metadata_rejects_non_bearer_scheme() {
        let user_id = Uuid::new_v4();
        let auth = TokenAuthenticator::from_entries([("secret-token".to_owned(), user_id)])
            .expect("auth should build");
        let mut metadata = MetadataMap::new();
        metadata.insert("authorization", "Basic abc".parse().unwrap());

        assert!(matches!(
            auth.authenticate_metadata(&metadata),
            Err(ApiError::Unauthenticated)
        ));
    }
}
