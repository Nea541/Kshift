import Foundation
import KshiftCore

@MainActor
public final class GitHubImportFlowModel: ObservableObject {
    public enum Phase: Equatable {
        case loading
        case authorization
        case repositorySelection
        case importing
        case error
    }

    public enum Target: String, CaseIterable, Identifiable {
        case newProject
        case existingProject

        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .newProject: "创建新项目"
            case .existingProject: "导入到已有项目"
            }
        }
    }

    @Published public private(set) var phase: Phase = .loading
    @Published public private(set) var connections: [GitHubConnectionSummary] = []
    @Published public private(set) var authorization: GitHubAuthorizationStatus?
    @Published public private(set) var repositories: [GitHubRepositorySummary] = []
    @Published public private(set) var selectedRepository: GitHubRepositorySummary?
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var importedProjectID: String?
    @Published public private(set) var reusedExisting = false
    @Published public private(set) var importCompleted = false
    @Published public var searchText = ""
    @Published public var target: Target = .newProject
    @Published public var projectName = ""
    @Published public var timeZone = TimeZone.current.identifier
    @Published public var targetProjectID: String?

    public let boundary: any GitHubImportBoundary
    public private(set) var availableProjects: [ProjectSummary] = []
    public private(set) var workspaceID: String?
    public var provisionProject: (@MainActor (String, String, String) async throws -> ProjectSummary)?
    var onImported: (@MainActor (GitHubRepositoryImportOutcome) async -> Void)?

    public init(boundary: any GitHubImportBoundary) {
        self.boundary = boundary
    }

    public var selectedConnection: GitHubConnectionSummary? {
        connections.first(where: { $0.state == .active }) ?? connections.first
    }

    public var filteredRepositories: [GitHubRepositorySummary] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return repositories }
        return repositories.filter {
            $0.fullName.localizedStandardContains(query)
                || "\($0.repositoryID)".contains(query)
        }
    }

    public func configure(
        workspaceID: String?,
        projects: [ProjectSummary],
        provisionProject: (@MainActor (String, String, String) async throws -> ProjectSummary)? = nil
    ) {
        let workspaceChanged = self.workspaceID != workspaceID
        self.workspaceID = workspaceID
        self.availableProjects = projects
        self.provisionProject = provisionProject
        if workspaceChanged {
            phase = .loading
            connections = []
            authorization = nil
            repositories = []
            selectedRepository = nil
            errorMessage = nil
            importedProjectID = nil
            reusedExisting = false
            importCompleted = false
            searchText = ""
        }
        if let targetProjectID, !projects.contains(where: { $0.id == targetProjectID }) {
            self.targetProjectID = projects.first?.id
        } else if targetProjectID == nil {
            targetProjectID = projects.first?.id
        }
    }

    public var canImport: Bool {
        guard selectedRepository != nil, phase == .repositorySelection else { return false }
        switch target {
        case .newProject:
            return !projectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && TimeZone(identifier: timeZone) != nil
        case .existingProject:
            return targetProjectID != nil
        }
    }

    public func start(projects: [ProjectSummary]) async {
        availableProjects = projects
        if targetProjectID == nil, let first = projects.first {
            targetProjectID = first.id
        }
        phase = .loading
        errorMessage = nil
        do {
            connections = try await boundary.connections()
            guard let connection = selectedConnection else {
                throw GitHubImportClientError.notFound(
                    "服务端尚未配置 GitHub App connection。请管理员先完成 GitHub App 安装。"
                )
            }
            authorization = try await boundary.authorizationStatus(
                connectionID: connection.id
            )
            if authorization?.state == .active {
                try await loadRepositories(connectionID: connection.id)
            } else {
                phase = .authorization
            }
        } catch {
            fail(error)
        }
    }

    public func recheckAuthorization() async {
        guard let connection = selectedConnection else {
            await start(projects: availableProjects)
            return
        }
        phase = .loading
        errorMessage = nil
        do {
            authorization = try await boundary.authorizationStatus(
                connectionID: connection.id
            )
            if authorization?.state == .active {
                try await loadRepositories(connectionID: connection.id)
            } else {
                phase = .authorization
            }
        } catch {
            fail(error)
        }
    }

    public func loadRepositories(connectionID: String) async throws {
        var pageToken: String?
        var loaded: [GitHubRepositorySummary] = []
        repeat {
            let page = try await boundary.repositories(
                connectionID: connectionID,
                pageToken: pageToken
            )
            loaded.append(contentsOf: page.repositories)
            pageToken = page.nextPageToken
        } while pageToken != nil && loaded.count < 200
        repositories = loaded
        phase = .repositorySelection
        if selectedRepository == nil {
            selectedRepository = loaded.first
            if let selectedRepository, projectName.isEmpty {
                projectName = selectedRepository.fullName.split(separator: "/").last.map(String.init)
                    ?? selectedRepository.fullName
            }
        }
    }

    public func selectRepository(_ repository: GitHubRepositorySummary) {
        selectedRepository = repository
        if projectName.isEmpty || repositories.contains(where: { $0.fullName == projectName }) {
            projectName = repository.fullName.split(separator: "/").last.map(String.init)
                ?? repository.fullName
        }
    }

    public func importSelectedRepository() async {
        guard let connection = selectedConnection,
              let repository = selectedRepository,
              canImport
        else { return }
        let resolvedName: String
        if target == .existingProject,
           let targetProjectID,
           let existing = availableProjects.first(where: { $0.id == targetProjectID }) {
            resolvedName = existing.name
        } else {
            resolvedName = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        phase = .importing
        errorMessage = nil
        let projectID: String
        do {
            if target == .existingProject {
                guard let targetProjectID else {
                    phase = .repositorySelection
                    errorMessage = "请选择当前工作区中的已有项目。"
                    return
                }
                projectID = targetProjectID
            } else if let provisionProject, let workspaceID {
                let provisioned = try await provisionProject(resolvedName, timeZone, workspaceID)
                projectID = provisioned.id
                if !availableProjects.contains(where: { $0.id == provisioned.id }) {
                    availableProjects.append(provisioned)
                }
            } else {
                projectID = UUID().uuidString.lowercased()
            }
        } catch {
            fail(error)
            return
        }

        do {
            let outcome = try await boundary.importRepository(
                GitHubRepositoryImportRequest(
                    connectionID: connection.id,
                    repository: repository,
                    projectID: projectID,
                    projectName: resolvedName,
                    timeZone: timeZone,
                    workspaceID: workspaceID
                )
            )
            importedProjectID = outcome.project.id
            reusedExisting = outcome.reusedExisting
            importCompleted = true
            _ = try? await boundary.syncStatus(
                projectID: outcome.project.id,
                bindingID: outcome.binding.bindingID
            )
            await onImported?(outcome)
        } catch let error as GitHubImportClientError {
            switch error {
            case .authorizationRequired, .permissionDenied:
                await recheckAuthorization()
                fail(error)
            default:
                fail(error)
            }
        } catch {
            fail(error)
        }
    }

    public func retry() async {
        if repositories.isEmpty {
            await start(projects: availableProjects)
        } else {
            await importSelectedRepository()
        }
    }

    private func fail(_ error: Error) {
        if let importError = error as? GitHubImportClientError {
            switch importError {
            case .authorizationRequired:
                phase = .authorization
                errorMessage = importError.localizedDescription
                return
            case .permissionDenied:
                if authorization == nil || authorization?.state != .active {
                    phase = .authorization
                    errorMessage = importError.localizedDescription
                    return
                }
            default:
                break
            }
        }
        phase = .error
        errorMessage = error.localizedDescription
    }
}
