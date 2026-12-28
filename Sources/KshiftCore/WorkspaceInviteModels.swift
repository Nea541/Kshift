import Foundation

public enum WorkspaceInviteStatus: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case pending
    case accepted
    case revoked
    case expired

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .pending: "待接受"
        case .accepted: "已接受"
        case .revoked: "已撤销"
        case .expired: "已过期"
        }
    }
}

public enum WorkspaceInviteErrorCode: String, Codable, CaseIterable, Hashable, Sendable {
    case notFound = "not_found"
    case expired
    case revoked
    case alreadyAccepted = "already_accepted"
    case roleForbidden = "role_forbidden"
    case workspaceNotFound = "workspace_not_found"
}

public struct WorkspaceInviteLink: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let workspaceID: String
    public let role: WorkspaceRole
    public let status: WorkspaceInviteStatus
    public let createdBy: String
    public let createdAt: String
    public let expiresAt: String
    public let revokedAt: String?
    public let acceptedAt: String?
    public let acceptedBy: String?

    public init(
        id: String,
        workspaceID: String,
        role: WorkspaceRole,
        status: WorkspaceInviteStatus,
        createdBy: String,
        createdAt: String,
        expiresAt: String,
        revokedAt: String? = nil,
        acceptedAt: String? = nil,
        acceptedBy: String? = nil
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.role = role
        self.status = status
        self.createdBy = createdBy
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.revokedAt = revokedAt
        self.acceptedAt = acceptedAt
        self.acceptedBy = acceptedBy
    }

    enum CodingKeys: String, CodingKey {
        case id
        case workspaceID = "workspace_id"
        case role
        case status
        case createdBy = "created_by"
        case createdAt = "created_at"
        case expiresAt = "expires_at"
        case revokedAt = "revoked_at"
        case acceptedAt = "accepted_at"
        case acceptedBy = "accepted_by"
    }
}

public struct WorkspaceInviteCreateRequest: Equatable, Sendable {
    public let workspaceID: String
    public let expectedWorkspaceVersion: UInt64
    public let role: WorkspaceRole

    public init(
        workspaceID: String,
        expectedWorkspaceVersion: UInt64,
        role: WorkspaceRole
    ) {
        self.workspaceID = workspaceID
        self.expectedWorkspaceVersion = expectedWorkspaceVersion
        self.role = role
    }
}

public struct WorkspaceInviteRevokeRequest: Equatable, Sendable {
    public let workspaceID: String
    public let inviteLinkID: String
    public let expectedWorkspaceVersion: UInt64

    public init(
        workspaceID: String,
        inviteLinkID: String,
        expectedWorkspaceVersion: UInt64
    ) {
        self.workspaceID = workspaceID
        self.inviteLinkID = inviteLinkID
        self.expectedWorkspaceVersion = expectedWorkspaceVersion
    }
}

public struct WorkspaceInviteAcceptRequest: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let inviteToken: String

    public init(inviteToken: String) {
        self.inviteToken = inviteToken
    }

    public var description: String {
        "WorkspaceInviteAcceptRequest(token: <redacted>)"
    }

    public var debugDescription: String { description }
}

public struct WorkspaceInviteCreateResult: Codable, Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let invite: WorkspaceInviteLink
    public let inviteURL: String
    public let workspaceVersion: UInt64

    public init(
        invite: WorkspaceInviteLink,
        inviteURL: String,
        workspaceVersion: UInt64
    ) {
        self.invite = invite
        self.inviteURL = inviteURL
        self.workspaceVersion = workspaceVersion
    }

    public var description: String {
        "WorkspaceInviteCreateResult(invite: \(invite.id), inviteURL: <redacted>, workspaceVersion: \(workspaceVersion))"
    }

    public var debugDescription: String { description }

    enum CodingKeys: String, CodingKey {
        case invite
        case inviteURL = "invite_url"
        case workspaceVersion = "workspace_version"
    }
}

public struct WorkspaceInviteRevokeResult: Codable, Hashable, Sendable {
    public let invite: WorkspaceInviteLink
    public let workspaceVersion: UInt64

    public init(invite: WorkspaceInviteLink, workspaceVersion: UInt64) {
        self.invite = invite
        self.workspaceVersion = workspaceVersion
    }

    enum CodingKeys: String, CodingKey {
        case invite
        case workspaceVersion = "workspace_version"
    }
}

public struct WorkspaceInviteAcceptResult: Codable, Hashable, Sendable {
    public let workspaceID: String
    public let workspace: Workspace
    public let member: WorkspaceMember
    public let inviteLinkID: String
    public let workspaceVersion: UInt64

    public init(
        workspaceID: String,
        workspace: Workspace,
        member: WorkspaceMember,
        inviteLinkID: String,
        workspaceVersion: UInt64
    ) {
        self.workspaceID = workspaceID
        self.workspace = workspace
        self.member = member
        self.inviteLinkID = inviteLinkID
        self.workspaceVersion = workspaceVersion
    }

    enum CodingKeys: String, CodingKey {
        case workspaceID = "workspace_id"
        case workspace
        case member
        case inviteLinkID = "invite_link_id"
        case workspaceVersion = "workspace_version"
    }
}
