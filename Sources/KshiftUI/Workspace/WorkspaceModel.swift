import Foundation
import KshiftCore
import KshiftPresentation
import SwiftUI

public enum ProjectOpenBehavior: Sendable {
    case currentTab
    case newTab
}

@MainActor
public final class WorkspaceModel: ObservableObject {
    public typealias TabModelFactory = @MainActor (String) -> AppModel

    @Published public private(set) var projects: [ProjectSummary] = []
    @Published public private(set) var tabs: [ProjectTabSession] = []
    @Published public private(set) var activeTabID: UUID?
    @Published public private(set) var isBootstrapping = false
    @Published public private(set) var isCreatingProject = false
    @Published public private(set) var isRefreshingGitHub = false
    @Published public private(set) var errorMessage: String?

    public let client: any KshiftClientProtocol
    public let platform: any KshiftPlatformCapabilities
    public let gitHubImportFlow: GitHubImportFlowModel

    private let tabModelFactory: TabModelFactory
    private let preferencesStore: WorkspacePreferencesStore
    private let workListPreferencesStore: WorkListPreferencesStore
    private let gitHubImportBoundary: any GitHubImportBoundary
    private var hasBootstrapped = false
    private var gitHubMonitorTask: Task<Void, Never>?

    public init(
        client: any KshiftClientProtocol,
        platform: any KshiftPlatformCapabilities,
        tabModelFactory: @escaping TabModelFactory,
        preferencesStore: WorkspacePreferencesStore = WorkspacePreferencesStore(),
        workListPreferencesStore: WorkListPreferencesStore = WorkListPreferencesStore(),
        gitHubImportBoundary: (any GitHubImportBoundary)? = nil
    ) {
        let boundary = gitHubImportBoundary ?? DemoGitHubImportBoundary()
        self.client = client
        self.platform = platform
        self.tabModelFactory = tabModelFactory
        self.preferencesStore = preferencesStore
        self.workListPreferencesStore = workListPreferencesStore
        self.gitHubImportBoundary = boundary
        self.gitHubImportFlow = GitHubImportFlowModel(boundary: boundary)
        self.gitHubImportFlow.onImported = { [weak self] outcome in
            guard let self else { return }
            await self.handleGitHubImport(outcome)
        }
    }

    public var activeTab: ProjectTabSession? {
        guard let activeTabID else { return nil }
        return tabs.first(where: { $0.id == activeTabID })
    }

    public var activeModel: AppModel? {
        activeTab?.model
    }

    public func project(withID id: String?) -> ProjectSummary? {
        guard let id else { return nil }
        return projects.first(where: { $0.id == id })
    }

    public func bootstrap() async {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true
        isBootstrapping = true
        defer { isBootstrapping = false }

        do {
            projects = try await client.projects()
            restoreTabs()
            if let activeTabID {
                await activateTab(activeTabID)
            }
            await refreshGitHubBindings()
            startGitHubMonitor()
        } catch {
            tabs = [ProjectTabSession(state: .failed(error.localizedDescription))]
            activeTabID = tabs.first?.id
            errorMessage = error.localizedDescription
            persistWorkspace()
        }
    }

    public func refreshProjects() async {
        do {
            let existing = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0) })
            var loaded = try await client.projects()
            for index in loaded.indices {
                loaded[index].githubBinding = existing[loaded[index].id]?.githubBinding
            }
            projects = loaded
            for tab in tabs {
                if let projectID = tab.projectID,
                   let project = loaded.first(where: { $0.id == projectID }) {
                    tab.updateProjectMetadata(project)
                } else if let projectID = tab.projectID,
                          tab.state.isReady || tab.state == .idle || tab.state == .loading {
                    workListPreferencesStore.remove(tabID: tab.id, projectID: projectID)
                    tab.markUnavailable("项目不存在或当前用户无权访问：\(projectID)")
                }
            }
            persistWorkspace()
            await refreshGitHubBindings()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func activateTab(_ id: UUID) async {
        guard let tab = tabs.first(where: { $0.id == id }) else { return }
        activeTabID = id
        persistWorkspace()
        await ensureModel(for: tab)
    }

    public func openProject(
        _ project: ProjectSummary,
        behavior: ProjectOpenBehavior = .currentTab
    ) async {
        if let existing = tabs.first(where: { $0.projectID == project.id }) {
            await activateTab(existing.id)
            return
        }

        if !projects.contains(where: { $0.id == project.id }) {
            projects.append(project)
        }

        let target: ProjectTabSession
        switch behavior {
        case .newTab:
            target = ProjectTabSession(project: project)
            tabs.append(target)
        case .currentTab:
            if let activeTab {
                if activeTab.model?.editorDraft != nil {
                    errorMessage = "当前 Tab 有未保存的草稿。请先保存或取消草稿，再切换项目。"
                    return
                }
                activeTab.bind(project)
                target = activeTab
            } else {
                target = ProjectTabSession(project: project)
                tabs.append(target)
            }
        }

        activeTabID = target.id
        persistWorkspace()
        await ensureModel(for: target)
    }

    public func openProject(
        projectID: String,
        behavior: ProjectOpenBehavior = .currentTab
    ) async {
        guard let project = project(withID: projectID) else {
            errorMessage = "项目不存在或当前用户无权访问。"
            return
        }
        await openProject(project, behavior: behavior)
    }

    public func openLauncherInNewTab() {
        let tab = ProjectTabSession(state: .launcher)
        tabs.append(tab)
        activeTabID = tab.id
        persistWorkspace()
    }

    public func openLauncherInCurrentTab() {
        guard let activeTab else {
            openLauncherInNewTab()
            return
        }
        if activeTab.model?.editorDraft != nil {
            errorMessage = "当前 Tab 有未保存的草稿。请先保存或取消草稿。"
            return
        }
        activeTab.markLauncher()
        persistWorkspace()
    }

    public func closeTab(_ id: UUID) async {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        if let projectID = tabs[index].projectID {
            workListPreferencesStore.remove(tabID: id, projectID: projectID)
        }
        workListPreferencesStore.removeAll(tabID: id)
        tabs.remove(at: index)

        if tabs.isEmpty {
            let launcher = ProjectTabSession(state: .launcher)
            tabs = [launcher]
            activeTabID = launcher.id
        } else if activeTabID == id {
            let nextIndex = min(index, tabs.count - 1)
            activeTabID = tabs[nextIndex].id
        }

        persistWorkspace()
        if let activeTabID {
            await activateTab(activeTabID)
        }
    }

    public func closeActiveTab() async {
        guard let activeTabID else { return }
        await closeTab(activeTabID)
    }

    public func retry(_ tab: ProjectTabSession) async {
        guard let projectID = tab.projectID else { return }
        guard let project = project(withID: projectID) else {
            tab.markUnavailable("项目不存在或当前用户无权访问：\(projectID)")
            return
        }
        tab.bind(project)
        persistWorkspace()
        await ensureModel(for: tab)
    }

    public func createProject(
        name: String,
        timeZone: String,
        behavior: ProjectOpenBehavior = .currentTab
    ) async -> ProjectSummary? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            errorMessage = "项目名称不能为空。"
            return nil
        }
        guard TimeZone(identifier: timeZone) != nil else {
            errorMessage = "项目时区无效。"
            return nil
        }

        isCreatingProject = true
        defer { isCreatingProject = false }
        do {
            let project = try await client.createProject(name: trimmedName, timeZone: timeZone)
            if !projects.contains(where: { $0.id == project.id }) {
                projects.append(project)
            }
            await openProject(project, behavior: behavior)
            return project
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    public func refreshGitHubBindings() async {
        guard !isRefreshingGitHub else { return }
        isRefreshingGitHub = true
        defer { isRefreshingGitHub = false }

        for project in projects {
            do {
                let result = try await gitHubImportBoundary.bindings(projectID: project.id)
                guard let binding = result.bindings.first else { continue }
                let effective = binding.withPermission(
                    allowed: result.permissionAllowed,
                    reason: result.permissionReason
                )
                var snapshot: GitHubSyncSnapshot?
                if result.permissionAllowed {
                    do {
                        snapshot = try await gitHubImportBoundary.syncStatus(
                            projectID: project.id,
                            bindingID: binding.bindingID
                        )
                    } catch {
                        applyGitHubSync(
                            projectID: project.id,
                            binding: effective,
                            snapshot: nil
                        )
                        for tab in tabs where tab.projectID == project.id {
                            tab.markGitHubStatusError(error.localizedDescription)
                        }
                        continue
                    }
                }
                applyGitHubSync(
                    projectID: project.id,
                    binding: snapshot?.binding ?? effective,
                    snapshot: snapshot
                )
            } catch {
                for tab in tabs where tab.projectID == project.id {
                    tab.markGitHubStatusError(error.localizedDescription)
                }
                continue
            }
        }
    }

    /// Deterministic UI evidence entry. It is only invoked by the macOS
    /// release-evidence harness and does not affect normal Workspace startup.
    public func prepareGitHubImportEvidence(mode: String) async {
        openLauncherInNewTab()
        await gitHubImportFlow.start(projects: projects)
        guard mode == "backfill" || mode == "stale" || mode == "fresh" else { return }
        guard let repository = gitHubImportFlow.repositories.first else { return }
        gitHubImportFlow.selectRepository(repository)
        gitHubImportFlow.target = .newProject
        gitHubImportFlow.projectName = "Kshift GitHub"
        gitHubImportFlow.timeZone = "Asia/Shanghai"
        await gitHubImportFlow.importSelectedRepository()
    }

    public func reconcileGitHub(_ tab: ProjectTabSession) async {
        guard let projectID = tab.projectID,
              let binding = tab.githubBinding
        else { return }
        do {
            _ = try await gitHubImportBoundary.reconcile(
                projectID: projectID,
                bindingID: binding.bindingID
            )
            await refreshGitHubBindings()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func handleGitHubImport(_ outcome: GitHubRepositoryImportOutcome) async {
        if let index = projects.firstIndex(where: { $0.id == outcome.project.id }) {
            projects[index].githubBinding = outcome.binding
        } else {
            var project = outcome.project
            project.githubBinding = outcome.binding
            projects.append(project)
        }
        applyGitHubSync(
            projectID: outcome.project.id,
            binding: outcome.binding,
            snapshot: nil
        )
        await openProject(projectID: outcome.project.id, behavior: .currentTab)
        await refreshGitHubBindings()
    }

    private func applyGitHubSync(
        projectID: String,
        binding: GitHubBindingSummary,
        snapshot: GitHubSyncSnapshot?
    ) {
        if let index = projects.firstIndex(where: { $0.id == projectID }) {
            projects[index].githubBinding = binding
        }
        for tab in tabs where tab.projectID == projectID {
            let revisionChanged = snapshot?.binding.projectionRevision
                != tab.githubSync?.binding.projectionRevision
            tab.updateGitHubSync(binding: binding, snapshot: snapshot)
            if revisionChanged, tab.state.isReady, let model = tab.model {
                Swift.Task { await model.refreshExternalWorkItems(projectID: projectID) }
            }
        }
    }

    private func startGitHubMonitor() {
        guard gitHubMonitorTask == nil else { return }
        gitHubMonitorTask = Task { [weak self] in
            while !Task.isCancelled {
                let backfilling = self?.projects.contains {
                    $0.githubBinding?.freshness == .backfilling
                } ?? false
                try? await Task.sleep(for: .seconds(backfilling ? 2 : 8))
                guard let self else { return }
                await self.refreshGitHubBindings()
            }
        }
    }

    public func clearError() {
        errorMessage = nil
    }

    private func restoreTabs() {
        let saved = preferencesStore.load()
        let loadedByID = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0) })
        var seenProjectIDs = Set<String>()
        var restored: [ProjectTabSession] = []

        for record in saved?.tabs ?? [] {
            if let projectID = record.projectID {
                guard !seenProjectIDs.contains(projectID) else { continue }
                seenProjectIDs.insert(projectID)
                if let project = loadedByID[projectID] {
                    restored.append(ProjectTabSession(id: record.id, project: project))
                } else {
                    workListPreferencesStore.remove(tabID: record.id, projectID: projectID)
                    restored.append(
                        ProjectTabSession(
                            id: record.id,
                            project: ProjectSummary(
                                id: projectID,
                                name: record.projectName,
                                code: "UNAVAILABLE",
                                colorHex: "#8E8E93",
                                timeZone: "UTC",
                                memberIDs: [],
                                revision: 0
                            ),
                            state: .unavailable("项目不存在或当前用户无权访问。")
                        )
                    )
                }
            } else {
                restored.append(ProjectTabSession(id: record.id, state: .launcher))
            }
        }

        if restored.isEmpty, let first = projects.first {
            restored = [ProjectTabSession(project: first)]
        } else if restored.isEmpty {
            restored = [ProjectTabSession(state: .launcher)]
        }

        tabs = restored
        if let savedActiveTabID = saved?.activeTabID,
           restored.contains(where: { $0.id == savedActiveTabID }) {
            activeTabID = savedActiveTabID
        } else {
            activeTabID = restored.first?.id
        }
        persistWorkspace()
    }

    private func ensureModel(for tab: ProjectTabSession) async {
        guard let projectID = tab.projectID, tab.model == nil else { return }
        guard tab.state != .loading else { return }

        guard let project = project(withID: projectID) else {
            tab.markUnavailable("项目不存在或当前用户无权访问：\(projectID)")
            return
        }
        tab.updateProjectMetadata(project)
        tab.markLoading()

        let model = tabModelFactory(projectID)
        await model.bootstrap(preferredProjectID: projectID)

        guard tabs.contains(where: { $0 === tab }), tab.projectID == projectID else { return }
        if model.snapshot?.project.id == projectID {
            tab.attach(model: model, workListPreferencesStore: workListPreferencesStore)
        } else {
            tab.markUnavailable(model.errorMessage ?? "项目加载失败。")
        }
        persistWorkspace()
    }

    private func persistWorkspace() {
        preferencesStore.save(
            WorkspacePreferences(
                tabs: tabs.map {
                    WorkspaceTabRecord(
                        id: $0.id,
                        projectID: $0.projectID,
                        projectName: $0.projectName
                    )
                },
                activeTabID: activeTabID
            )
        )
    }
}
