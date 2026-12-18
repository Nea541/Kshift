import Foundation

public enum GitHubConnectionHealth: String, Codable, Equatable, Sendable {
    case configuring
    case active
    case unauthorized
    case disabled
    case error
    case unknown
}

public struct GitHubConnectionSummary: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let host: String
    public let state: GitHubConnectionHealth
    public let appID: Int64
    public let installationID: Int64
    public let providerVersion: String
    public let clientID: String

    public init(
        id: String,
        host: String,
        state: GitHubConnectionHealth,
        appID: Int64,
        installationID: Int64,
        providerVersion: String,
        clientID: String
    ) {
        self.id = id
        self.host = host
        self.state = state
        self.appID = appID
        self.installationID = installationID
        self.providerVersion = providerVersion
        self.clientID = clientID
    }

    enum CodingKeys: String, CodingKey {
        case id = "connection_id"
        case host
        case state
        case appID = "app_id"
        case installationID = "installation_id"
        case providerVersion = "provider_version"
        case clientID = "client_id"
    }
}

public enum GitHubAuthorizationState: String, Codable, Equatable, Sendable {
    case active
    case reauthRequired = "reauth_required"
    case revoked
    case missing
    case unknown
}

public struct GitHubAuthorizationStatus: Codable, Equatable, Sendable {
    public let connectionID: String
    public let state: GitHubAuthorizationState
    public let githubUserID: Int64?
    public let login: String?
    public let checkedAt: Date?
    public let actionURL: URL?
    public let message: String

    public init(
        connectionID: String,
        state: GitHubAuthorizationState,
        githubUserID: Int64? = nil,
        login: String? = nil,
        checkedAt: Date? = nil,
        actionURL: URL? = nil,
        message: String = ""
    ) {
        self.connectionID = connectionID
        self.state = state
        self.githubUserID = githubUserID
        self.login = login
        self.checkedAt = checkedAt
        self.actionURL = actionURL
        self.message = message
    }

    enum CodingKeys: String, CodingKey {
        case connectionID = "connection_id"
        case state
        case githubUserID = "github_user_id"
        case login
        case checkedAt = "checked_at"
        case actionURL = "action_url"
        case message
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        connectionID = try container.decode(String.self, forKey: .connectionID)
        state = GitHubAuthorizationState(
            rawValue: try container.decode(String.self, forKey: .state)
        ) ?? .unknown
        githubUserID = try container.decodeIfPresent(Int64.self, forKey: .githubUserID)
        login = try container.decodeIfPresent(String.self, forKey: .login)
        checkedAt = try GitHubDateCoding.decodeIfPresent(container, forKey: .checkedAt)
        if let rawURL = try container.decodeIfPresent(String.self, forKey: .actionURL) {
            actionURL = URL(string: rawURL)
        } else {
            actionURL = nil
        }
        message = try container.decodeIfPresent(String.self, forKey: .message) ?? ""
    }
}

public struct GitHubRepositorySummary: Codable, Identifiable, Equatable, Hashable, Sendable {
    public let repositoryID: Int64
    public let fullName: String
    public let visibility: String
    public let defaultBranch: String
    public let archived: Bool
    public let sourceURL: URL
    public let externalUpdatedAt: Date?
    public let lastSyncedAt: Date?

    public var id: Int64 { repositoryID }

    public init(
        repositoryID: Int64,
        fullName: String,
        visibility: String,
        defaultBranch: String,
        archived: Bool,
        sourceURL: URL,
        externalUpdatedAt: Date? = nil,
        lastSyncedAt: Date? = nil
    ) {
        self.repositoryID = repositoryID
        self.fullName = fullName
        self.visibility = visibility
        self.defaultBranch = defaultBranch
        self.archived = archived
        self.sourceURL = sourceURL
        self.externalUpdatedAt = externalUpdatedAt
        self.lastSyncedAt = lastSyncedAt
    }

    enum CodingKeys: String, CodingKey {
        case repositoryID = "repository_id"
        case fullName = "full_name"
        case visibility
        case defaultBranch = "default_branch"
        case archived
        case sourceURL = "source_url"
        case externalUpdatedAt = "external_updated_at"
        case lastSyncedAt = "last_synced_at"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        repositoryID = try container.decode(Int64.self, forKey: .repositoryID)
        fullName = try container.decode(String.self, forKey: .fullName)
        visibility = try container.decodeIfPresent(String.self, forKey: .visibility) ?? "unknown"
        defaultBranch = try container.decodeIfPresent(String.self, forKey: .defaultBranch) ?? "main"
        archived = try container.decodeIfPresent(Bool.self, forKey: .archived) ?? false
        let rawURL = try container.decode(String.self, forKey: .sourceURL)
        sourceURL = URL(string: rawURL) ?? URL(string: "https://github.com")!
        externalUpdatedAt = try GitHubDateCoding.decodeIfPresent(
            container,
            forKey: .externalUpdatedAt
        )
        lastSyncedAt = try GitHubDateCoding.decodeIfPresent(container, forKey: .lastSyncedAt)
    }
}

public struct GitHubRepositoryPage: Equatable, Sendable {
    public let repositories: [GitHubRepositorySummary]
    public let nextPageToken: String?

    public init(repositories: [GitHubRepositorySummary], nextPageToken: String? = nil) {
        self.repositories = repositories
        self.nextPageToken = nextPageToken
    }
}

public enum GitHubSyncFreshness: String, Codable, Equatable, Sendable {
    case backfilling
    case fresh
    case stale
    case unauthorized
    case error
    case disabled
    case unknown
}

public struct GitHubBindingSummary: Codable, Equatable, Hashable, Sendable {
    public let bindingID: String
    public let projectID: String
    public let connectionID: String
    public let repository: GitHubRepositorySummary?
    public let freshness: GitHubSyncFreshness
    public let projectionRevision: UInt64
    public let version: UInt64
    public let lastSuccessAt: Date?
    public let lastAttemptAt: Date?
    public let errorClass: String?
    public let errorSummary: String?
    public let permissionAllowed: Bool
    public let permissionReason: String?

    public init(
        bindingID: String,
        projectID: String,
        connectionID: String,
        repository: GitHubRepositorySummary?,
        freshness: GitHubSyncFreshness,
        projectionRevision: UInt64,
        version: UInt64,
        lastSuccessAt: Date? = nil,
        lastAttemptAt: Date? = nil,
        errorClass: String? = nil,
        errorSummary: String? = nil,
        permissionAllowed: Bool = true,
        permissionReason: String? = nil
    ) {
        self.bindingID = bindingID
        self.projectID = projectID
        self.connectionID = connectionID
        self.repository = repository
        self.freshness = freshness
        self.projectionRevision = projectionRevision
        self.version = version
        self.lastSuccessAt = lastSuccessAt
        self.lastAttemptAt = lastAttemptAt
        self.errorClass = errorClass
        self.errorSummary = errorSummary
        self.permissionAllowed = permissionAllowed
        self.permissionReason = permissionReason
    }

    enum CodingKeys: String, CodingKey {
        case bindingID = "binding_id"
        case projectID = "project_id"
        case connectionID = "connection_id"
        case repository
        case freshness
        case projectionRevision = "projection_revision"
        case version
        case lastSuccessAt = "last_success_at"
        case lastAttemptAt = "last_attempt_at"
        case errorClass = "error_class"
        case errorSummary = "error_summary"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        bindingID = try container.decode(String.self, forKey: .bindingID)
        projectID = try container.decode(String.self, forKey: .projectID)
        connectionID = try container.decode(String.self, forKey: .connectionID)
        repository = try container.decodeIfPresent(GitHubRepositorySummary.self, forKey: .repository)
        freshness = GitHubSyncFreshness(
            rawValue: try container.decode(String.self, forKey: .freshness)
        ) ?? .unknown
        projectionRevision = try container.decodeIfPresent(
            UInt64.self,
            forKey: .projectionRevision
        ) ?? 0
        version = try container.decodeIfPresent(UInt64.self, forKey: .version) ?? 0
        lastSuccessAt = try GitHubDateCoding.decodeIfPresent(container, forKey: .lastSuccessAt)
        lastAttemptAt = try GitHubDateCoding.decodeIfPresent(container, forKey: .lastAttemptAt)
        errorClass = try container.decodeIfPresent(String.self, forKey: .errorClass)
        errorSummary = try container.decodeIfPresent(String.self, forKey: .errorSummary)
        permissionAllowed = true
        permissionReason = nil
    }

    public func withPermission(allowed: Bool, reason: String?) -> GitHubBindingSummary {
        GitHubBindingSummary(
            bindingID: bindingID,
            projectID: projectID,
            connectionID: connectionID,
            repository: repository,
            freshness: freshness,
            projectionRevision: projectionRevision,
            version: version,
            lastSuccessAt: lastSuccessAt,
            lastAttemptAt: lastAttemptAt,
            errorClass: errorClass,
            errorSummary: errorSummary,
            permissionAllowed: allowed,
            permissionReason: reason
        )
    }
}

public struct GitHubBindingsResult: Equatable, Sendable {
    public let bindings: [GitHubBindingSummary]
    public let permissionAllowed: Bool
    public let permissionReason: String?

    public init(
        bindings: [GitHubBindingSummary],
        permissionAllowed: Bool,
        permissionReason: String?
    ) {
        self.bindings = bindings
        self.permissionAllowed = permissionAllowed
        self.permissionReason = permissionReason
    }
}

public struct GitHubSyncSnapshot: Codable, Equatable, Sendable {
    public let binding: GitHubBindingSummary
    public let scanGeneration: UInt64
    public let backfillComplete: Bool
    public let completedStreams: UInt32
    public let totalStreams: UInt32
    public let pendingStreams: UInt32
    public let runState: String?
    public let pagesSeen: UInt32
    public let objectsSeen: UInt64
    public let objectsChanged: UInt64
    public let runStartedAt: Date?
    public let lastErrorClass: String?
    public let lastErrorSummary: String?

    public var completionFraction: Double {
        guard totalStreams > 0 else { return backfillComplete ? 1 : 0 }
        if backfillComplete { return 1 }
        return min(1, Double(completedStreams) / Double(totalStreams))
    }

    public init(
        binding: GitHubBindingSummary,
        scanGeneration: UInt64,
        backfillComplete: Bool,
        completedStreams: UInt32,
        totalStreams: UInt32,
        pendingStreams: UInt32,
        runState: String? = nil,
        pagesSeen: UInt32 = 0,
        objectsSeen: UInt64 = 0,
        objectsChanged: UInt64 = 0,
        runStartedAt: Date? = nil,
        lastErrorClass: String? = nil,
        lastErrorSummary: String? = nil
    ) {
        self.binding = binding
        self.scanGeneration = scanGeneration
        self.backfillComplete = backfillComplete
        self.completedStreams = completedStreams
        self.totalStreams = totalStreams
        self.pendingStreams = pendingStreams
        self.runState = runState
        self.pagesSeen = pagesSeen
        self.objectsSeen = objectsSeen
        self.objectsChanged = objectsChanged
        self.runStartedAt = runStartedAt
        self.lastErrorClass = lastErrorClass
        self.lastErrorSummary = lastErrorSummary
    }

    enum CodingKeys: String, CodingKey {
        case binding
        case scanGeneration = "scan_generation"
        case backfillComplete = "backfill_complete"
        case completedStreams = "completed_streams"
        case totalStreams = "total_streams"
        case pendingStreams = "pending_streams"
        case runState = "run_state"
        case pagesSeen = "pages_seen"
        case objectsSeen = "objects_seen"
        case objectsChanged = "objects_changed"
        case runStartedAt = "run_started_at"
        case lastErrorClass = "last_error_class"
        case lastErrorSummary = "last_error_summary"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        binding = try container.decode(GitHubBindingSummary.self, forKey: .binding)
        scanGeneration = try container.decodeIfPresent(UInt64.self, forKey: .scanGeneration) ?? 0
        backfillComplete = try container.decodeIfPresent(Bool.self, forKey: .backfillComplete) ?? false
        completedStreams = try container.decodeIfPresent(UInt32.self, forKey: .completedStreams) ?? 0
        totalStreams = try container.decodeIfPresent(UInt32.self, forKey: .totalStreams) ?? 0
        pendingStreams = try container.decodeIfPresent(UInt32.self, forKey: .pendingStreams) ?? 0
        runState = try container.decodeIfPresent(String.self, forKey: .runState)
        pagesSeen = try container.decodeIfPresent(UInt32.self, forKey: .pagesSeen) ?? 0
        objectsSeen = try container.decodeIfPresent(UInt64.self, forKey: .objectsSeen) ?? 0
        objectsChanged = try container.decodeIfPresent(UInt64.self, forKey: .objectsChanged) ?? 0
        runStartedAt = try GitHubDateCoding.decodeIfPresent(container, forKey: .runStartedAt)
        lastErrorClass = try container.decodeIfPresent(String.self, forKey: .lastErrorClass)
        lastErrorSummary = try container.decodeIfPresent(String.self, forKey: .lastErrorSummary)
    }
}

public struct GitHubRepositoryImportRequest: Equatable, Sendable {
    public let connectionID: String
    public let repository: GitHubRepositorySummary
    public let projectID: String
    public let projectName: String
    public let timeZone: String
    /// Current Workspace context used by the UI to provision a new project
    /// before binding the repository. Legacy servers ignore this field.
    public let workspaceID: String?

    public init(
        connectionID: String,
        repository: GitHubRepositorySummary,
        projectID: String,
        projectName: String,
        timeZone: String,
        workspaceID: String? = nil
    ) {
        self.connectionID = connectionID
        self.repository = repository
        self.projectID = projectID
        self.projectName = projectName
        self.timeZone = timeZone
        self.workspaceID = workspaceID
    }
}

public struct GitHubRepositoryImportOutcome: Equatable, Sendable {
    public let project: ProjectSummary
    public let binding: GitHubBindingSummary
    public let reusedExisting: Bool

    public init(
        project: ProjectSummary,
        binding: GitHubBindingSummary,
        reusedExisting: Bool
    ) {
        self.project = project
        self.binding = binding
        self.reusedExisting = reusedExisting
    }
}

public struct GitHubReconcileReceipt: Codable, Equatable, Sendable {
    public let bindingID: String
    public let scanGeneration: UInt64
    public let alreadyRunning: Bool

    public init(bindingID: String, scanGeneration: UInt64, alreadyRunning: Bool) {
        self.bindingID = bindingID
        self.scanGeneration = scanGeneration
        self.alreadyRunning = alreadyRunning
    }

    enum CodingKeys: String, CodingKey {
        case bindingID = "binding_id"
        case scanGeneration = "scan_generation"
        case alreadyRunning = "already_running"
    }
}

public enum GitHubImportClientError: LocalizedError, Equatable, Sendable {
    case authorizationRequired(String)
    case permissionDenied(String)
    case notFound(String)
    case unavailable(String)
    case invalidResponse(String)
    case transport(String)

    public var errorDescription: String? {
        switch self {
        case let .authorizationRequired(message),
             let .permissionDenied(message),
             let .notFound(message),
             let .unavailable(message),
             let .invalidResponse(message),
             let .transport(message):
            message
        }
    }
}

public protocol GitHubImportClientProtocol: Sendable {
    func gitHubConnections() async throws -> [GitHubConnectionSummary]
    func gitHubAuthorizationStatus(connectionID: String) async throws -> GitHubAuthorizationStatus
    func gitHubRepositories(
        connectionID: String,
        pageSize: UInt32,
        pageToken: String?
    ) async throws -> GitHubRepositoryPage
    func gitHubBindings(projectID: String) async throws -> GitHubBindingsResult
    func importGitHubRepository(
        _ request: GitHubRepositoryImportRequest
    ) async throws -> GitHubRepositoryImportOutcome
    func gitHubSyncStatus(projectID: String, bindingID: String) async throws -> GitHubSyncSnapshot
    func triggerGitHubReconcile(
        projectID: String,
        bindingID: String
    ) async throws -> GitHubReconcileReceipt
}

private enum GitHubDateCoding {
    static func decodeIfPresent<K: CodingKey>(
        _ container: KeyedDecodingContainer<K>,
        forKey key: K
    ) throws -> Date? {
        guard let value = try container.decodeIfPresent(String.self, forKey: key) else {
            return nil
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }
}
