import Foundation

public enum SourceReaderKind: String, Codable, CaseIterable, Hashable, Sendable {
    case repository
    case issue
    case discussion
    case pullRequest = "pull_request"
    case commit
    case review
    case checkRun = "check_run"
    case unknown

    public var title: String {
        switch self {
        case .repository: "Repository"
        case .issue: "Issue"
        case .discussion: "Discussion"
        case .pullRequest: "Pull Request"
        case .commit: "Commit"
        case .review: "Review"
        case .checkRun: "Check Run"
        case .unknown: "Source"
        }
    }

    public var symbol: String {
        switch self {
        case .repository: "book.closed"
        case .issue: "smallcircle.filled.circle"
        case .discussion: "bubble.left.and.bubble.right"
        case .pullRequest: "arrow.triangle.pull"
        case .commit: "point.3.connected.trianglepath.dotted"
        case .review: "checkmark.bubble"
        case .checkRun: "checkmark.seal"
        case .unknown: "doc.text"
        }
    }

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: value) ?? .unknown
    }
}

public enum SourceReaderFreshness: String, Codable, Hashable, Sendable {
    case backfilling
    case fresh
    case stale
    case unauthorized
    case error
    case disabled
    case unknown

    public var title: String {
        switch self {
        case .backfilling: "正在回填"
        case .fresh: "已同步"
        case .stale: "数据已过期"
        case .unauthorized: "无权访问"
        case .error: "同步失败"
        case .disabled: "同步已停用"
        case .unknown: "状态未知"
        }
    }

    public var isFresh: Bool { self == .fresh }

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: value) ?? .unknown
    }
}

public enum SourceReaderVisibility: String, Codable, Hashable, Sendable {
    case visible
    case inaccessible
    case deleted
    case unknown

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: value) ?? .unknown
    }
}

public enum SourceReaderEffectiveAccess: String, Codable, Hashable, Sendable {
    case none
    case read
    case write
    case admin
    case unknown

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: value) ?? .unknown
    }
}

public enum SourceReaderPermissionReason: String, Codable, Hashable, Sendable {
    case allowed
    case kshiftProjectDenied = "kshift_project_denied"
    case githubRepoDenied = "github_repo_denied"
    case appPermissionDenied = "app_permission_denied"
    case authorizationMissing = "authorization_missing"
    case permissionUnverified = "permission_unverified"
    case connectionUnauthorized = "connection_unauthorized"
    case unknown

    public var title: String {
        switch self {
        case .allowed: "已授权"
        case .kshiftProjectDenied: "Kshift 项目权限不足"
        case .githubRepoDenied: "GitHub 仓库权限不足"
        case .appPermissionDenied: "GitHub App 权限不足"
        case .authorizationMissing: "需要 GitHub 授权"
        case .permissionUnverified: "权限尚未验证"
        case .connectionUnauthorized: "GitHub 连接已失效"
        case .unknown: "权限状态未知"
        }
    }

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: value) ?? .unknown
    }
}

public struct SourceReaderProjectContext: Codable, Hashable, Sendable {
    public let projectID: String
    public let projectName: String
    public let repositoryFullName: String?
    public let host: String

    public init(
        projectID: String,
        projectName: String,
        repositoryFullName: String? = nil,
        host: String = "github.com"
    ) {
        self.projectID = projectID
        self.projectName = projectName
        self.repositoryFullName = repositoryFullName
        self.host = host
    }
}

public struct SourceReaderIdentity: Codable, Identifiable, Hashable, Sendable {
    public let project: SourceReaderProjectContext
    public let bindingID: String
    public let objectID: String
    public let kind: SourceReaderKind
    public let externalObjectID: String
    public let title: String?
    public let sourceURL: String
    public let sourceVersion: String

    public var id: String {
        "\(project.projectID):\(bindingID):\(kind.rawValue):\(externalObjectID)"
    }

    public init(
        project: SourceReaderProjectContext,
        bindingID: String,
        objectID: String,
        kind: SourceReaderKind,
        externalObjectID: String,
        title: String?,
        sourceURL: String,
        sourceVersion: String
    ) {
        self.project = project
        self.bindingID = bindingID
        self.objectID = objectID
        self.kind = kind
        self.externalObjectID = externalObjectID
        self.title = title
        self.sourceURL = sourceURL
        self.sourceVersion = sourceVersion
    }
}

public struct SourceReaderWindowValue: Codable, Identifiable, Hashable, Sendable {
    public let instanceID: UUID
    public let identity: SourceReaderIdentity

    public var id: UUID { instanceID }

    public init(instanceID: UUID = UUID(), identity: SourceReaderIdentity) {
        self.instanceID = instanceID
        self.identity = identity
    }
}

public enum SourceReaderOpenMode: String, Codable, Hashable, Sendable {
    case focusExisting
    case duplicate
}

public enum SourceReaderJSONValue: Codable, Hashable, Sendable {
    case object([String: SourceReaderJSONValue])
    case array([SourceReaderJSONValue])
    case string(String)
    case number(Double)
    case bool(Bool)
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([SourceReaderJSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: SourceReaderJSONValue].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .object(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .string(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .bool(value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

public struct SourceReaderPermissionInfo: Codable, Hashable, Sendable {
    public let allowed: Bool
    public let effectiveAccess: SourceReaderEffectiveAccess
    public let reason: SourceReaderPermissionReason
    public let checkedAt: String?
    public let sourceVersion: String?
    public let githubUserID: Int64?

    enum CodingKeys: String, CodingKey {
        case allowed
        case effectiveAccess = "effective_access"
        case reason
        case checkedAt = "checked_at"
        case sourceVersion = "source_version"
        case githubUserID = "github_user_id"
    }

    public init(
        allowed: Bool,
        effectiveAccess: SourceReaderEffectiveAccess,
        reason: SourceReaderPermissionReason,
        checkedAt: String? = nil,
        sourceVersion: String? = nil,
        githubUserID: Int64? = nil
    ) {
        self.allowed = allowed
        self.effectiveAccess = effectiveAccess
        self.reason = reason
        self.checkedAt = checkedAt
        self.sourceVersion = sourceVersion
        self.githubUserID = githubUserID
    }
}

public struct SourceReaderObject: Codable, Identifiable, Hashable, Sendable {
    public let objectID: String
    public let bindingID: String
    public let kind: SourceReaderKind
    public let externalObjectID: String
    public let parentExternalObjectID: String?
    public let sourceVersion: String
    public let title: String?
    public let workflowState: String?
    public let authorLogin: String?
    public let sourceURL: String
    public let externalUpdatedAt: String?
    public let lastSyncedAt: String?
    public let freshness: SourceReaderFreshness
    public let metadata: SourceReaderJSONValue?
    public let isTruncated: Bool
    public let visibility: SourceReaderVisibility
    public let tombstonedAt: String?

    public var id: String { objectID }

    enum CodingKeys: String, CodingKey {
        case objectID = "object_id"
        case bindingID = "binding_id"
        case kind
        case externalObjectID = "external_object_id"
        case parentExternalObjectID = "parent_external_object_id"
        case sourceVersion = "source_version"
        case title
        case workflowState = "workflow_state"
        case authorLogin = "author_login"
        case sourceURL = "source_url"
        case externalUpdatedAt = "external_updated_at"
        case lastSyncedAt = "last_synced_at"
        case freshness
        case metadata
        case isTruncated = "is_truncated"
        case visibility
        case tombstonedAt = "tombstoned_at"
    }

    public init(
        objectID: String,
        bindingID: String,
        kind: SourceReaderKind,
        externalObjectID: String,
        parentExternalObjectID: String? = nil,
        sourceVersion: String,
        title: String? = nil,
        workflowState: String? = nil,
        authorLogin: String? = nil,
        sourceURL: String,
        externalUpdatedAt: String? = nil,
        lastSyncedAt: String? = nil,
        freshness: SourceReaderFreshness,
        metadata: SourceReaderJSONValue? = nil,
        isTruncated: Bool = false,
        visibility: SourceReaderVisibility,
        tombstonedAt: String? = nil
    ) {
        self.objectID = objectID
        self.bindingID = bindingID
        self.kind = kind
        self.externalObjectID = externalObjectID
        self.parentExternalObjectID = parentExternalObjectID
        self.sourceVersion = sourceVersion
        self.title = title
        self.workflowState = workflowState
        self.authorLogin = authorLogin
        self.sourceURL = sourceURL
        self.externalUpdatedAt = externalUpdatedAt
        self.lastSyncedAt = lastSyncedAt
        self.freshness = freshness
        self.metadata = metadata
        self.isTruncated = isTruncated
        self.visibility = visibility
        self.tombstonedAt = tombstonedAt
    }
}

public struct SourceReaderComment: Codable, Identifiable, Hashable, Sendable {
    public let commentID: String
    public let externalCommentID: String
    public let parentExternalCommentID: String?
    public let authorLogin: String?
    public let bodyMarkdown: String
    public let isTruncated: Bool
    public let sourceCreatedAt: String?
    public let sourceUpdatedAt: String?
    public let providerPosition: Int64
    public let sourceURL: String?

    public var id: String { commentID }

    enum CodingKeys: String, CodingKey {
        case commentID = "comment_id"
        case externalCommentID = "external_comment_id"
        case parentExternalCommentID = "parent_external_comment_id"
        case authorLogin = "author_login"
        case bodyMarkdown = "body_markdown"
        case isTruncated = "is_truncated"
        case sourceCreatedAt = "source_created_at"
        case sourceUpdatedAt = "source_updated_at"
        case providerPosition = "provider_position"
        case sourceURL = "source_url"
    }

    public init(
        commentID: String,
        externalCommentID: String,
        parentExternalCommentID: String? = nil,
        authorLogin: String? = nil,
        bodyMarkdown: String,
        isTruncated: Bool = false,
        sourceCreatedAt: String? = nil,
        sourceUpdatedAt: String? = nil,
        providerPosition: Int64,
        sourceURL: String? = nil
    ) {
        self.commentID = commentID
        self.externalCommentID = externalCommentID
        self.parentExternalCommentID = parentExternalCommentID
        self.authorLogin = authorLogin
        self.bodyMarkdown = bodyMarkdown
        self.isTruncated = isTruncated
        self.sourceCreatedAt = sourceCreatedAt
        self.sourceUpdatedAt = sourceUpdatedAt
        self.providerPosition = providerPosition
        self.sourceURL = sourceURL
    }
}

public struct SourceReaderPage: Codable, Hashable, Sendable {
    public let object: SourceReaderObject
    public let bodyMarkdown: String
    public let bodyIsTruncated: Bool
    public let comments: [SourceReaderComment]
    public let commentsAreTruncated: Bool?
    public let nextCommentPageToken: String?
    public let permission: SourceReaderPermissionInfo

    enum CodingKeys: String, CodingKey {
        case object
        case bodyMarkdown = "body_markdown"
        case bodyIsTruncated = "body_is_truncated"
        case comments
        case commentsAreTruncated = "comments_are_truncated"
        case nextCommentPageToken = "next_comment_page_token"
        case permission
    }

    public init(
        object: SourceReaderObject,
        bodyMarkdown: String,
        bodyIsTruncated: Bool,
        comments: [SourceReaderComment],
        commentsAreTruncated: Bool? = nil,
        nextCommentPageToken: String? = nil,
        permission: SourceReaderPermissionInfo
    ) {
        self.object = object
        self.bodyMarkdown = bodyMarkdown
        self.bodyIsTruncated = bodyIsTruncated
        self.comments = comments
        self.commentsAreTruncated = commentsAreTruncated
        self.nextCommentPageToken = nextCommentPageToken
        self.permission = permission
    }

    public var availability: SourceReaderAvailability {
        if !permission.allowed || permission.reason == .permissionUnverified {
            return .unauthorized
        }
        if object.visibility == .deleted {
            return .deleted
        }
        if object.visibility == .inaccessible || object.freshness == .unauthorized {
            return .unauthorized
        }
        switch object.freshness {
        case .fresh:
            return .available
        case .backfilling:
            return .backfilling
        case .stale:
            return .stale
        case .error, .disabled, .unknown:
            return .error
        case .unauthorized:
            return .unauthorized
        }
    }
}

public enum SourceReaderAvailability: String, Hashable, Sendable {
    case available
    case backfilling
    case stale
    case unauthorized
    case deleted
    case error
}

public enum SourceReaderError: LocalizedError, Sendable, Equatable {
    case unauthorized(String)
    case permissionDenied(String)
    case notFound(String)
    case unavailable(String)
    case invalidResponse(String)
    case transport(String)

    public var errorDescription: String? {
        switch self {
        case let .unauthorized(message): message
        case let .permissionDenied(message): message
        case let .notFound(message): message
        case let .unavailable(message): message
        case let .invalidResponse(message): message
        case let .transport(message): message
        }
    }

    public var isRetryable: Bool {
        switch self {
        case .unavailable, .transport: true
        case .unauthorized, .permissionDenied, .notFound, .invalidResponse: false
        }
    }
}

public protocol KshiftSourceReaderBoundary: Sendable {
    func loadSourceDocument(
        identity: SourceReaderIdentity,
        commentPageToken: String?,
        commentPageSize: UInt32
    ) async throws -> SourceReaderPage
}

public extension KshiftSourceReaderBoundary {
    func loadSourceDocument(
        identity: SourceReaderIdentity,
        commentPageToken: String? = nil
    ) async throws -> SourceReaderPage {
        try await loadSourceDocument(
            identity: identity,
            commentPageToken: commentPageToken,
            commentPageSize: 50
        )
    }
}
