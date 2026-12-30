import Foundation
import KshiftCore
import KshiftPresentation
import SwiftUI

public enum ProjectOpenBehavior: Sendable {
    case currentTab
    case newTab
}

public enum WorkspaceEvidenceReadiness {
    public static func isReady(
        currentWorkspaceID: String?,
        isBootstrapping: Bool,
        activeModelLoaded: Bool?
    ) -> Bool {
        guard !isBootstrapping, currentWorkspaceID != nil else { return false }
        if let activeModelLoaded { return activeModelLoaded }
        return true
    }
}

@MainActor
public final class WorkspaceModel: ObservableObject {
    public typealias TabModelFactory = @MainActor (String) -> AppModel
    public typealias ScopedTabModelFactory = @MainActor (String, UUID, String) -> AppModel

    @Published public private(set) var projects: [ProjectSummary] = []
    @Published public private(set) var tabs: [ProjectTabSession] = []
    @Published public private(set) var activeTabID: UUID?
    @Published public private(set) var workspaces: [Workspace] = []
    @Published public private(set) var currentWorkspaceID: String?
    @Published public private(set) var isBootstrapping = false
    @Published public private(set) var isSwitchingWorkspace = false
    @Published public private(set) var isCreatingProject = false
    @Published public private(set) var isCreatingWorkspace = false
    @Published public private(set) var isRefreshingGitHub = false
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var pendingWorkspaceSwitchID: String?
    @Published public private(set) var pendingWorkspaceSwitchMessage: String?
    @Published public private(set) var pendingPersonalViewMode: PlannerViewMode?
    @Published public private(set) var personalWorkSnapshots: [ProjectSnapshot] = []
    @Published public private(set) var personalWorkModel: AppModel?
    @Published private(set) var personalWorkListSession: WorkListSession?
    @Published public private(set) var isLoadingPersonalWork = false
    @Published public private(set) var personalWorkLoadMessage: String?
    @Published public private(set) var shouldPresentPersonalOnboarding = false
    @Published public private(set) var isWorkspaceGuidePresented = false
    @Published public private(set) var guideCompletedTopics: Set<WorkspaceGuideTopic> = []
    @Published public private(set) var dismissedWorkspaceGuideTips: Set<WorkspaceGuideSurface> = []

    public let client: any KshiftClientProtocol
    public let platform: any KshiftPlatformCapabilities
    public let gitHubImportFlow: GitHubImportFlowModel
    public let updateController: KshiftUpdateController

    private struct StoredWorkspaceContext {
        var tabs: [WorkspaceTabRecord]
        var activeTabID: UUID?
        var personalHomeVersion: Int?
    }

    private struct PersonalSnapshotFetch: Sendable {
        let projectID: String
        let snapshot: ProjectSnapshot?
        let errorMessage: String?
    }

    private let tabModelFactory: ScopedTabModelFactory
    private let preferencesStore: WorkspacePreferencesStore
    private let selectionStore: WorkspaceSelectionStore
    private let onboardingStore: WorkspaceOnboardingStore
    private let guideStore: WorkspaceGuideStore
    private let workListPreferencesStore: WorkListPreferencesStore
    private let gitHubImportBoundary: any GitHubImportBoundary
    private var hasBootstrapped = false
    private var gitHubMonitorTask: Task<Void, Never>?
    private var workspaceGeneration: UInt64 = 0
    private var personalWorkLoadGeneration: UInt64 = 0
    private var personalSnapshotCache: [String: ProjectSnapshot] = [:]
    private var personalAggregateTabIDs: [String: UUID] = [:]
    private var contexts: [String: StoredWorkspaceContext] = [:]
    private var preservedDrafts: [String: [UUID: TaskDraft]] = [:]
    private var pendingManagementWorkspaceID: String?

    public convenience init(
        client: any KshiftClientProtocol,
        platform: any KshiftPlatformCapabilities,
        tabModelFactory: @escaping TabModelFactory,
        preferencesStore: WorkspacePreferencesStore = WorkspacePreferencesStore(),
        selectionStore: WorkspaceSelectionStore = WorkspaceSelectionStore(),
        onboardingStore: WorkspaceOnboardingStore = WorkspaceOnboardingStore(),
        guideStore: WorkspaceGuideStore = WorkspaceGuideStore(),
        workListPreferencesStore: WorkListPreferencesStore = WorkListPreferencesStore(),
        updateController: KshiftUpdateController? = nil,
        gitHubImportBoundary: (any GitHubImportBoundary)? = nil
    ) {
        self.init(
            client: client,
            platform: platform,
            scopedTabModelFactory: { _, _, projectID in tabModelFactory(projectID) },
            preferencesStore: preferencesStore,
            selectionStore: selectionStore,
            onboardingStore: onboardingStore,
            guideStore: guideStore,
            workListPreferencesStore: workListPreferencesStore,
            updateController: updateController,
            gitHubImportBoundary: gitHubImportBoundary
        )
    }

    public init(
        client: any KshiftClientProtocol,
        platform: any KshiftPlatformCapabilities,
        scopedTabModelFactory: @escaping ScopedTabModelFactory,
        preferencesStore: WorkspacePreferencesStore = WorkspacePreferencesStore(),
        selectionStore: WorkspaceSelectionStore = WorkspaceSelectionStore(),
        onboardingStore: WorkspaceOnboardingStore = WorkspaceOnboardingStore(),
        guideStore: WorkspaceGuideStore = WorkspaceGuideStore(),
        workListPreferencesStore: WorkListPreferencesStore = WorkListPreferencesStore(),
        updateController: KshiftUpdateController? = nil,
        gitHubImportBoundary: (any GitHubImportBoundary)? = nil
    ) {
        let boundary = gitHubImportBoundary ?? DemoGitHubImportBoundary()
        self.client = client
        self.platform = platform
        self.tabModelFactory = scopedTabModelFactory
        self.preferencesStore = preferencesStore
        self.selectionStore = selectionStore
        self.onboardingStore = onboardingStore
        self.guideStore = guideStore
        self.workListPreferencesStore = workListPreferencesStore
        self.gitHubImportBoundary = boundary
        self.updateController = updateController ?? KshiftUpdateController(
            service: KshiftUpdateService(
                configuration: KshiftUpdateConfiguration.from(platform: platform.platform),
                fetch: platform.fetchReleaseResource,
                download: { url, progress in
                    try await platform.downloadReleaseResource(url, onProgress: progress)
                }
            ),
            platform: platform,
            allowsAutomaticChecks: false
        )
        self.gitHubImportFlow = GitHubImportFlowModel(boundary: boundary)
        self.gitHubImportFlow.onImported = { [weak self] outcome in
            guard let self else { return }
            await self.handleGitHubImport(outcome)
        }
    }

    public var currentWorkspace: Workspace? {
        guard let currentWorkspaceID else { return nil }
        return workspaces.first(where: { $0.id == currentWorkspaceID })
    }

    public var activeTab: ProjectTabSession? {
        guard let activeTabID else { return nil }
        return tabs.first(where: { $0.id == activeTabID })
    }

    public var activeModel: AppModel? {
        activeTab?.model
    }

    /// The project model used by workspace-scoped settings when the active tab
    /// is a non-project utility tab. `activeModel` remains strictly tied to the
    /// active tab so project lifecycle and evidence semantics do not change.
    public var settingsContextModel: AppModel? {
        if let activeModel, activeTab?.utilityKind == nil {
            return activeModel
        }
        guard let activeIndex = tabs.firstIndex(where: { $0.id == activeTabID }) else {
            return tabs.first(where: { $0.utilityKind == nil && $0.model != nil })?.model
        }
        for tab in tabs[..<activeIndex].reversed() where tab.utilityKind == nil {
            if let model = tab.model { return model }
        }
        for tab in tabs.dropFirst(activeIndex + 1) where tab.utilityKind == nil {
            if let model = tab.model { return model }
        }
        return nil
    }

    public var canCreateProject: Bool {
        guard let workspace = currentWorkspace else { return false }
        if workspace.isLegacyCompatibility { return true }
        guard let role = workspace.role else { return false }
        switch workspace.kind {
        case .personal:
            return role == .owner
        case .team:
            return role == .owner || role == .admin
        }
    }

    public var canEditCurrentWorkspace: Bool {
        guard let workspace = currentWorkspace, !workspace.isLegacyCompatibility else {
            return false
        }
        return workspace.role == .owner || workspace.role == .admin
    }

    public var canManageWorkspaceMembers: Bool {
        guard let workspace = currentWorkspace,
              workspace.kind == .team,
              !workspace.isLegacyCompatibility
        else {
            return false
        }
        return workspace.role == .owner || workspace.role == .admin
    }

    public var hasNoAccessibleWorkspaces: Bool {
        workspaces.isEmpty && currentWorkspace == nil
    }

    public var isReleaseEvidenceReady: Bool {
        WorkspaceEvidenceReadiness.isReady(
            currentWorkspaceID: currentWorkspaceID,
            isBootstrapping: isBootstrapping,
            activeModelLoaded: activeModel?.hasLoaded
        )
    }

    public func isProjectRestricted(_ project: ProjectSummary) -> Bool {
        guard let workspace = currentWorkspace, !workspace.isLegacyCompatibility else {
            return false
        }
        return project.role == nil
    }

    public var personalAccessibleProjects: [ProjectSummary] {
        guard currentWorkspace?.kind == .personal else { return [] }
        if currentWorkspace?.isLegacyCompatibility == true {
            return projects
        }
        return projects.filter { !isProjectRestricted($0) }
    }

    public var personalWorkViewSelection: PlannerViewMode? {
        if let activeModel { return activeModel.viewMode }
        if pendingPersonalViewMode != nil, let personalWorkModel {
            return personalWorkModel.viewMode
        }
        return pendingPersonalViewMode
    }

    public func project(withID id: String?) -> ProjectSummary? {
        guard let id else { return nil }
        return projects.first(where: { $0.id == id })
    }

    public func workspace(withID id: String?) -> Workspace? {
        guard let id else { return nil }
        return workspaces.first(where: { $0.id == id })
    }

    public func bootstrap() async {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true
        isBootstrapping = true
        defer { isBootstrapping = false }
        let generation = nextGeneration()

        do {
            let loaded = try await loadWorkspaceList()
            guard generation == workspaceGeneration else { return }
            workspaces = loaded
            guard !loaded.isEmpty else {
                projects = []
                tabs = []
                activeTabID = nil
                currentWorkspaceID = nil
                errorMessage = "当前账户没有可访问的工作区。"
                return
            }
            let target = chooseInitialWorkspace(from: loaded)
            if target.id != selectionStore.selectedWorkspaceID(actorID: client.actorID) {
                selectionStore.save(workspaceID: target.id, actorID: client.actorID)
            }
            await transition(to: target.id, generation: generation, isInitial: true)
        } catch {
            handleWorkspaceLoadFailure(error)
            projects = []
            tabs = []
            activeTabID = nil
        }
    }

    public func refreshForReconnect() async {
        guard hasBootstrapped, !isBootstrapping, !isSwitchingWorkspace else { return }
        await refreshWorkspaces()
    }

    public func refreshWorkspaces() async {
        do {
            let loaded = try await loadWorkspaceList()
            workspaces = loaded
            guard !loaded.isEmpty else {
                clearVisibleWorkspaceState()
                currentWorkspaceID = nil
                errorMessage = "当前账户没有可访问的工作区。"
                return
            }
            if let currentWorkspaceID, loaded.contains(where: { $0.id == currentWorkspaceID }) {
                await refreshProjects()
            } else {
                if let oldWorkspaceID = currentWorkspaceID {
                    contexts.removeValue(forKey: oldWorkspaceID)
                    preservedDrafts.removeValue(forKey: oldWorkspaceID)
                }
                let target = chooseInitialWorkspace(from: loaded)
                selectionStore.save(workspaceID: target.id, actorID: client.actorID)
                errorMessage = "原工作区已不可访问，已返回个人工作区。"
                await switchToAccessibleWorkspace(target, message: nil)
            }
        } catch {
            handleWorkspaceLoadFailure(error)
        }
    }

    public func selectWorkspace(_ id: String) async -> Bool {
        guard let target = workspaces.first(where: { $0.id == id }) else {
            errorMessage = "该工作区已不可访问。"
            return false
        }
        guard id != currentWorkspaceID else { return true }
        if hasUnsavedDrafts {
            pendingWorkspaceSwitchID = target.id
            pendingWorkspaceSwitchMessage = "“\(currentWorkspace?.name ?? "当前工作区")”中有未保存草稿。切换后会保留在原工作区的 Tab 中，返回时可继续编辑。"
            return false
        }
        let generation = nextGeneration()
        await transition(to: target.id, generation: generation, isInitial: false)
        return currentWorkspaceID == target.id && !isSwitchingWorkspace
    }

    public func confirmPendingWorkspaceSwitch() async {
        await takePendingWorkspaceSwitch()?()
    }

    // Dismissing the prompt clears its binding before an async button action can run.
    func takePendingWorkspaceSwitch() -> (@MainActor () async -> Void)? {
        guard let id = pendingWorkspaceSwitchID else { return nil }
        let shouldOpenManagement = pendingManagementWorkspaceID == id
        cancelPendingWorkspaceSwitch()
        return { [self] in
            guard workspaces.contains(where: { $0.id == id }) else { return }
            let generation = nextGeneration()
            await transition(to: id, generation: generation, isInitial: false)
            if shouldOpenManagement,
               currentWorkspaceID == id,
               !isSwitchingWorkspace {
                openUtilityTab(.workspaceManagement)
            }
        }
    }

    public func cancelPendingWorkspaceSwitch() {
        pendingWorkspaceSwitchID = nil
        pendingWorkspaceSwitchMessage = nil
        pendingManagementWorkspaceID = nil
    }

    public func refreshProjects(refreshGitHub: Bool = true) async {
        guard let workspace = currentWorkspace else { return }
        let generation = workspaceGeneration
        do {
            let loaded = try await loadProjects(for: workspace)
            guard generation == workspaceGeneration,
                  currentWorkspaceID == workspace.id
            else { return }

            let existing = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0) })
            var merged = loaded
            for index in merged.indices {
                if let binding = existing[merged[index].id]?.githubBinding,
                   merged[index].role != nil || workspace.isLegacyCompatibility {
                    merged[index].githubBinding = binding
                }
            }
            projects = merged
            for tab in tabs {
                if let projectID = tab.projectID,
                   let project = merged.first(where: { $0.id == projectID }) {
                    tab.updateProjectMetadata(project)
                    if isProjectRestricted(project),
                       tab.state.isReady || tab.state == .idle || tab.state == .loading {
                        tab.markRestricted(
                            "未加入项目。当前账户不是该项目的 ProjectMember，任务和 GitHub 内容已隐藏。"
                        )
                    }
                } else if let projectID = tab.projectID,
                          tab.state.isReady || tab.state == .idle || tab.state == .loading {
                    workListPreferencesStore.remove(
                        tabID: tab.id,
                        projectID: projectID,
                        workspaceID: workspace.id
                    )
                    tab.markUnavailable("项目不存在或当前用户无权访问：\(projectID)")
                }
            }
            persistWorkspace()
            if pendingPersonalViewMode != nil, currentWorkspace?.kind == .personal {
                await loadPersonalWorkSnapshots()
            }
            if refreshGitHub {
                await refreshGitHubBindings()
            }
        } catch {
            if isWorkspacePermissionFailure(error) {
                await handleWorkspacePermissionRevocation(error)
            } else {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func activateTab(_ id: UUID) async {
        guard let tab = tabs.first(where: { $0.id == id }) else { return }
        activeTabID = id
        persistWorkspace()
        await ensureModel(for: tab)
        applyPendingPersonalViewModeIfNeeded(to: tab)
    }

    public func openProject(
        _ project: ProjectSummary,
        behavior: ProjectOpenBehavior = .currentTab
    ) async {
        if let workspace = currentWorkspace,
           let projectWorkspaceID = project.workspaceID,
           projectWorkspaceID != workspace.id {
            errorMessage = "该项目不属于当前工作区。"
            return
        }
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
            target = ProjectTabSession(
                workspaceID: currentWorkspaceID,
                project: project
            )
            tabs.append(target)
        case .currentTab:
            if let activeTab, activeTab.utilityKind == nil {
                if activeTab.model?.editorDraft != nil {
                    errorMessage = "当前 Tab 有未保存的草稿。请先保存或取消草稿，再切换项目。"
                    return
                }
                activeTab.bind(project)
                target = activeTab
            } else {
                target = ProjectTabSession(
                    workspaceID: currentWorkspaceID,
                    project: project
                )
                tabs.append(target)
            }
        }

        activeTabID = target.id
        persistWorkspace()
        await ensureModel(for: target)
        applyPendingPersonalViewModeIfNeeded(to: target)
        if target.state == .ready {
            recordWorkspaceGuideTopic(.openProject)
        }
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

    private func activateLastContentTabOrLauncher() async {
        guard let activeTabID,
              let activeIndex = tabs.firstIndex(where: { $0.id == activeTabID }),
              tabs[activeIndex].utilityKind != nil
        else { return }
        let previous = tabs[..<activeIndex].reversed().first(where: { $0.utilityKind == nil })
        let next = tabs.dropFirst(activeIndex + 1).first(where: { $0.utilityKind == nil })
        if let target = previous ?? next {
            await activateTab(target.id)
        } else {
            openLauncherInNewTab()
        }
    }

    public func openPersonalWorkView(_ mode: PlannerViewMode) async {
        guard currentWorkspace?.kind == .personal else { return }
        if activeTab?.utilityKind != nil {
            await activateLastContentTabOrLauncher()
        }
        if let activeTab, activeTab.state == .ready, let model = activeTab.model {
            pendingPersonalViewMode = nil
            model.viewMode = mode
            recordWorkspaceGuideTopic(.switchViews)
            return
        }
        pendingPersonalViewMode = mode
        synchronizePersonalWorkModel(viewModeOverride: mode)
        await loadPersonalWorkSnapshots()
        recordWorkspaceGuideTopic(.switchViews)
    }

    public func loadPersonalWorkSnapshots(force: Bool = false) async {
        guard currentWorkspace?.kind == .personal else { return }
        personalWorkLoadGeneration &+= 1
        let generation = personalWorkLoadGeneration
        let projects = personalAccessibleProjects
        let accessibleIDs = Set(projects.map(\.id))
        personalSnapshotCache = personalSnapshotCache.filter { accessibleIDs.contains($0.key) }
        personalWorkSnapshots = orderedPersonalSnapshots(for: projects)
        let targets = projects.filter { project in
            force || personalSnapshotCache[project.id]?.project.revision != project.revision
        }
        guard !targets.isEmpty else {
            isLoadingPersonalWork = false
            personalWorkLoadMessage = nil
            synchronizePersonalWorkModel()
            return
        }

        isLoadingPersonalWork = true
        personalWorkLoadMessage = nil
        synchronizePersonalWorkModel()
        let client = self.client
        let fetched = await withTaskGroup(of: PersonalSnapshotFetch.self) { group in
            for project in targets {
                group.addTask {
                    do {
                        let snapshot = try await client.snapshot(projectID: project.id)
                        return PersonalSnapshotFetch(
                            projectID: project.id,
                            snapshot: snapshot,
                            errorMessage: nil
                        )
                    } catch {
                        return PersonalSnapshotFetch(
                            projectID: project.id,
                            snapshot: nil,
                            errorMessage: error.localizedDescription
                        )
                    }
                }
            }
            var results: [PersonalSnapshotFetch] = []
            for await result in group {
                results.append(result)
            }
            return results
        }

        guard personalWorkLoadGeneration == generation,
              currentWorkspace?.kind == .personal
        else { return }
        var errors: [String] = []
        for result in fetched {
            if let snapshot = result.snapshot {
                personalSnapshotCache[result.projectID] = snapshot
            } else {
                errors.append(result.errorMessage ?? "项目 \(result.projectID) 加载失败")
            }
        }
        personalWorkSnapshots = orderedPersonalSnapshots(for: personalAccessibleProjects)
        isLoadingPersonalWork = false
        if errors.isEmpty {
            personalWorkLoadMessage = nil
        } else if personalWorkSnapshots.isEmpty {
            personalWorkLoadMessage = "无法加载个人空间详情：\(errors.joined(separator: "；"))"
        } else {
            personalWorkLoadMessage = "部分项目未加载：\(errors.joined(separator: "；"))"
        }
        synchronizePersonalWorkModel()
    }

    private func ensurePersonalWorkModel() {
        guard personalWorkModel == nil,
              let workspace = currentWorkspace,
              workspace.kind == .personal
        else { return }
        let workspaceID = workspace.id
        let tabID: UUID
        if let saved = personalAggregateTabIDs[workspaceID] {
            tabID = saved
        } else if let stableWorkspaceUUID = UUID(uuidString: workspaceID) {
            tabID = stableWorkspaceUUID
            personalAggregateTabIDs[workspaceID] = stableWorkspaceUUID
        } else {
            tabID = UUID()
            personalAggregateTabIDs[workspaceID] = tabID
        }
        let projectID = "workspace-aggregate:\(workspaceID)"
        let model = tabModelFactory(workspaceID, tabID, projectID)
        personalWorkModel = model
        personalWorkListSession = WorkListSession(
            model: model,
            tabID: tabID,
            workspaceID: workspaceID,
            preferencesStore: workListPreferencesStore,
            initialQuery: WorkItemQueryState()
        )
    }

    private func synchronizePersonalWorkModel(
        viewModeOverride: PlannerViewMode? = nil
    ) {
        guard currentWorkspace?.kind == .personal,
              pendingPersonalViewMode != nil
        else { return }
        ensurePersonalWorkModel()
        guard let workspace = currentWorkspace,
              let model = personalWorkModel
        else { return }
        model.applyWorkspaceAggregate(
            workspaceID: workspace.id,
            workspaceName: workspace.name,
            workspaceColorHex: workspace.colorHex,
            projects: personalAccessibleProjects,
            snapshots: personalWorkSnapshots,
            viewMode: viewModeOverride ?? model.viewMode,
            isLoading: isLoadingPersonalWork,
            refreshHandler: { [weak self] in
                await self?.loadPersonalWorkSnapshots(force: true)
            }
        )
    }

    private func orderedPersonalSnapshots(for projects: [ProjectSummary]) -> [ProjectSnapshot] {
        projects.compactMap { personalSnapshotCache[$0.id] }
    }

    private func applyPendingPersonalViewModeIfNeeded(to tab: ProjectTabSession) {
        guard currentWorkspace?.kind == .personal,
              let pending = pendingPersonalViewMode,
              let model = tab.model
        else { return }
        model.viewMode = personalWorkModel?.viewMode ?? pending
        pendingPersonalViewMode = nil
    }

    public func openLauncherInNewTab() {
        let tab = ProjectTabSession(workspaceID: currentWorkspaceID, state: .launcher)
        tabs.append(tab)
        activeTabID = tab.id
        persistWorkspace()
    }

    public func openLauncherInCurrentTab() {
        guard let activeTab, activeTab.utilityKind == nil else {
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

    public func openUtilityTab(_ kind: WorkspaceUtilityTabKind) {
        guard currentWorkspaceID != nil else { return }
        if let existing = tabs.first(where: { $0.utilityKind == kind }) {
            activeTabID = existing.id
            persistWorkspace()
            return
        }
        let tab = ProjectTabSession(
            workspaceID: currentWorkspaceID,
            utilityKind: kind
        )
        tabs.append(tab)
        activeTabID = tab.id
        persistWorkspace()
    }

    /// Switches to a manageable team workspace and immediately opens its
    /// Workspace Management utility tab. This is the controlled path used by
    /// the personal-workspace collaboration CTA.
    public func switchWorkspaceForManagement(_ workspaceID: String) async {
        if workspaceID == currentWorkspaceID {
            pendingManagementWorkspaceID = nil
            openUtilityTab(.workspaceManagement)
            return
        }
        guard let target = workspaces.first(where: { $0.id == workspaceID }),
              target.kind == .team,
              target.role == .owner || target.role == .admin
        else {
            pendingManagementWorkspaceID = nil
            return
        }
        guard await selectWorkspace(workspaceID) else {
            if pendingWorkspaceSwitchID == workspaceID {
                pendingManagementWorkspaceID = workspaceID
            }
            return
        }
        pendingManagementWorkspaceID = nil
        openUtilityTab(.workspaceManagement)
    }

    public func closeTab(_ id: UUID) async {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let tab = tabs[index]
        if let projectID = tab.projectID {
            workListPreferencesStore.remove(
                tabID: id,
                projectID: projectID,
                workspaceID: tab.workspaceID ?? currentWorkspaceID
            )
            if currentWorkspace?.isLegacyCompatibility == true {
                workListPreferencesStore.remove(tabID: id, projectID: projectID)
            }
        }
        workListPreferencesStore.removeAll(
            tabID: id,
            workspaceID: tab.workspaceID ?? currentWorkspaceID
        )
        tabs.remove(at: index)

        if tabs.isEmpty {
            let launcher = ProjectTabSession(workspaceID: currentWorkspaceID, state: .launcher)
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
        guard let workspace = currentWorkspace else {
            errorMessage = "请先选择工作区。"
            return nil
        }

        isCreatingProject = true
        defer { isCreatingProject = false }
        do {
            let project: ProjectSummary
            if workspace.isLegacyCompatibility {
                project = try await client.createProject(
                    name: trimmedName,
                    timeZone: timeZone
                )
            } else {
                project = try await client.createProject(
                    name: trimmedName,
                    timeZone: timeZone,
                    workspaceID: workspace.id
                )
            }
            var mapped = project
            if mapped.workspaceID == nil {
                mapped.workspaceID = workspace.id
            }
            if !projects.contains(where: { $0.id == mapped.id }) {
                projects.append(mapped)
            }
            await openProject(mapped, behavior: behavior)
            return mapped
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    public func refreshGitHubBindings() async {
        guard !isRefreshingGitHub else { return }
        let workspaceID = currentWorkspaceID
        let generation = workspaceGeneration
        let workspace = currentWorkspace
        isRefreshingGitHub = true
        defer { isRefreshingGitHub = false }

        for project in projects {
            if !(workspace?.isLegacyCompatibility ?? false), project.role == nil {
                continue
            }
            do {
                let result = try await gitHubImportBoundary.bindings(projectID: project.id)
                guard currentWorkspaceID == workspaceID,
                      generation == workspaceGeneration
                else { return }
                guard let binding = result.bindings.first else { continue }
                let effective = binding.withPermission(
                    allowed: result.permissionAllowed,
                    reason: result.permissionReason
                )
                var snapshot: GitHubSyncSnapshot?
                if result.permissionAllowed {
                    snapshot = try? await gitHubImportBoundary.syncStatus(
                        projectID: project.id,
                        bindingID: binding.bindingID
                    )
                }
                guard currentWorkspaceID == workspaceID,
                      generation == workspaceGeneration
                else { return }
                applyGitHubSync(
                    projectID: project.id,
                    binding: snapshot?.binding ?? effective,
                    snapshot: snapshot
                )
            } catch {
                continue
            }
        }
    }

    /// Deterministic UI evidence entry. It is only invoked by the macOS
    /// release-evidence harness and does not affect normal Workspace startup.
    public func prepareGitHubImportEvidence(mode: String) async {
        openLauncherInNewTab()
        configureGitHubImportFlow()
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
              let binding = tab.githubBinding,
              tab.workspaceID == nil || tab.workspaceID == currentWorkspaceID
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

    public func loadWorkspaceSnapshot(workspaceID: String? = nil) async throws -> WorkspaceSnapshot {
        guard let id = workspaceID ?? currentWorkspaceID else {
            throw KshiftClientError.invalidResponse("尚未选择工作区。")
        }
        return try await client.getWorkspaceSnapshot(workspaceID: id)
    }

    @discardableResult
    public func createTeamWorkspace(
        name: String,
        colorHex: String
    ) async throws -> Workspace {
        guard let normalizedName = WorkspaceInputValidation.normalizedName(name),
              let normalizedColor = WorkspaceInputValidation.normalizedColorHex(colorHex)
        else {
            throw KshiftClientError.remote(
                KshiftRemoteError(
                    code: "invalid_argument",
                    message: "工作区名称必须为 1–120 个字符，颜色必须是 #RRGGBB。"
                )
            )
        }
        isCreatingWorkspace = true
        defer { isCreatingWorkspace = false }
        let newID = UUID().uuidString.lowercased()
        let result = try await client.executeWorkspaceCommand(
            WorkspaceCommandRequest(
                workspaceID: newID,
                expectedWorkspaceVersion: nil,
                command: .createWorkspace(
                    name: normalizedName,
                    colorHex: normalizedColor
                )
            )
        )
        await refreshWorkspaceListAfterMutation(result: result)
        guard let created = workspaces.first(where: { $0.id == newID }) else {
            throw KshiftClientError.invalidResponse("工作区创建成功，但列表中未返回新工作区。")
        }
        let generation = nextGeneration()
        await transition(to: created.id, generation: generation, isInitial: false)
        return created
    }

    @discardableResult
    public func updateWorkspace(
        workspaceID: String,
        expectedVersion: UInt64,
        name: String? = nil,
        colorHex: String? = nil
    ) async throws -> Workspace {
        let normalizedName = name.flatMap(WorkspaceInputValidation.normalizedName)
        if name != nil, normalizedName == nil {
            throw KshiftClientError.remote(
                KshiftRemoteError(code: "invalid_argument", message: "工作区名称必须为 1–120 个字符。")
            )
        }
        let normalizedColor = colorHex.flatMap(WorkspaceInputValidation.normalizedColorHex)
        if colorHex != nil, normalizedColor == nil {
            throw KshiftClientError.remote(
                KshiftRemoteError(code: "invalid_argument", message: "工作区颜色必须是 #RRGGBB。")
            )
        }
        let result = try await client.executeWorkspaceCommand(
            WorkspaceCommandRequest(
                workspaceID: workspaceID,
                expectedWorkspaceVersion: expectedVersion,
                command: .updateWorkspace(
                    name: normalizedName,
                    colorHex: normalizedColor
                )
            )
        )
        let updated = try await applyWorkspaceCommandResult(
            result,
            workspaceID: workspaceID,
            preserveExistingRole: true
        )
        if workspaceID == currentWorkspaceID {
            synchronizePersonalWorkModel()
        }
        return updated
    }

    @discardableResult
    public func completePersonalWorkspaceOnboarding(
        name: String,
        colorHex: String
    ) async throws -> Workspace {
        guard let current = currentWorkspace,
              current.kind == .personal,
              canEditCurrentWorkspace
        else {
            throw KshiftClientError.invalidResponse("当前工作区无法设置个人空间。")
        }
        guard let normalizedName = WorkspaceInputValidation.normalizedName(name) else {
            throw KshiftClientError.remote(
                KshiftRemoteError(
                    code: "invalid_argument",
                    message: "个人空间名称去除首尾空格后必须为 1–120 个字符。"
                )
            )
        }
        guard let normalizedColor = WorkspaceInputValidation.normalizedColorHex(colorHex) else {
            throw KshiftClientError.remote(
                KshiftRemoteError(
                    code: "invalid_argument",
                    message: "个人空间颜色必须是 #RRGGBB。"
                )
            )
        }
        let updated: Workspace
        let nameChanged = normalizedName != current.name
        let colorChanged = normalizedColor != current.colorHex
        if nameChanged || colorChanged {
            updated = try await updateWorkspace(
                workspaceID: current.id,
                expectedVersion: current.version,
                name: nameChanged ? normalizedName : nil,
                colorHex: colorChanged ? normalizedColor : nil
            )
        } else {
            updated = current
        }
        onboardingStore.markCompleted(actorID: client.actorID)
        shouldPresentPersonalOnboarding = false
        updateWorkspaceGuidePresentation()
        return updated
    }

    public func skipPersonalWorkspaceOnboarding() {
        guard currentWorkspace?.kind == .personal else { return }
        onboardingStore.markCompleted(actorID: client.actorID)
        shouldPresentPersonalOnboarding = false
        updateWorkspaceGuidePresentation()
    }

    // MARK: - Workspace operation guide

    public func openWorkspaceGuide() {
        refreshWorkspaceGuideProgress()
        isWorkspaceGuidePresented = true
    }

    public func dismissWorkspaceGuide() {
        guideStore.markChecklistSeen(actorID: client.actorID)
        refreshWorkspaceGuideProgress()
        isWorkspaceGuidePresented = false
    }

    public func toggleWorkspaceGuideTopic(_ topic: WorkspaceGuideTopic) {
        let completed = !guideStore.completedTopics(actorID: client.actorID).contains(topic)
        guideStore.setTopic(topic, completed: completed, actorID: client.actorID)
        refreshWorkspaceGuideProgress()
    }

    public func recordWorkspaceGuideTopic(_ topic: WorkspaceGuideTopic) {
        if guideStore.completedTopics(actorID: client.actorID).contains(topic) {
            return
        }
        guideStore.setTopic(topic, completed: true, actorID: client.actorID)
        switch topic {
        case .openProject:
            guideStore.dismiss(surface: .personalLauncher, actorID: client.actorID)
        case .completeTodo:
            guideStore.dismiss(surface: .projectBoard, actorID: client.actorID)
        case .switchViews, .createTodo, .quickEdit:
            break
        }
        refreshWorkspaceGuideProgress()
    }

    public func isWorkspaceGuideTipVisible(_ surface: WorkspaceGuideSurface) -> Bool {
        !isWorkspaceGuidePresented && !dismissedWorkspaceGuideTips.contains(surface)
    }

    public func dismissWorkspaceGuideTip(_ surface: WorkspaceGuideSurface) {
        guideStore.dismiss(surface: surface, actorID: client.actorID)
        refreshWorkspaceGuideProgress()
    }

    public func performWorkspaceGuideAction(_ topic: WorkspaceGuideTopic) async {
        switch topic {
        case .switchViews:
            if let model = activeModel {
                model.viewMode = .workList
                recordWorkspaceGuideTopic(.switchViews)
            } else if currentWorkspace?.kind == .personal {
                await openPersonalWorkView(.workList)
            }
        case .openProject:
            openProjectLauncherFromGuide()
        case .createTodo:
            if let model = activeModel, !model.isTaskReadOnly {
                model.presentNewTaskForCurrentView(assigneeIDs: [])
            } else {
                openProjectLauncherFromGuide()
            }
        case .completeTodo:
            if let model = activeModel, !model.isReadOnlyAggregate {
                model.viewMode = .board
            } else {
                openProjectLauncherFromGuide()
            }
        case .quickEdit:
            break
        }
        dismissWorkspaceGuide()
    }

    public func performWorkspaceGuideTipAction(
        _ action: WorkspaceGuideTipAction,
        surface: WorkspaceGuideSurface
    ) async {
        switch action {
        case .openProjectLauncher:
            openProjectLauncherFromGuide()
        }
        dismissWorkspaceGuideTip(surface)
    }

    private func openProjectLauncherFromGuide() {
        if currentWorkspace?.kind == .personal {
            pendingPersonalViewMode = nil
        }
        openLauncherInNewTab()
    }

    public func searchWorkspaceMemberCandidates(
        workspaceID: String,
        query: String,
        limit: UInt32 = 20
    ) async throws -> [WorkspaceMemberCandidate] {
        try await client.searchWorkspaceMemberCandidates(
            workspaceID: workspaceID,
            query: query,
            limit: limit
        )
    }

    @discardableResult
    public func upsertWorkspaceMember(
        workspaceID: String,
        expectedVersion: UInt64,
        userID: String,
        role: WorkspaceRole
    ) async throws -> Workspace {
        let result = try await client.executeWorkspaceCommand(
            WorkspaceCommandRequest(
                workspaceID: workspaceID,
                expectedWorkspaceVersion: expectedVersion,
                command: .upsertWorkspaceMember(userID: userID, role: role)
            )
        )
        return try await applyWorkspaceCommandResult(
            result,
            workspaceID: workspaceID,
            preserveExistingRole: true
        )
    }

    @discardableResult
    public func removeWorkspaceMember(
        workspaceID: String,
        expectedVersion: UInt64,
        userID: String
    ) async throws -> Workspace {
        let result = try await client.executeWorkspaceCommand(
            WorkspaceCommandRequest(
                workspaceID: workspaceID,
                expectedWorkspaceVersion: expectedVersion,
                command: .removeWorkspaceMember(userID: userID)
            )
        )
        return try await applyWorkspaceCommandResult(
            result,
            workspaceID: workspaceID,
            preserveExistingRole: true
        )
    }

    public func clearError() {
        errorMessage = nil
    }

    // MARK: - Workspace lifecycle

    private func nextGeneration() -> UInt64 {
        workspaceGeneration &+= 1
        return workspaceGeneration
    }

    private func loadWorkspaceList() async throws -> [Workspace] {
        let loaded = try await client.listWorkspaces()
        return loaded
            .map { value in
                var workspace = value
                if workspace.colorHex.isEmpty {
                    workspace.colorHex = "#8E8E93"
                }
                workspace.role = value.role
                return workspace
            }
            .sorted { lhs, rhs in
                if lhs.kind != rhs.kind { return lhs.kind == .personal }
                if lhs.name != rhs.name { return lhs.name < rhs.name }
                return lhs.id < rhs.id
            }
    }

    private func chooseInitialWorkspace(from values: [Workspace]) -> Workspace {
        if let saved = selectionStore.selectedWorkspaceID(actorID: client.actorID),
           let match = values.first(where: { $0.id == saved }) {
            return match
        }
        if let personal = values.first(where: { $0.kind == .personal }) {
            selectionStore.save(workspaceID: personal.id, actorID: client.actorID)
            return personal
        }
        return values[0]
    }

    private func transition(
        to workspaceID: String,
        generation: UInt64,
        isInitial: Bool
    ) async {
        guard let workspace = workspaces.first(where: { $0.id == workspaceID }) else {
            return
        }
        isSwitchingWorkspace = true
        if !isInitial {
            archiveCurrentContext()
            clearVisibleWorkspaceState()
        }
        currentWorkspaceID = workspaceID
        selectionStore.save(workspaceID: workspaceID, actorID: client.actorID)
        isWorkspaceGuidePresented = false

        do {
            let loaded = try await loadProjects(for: workspace)
            guard generation == workspaceGeneration,
                  currentWorkspaceID == workspaceID
            else { return }
            projects = loaded
            restoreTabs(for: workspace, projects: loaded, isInitial: isInitial)
            configureGitHubImportFlow()
            persistWorkspace()
            if let activeTabID {
                await ensureModel(for: tabs.first(where: { $0.id == activeTabID }), generation: generation)
            }
            guard generation == workspaceGeneration, currentWorkspaceID == workspaceID else { return }
            await refreshGitHubBindings()
            guard generation == workspaceGeneration else { return }
            startGitHubMonitor()
        } catch {
            guard generation == workspaceGeneration else { return }
            if isWorkspacePermissionFailure(error) {
                await handleWorkspacePermissionRevocation(error)
            } else {
                errorMessage = error.localizedDescription
            }
        }
        if generation == workspaceGeneration {
            isSwitchingWorkspace = false
            updatePersonalOnboardingPresentation()
            updateWorkspaceGuidePresentation()
        }
    }

    private func updateWorkspaceGuidePresentation() {
        refreshWorkspaceGuideProgress()
        guard currentWorkspace?.kind == .personal,
              !shouldPresentPersonalOnboarding,
              !guideStore.hasSeenChecklist(actorID: client.actorID)
        else {
            if shouldPresentPersonalOnboarding || currentWorkspace?.kind != .personal {
                isWorkspaceGuidePresented = false
            }
            return
        }
        isWorkspaceGuidePresented = true
    }

    private func refreshWorkspaceGuideProgress() {
        let progress = guideStore.progress(actorID: client.actorID)
        guideCompletedTopics = progress.completedTopics
        dismissedWorkspaceGuideTips = progress.dismissedSurfaces
    }

    private func updatePersonalOnboardingPresentation() {
        guard currentWorkspace?.kind == .personal,
              canEditCurrentWorkspace,
              !onboardingStore.hasCompleted(actorID: client.actorID)
        else {
            shouldPresentPersonalOnboarding = false
            return
        }
        shouldPresentPersonalOnboarding = true
    }

    private func switchToAccessibleWorkspace(
        _ workspace: Workspace,
        message: String?
    ) async {
        let generation = nextGeneration()
        await transition(to: workspace.id, generation: generation, isInitial: false)
        if let message, generation == workspaceGeneration {
            errorMessage = message
        }
    }

    private func archiveCurrentContext() {
        guard let workspaceID = currentWorkspaceID else { return }
        let records = tabs.map {
            WorkspaceTabRecord(
                id: $0.id,
                projectID: $0.projectID,
                projectName: $0.utilityKind?.title(for: currentWorkspace?.kind) ?? $0.projectName,
                utilityKind: $0.utilityKind
            )
        }
        let personalHomeVersion = currentWorkspace?.kind == .personal ? 1 : nil
        contexts[workspaceID] = StoredWorkspaceContext(
            tabs: records,
            activeTabID: activeTabID,
            personalHomeVersion: personalHomeVersion
        )
        preferencesStore.save(
            WorkspacePreferences(
                tabs: records,
                activeTabID: activeTabID,
                personalHomeVersion: personalHomeVersion
            ),
            workspaceID: workspaceID
        )

        var drafts: [UUID: TaskDraft] = [:]
        for tab in tabs {
            if let draft = tab.model?.editorDraft {
                drafts[tab.id] = draft
            }
        }
        preservedDrafts[workspaceID] = drafts.isEmpty ? nil : drafts
    }

    private func clearVisibleWorkspaceState() {
        gitHubMonitorTask?.cancel()
        gitHubMonitorTask = nil
        projects = []
        tabs = []
        activeTabID = nil
        pendingPersonalViewMode = nil
        personalWorkLoadGeneration &+= 1
        personalSnapshotCache = [:]
        personalWorkSnapshots = []
        personalWorkModel = nil
        personalWorkListSession = nil
        isLoadingPersonalWork = false
        personalWorkLoadMessage = nil
        isRefreshingGitHub = false
        gitHubImportFlow.configure(workspaceID: nil, projects: [])
    }

    private func restoreTabs(
        for workspace: Workspace,
        projects loaded: [ProjectSummary],
        isInitial: Bool
    ) {
        let loadedByID = Dictionary(uniqueKeysWithValues: loaded.map { ($0.id, $0) })
        let isPersonalWorkspace = workspace.kind == .personal && !workspace.isLegacyCompatibility
        let stored: WorkspacePreferences?
        if let context = contexts[workspace.id] {
            stored = WorkspacePreferences(
                tabs: context.tabs,
                activeTabID: context.activeTabID,
                personalHomeVersion: context.personalHomeVersion
            )
        } else if let saved = preferencesStore.load(workspaceID: workspace.id) {
            stored = saved
        } else if let legacy = preferencesStore.load(),
                  workspace.isLegacyCompatibility || legacy.tabs.contains(where: { record in
                      guard let projectID = record.projectID else { return false }
                      return loadedByID[projectID] != nil
                  }) {
            stored = legacy
        } else {
            stored = nil
        }

        var seenProjectIDs = Set<String>()
        var seenUtilityKinds = Set<WorkspaceUtilityTabKind>()
        var restored: [ProjectTabSession] = []

        for record in stored?.tabs ?? [] {
            if let utilityKind = record.utilityKind {
                guard !seenUtilityKinds.contains(utilityKind) else { continue }
                seenUtilityKinds.insert(utilityKind)
                restored.append(
                    ProjectTabSession(
                        id: record.id,
                        workspaceID: workspace.id,
                        utilityKind: utilityKind
                    )
                )
            } else if let projectID = record.projectID {
                guard !seenProjectIDs.contains(projectID) else { continue }
                seenProjectIDs.insert(projectID)
                if let project = loadedByID[projectID] {
                    if isPersonalWorkspace && project.role == nil {
                        continue
                    }
                    restored.append(
                        ProjectTabSession(
                            id: record.id,
                            workspaceID: workspace.id,
                            project: project
                        )
                    )
                } else {
                    if isPersonalWorkspace {
                        continue
                    }
                    workListPreferencesStore.remove(
                        tabID: record.id,
                        projectID: projectID,
                        workspaceID: workspace.id
                    )
                    if workspace.isLegacyCompatibility {
                        workListPreferencesStore.remove(
                            tabID: record.id,
                            projectID: projectID
                        )
                    }
                    restored.append(
                        ProjectTabSession(
                            id: record.id,
                            workspaceID: workspace.id,
                            project: ProjectSummary(
                                id: projectID,
                                name: record.projectName,
                                code: "UNAVAILABLE",
                                colorHex: "#8E8E93",
                                timeZone: "UTC",
                                memberIDs: [],
                                revision: 0,
                                workspaceID: workspace.id
                            ),
                            state: .unavailable("项目不存在或当前用户无权访问。")
                        )
                    )
                }
            } else {
                restored.append(
                    ProjectTabSession(
                        id: record.id,
                        workspaceID: workspace.id,
                        state: .launcher
                    )
                )
            }
        }

        var personalHomeTabID: UUID?
        if isPersonalWorkspace, (stored?.personalHomeVersion ?? 0) < 1 {
            if let existingLauncher = restored.first(where: { $0.state == .launcher }) {
                personalHomeTabID = existingLauncher.id
            } else {
                let launcher = ProjectTabSession(workspaceID: workspace.id, state: .launcher)
                restored.insert(launcher, at: 0)
                personalHomeTabID = launcher.id
            }
        }

        if restored.isEmpty {
            if isPersonalWorkspace {
                let launcher = ProjectTabSession(workspaceID: workspace.id, state: .launcher)
                restored = [launcher]
                personalHomeTabID = launcher.id
            } else if let first = preferredProject(in: loaded, workspace: workspace) {
                restored = [
                    ProjectTabSession(workspaceID: workspace.id, project: first),
                ]
            } else {
                restored = [
                    ProjectTabSession(workspaceID: workspace.id, state: .launcher),
                ]
            }
        }

        tabs = restored
        let candidateActive = personalHomeTabID ?? stored?.activeTabID
        if let candidateActive, restored.contains(where: { $0.id == candidateActive }) {
            activeTabID = candidateActive
        } else {
            activeTabID = restored.first?.id
        }
        _ = isInitial
    }

    private func preferredProject(
        in projects: [ProjectSummary],
        workspace: Workspace
    ) -> ProjectSummary? {
        if workspace.isLegacyCompatibility {
            return projects.first
        }
        return projects.first(where: { $0.role != nil }) ?? nil
    }

    private func loadProjects(for workspace: Workspace) async throws -> [ProjectSummary] {
        var loaded: [ProjectSummary]
        if workspace.isLegacyCompatibility {
            loaded = try await client.projects()
        } else {
            do {
                loaded = try await client.listWorkspaceProjects(workspaceID: workspace.id)
            } catch let error as KshiftClientError where error.isWorkspaceAPIUnavailable {
                loaded = try await client.projects()
            }
        }
        loaded = loaded.map { project in
            var mapped = project
            if mapped.workspaceID == nil {
                mapped.workspaceID = workspace.id
            }
            return mapped
        }
        return loaded
    }

    private func configureGitHubImportFlow() {
        let workspaceID = currentWorkspaceID
        let shouldProvisionWorkspaceProject = currentWorkspace?.isLegacyCompatibility != true
        let provisioner: (@MainActor (String, String, String) async throws -> ProjectSummary)?
        if shouldProvisionWorkspaceProject {
            provisioner = { [weak self] name, timeZone, targetWorkspaceID in
                guard let self else {
                    throw KshiftClientError.ffiUnavailable("工作区状态已释放。")
                }
                return try await self.client.createProject(
                    name: name,
                    timeZone: timeZone,
                    workspaceID: targetWorkspaceID
                )
            }
        } else {
            provisioner = nil
        }
        gitHubImportFlow.configure(
            workspaceID: workspaceID,
            projects: projects,
            provisionProject: provisioner
        )
    }

    // MARK: - Project models

    private func ensureModel(
        for tab: ProjectTabSession?,
        generation: UInt64? = nil
    ) async {
        guard let tab,
              let projectID = tab.projectID,
              tab.workspaceID == nil || tab.workspaceID == currentWorkspaceID,
              tab.model == nil,
              tab.state != .loading
        else { return }
        guard let project = project(withID: projectID) else {
            tab.markUnavailable("项目不存在或当前用户无权访问：\(projectID)")
            return
        }
        tab.markLoading()
        tab.updateProjectMetadata(project)

        let model = tabModelFactory(currentWorkspaceID ?? "", tab.id, projectID)
        await model.bootstrap(preferredProjectID: projectID)
        if let generation, generation != workspaceGeneration { return }
        guard currentWorkspaceID == tab.workspaceID || tab.workspaceID == nil,
              tabs.contains(where: { $0 === tab }),
              tab.projectID == projectID
        else { return }

        if model.snapshot?.project.id == projectID {
            tab.attach(
                model: model,
                workListPreferencesStore: workListPreferencesStore
            )
            if let draft = preservedDrafts[tab.workspaceID ?? currentWorkspaceID ?? ""]?[tab.id] {
                model.editorDraft = draft
            }
        } else if currentWorkspace?.isLegacyCompatibility != true,
                  project.role == nil,
                  let remote = model.lastLoadError?.remoteError,
                  remote.isPermissionDenied {
            tab.markRestricted(
                "未加入项目。服务端响应：\(remote.errorDescription ?? remote.message)"
            )
        } else if let remote = model.lastLoadError?.remoteError,
                  remote.isPermissionDenied {
            tab.markUnavailable("服务端拒绝访问该项目：\(remote.errorDescription ?? remote.message)")
        } else {
            tab.markUnavailable(model.errorMessage ?? "项目加载失败。")
        }
        persistWorkspace()
    }

    private func handleGitHubImport(_ outcome: GitHubRepositoryImportOutcome) async {
        var imported = outcome.project
        if imported.workspaceID == nil {
            imported.workspaceID = currentWorkspaceID
        }
        guard currentWorkspaceID == nil || imported.workspaceID == currentWorkspaceID else {
            errorMessage = "GitHub 导入完成，但项目不属于当前工作区。"
            return
        }
        if let existing = projects.first(where: { $0.id == imported.id }) {
            imported.role = imported.role ?? existing.role
            if !projects.contains(where: { $0.id == imported.id }) {
                projects.append(imported)
            }
        } else {
            projects.append(imported)
        }
        if let index = projects.firstIndex(where: { $0.id == imported.id }) {
            projects[index].githubBinding = outcome.binding
        }
        applyGitHubSync(
            projectID: imported.id,
            binding: outcome.binding,
            snapshot: nil
        )
        await openProject(imported, behavior: .currentTab)
        await refreshGitHubBindings()
        // Refresh authoritative project roles without triggering another sync
        // poll, so the imported tab can still surface its initial backfill
        // state instead of being collapsed to a fresh state too early.
        await refreshProjects(refreshGitHub: false)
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
            tab.updateGitHubSync(binding: binding, snapshot: snapshot)
        }
    }

    private func startGitHubMonitor() {
        guard gitHubMonitorTask == nil else { return }
        let generation = workspaceGeneration
        gitHubMonitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(8))
                guard let self else { return }
                let isCurrent = await MainActor.run {
                    self.workspaceGeneration == generation
                }
                guard isCurrent else { return }
                await self.refreshGitHubBindings()
            }
        }
    }

    private func persistWorkspace() {
        guard let workspaceID = currentWorkspaceID else { return }
        let preferences = WorkspacePreferences(
            tabs: tabs.map {
                WorkspaceTabRecord(
                    id: $0.id,
                    projectID: $0.projectID,
                    projectName: $0.utilityKind?.title(for: currentWorkspace?.kind) ?? $0.projectName,
                    utilityKind: $0.utilityKind
                )
            },
            activeTabID: activeTabID,
            personalHomeVersion: currentWorkspace?.kind == .personal ? 1 : nil
        )
        preferencesStore.save(preferences, workspaceID: workspaceID)
        if currentWorkspace?.isLegacyCompatibility == true {
            preferencesStore.save(preferences)
        }
    }

    private var hasUnsavedDrafts: Bool {
        tabs.contains(where: { $0.model?.editorDraft != nil })
    }

    // MARK: - Workspace command application

    private func applyWorkspaceCommandResult(
        _ result: WorkspaceCommandResult,
        workspaceID: String,
        preserveExistingRole: Bool
    ) async throws -> Workspace {
        let existing = workspaces.first(where: { $0.id == workspaceID })
        var updated = result.workspace
        updated.role = preserveExistingRole ? existing?.role : nil
        if let index = workspaces.firstIndex(where: { $0.id == workspaceID }) {
            workspaces[index] = updated
        } else {
            workspaces.append(updated)
        }
        workspaces = workspaces.sorted { lhs, rhs in
            if lhs.kind != rhs.kind { return lhs.kind == .personal }
            if lhs.name != rhs.name { return lhs.name < rhs.name }
            return lhs.id < rhs.id
        }
        await refreshWorkspaceListAfterMutation(result: result)
        return workspaces.first(where: { $0.id == workspaceID }) ?? updated
    }

    private func refreshWorkspaceListAfterMutation(result: WorkspaceCommandResult) async {
        if let loaded = try? await loadWorkspaceList(), !loaded.isEmpty {
            workspaces = loaded
            if let currentWorkspaceID,
               !loaded.contains(where: { $0.id == currentWorkspaceID }),
               let personal = loaded.first(where: { $0.kind == .personal }) {
                await switchToAccessibleWorkspace(personal, message: "当前工作区已不可访问，已返回个人工作区。")
            }
        } else if let index = workspaces.firstIndex(where: { $0.id == result.workspace.id }) {
            workspaces[index].version = result.workspaceVersion
            workspaces[index].name = result.workspace.name
            workspaces[index].colorHex = result.workspace.colorHex
        }
    }

    private func isWorkspacePermissionFailure(_ error: Error) -> Bool {
        guard let clientError = error as? KshiftClientError,
              let remote = clientError.remoteError
        else { return false }
        return remote.isPermissionDenied || remote.isUnauthenticated
    }

    private func handleWorkspaceLoadFailure(_ error: Error) {
        if isWorkspacePermissionFailure(error) {
            clearVisibleWorkspaceState()
            currentWorkspaceID = nil
            errorMessage = "服务端拒绝了工作区访问：\(error.localizedDescription)。请重新加载工作区或重新认证。"
        } else {
            errorMessage = error.localizedDescription
        }
    }

    private func handleWorkspacePermissionRevocation(_ error: Error) async {
        let oldWorkspaceID = currentWorkspaceID
        let message = "服务端已撤销或拒绝当前工作区访问：\(error.localizedDescription)。已返回仍可访问的个人工作区。"
        clearVisibleWorkspaceState()
        currentWorkspaceID = nil
        if let oldWorkspaceID {
            contexts.removeValue(forKey: oldWorkspaceID)
            preservedDrafts.removeValue(forKey: oldWorkspaceID)
        }
        do {
            let loaded = try await loadWorkspaceList()
            workspaces = loaded
            guard !loaded.isEmpty else {
                currentWorkspaceID = nil
                isSwitchingWorkspace = false
                errorMessage = "服务端已撤销工作区访问，当前账户没有可访问的工作区。"
                return
            }
            let target = chooseInitialWorkspace(from: loaded)
            selectionStore.save(workspaceID: target.id, actorID: client.actorID)
            let generation = nextGeneration()
            await transition(to: target.id, generation: generation, isInitial: false)
            if generation == workspaceGeneration {
                errorMessage = message
            }
        } catch {
            currentWorkspaceID = nil
            isSwitchingWorkspace = false
            errorMessage = "服务端已撤销工作区访问，重新加载工作区失败：\(error.localizedDescription)"
        }
    }
}
