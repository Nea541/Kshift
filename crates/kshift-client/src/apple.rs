use std::fmt;

use contract::sync::v1 as sync_v1;
use serde::{Deserialize, Serialize};
use uuid::Uuid;
use zeroize::Zeroize;

use crate::ClientError;

const MAX_APPLE_IDENTITY_TOKEN_BYTES: usize = 16_384;
const MAX_APPLE_AUTHORIZATION_CODE_BYTES: usize = 4_096;
const MAX_APPLE_NONCE_BYTES: usize = 1_024;
const MAX_DEVICE_NAME_CHARS: usize = 120;
const MAX_SESSION_TOKEN_BYTES: usize = 16_384;
const MAX_SESSION_IDENTIFIER_BYTES: usize = 128;

/// Device platform sent with Sign in with Apple.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DevicePlatform {
    /// Native macOS client.
    Macos,
    /// Native iOS client.
    Ios,
    /// Windows client; web Apple login is not implied by this protocol value.
    Windows,
}

impl DevicePlatform {
    fn to_proto(self) -> sync_v1::DevicePlatform {
        match self {
            Self::Macos => sync_v1::DevicePlatform::Macos,
            Self::Ios => sync_v1::DevicePlatform::Ios,
            Self::Windows => sync_v1::DevicePlatform::Windows,
        }
    }
}

/// Sign in with Apple assertion supplied by a native host.
///
/// The identity token, authorization code and nonce are secrets. This type
/// redacts them from `Debug` output and zeroizes them when dropped.
#[derive(Clone, Eq, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct AppleSignInRequest {
    /// Apple-issued identity JWT. Never log.
    pub identity_token: String,
    /// Apple authorization code. Never log.
    pub authorization_code: String,
    /// Client-generated raw nonce. Never log.
    pub nonce: String,
    /// User-visible device name.
    pub device_name: String,
    /// Calling platform.
    pub platform: DevicePlatform,
    /// Explicitly link to the currently authenticated Kshift account.
    pub link_to_authenticated_user: bool,
}

impl fmt::Debug for AppleSignInRequest {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter
            .debug_struct("AppleSignInRequest")
            .field("identity_token", &"<redacted>")
            .field("authorization_code", &"<redacted>")
            .field("nonce", &"<redacted>")
            .field("device_name", &self.device_name)
            .field("platform", &self.platform)
            .field(
                "link_to_authenticated_user",
                &self.link_to_authenticated_user,
            )
            .finish()
    }
}

impl Drop for AppleSignInRequest {
    fn drop(&mut self) {
        self.identity_token.zeroize();
        self.authorization_code.zeroize();
        self.nonce.zeroize();
    }
}

impl AppleSignInRequest {
    /// Validate bounded, control-free inputs without echoing secret values.
    pub fn validate(&self) -> Result<(), ClientError> {
        validate_apple_secret(
            "identity_token",
            &self.identity_token,
            MAX_APPLE_IDENTITY_TOKEN_BYTES,
        )?;
        validate_apple_secret(
            "authorization_code",
            &self.authorization_code,
            MAX_APPLE_AUTHORIZATION_CODE_BYTES,
        )?;
        validate_apple_secret("nonce", &self.nonce, MAX_APPLE_NONCE_BYTES)?;
        let device_name = self.device_name.trim();
        if device_name.is_empty()
            || device_name.chars().count() > MAX_DEVICE_NAME_CHARS
            || device_name.chars().any(char::is_control)
        {
            return Err(ClientError::InvalidArgument(
                "device_name must be 1-120 visible characters".to_owned(),
            ));
        }
        Ok(())
    }

    pub(crate) fn to_proto(&self) -> Result<sync_v1::SignInWithAppleRequest, ClientError> {
        self.validate()?;
        Ok(sync_v1::SignInWithAppleRequest {
            identity_token: self.identity_token.clone(),
            authorization_code: self.authorization_code.clone(),
            nonce: self.nonce.clone(),
            device_name: self.device_name.trim().to_owned(),
            platform: self.platform.to_proto() as i32,
            link_to_authenticated_user: self.link_to_authenticated_user,
        })
    }
}

/// Server-issued access and rotating refresh session credentials.
///
/// Tokens are returned to the owning host only. Their `Debug` representation
/// is redacted and values are zeroized when the response is dropped.
#[derive(Clone, Eq, PartialEq, Serialize, Deserialize)]
pub struct SessionCredentials {
    /// Opaque short-lived access token.
    pub access_token: String,
    /// Opaque single-use rotating refresh token.
    pub refresh_token: String,
    /// Access-token expiry as Unix milliseconds.
    pub access_expires_at_unix_ms: i64,
    /// Refresh-token expiry as Unix milliseconds.
    pub refresh_expires_at_unix_ms: i64,
    /// Server session identifier.
    pub session_id: String,
    /// Server device identifier.
    pub device_id: String,
}

impl fmt::Debug for SessionCredentials {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter
            .debug_struct("SessionCredentials")
            .field("access_token", &"<redacted>")
            .field("refresh_token", &"<redacted>")
            .field("access_expires_at_unix_ms", &self.access_expires_at_unix_ms)
            .field(
                "refresh_expires_at_unix_ms",
                &self.refresh_expires_at_unix_ms,
            )
            .field("session_id", &self.session_id)
            .field("device_id", &self.device_id)
            .finish()
    }
}

impl Drop for SessionCredentials {
    fn drop(&mut self) {
        self.access_token.zeroize();
        self.refresh_token.zeroize();
    }
}

impl SessionCredentials {
    fn validate(&self) -> Result<(), ClientError> {
        validate_apple_secret(
            "session.access_token",
            &self.access_token,
            MAX_SESSION_TOKEN_BYTES,
        )?;
        validate_apple_secret(
            "session.refresh_token",
            &self.refresh_token,
            MAX_SESSION_TOKEN_BYTES,
        )?;
        if self.access_expires_at_unix_ms <= 0
            || self.refresh_expires_at_unix_ms <= 0
            || self.access_expires_at_unix_ms > self.refresh_expires_at_unix_ms
        {
            return Err(ClientError::Protocol(
                "apple sign-in session expiry is invalid".to_owned(),
            ));
        }
        validate_opaque_identifier("session.session_id", &self.session_id)?;
        validate_opaque_identifier("session.device_id", &self.device_id)?;
        Ok(())
    }

    fn from_proto(value: sync_v1::SessionCredentials) -> Result<Self, ClientError> {
        let session = Self {
            access_token: value.access_token,
            refresh_token: value.refresh_token,
            access_expires_at_unix_ms: value.access_expires_at_unix_ms,
            refresh_expires_at_unix_ms: value.refresh_expires_at_unix_ms,
            session_id: value.session_id,
            device_id: value.device_id,
        };
        session.validate()?;
        Ok(session)
    }
}

/// Identity resolved by the server from the verified Apple subject.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct AppleIdentity {
    /// Kshift account identity.
    pub user_id: Uuid,
    /// Server-authoritative display name.
    pub display_name: String,
}

/// Successful Sign in with Apple response returned to the owning host.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct AppleSignInResult {
    /// Newly issued session credentials.
    pub session: SessionCredentials,
    /// Kshift account resolved from the Apple subject.
    pub identity: AppleIdentity,
    /// Whether this sign-in created a new Kshift account.
    pub account_created: bool,
    /// Whether this sign-in explicitly linked Apple to an existing account.
    pub apple_identity_linked: bool,
}

impl AppleSignInResult {
    pub(crate) fn from_proto(value: sync_v1::SignInWithAppleResponse) -> Result<Self, ClientError> {
        let session = value
            .session
            .ok_or_else(|| ClientError::Protocol("apple sign-in session is required".to_owned()))
            .and_then(SessionCredentials::from_proto)?;
        let identity = value.identity.ok_or_else(|| {
            ClientError::Protocol("apple sign-in identity is required".to_owned())
        })?;
        let user_id = Uuid::parse_str(&identity.user_id)
            .map_err(|_| ClientError::Protocol("apple identity user_id is invalid".to_owned()))?;
        if user_id.is_nil() {
            return Err(ClientError::Protocol(
                "apple identity user_id must not be nil".to_owned(),
            ));
        }
        Ok(Self {
            session,
            identity: AppleIdentity {
                user_id,
                display_name: identity.display_name,
            },
            account_created: value.account_created,
            apple_identity_linked: value.apple_identity_linked,
        })
    }
}

fn validate_apple_secret(
    field: &'static str,
    value: &str,
    max_bytes: usize,
) -> Result<(), ClientError> {
    if value.is_empty()
        || value.len() > max_bytes
        || value
            .chars()
            .any(|character| character.is_control() || character.is_whitespace())
    {
        return Err(ClientError::InvalidArgument(format!(
            "{field} is invalid or exceeds the bounded size"
        )));
    }
    Ok(())
}

fn validate_opaque_identifier(field: &'static str, value: &str) -> Result<(), ClientError> {
    if value.is_empty()
        || value.len() > MAX_SESSION_IDENTIFIER_BYTES
        || value
            .chars()
            .any(|character| character.is_control() || character.is_whitespace())
    {
        return Err(ClientError::Protocol(format!("{field} is invalid")));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn request() -> AppleSignInRequest {
        AppleSignInRequest {
            identity_token: "fixture.identity.token".to_owned(),
            authorization_code: "fixture-authorization-code".to_owned(),
            nonce: "fixture-nonce".to_owned(),
            device_name: "  Nea's Mac  ".to_owned(),
            platform: DevicePlatform::Macos,
            link_to_authenticated_user: false,
        }
    }

    #[test]
    fn debug_redacts_secret_assertions_and_session_tokens() {
        let debug = format!("{:?}", request());
        assert!(!debug.contains("fixture.identity.token"));
        assert!(!debug.contains("fixture-authorization-code"));
        assert!(!debug.contains("fixture-nonce"));

        let session_debug = format!(
            "{:?}",
            SessionCredentials {
                access_token: "fixture-access".to_owned(),
                refresh_token: "fixture-refresh".to_owned(),
                access_expires_at_unix_ms: 1_000,
                refresh_expires_at_unix_ms: 2_000,
                session_id: "session".to_owned(),
                device_id: "device".to_owned(),
            }
        );
        assert!(!session_debug.contains("fixture-access"));
        assert!(!session_debug.contains("fixture-refresh"));
    }

    #[test]
    fn request_validation_and_proto_mapping_are_strict() {
        let mut value = request();
        value.validate().expect("valid fixture");
        let proto = value.to_proto().expect("proto mapping");
        assert_eq!(proto.device_name, "Nea's Mac");
        assert_eq!(proto.platform, sync_v1::DevicePlatform::Macos as i32);

        value.nonce = "contains space".to_owned();
        assert!(matches!(
            value.validate(),
            Err(ClientError::InvalidArgument(message)) if message.contains("nonce")
        ));
    }

    #[test]
    fn session_response_validation_rejects_missing_or_inverted_expiry() {
        let mut response = sync_v1::SignInWithAppleResponse {
            session: Some(sync_v1::SessionCredentials {
                access_token: "fixture-access".to_owned(),
                refresh_token: "fixture-refresh".to_owned(),
                access_expires_at_unix_ms: 1_000,
                refresh_expires_at_unix_ms: 2_000,
                session_id: "session".to_owned(),
                device_id: "device".to_owned(),
            }),
            identity: Some(sync_v1::Identity {
                user_id: Uuid::new_v4().to_string(),
                display_name: "Smoke User".to_owned(),
            }),
            account_created: true,
            apple_identity_linked: false,
        };
        let parsed = AppleSignInResult::from_proto(response.clone()).expect("valid response");
        assert!(parsed.account_created);

        response.session.as_mut().unwrap().access_expires_at_unix_ms = 3_000;
        assert!(matches!(
            AppleSignInResult::from_proto(response),
            Err(ClientError::Protocol(message)) if message.contains("expiry")
        ));
    }
}
