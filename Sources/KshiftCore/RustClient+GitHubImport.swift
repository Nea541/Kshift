import Foundation
import KshiftFFI

extension RustClient: GitHubImportClientProtocol {
    public func gitHubConnections() async throws -> [GitHubConnectionSummary] {
        let client = try requireImportClient()
        do {
            return try await Task.detached { [client, deadlineMilliseconds] in
                let data = try client.githubConnections(
                    deadlineMilliseconds: deadlineMilliseconds
                )
                let envelope = try Self.decodeGitHubImport(
                    GitHubConnectionsDTO.self,
                    from: data
                )
                return envelope.connections
            }.value
        } catch let error as KshiftCFFIError {
            throw Self.gitHubImportError(from: error)
        }
    }

    public func gitHubAuthorizationStatus(connectionID: String) async throws
        -> GitHubAuthorizationStatus
    {
        let client = try requireImportClient()
        do {
            return try await Task.detached { [client, deadlineMilliseconds] in
                let data = try client.githubAuthorizationStatus(
                    connectionID: connectionID,
                    deadlineMilliseconds: deadlineMilliseconds
                )
                return try Self.decodeGitHubImport(GitHubAuthorizationStatus.self, from: data)
            }.value
        } catch let error as KshiftCFFIError {
            throw Self.gitHubImportError(from: error)
        }
    }

    public func gitHubRepositories(
        connectionID: String,
        pageSize: UInt32,
        pageToken: String?
    ) async throws -> GitHubRepositoryPage {
        let client = try requireImportClient()
        do {
            return try await Task.detached { [client, deadlineMilliseconds] in
                let data = try client.githubRepositories(
                    connectionID: connectionID,
                    pageSize: pageSize,
                    pageToken: pageToken,
                    deadlineMilliseconds: deadlineMilliseconds
                )
                let page = try Self.decodeGitHubImport(GitHubRepositoriesDTO.self, from: data)
                return GitHubRepositoryPage(
                    repositories: page.repositories,
                    nextPageToken: page.nextPageToken
                )
            }.value
        } catch let error as KshiftCFFIError {
            throw Self.gitHubImportError(from: error)
        }
    }

    public func gitHubBindings(projectID: String) async throws -> GitHubBindingsResult {
        let client = try requireImportClient()
        do {
            return try await Task.detached { [client, deadlineMilliseconds] in
                let data = try client.githubBindings(
                    projectID: projectID,
                    deadlineMilliseconds: deadlineMilliseconds
                )
                let envelope = try Self.decodeGitHubImport(GitHubBindingsDTO.self, from: data)
                let permission = envelope.permission
                let bindings = envelope.bindings.map {
                    $0.withPermission(
                        allowed: permission?.allowed ?? true,
                        reason: permission?.reason
                    )
                }
                return GitHubBindingsResult(
                    bindings: bindings,
                    permissionAllowed: permission?.allowed ?? true,
                    permissionReason: permission?.reason
                )
            }.value
        } catch let error as KshiftCFFIError {
            throw Self.gitHubImportError(from: error)
        }
    }

    public func importGitHubRepository(
        _ request: GitHubRepositoryImportRequest
    ) async throws -> GitHubRepositoryImportOutcome {
        let client = try requireImportClient()
        do {
            return try await Task.detached { [client, clientID, deadlineMilliseconds] in
                let data = try client.importGitHubRepository(
                    connectionID: request.connectionID,
                    repositoryID: request.repository.repositoryID,
                    projectID: request.projectID,
                    projectName: request.projectName,
                    timeZone: request.timeZone,
                    clientID: clientID,
                    commandID: UUID().uuidString.lowercased(),
                    deadlineMilliseconds: deadlineMilliseconds
                )
                let envelope = try Self.decodeGitHubImport(
                    GitHubImportOutcomeDTO.self,
                    from: data
                )
                let project = ProjectSummary(
                    id: envelope.project.id,
                    name: envelope.project.name,
                    code: Self.projectCode(from: envelope.project.name),
                    colorHex: Self.projectColor(from: envelope.project.id),
                    timeZone: envelope.project.timeZone ?? "UTC",
                    memberIDs: [],
                    revision: envelope.project.currentRevision,
                    workspaceID: envelope.project.workspaceID,
                    githubBinding: envelope.binding
                )
                return GitHubRepositoryImportOutcome(
                    project: project,
                    binding: envelope.binding,
                    reusedExisting: envelope.reusedExisting
                )
            }.value
        } catch let error as KshiftCFFIError {
            throw Self.gitHubImportError(from: error)
        }
    }

    public func gitHubSyncStatus(projectID: String, bindingID: String) async throws
        -> GitHubSyncSnapshot
    {
        let client = try requireImportClient()
        do {
            return try await Task.detached { [client, deadlineMilliseconds] in
                let data = try client.githubSyncStatus(
                    projectID: projectID,
                    bindingID: bindingID,
                    deadlineMilliseconds: deadlineMilliseconds
                )
                return try Self.decodeGitHubImport(GitHubSyncSnapshot.self, from: data)
            }.value
        } catch let error as KshiftCFFIError {
            throw Self.gitHubImportError(from: error)
        }
    }

    public func triggerGitHubReconcile(
        projectID: String,
        bindingID: String
    ) async throws -> GitHubReconcileReceipt {
        let client = try requireImportClient()
        do {
            return try await Task.detached { [client, deadlineMilliseconds] in
                let data = try client.triggerGitHubReconcile(
                    projectID: projectID,
                    bindingID: bindingID,
                    requestID: UUID().uuidString.lowercased(),
                    deadlineMilliseconds: deadlineMilliseconds
                )
                return try Self.decodeGitHubImport(GitHubReconcileReceipt.self, from: data)
            }.value
        } catch let error as KshiftCFFIError {
            throw Self.gitHubImportError(from: error)
        }
    }

    private func requireImportClient() throws -> KshiftClient {
        do {
            return try requireClient()
        } catch {
            throw GitHubImportClientError.unavailable(error.localizedDescription)
        }
    }

    private static func decodeGitHubImport<T: Decodable>(
        _ type: T.Type,
        from data: Data
    ) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw GitHubImportClientError.invalidResponse(String(reflecting: error))
        }
    }

    private static func gitHubImportError(from error: KshiftCFFIError) -> GitHubImportClientError {
        switch error.status {
        case KshiftFFIStatus.unauthenticated:
            .authorizationRequired("GitHub 用户授权已失效，请重新授权。")
        case KshiftFFIStatus.permissionDenied:
            .permissionDenied("当前用户没有该 GitHub Repository 的访问权限。")
        case KshiftFFIStatus.notFound:
            .notFound(error.message)
        case KshiftFFIStatus.unavailable,
             KshiftFFIStatus.deadlineExceeded,
             KshiftFFIStatus.resourceExhausted:
            .unavailable(error.message)
        case KshiftFFIStatus.protocolError:
            .invalidResponse(error.message)
        default:
            .transport(error.message)
        }
    }
}

private struct GitHubConnectionsDTO: Decodable {
    let connections: [GitHubConnectionSummary]
}

private struct GitHubRepositoriesDTO: Decodable {
    let repositories: [GitHubRepositorySummary]
    let nextPageToken: String?

    enum CodingKeys: String, CodingKey {
        case repositories
        case nextPageToken = "next_page_token"
    }
}

private struct GitHubBindingsDTO: Decodable {
    let bindings: [GitHubBindingSummary]
    let permission: GitHubBindingPermissionDTO?
}

private struct GitHubBindingPermissionDTO: Decodable {
    let allowed: Bool
    let reason: String?
}

private struct GitHubImportOutcomeDTO: Decodable {
    let project: GitHubImportProjectDTO
    let binding: GitHubBindingSummary
    let reusedExisting: Bool

    enum CodingKeys: String, CodingKey {
        case project
        case binding
        case reusedExisting = "reused_existing"
    }
}

private struct GitHubImportProjectDTO: Decodable {
    let id: String
    let name: String
    let timeZone: String?
    let currentRevision: UInt64
    let workspaceID: String?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case timeZone = "time_zone"
        case currentRevision = "current_revision"
        case workspaceID = "workspace_id"
    }
}
