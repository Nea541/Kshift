import Foundation
import KshiftCore

public enum GitHubImportUIState: Equatable, Sendable {
    case idle
    case loading
    case authorizationRequired(GitHubAuthorizationStatus)
    case ready
    case importing(String)
    case imported(String)
    case unauthorized(String)
    case failed(String)
}

@MainActor
public protocol GitHubImportBoundary: AnyObject {
    func connections() async throws -> [GitHubConnectionSummary]
    func authorizationStatus(connectionID: String) async throws -> GitHubAuthorizationStatus
    func repositories(
        connectionID: String,
        pageToken: String?
    ) async throws -> GitHubRepositoryPage
    func bindings(projectID: String) async throws -> GitHubBindingsResult
    func importRepository(
        _ request: GitHubRepositoryImportRequest
    ) async throws -> GitHubRepositoryImportOutcome
    func syncStatus(projectID: String, bindingID: String) async throws -> GitHubSyncSnapshot
    func reconcile(projectID: String, bindingID: String) async throws -> GitHubReconcileReceipt
}

@MainActor
final class LiveGitHubImportBoundary: GitHubImportBoundary {
    private let client: any GitHubImportClientProtocol

    init(client: any GitHubImportClientProtocol) {
        self.client = client
    }

    func connections() async throws -> [GitHubConnectionSummary] {
        try await client.gitHubConnections()
    }

    func authorizationStatus(connectionID: String) async throws -> GitHubAuthorizationStatus {
        try await client.gitHubAuthorizationStatus(connectionID: connectionID)
    }

    func repositories(
        connectionID: String,
        pageToken: String?
    ) async throws -> GitHubRepositoryPage {
        try await client.gitHubRepositories(
            connectionID: connectionID,
            pageSize: 50,
            pageToken: pageToken
        )
    }

    func bindings(projectID: String) async throws -> GitHubBindingsResult {
        try await client.gitHubBindings(projectID: projectID)
    }

    func importRepository(
        _ request: GitHubRepositoryImportRequest
    ) async throws -> GitHubRepositoryImportOutcome {
        try await client.importGitHubRepository(request)
    }

    func syncStatus(projectID: String, bindingID: String) async throws -> GitHubSyncSnapshot {
        try await client.gitHubSyncStatus(projectID: projectID, bindingID: bindingID)
    }

    func reconcile(projectID: String, bindingID: String) async throws -> GitHubReconcileReceipt {
        try await client.triggerGitHubReconcile(projectID: projectID, bindingID: bindingID)
    }
}

enum DemoGitHubImportState: String, Sendable {
    case active
    case fresh
    case reauth
    case stale
    case unauthorized
    case error
}

@MainActor
final class DemoGitHubImportBoundary: GitHubImportBoundary {
    private let mode: DemoGitHubImportState
    private let demoClient: DemoKshiftClient?
    private var syncPolls = 0
    private var importedProjectID: String?

    init(
        mode: DemoGitHubImportState = .active,
        demoClient: DemoKshiftClient? = nil
    ) {
        self.mode = mode
        self.demoClient = demoClient
    }

    private let connection = GitHubConnectionSummary(
        id: "connection-demo",
        host: "github.com",
        state: .active,
        appID: 101,
        installationID: 202,
        providerVersion: "3.18",
        clientID: "demo-client"
    )

    private let repositories = [
        GitHubRepositorySummary(
            repositoryID: 101,
            fullName: "wyz541/Kshift",
            visibility: "private",
            defaultBranch: "main",
            archived: false,
            sourceURL: URL(string: "https://github.com/wyz541/Kshift")!,
            externalUpdatedAt: Date(timeIntervalSince1970: 1_797_000_000)
        ),
        GitHubRepositorySummary(
            repositoryID: 102,
            fullName: "wyz541/design-system",
            visibility: "internal",
            defaultBranch: "main",
            archived: false,
            sourceURL: URL(string: "https://github.com/wyz541/design-system")!,
            externalUpdatedAt: Date(timeIntervalSince1970: 1_796_000_000)
        ),
        GitHubRepositorySummary(
            repositoryID: 103,
            fullName: "wyz541/legacy-client",
            visibility: "private",
            defaultBranch: "main",
            archived: true,
            sourceURL: URL(string: "https://github.com/wyz541/legacy-client")!,
            externalUpdatedAt: Date(timeIntervalSince1970: 1_790_000_000)
        ),
    ]

    func connections() async throws -> [GitHubConnectionSummary] {
        [connection]
    }

    func authorizationStatus(connectionID: String) async throws -> GitHubAuthorizationStatus {
        let state: GitHubAuthorizationState = switch mode {
        case .reauth: .reauthRequired
        case .unauthorized: .revoked
        default: .active
        }
        return GitHubAuthorizationStatus(
            connectionID: connectionID,
            state: state,
            githubUserID: state == .active ? 9001 : nil,
            login: state == .active ? "wyz541" : nil,
            checkedAt: Date(),
            actionURL: URL(
                string: "https://github.com/settings/connections/applications/demo-client"
            ),
            message: state == .active
                ? "GitHub 用户授权有效"
                : "GitHub 授权需要更新后再继续"
        )
    }

    func repositories(
        connectionID: String,
        pageToken: String?
    ) async throws -> GitHubRepositoryPage {
        _ = connectionID
        _ = pageToken
        if mode == .reauth || mode == .unauthorized {
            throw GitHubImportClientError.authorizationRequired("需要重新授权 GitHub。")
        }
        return GitHubRepositoryPage(repositories: repositories)
    }

    func bindings(projectID: String) async throws -> GitHubBindingsResult {
        guard projectID == importedProjectID else {
            return GitHubBindingsResult(
                bindings: [],
                permissionAllowed: true,
                permissionReason: nil
            )
        }
        return GitHubBindingsResult(
            bindings: [binding(projectID: projectID)],
            permissionAllowed: mode != .unauthorized,
            permissionReason: mode == .unauthorized ? "authorization_missing" : "allowed"
        )
    }

    func importRepository(
        _ request: GitHubRepositoryImportRequest
    ) async throws -> GitHubRepositoryImportOutcome {
        if mode == .reauth || mode == .unauthorized {
            throw GitHubImportClientError.authorizationRequired("需要重新授权 GitHub。")
        }
        let projectID = mode == .error
            ? "project-github-sync-error"
            : "project-github-\(request.repository.repositoryID)"
        importedProjectID = projectID
        let binding = GitHubBindingSummary(
            bindingID: "binding-\(request.repository.repositoryID)",
            projectID: projectID,
            connectionID: request.connectionID,
            repository: request.repository,
            freshness: mode == .stale ? .stale : (mode == .fresh ? .fresh : .backfilling),
            projectionRevision: 3,
            version: 1,
            lastSuccessAt: Date().addingTimeInterval(-900),
            lastAttemptAt: Date(),
            errorClass: mode == .error ? "transient" : nil,
            errorSummary: mode == .error ? "首次回填暂时失败，可手动对账。" : nil,
            permissionAllowed: true,
            permissionReason: "allowed"
        )
        let project = ProjectSummary(
            id: projectID,
            name: request.projectName,
            code: String(request.projectName.uppercased().prefix(12)),
            colorHex: "#0A84FF",
            timeZone: request.timeZone,
            memberIDs: ["person-mia"],
            revision: 1,
            githubBinding: binding
        )
        await demoClient?.registerGitHubImportedProject(project)
        return GitHubRepositoryImportOutcome(
            project: project,
            binding: binding,
            reusedExisting: false
        )
    }

    func syncStatus(projectID: String, bindingID: String) async throws -> GitHubSyncSnapshot {
        syncPolls += 1
        let binding = binding(projectID: projectID)
        let completed: UInt32
        if mode == .fresh {
            completed = 5
        } else if mode == .stale || mode == .error {
            completed = 3
        } else if syncPolls <= 2 {
            completed = UInt32(2 + syncPolls)
        } else {
            completed = 5
        }
        return GitHubSyncSnapshot(
            binding: GitHubBindingSummary(
                bindingID: bindingID,
                projectID: projectID,
                connectionID: binding.connectionID,
                repository: binding.repository,
                freshness: mode == .stale
                    ? .stale
                    : (mode == .error
                        ? .error
                        : (mode == .fresh || completed == 5 ? .fresh : .backfilling)),
                projectionRevision: UInt64(completed + 3),
                version: 1,
                lastSuccessAt: mode == .fresh || completed == 5
                    ? Date()
                    : Date().addingTimeInterval(-900),
                lastAttemptAt: Date(),
                errorClass: binding.errorClass,
                errorSummary: binding.errorSummary,
                permissionAllowed: binding.permissionAllowed,
                permissionReason: binding.permissionReason
            ),
            scanGeneration: 1,
            backfillComplete: mode == .fresh || completed == 5,
            completedStreams: completed,
            totalStreams: 5,
            pendingStreams: 5 - completed,
            runState: mode == .fresh || completed == 5
                ? "complete"
                : (mode == .error ? "failed" : "running"),
            pagesSeen: UInt32(completed * 2),
            objectsSeen: UInt64(completed * 24),
            objectsChanged: UInt64(completed * 18),
            runStartedAt: Date().addingTimeInterval(-42),
            lastErrorClass: binding.errorClass,
            lastErrorSummary: binding.errorSummary
        )
    }

    func reconcile(projectID: String, bindingID: String) async throws -> GitHubReconcileReceipt {
        _ = projectID
        syncPolls = 0
        return GitHubReconcileReceipt(
            bindingID: bindingID,
            scanGeneration: 2,
            alreadyRunning: false
        )
    }

    private func binding(projectID: String) -> GitHubBindingSummary {
        GitHubBindingSummary(
            bindingID: "binding-101",
            projectID: projectID,
            connectionID: connection.id,
            repository: repositories.first,
            freshness: mode == .stale ? .stale : (mode == .error ? .error : .backfilling),
            projectionRevision: 3,
            version: 1,
            lastSuccessAt: Date().addingTimeInterval(-900),
            lastAttemptAt: Date(),
            errorClass: mode == .error ? "transient" : nil,
            errorSummary: mode == .error ? "首次回填暂时失败，可手动对账。" : nil,
            permissionAllowed: mode != .unauthorized,
            permissionReason: mode == .unauthorized ? "authorization_missing" : "allowed"
        )
    }
}
