import Foundation

public struct GitHubRepositoryImportRequest: Equatable, Sendable {
    public let host: String
    public let repositoryID: String
    public let fullName: String

    public init(host: String = "github.com", repositoryID: String, fullName: String) {
        self.host = host
        self.repositoryID = repositoryID
        self.fullName = fullName
    }
}

public enum GitHubImportResult: Equatable, Sendable {
    case pending(String)
    case completed(projectID: String)
    case unauthorized(String)
    case failed(String)
}

public enum GitHubImportUIState: Equatable, Sendable {
    case idle
    case submitting
    case pending(String)
    case unauthorized(String)
    case failed(String)
}

public protocol GitHubImportBoundary: Sendable {
    func importRepository(_ request: GitHubRepositoryImportRequest) async throws -> GitHubImportResult
}

/// #228 owns GitHub App authorization, repository allowlisting, stable binding
/// creation and backfill. Until that boundary is wired, the UI must leave the
/// import visibly pending rather than fabricating a project or binding.
public struct PendingGitHubImportBoundary: GitHubImportBoundary {
    public init() {}

    public func importRepository(_ request: GitHubRepositoryImportRequest) async throws -> GitHubImportResult {
        .pending("GitHub 连接器和首次回填尚未启用；仓库 \(request.host)/\(request.fullName) 未被导入。")
    }
}
