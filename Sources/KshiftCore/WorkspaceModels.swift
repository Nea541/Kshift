import Foundation

public enum WorkspaceKind: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case personal
    case team

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .personal: "个人"
        case .team: "团队"
        }
    }

    public var symbol: String {
        switch self {
        case .personal: "person.crop.circle"
        case .team: "person.2.circle"
        }
    }
}

public enum WorkspaceRole: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case owner
    case admin
    case member
    case guest

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .owner: "所有者"
        case .admin: "管理员"
        case .member: "成员"
        case .guest: "访客"
        }
    }

    public var symbol: String {
        switch self {
        case .owner: "key.fill"
        case .admin: "key"
        case .member: "person.fill"
        case .guest: "eye.fill"
        }
    }
}

public struct Workspace: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var kind: WorkspaceKind
    public var colorHex: String
    public var version: UInt64
    public var role: WorkspaceRole?
    public var createdAt: String
    public var updatedAt: String
    /// True only when the connected server predates the Workspace RPCs and
    /// the client had to project the legacy project APIs into one local shell.
    public var isLegacyCompatibility: Bool

    public init(
        id: String,
        name: String,
        kind: WorkspaceKind,
        colorHex: String,
        version: UInt64,
        role: WorkspaceRole? = nil,
        createdAt: String = "",
        updatedAt: String = "",
        isLegacyCompatibility: Bool = false
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.colorHex = colorHex
        self.version = version
        self.role = role
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isLegacyCompatibility = isLegacyCompatibility
    }

    public static func legacyPersonal(actorID: String) -> Workspace {
        Workspace(
            id: "legacy-personal-\(actorID)",
            name: "个人空间",
            kind: .personal,
            colorHex: "#0A84FF",
            version: 0,
            role: nil,
            isLegacyCompatibility: true
        )
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case kind
        case colorHex = "color_hex"
        case version
        case role
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        kind = try container.decode(WorkspaceKind.self, forKey: .kind)
        colorHex = (try container.decodeIfPresent(String.self, forKey: .colorHex) ?? "#8E8E93").uppercased()
        version = try container.decodeIfPresent(UInt64.self, forKey: .version) ?? 0
        role = try container.decodeIfPresent(WorkspaceRole.self, forKey: .role)
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        updatedAt = try container.decodeIfPresent(String.self, forKey: .updatedAt) ?? ""
        isLegacyCompatibility = false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(kind, forKey: .kind)
        try container.encode(colorHex, forKey: .colorHex)
        try container.encode(version, forKey: .version)
        try container.encodeIfPresent(role, forKey: .role)
        if !createdAt.isEmpty {
            try container.encode(createdAt, forKey: .createdAt)
        }
        if !updatedAt.isEmpty {
            try container.encode(updatedAt, forKey: .updatedAt)
        }
    }
}

/// Compatibility name used by callers that distinguish list rows from the
/// nested snapshot Workspace value.
public typealias WorkspaceSummary = Workspace

public struct WorkspaceMember: Codable, Identifiable, Hashable, Sendable {
    public let userID: String
    public let role: WorkspaceRole

    public var id: String { userID }

    public init(userID: String, role: WorkspaceRole) {
        self.userID = userID
        self.role = role
    }

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case role
    }
}

public struct WorkspaceUserSummary: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let displayName: String

    public init(id: String, displayName: String) {
        self.id = id
        self.displayName = displayName
    }

    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
    }
}

public typealias WorkspaceMemberCandidate = WorkspaceUserSummary

public struct WorkspaceMemberSummary: Identifiable, Hashable, Sendable {
    public let userID: String
    public let displayName: String
    public let role: WorkspaceRole

    public var id: String { userID }

    public init(userID: String, displayName: String, role: WorkspaceRole) {
        self.userID = userID
        self.displayName = displayName
        self.role = role
    }
}

public struct WorkspaceSnapshot: Codable, Hashable, Sendable {
    public let schemaVersion: String
    public let workspace: Workspace
    public let actorRole: WorkspaceRole
    public let users: [WorkspaceUserSummary]
    public let members: [WorkspaceMember]
    public let generatedAt: String

    public init(
        schemaVersion: String,
        workspace: Workspace,
        actorRole: WorkspaceRole,
        users: [WorkspaceUserSummary],
        members: [WorkspaceMember],
        generatedAt: String
    ) {
        self.schemaVersion = schemaVersion
        self.workspace = workspace
        self.actorRole = actorRole
        self.users = users
        self.members = members
        self.generatedAt = generatedAt
    }

    public var memberSummaries: [WorkspaceMemberSummary] {
        let names = Dictionary(uniqueKeysWithValues: users.map { ($0.id, $0.displayName) })
        return members
            .map { member in
                WorkspaceMemberSummary(
                    userID: member.userID,
                    displayName: names[member.userID] ?? "用户 \(member.userID)",
                    role: member.role
                )
            }
            .sorted {
                let order = $0.displayName.localizedCaseInsensitiveCompare($1.displayName)
                if order != .orderedSame { return order == .orderedAscending }
                return $0.userID < $1.userID
            }
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case workspace
        case actorRole = "actor_role"
        case users
        case members
        case generatedAt = "generated_at"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let value = try? container.decode(String.self, forKey: .schemaVersion) {
            schemaVersion = value
        } else {
            let numeric = try container.decode(UInt64.self, forKey: .schemaVersion)
            schemaVersion = String(numeric)
        }
        workspace = try container.decode(Workspace.self, forKey: .workspace)
        actorRole = try container.decode(WorkspaceRole.self, forKey: .actorRole)
        users = try container.decodeIfPresent([WorkspaceUserSummary].self, forKey: .users) ?? []
        members = try container.decodeIfPresent([WorkspaceMember].self, forKey: .members) ?? []
        generatedAt = try container.decodeIfPresent(String.self, forKey: .generatedAt) ?? ""
    }
}

public enum WorkspaceCommand: Equatable, Sendable {
    case createWorkspace(name: String, colorHex: String)
    case updateWorkspace(name: String?, colorHex: String?)
    case upsertWorkspaceMember(userID: String, role: WorkspaceRole)
    case removeWorkspaceMember(userID: String)
}

public struct WorkspaceCommandRequest: Equatable, Sendable {
    public let workspaceID: String
    public let expectedWorkspaceVersion: UInt64?
    public let command: WorkspaceCommand

    public init(
        workspaceID: String,
        expectedWorkspaceVersion: UInt64? = nil,
        command: WorkspaceCommand
    ) {
        self.workspaceID = workspaceID
        self.expectedWorkspaceVersion = expectedWorkspaceVersion
        self.command = command
    }
}

public struct WorkspaceCommandResult: Codable, Hashable, Sendable {
    public let commandID: String
    public let workspaceVersion: UInt64
    public let workspace: Workspace
    public let member: WorkspaceMember?
    public let removedUserID: String?

    public init(
        commandID: String,
        workspaceVersion: UInt64,
        workspace: Workspace,
        member: WorkspaceMember? = nil,
        removedUserID: String? = nil
    ) {
        self.commandID = commandID
        self.workspaceVersion = workspaceVersion
        self.workspace = workspace
        self.member = member
        self.removedUserID = removedUserID
    }

    enum CodingKeys: String, CodingKey {
        case commandID = "command_id"
        case workspaceVersion = "workspace_version"
        case workspace
        case member
        case removedUserID = "removed_user_id"
    }
}

public enum WorkspaceInputValidation {
    /// Returns the contract-normalized Workspace name, or nil when the
    /// trimmed Unicode character count is outside 1...120.
    public static func normalizedName(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...120).contains(trimmed.count) else { return nil }
        return trimmed
    }

    /// Returns canonical uppercase #RRGGBB, or nil when the input is invalid.
    public static func normalizedColorHex(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 7, trimmed.first == "#" else { return nil }
        let digits = trimmed.dropFirst()
        let allowed = CharacterSet(charactersIn: "0123456789abcdefABCDEF")
        guard digits.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return "#" + digits.uppercased()
    }
}
