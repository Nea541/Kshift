import Foundation

public enum DevicePlatform: String, Codable, CaseIterable, Hashable, Sendable {
    case macos
    case ios
    case windows
}

public struct AppleSignInRequest: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let identityToken: String
    public let authorizationCode: String
    public let nonce: String
    public let deviceName: String
    public let platform: DevicePlatform
    public let linkToAuthenticatedUser: Bool

    public init(
        identityToken: String,
        authorizationCode: String,
        nonce: String,
        deviceName: String,
        platform: DevicePlatform,
        linkToAuthenticatedUser: Bool = false
    ) {
        self.identityToken = identityToken
        self.authorizationCode = authorizationCode
        self.nonce = nonce
        self.deviceName = deviceName
        self.platform = platform
        self.linkToAuthenticatedUser = linkToAuthenticatedUser
    }

    public var description: String {
        "AppleSignInRequest(identityToken: <redacted>, authorizationCode: <redacted>, nonce: <redacted>, deviceName: \(deviceName), platform: \(platform.rawValue), linkToAuthenticatedUser: \(linkToAuthenticatedUser))"
    }

    public var debugDescription: String { description }
}

public struct SessionCredentials: Codable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let accessToken: String
    public let refreshToken: String
    public let accessExpiresAtUnixMs: Int64
    public let refreshExpiresAtUnixMs: Int64
    public let sessionID: String
    public let deviceID: String

    public init(
        accessToken: String,
        refreshToken: String,
        accessExpiresAtUnixMs: Int64,
        refreshExpiresAtUnixMs: Int64,
        sessionID: String,
        deviceID: String
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.accessExpiresAtUnixMs = accessExpiresAtUnixMs
        self.refreshExpiresAtUnixMs = refreshExpiresAtUnixMs
        self.sessionID = sessionID
        self.deviceID = deviceID
    }

    public var description: String {
        "SessionCredentials(accessToken: <redacted>, refreshToken: <redacted>, accessExpiresAtUnixMs: \(accessExpiresAtUnixMs), refreshExpiresAtUnixMs: \(refreshExpiresAtUnixMs), sessionID: \(sessionID), deviceID: \(deviceID))"
    }

    public var debugDescription: String { description }

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case accessExpiresAtUnixMs = "access_expires_at_unix_ms"
        case refreshExpiresAtUnixMs = "refresh_expires_at_unix_ms"
        case sessionID = "session_id"
        case deviceID = "device_id"
    }
}

public struct AppleIdentity: Codable, Equatable, Hashable, Sendable {
    public let userID: String
    public let displayName: String

    public init(userID: String, displayName: String) {
        self.userID = userID
        self.displayName = displayName
    }

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case displayName = "display_name"
    }
}

public struct AppleSignInResponse: Codable, Equatable, Sendable {
    public let session: SessionCredentials
    public let identity: AppleIdentity
    public let accountCreated: Bool
    public let appleIdentityLinked: Bool

    public init(
        session: SessionCredentials,
        identity: AppleIdentity,
        accountCreated: Bool,
        appleIdentityLinked: Bool
    ) {
        self.session = session
        self.identity = identity
        self.accountCreated = accountCreated
        self.appleIdentityLinked = appleIdentityLinked
    }

    enum CodingKeys: String, CodingKey {
        case session
        case identity
        case accountCreated = "account_created"
        case appleIdentityLinked = "apple_identity_linked"
    }
}
