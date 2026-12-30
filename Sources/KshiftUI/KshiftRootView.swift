import KshiftCore
import KshiftPresentation
import SwiftUI

public struct KshiftRootView: View {
    @ObservedObject private var workspace: WorkspaceModel
    @State private var adaptiveLayoutState: KshiftAdaptiveLayoutState
    private let onAdaptiveLayoutModeChange: ((KshiftAdaptiveLayoutMode) -> Void)?
    @Environment(\.horizontalSizeClass) private var systemHorizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(KshiftAppearancePreferences.themeModeKey) private var themeModeRaw = KshiftThemeMode.system.rawValue
    @AppStorage(KshiftAppearancePreferences.accentColorKey) private var accentColorRaw = KshiftAccentColor.system.rawValue
    @AppStorage(KshiftAppearancePreferences.languageKey) private var languageRaw = KshiftAppLanguage.system.rawValue

    public init(
        model: WorkspaceModel,
        initialAdaptiveLayoutMode: KshiftAdaptiveLayoutMode = .desktop,
        onAdaptiveLayoutModeChange: ((KshiftAdaptiveLayoutMode) -> Void)? = nil
    ) {
        self.workspace = model
        self.onAdaptiveLayoutModeChange = onAdaptiveLayoutModeChange
        _adaptiveLayoutState = State(
            initialValue: KshiftAdaptiveLayoutState(mode: initialAdaptiveLayoutMode)
        )
    }

    public var body: some View {
        GeometryReader { proxy in
            let mode = adaptiveLayoutState.resolvedMode(
                forWidth: Double(proxy.size.width),
                systemCompactOverride: systemCompactOverride
            )
            rootContent(mode: mode)
                .mobileWindowHost(enabled: mode == .mobile && workspace.platform.platform == .macOS)
                .environment(\.horizontalSizeClass, mode.usesCompactLayout ? .compact : .regular)
                .environment(\.kshiftAdaptiveLayoutMode, mode)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .onAppear {
                    synchronizeAdaptiveLayout(width: Double(proxy.size.width))
                }
                .onChange(of: proxy.size.width) { _, width in
                    synchronizeAdaptiveLayout(width: Double(width))
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Kshift 自适应壳层")
                .accessibilityValue(mode == .mobile ? "移动模式" : "桌面模式")
                .accessibilityIdentifier("adaptive-shell-\(mode.rawValue)")
        }
    }

    private func rootContent(mode: KshiftAdaptiveLayoutMode) -> some View {
        Group {
            if workspace.shouldPresentPersonalOnboarding {
                PersonalWorkspaceOnboardingView(workspace: workspace)
            } else if mode == .mobile {
                MobileShellView(workspace: workspace)
            } else {
                workspaceShell(mode: mode)
            }
        }
        .preferredColorScheme(KshiftThemeMode(rawValue: themeModeRaw)?.colorScheme)
        .tint(KshiftAccentColor(rawValue: accentColorRaw)?.color ?? .accentColor)
        .environment(\.locale, KshiftAppLanguage(rawValue: languageRaw)?.locale ?? .current)
        .task {
            workspace.updateController.activateAutomaticChecks()
            await workspace.bootstrap()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Swift.Task {
                await workspace.refreshForReconnect()
                await workspace.updateController.checkIfDue()
            }
        }
        .mobileAlert("操作失败", isPresented: Binding(
            get: { workspace.errorMessage != nil },
            set: { if !$0 { workspace.clearError() } }
        )) {
            MobileActionButton("关闭", role: .cancel) { workspace.clearError() }
        } message: {
            Text(workspace.errorMessage ?? "")
        }
        .mobileConfirmationDialog(
            "切换工作区？",
            isPresented: Binding(
                get: { workspace.pendingWorkspaceSwitchID != nil },
                set: { if !$0 { workspace.cancelPendingWorkspaceSwitch() } }
            ),
            titleVisibility: .visible
        ) {
            MobileActionButton("留在当前工作区", role: .cancel) {
                workspace.cancelPendingWorkspaceSwitch()
            }
            MobileActionButton("保留草稿并切换") {
                guard let performSwitch = workspace.takePendingWorkspaceSwitch() else { return }
                Swift.Task { await performSwitch() }
            }
        } message: {
            Text(workspace.pendingWorkspaceSwitchMessage ?? "当前工作区有未保存草稿。")
        }
    }

    private func workspaceShell(mode: KshiftAdaptiveLayoutMode) -> some View {
        VStack(spacing: 0) {
            if !usesFullHeightMacShell(mode: mode),
               workspace.platform.platform == .macOS,
               mode == .desktop,
               !workspace.hasNoAccessibleWorkspaces {
                HStack(spacing: 8) {
                    WorkspaceSwitcherButton(workspace: workspace, style: .macSidebar)
                        .frame(maxWidth: 300)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(.bar)
                .overlay(alignment: .bottom) {
                    Divider().opacity(0.6)
                }
            }
            if !usesFullHeightMacShell(mode: mode) {
                ProjectTabBar(workspace: workspace)
            }
            if !usesFullHeightMacShell(mode: mode),
               let tab = workspace.activeTab,
               let binding = tab.githubBinding,
               shouldShowGitHubBanner(binding: binding, sync: tab.githubSync) {
                GitHubSyncStatusBanner(workspace: workspace, tab: tab)
            }

            if workspace.isSwitchingWorkspace || (workspace.isBootstrapping && workspace.activeTab == nil) {
                ProgressView("正在加载 \(workspace.currentWorkspace?.name ?? "工作区")…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("workspace-loading")
            } else if workspace.hasNoAccessibleWorkspaces {
                WorkspaceAccessRecoveryView(workspace: workspace)
            } else if let tab = workspace.activeTab {
                WorkspaceTabContentView(workspace: workspace, tab: tab)
                    .id(tab.id)
            } else {
                ContentUnavailableView {
                    Label("当前工作区没有打开的项目", systemImage: "rectangle.stack.badge.plus")
                } description: {
                    Text("切换到其他工作区，或在当前工作区创建项目、从 GitHub 导入。")
                } actions: {
                    Button("打开项目启动器") {
                        workspace.openLauncherInNewTab()
                    }
                    .accessibilityIdentifier("open-project-launcher")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(
            .top,
            usesMacFallbackTitlebarPadding(mode: mode)
                ? MacWorkspaceShellMetrics.titlebarHeight
                : 0
        )
    }

    private var systemCompactOverride: Bool {
        workspace.platform.platform == .iOS && systemHorizontalSizeClass == .compact
    }

    private func synchronizeAdaptiveLayout(width: Double) {
        let transition = adaptiveLayoutState.update(
            width: width,
            systemCompactOverride: systemCompactOverride
        )
        guard transition.didChange else { return }
        onAdaptiveLayoutModeChange?(transition.currentMode)
    }

    private func usesFullHeightMacShell(mode: KshiftAdaptiveLayoutMode) -> Bool {
        mode == .desktop
            && workspace.platform.platform == .macOS
            && workspace.activeTab != nil
    }

    private func usesMacFallbackTitlebarPadding(mode: KshiftAdaptiveLayoutMode) -> Bool {
        mode == .desktop
            && workspace.platform.platform == .macOS
            && !usesFullHeightMacShell(mode: mode)
    }
}

private func shouldShowGitHubBanner(
    binding: GitHubBindingSummary,
    sync: GitHubSyncSnapshot?
) -> Bool {
    if !binding.permissionAllowed { return true }
    switch sync?.binding.freshness ?? binding.freshness {
    case .backfilling, .stale, .unauthorized, .error: return true
    case .fresh, .disabled, .unknown: return false
    }
}

private struct GitHubSyncStatusBanner: View {
    @ObservedObject var workspace: WorkspaceModel
    @ObservedObject var tab: ProjectTabSession

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.callout.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                if let sync = tab.githubSync, sync.binding.freshness == .backfilling {
                    ProgressView(value: sync.completionFraction)
                        .progressViewStyle(.linear)
                        .frame(maxWidth: 360)
                }
            }
            Spacer()
            if !(tab.githubBinding?.permissionAllowed ?? true) {
                Button("重新授权") {
                    workspace.openLauncherInNewTab()
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("github-sync-reauthorize")
            } else if tab.githubBinding?.freshness != .backfilling {
                Button("立即对账") {
                    Swift.Task { await workspace.reconcileGitHub(tab) }
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("github-sync-reconcile")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(color.opacity(0.09))
        .overlay(alignment: .bottom) { Divider() }
    }

    private var freshness: GitHubSyncFreshness {
        if tab.githubBinding?.permissionAllowed == false { return .unauthorized }
        return tab.githubSync?.binding.freshness ?? tab.githubBinding?.freshness ?? .unknown
    }

    private var title: String {
        switch freshness {
        case .backfilling:
            if let sync = tab.githubSync {
                return "首次回填 \(sync.completedStreams)/\(sync.totalStreams)"
            }
            return "等待首次回填"
        case .stale: return "GitHub 同步已过期"
        case .unauthorized: return "GitHub 授权需要恢复"
        case .error: return "GitHub 同步失败"
        case .fresh: return "GitHub 已同步"
        case .disabled: return "GitHub 同步已停用"
        case .unknown: return "GitHub 同步状态未知"
        }
    }

    private var detail: String {
        let repository = tab.repositoryFullName ?? "GitHub Repository"
        let pending = tab.githubPendingCount > 0
            ? " · \(tab.githubPendingCount) 个 checkpoint 待完成"
            : ""
        let error = tab.githubBinding?.errorSummary
            ?? tab.githubSync?.lastErrorSummary
        return "\(repository)\(pending)\(error.map { " · \($0)" } ?? "")"
    }

    private var symbol: String {
        switch freshness {
        case .backfilling: "arrow.triangle.2.circlepath"
        case .stale: "clock.badge.exclamationmark"
        case .unauthorized: "person.badge.key"
        case .error: "exclamationmark.triangle"
        case .fresh: "checkmark.circle"
        case .disabled: "pause.circle"
        case .unknown: "questionmark.circle"
        }
    }

    private var color: Color {
        switch freshness {
        case .backfilling: .blue
        case .stale, .unauthorized: .orange
        case .error: .red
        case .fresh: .green
        case .disabled, .unknown: .secondary
        }
    }
}

private struct WorkspaceTabContentView: View {
    @ObservedObject var workspace: WorkspaceModel
    @ObservedObject var tab: ProjectTabSession
    @StateObject private var launcherState: ProjectLauncherState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    init(workspace: WorkspaceModel, tab: ProjectTabSession) {
        _workspace = ObservedObject(wrappedValue: workspace)
        _tab = ObservedObject(wrappedValue: tab)
        _launcherState = StateObject(
            wrappedValue: ProjectLauncherState(workspace: workspace)
        )
    }

    var body: some View {
        if tab.utilityKind != nil {
            utilityTabBody
        } else if workspace.currentWorkspace?.kind == .personal,
                  workspace.pendingPersonalViewMode != nil,
                  let personalModel = workspace.personalWorkModel,
                  let personalSession = workspace.personalWorkListSession {
            ProjectWorkspaceContentView(
                model: personalModel,
                workspace: workspace,
                workListSession: personalSession
            )
        } else if workspace.platform.platform == .macOS && !hasReadyWorkspace {
            MacWorkspaceLauncherShell(workspace: workspace) {
                nonReadyDetail
            }
        } else {
            tabContent
        }
    }

    @ViewBuilder
    private var utilityTabBody: some View {
        if let utilityKind = tab.utilityKind {
            if workspace.platform.platform == .macOS {
                MacWorkspaceLauncherShell(workspace: workspace) {
                    utilityTabContent(utilityKind)
                }
            } else if horizontalSizeClass == .regular {
                NavigationSplitView {
                    MacWorkspaceLauncherSidebarView(workspace: workspace)
                        .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 310)
                } detail: {
                    utilityTabContent(utilityKind)
                }
                .navigationSplitViewStyle(.balanced)
            } else {
                utilityTabContent(utilityKind)
            }
        }
    }

    @ViewBuilder
    private func utilityTabContent(_ utilityKind: WorkspaceUtilityTabKind) -> some View {
        switch utilityKind {
        case .settings:
            KshiftAppSettingsView(
                workspace: workspace,
                title: utilityKind.title(for: workspace.currentWorkspace?.kind),
                embeddedInTab: true,
                onOpenWorkspaceManagement: {
                    workspace.openUtilityTab(.workspaceManagement)
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .workspaceManagement:
            WorkspaceManagementView(
                workspace: workspace,
                workspaceID: workspace.currentWorkspaceID,
                embeddedInTab: true
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch tab.state {
        case .launcher:
            VStack(spacing: 0) {
                if workspace.currentWorkspace?.kind == .personal {
                    WorkspaceGuideTipBar(
                        workspace: workspace,
                        surface: .personalLauncher
                    )
                }

                ProjectLauncherView(
                    workspace: workspace,
                    launcherState: launcherState,
                    context: .tab
                )
            }
        case .idle, .loading:
            ProgressView("正在加载 \(tab.projectName)…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready:
            if let model = tab.model, let workListSession = tab.workListSession {
                ProjectWorkspaceContentView(
                    model: model,
                    workspace: workspace,
                    workListSession: workListSession
                )
            } else {
                unavailableView("项目已标记为就绪，但缺少工作区状态。")
            }
        case let .restricted(message):
            restrictedProjectView(message)
        case let .unavailable(message):
            unavailableView(message)
        case let .failed(message):
            unavailableView(message)
        }
    }

    @ViewBuilder
    private var nonReadyDetail: some View {
        VStack(spacing: 0) {
            if let binding = tab.githubBinding,
               shouldShowGitHubBanner(binding: binding, sync: tab.githubSync) {
                GitHubSyncStatusBanner(workspace: workspace, tab: tab)
            }

            tabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var hasReadyWorkspace: Bool {
        guard case .ready = tab.state else { return false }
        return tab.model != nil && tab.workListSession != nil
    }

    private func restrictedProjectView(_ message: String) -> some View {
        ContentUnavailableView {
            Label("未加入项目", systemImage: "lock.fill")
        } description: {
            Text(message)
        } actions: {
            Button("重新检查访问权限") {
                Swift.Task { await workspace.retry(tab) }
            }
            .accessibilityIdentifier("project-access-retry")
            Button("返回项目启动器") {
                workspace.openLauncherInNewTab()
            }
            .accessibilityIdentifier("project-access-launcher")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("project-access-restricted")
    }

    private func unavailableView(_ message: String) -> some View {
        ContentUnavailableView {
            Label("无法打开项目", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button("重试") {
                Swift.Task { await workspace.retry(tab) }
            }
            .accessibilityIdentifier("project-access-retry")
            Button("关闭 Tab") {
                Swift.Task { await workspace.closeTab(tab.id) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("project-access-unavailable")
    }
}

private struct WorkspaceAccessRecoveryView: View {
    @ObservedObject var workspace: WorkspaceModel

    var body: some View {
        VStack(spacing: 18) {
            WorkspaceSwitcherButton(workspace: workspace, style: .sidebar)
                .frame(maxWidth: 320)
            ContentUnavailableView {
                Label("没有可访问的工作区", systemImage: "person.2.slash")
            } description: {
                Text(workspace.errorMessage ?? "服务端没有返回可访问的工作区。请重新加载，或联系工作区所有者。")
            } actions: {
                Button("重新加载工作区") {
                    Swift.Task { await workspace.refreshWorkspaces() }
                }
                .accessibilityIdentifier("workspace-reload")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("workspace-access-recovery")
    }
}

struct ProjectWorkspaceContentView: View {
    @ObservedObject private var model: AppModel
    @ObservedObject private var workspace: WorkspaceModel
    @ObservedObject private var workListSession: WorkListSession
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.kshiftForcedDynamicTypeSize) private var forcedDynamicTypeSize
    @State private var isShowingFilters = false
    @State private var isShowingProjectAudit = false
    @State private var isShowingPlanDepth = false
    @Environment(\.kshiftWorkflowCockpitDemoEnabled) private var showsWorkflowCockpitDemo
    @Environment(\.kshiftWorkflowCockpitLiveProvider) private var workflowLiveProvider
    @Environment(\.kshiftWorkflowCockpitReadProvider) private var workflowReadProvider
    @State private var isShowingWorkflowCockpit = false
    @State private var workflowHostSize = CGSize(width: 940, height: 620)

    init(
        model: AppModel,
        workspace: WorkspaceModel,
        workListSession: WorkListSession
    ) {
        self.model = model
        self.workspace = workspace
        self.workListSession = workListSession
    }

    private var makeWorkflowBoundary: ((String, UUID) -> any WorkflowCockpitReadBoundary)? {
        if usesPlannerWorkflowEntry {
            return workflowReadProvider.map { provider in { provider.readOnlyWorkflowCockpit(projectID: $0, workflowID: $1) } }
        }
        if let workflowLiveProvider { return { workflowLiveProvider.workflowCockpit(projectID: $0, workflowID: $1) } }
        return nil
    }

    private var workflowProjectID: String? {
        guard !model.isReadOnlyAggregate,
              let id = model.snapshot?.project.id,
              model.selectedProjectID == id
        else { return nil }
        return id
    }

    private var isPersonalAggregate: Bool {
        model.isReadOnlyAggregate
            && workspace.currentWorkspace?.kind == .personal
            && workspace.pendingPersonalViewMode != nil
    }

    private var workflowEntryTitle: String? {
        guard workflowProjectID != nil else { return nil }
        if makeWorkflowBoundary != nil { return "交付链路" }
        return showsWorkflowCockpitDemo ? "交付链路样例" : nil
    }

    private var usesPlannerWorkflowEntry: Bool { model.platformCapabilities.platform == .iOS }
    private var usesFullHeightMacShell: Bool {
        model.platformCapabilities.platform == .macOS && horizontalSizeClass == .regular
    }

    private var showsSystemWindowToolbar: Bool {
        !usesFullHeightMacShell && model.platformCapabilities.platform != .macOS
    }

    var body: some View {
        identifiedRootContent
        .environment(
            \.workspaceGuideRecorder,
            { topic in workspace.recordWorkspaceGuideTopic(topic) }
        )
        .modifier(KshiftPlannerDynamicTypeSizeModifier(forcedSize: forcedDynamicTypeSize))
        .modifier(
            WorkspaceSearchModifier(
                text: $model.searchText,
                isEnabled: showsSystemWindowToolbar && model.viewMode != .workList
            )
        )
        .toolbar {
            if showsSystemWindowToolbar, !usesPlannerWorkflowEntry, let workflowEntryTitle {
                ToolbarItem(placement: .secondaryAction) {
                    Button {
                        isShowingWorkflowCockpit = true
                    } label: {
                        Label(workflowEntryTitle, systemImage: "point.3.connected.trianglepath.dotted")
                    }
                    .help(workflowEntryTitle)
                    .keyboardShortcut("w", modifiers: [.command, .option])
                    .accessibilityIdentifier("workflow-open")
                }
            }
            if showsSystemWindowToolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Picker("视图", selection: $model.viewMode) {
                        ForEach(PlannerViewMode.allCases) { mode in
                            Label(mode.title, systemImage: mode.symbol)
                                .tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel("规划视图")
                }

                ToolbarSpacer(.fixed)

                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        isShowingFilters.toggle()
                    } label: {
                        Label("筛选", systemImage: model.filter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    }
                    .labelStyle(.iconOnly)
                    .popover(isPresented: $isShowingFilters, arrowEdge: .bottom) {
                        FilterPopover(model: model)
                    }
                    .help("筛选任务")
                    .accessibilityIdentifier("workspace-filter-button")

                    Button {
                        Swift.Task { await model.refresh() }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    .labelStyle(.iconOnly)
                    .help("刷新共享快照")
                    .accessibilityIdentifier("workspace-refresh-button")

                    if !model.isReadOnlyAggregate {
                        Button {
                            isShowingProjectAudit = true
                        } label: {
                            Label("审计", systemImage: "clock.arrow.circlepath")
                        }
                        .labelStyle(.iconOnly)
                        .help("查看项目审计")
                        .accessibilityIdentifier("project-audit")
                    }
                }

                if !model.isReadOnlyAggregate {
                    ToolbarSpacer(.fixed)

                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            model.presentNewTaskForCurrentView(assigneeIDs: [])
                        } label: {
                            Label("新建任务", systemImage: "plus")
                                .foregroundStyle(Color.accentColor)
                        }
                        .labelStyle(.iconOnly)
                        .tint(Color.accentColor)
                        .taskEditorPopover(
                            model: model,
                            draft: newTaskDraftBinding,
                            arrowEdge: .top
                        )
                        .accessibilityIdentifier(
                            dynamicTypeSize.isAccessibilitySize ? "add-task" : "toolbar-add-task"
                        )
                    }
                }
            }
        }
        .sheet(item: Binding(
            get: { model.task(withID: model.detailTaskID) },
            set: { if $0 == nil { model.detailTaskID = nil } }
        )) { task in
            TaskDetailView(model: model, taskID: task.id)
        }
        .sheet(isPresented: $isShowingProjectAudit) {
            ProjectAuditView(model: model, usesCompactLayout: usesCompactProjectAudit)
        }
        .sheet(isPresented: $isShowingPlanDepth) {
            if let projectID = planDepthProjectID {
                KshiftPlanDepthFeatureView(
                    capabilities: model.platformCapabilities,
                    boundary: planDepthBoundary,
                    projectID: projectID
                )
            } else {
                ContentUnavailableView(
                    "无法打开计划深度",
                    systemImage: "exclamationmark.triangle",
                    description: Text("当前项目尚未加载。")
                )
                .frame(
                    minWidth: horizontalSizeClass == .regular ? 420 : nil,
                    minHeight: 320
                )
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            if !usesPlannerWorkflowEntry, workflowEntryTitle != nil { workflowHostSize = size }
        }
        .onChange(of: workflowProjectID) { _, _ in isShowingWorkflowCockpit = false }
        .sheet(isPresented: $isShowingWorkflowCockpit) {
            workflowSheet
        }
        .overlay(alignment: .top) {
            if let conflict = model.conflict {
                ConflictBanner(model: model, notice: conflict)
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.24), value: model.conflict?.id)
        .confirmationDialog(
            "删除任务？",
            isPresented: Binding(
                get: { model.taskPendingDeletion != nil },
                set: { if !$0 { model.cancelDelete() } }
            ),
            presenting: model.taskPendingDeletion
        ) { task in
            Button("删除“\(task.title)”", role: .destructive) {
                Swift.Task { _ = await model.deleteTask(task) }
            }
            Button("取消", role: .cancel) { model.cancelDelete() }
        } message: { _ in
            Text("删除会写入项目审计记录。此操作不能静默撤销。")
        }
        .alert("操作失败", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.clearError() } }
        )) {
            Button("关闭", role: .cancel) { model.clearError() }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .onChange(of: model.viewMode) { oldMode, newMode in
            if oldMode != newMode {
                workspace.recordWorkspaceGuideTopic(.switchViews)
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active, model.hasLoaded {
                Swift.Task { await model.refresh() }
            }
        }
    }

    private var newTaskDraftBinding: Binding<TaskDraft?> {
        Binding(
            get: {
                guard let draft = model.editorDraft, draft.isNew else { return nil }
                return draft
            },
            set: { draft in
                if draft == nil {
                    model.editorDraft = nil
                }
            }
        )
    }

    private var planDepthBoundary: any KshiftPlanDepthBoundary {
        if let boundary = model.client as? any KshiftPlanDepthBoundary {
            return boundary
        }
        return KshiftPlanSampleData.makeBoundary()
    }

    private var planDepthProjectID: UUID? {
        if model.client is any KshiftPlanDepthBoundary {
            return model.selectedProjectID.flatMap(UUID.init(uuidString:))
        }
        return KshiftPlanSampleData.projectID
    }

    @ViewBuilder
    private var identifiedRootContent: some View {
        if isPersonalAggregate {
            rootContent
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("personal-work-view-\(model.viewMode.rawValue)")
        } else {
            rootContent
        }
    }

    @ViewBuilder
    private var rootContent: some View {
        if model.platformCapabilities.platform == .macOS {
            MacWorkspaceShell(
                model: model,
                workspace: workspace
            ) {
                NavigationStack {
                    // PlannerView owns the compact header, while desktop
                    // full-height chrome is overlaid by MacWorkspaceShell.
                    // Keeping this stack and planner tree mounted preserves
                    // scroll anchors and local editor drafts across the
                    // desktop/mobile breakpoint transition.
                    macWorkspaceDetail
                        .toolbarVisibility(
                            usesFullHeightMacShell ? .hidden : .automatic,
                            for: .automatic
                        )
                }
            }
        } else if horizontalSizeClass == .compact {
            NavigationStack {
                // PlannerView draws its own project title, and the toolbar
                // items above are attached outside this stack, so the compact
                // navigation bar is an empty band. `.automatic` is the
                // navigation bar on iOS; search lives in the bottom toolbar
                // and stays visible with the bar hidden.
                plannerSurface
                    .toolbarVisibility(.hidden, for: .automatic)
            }
        } else {
            NavigationSplitView {
                SidebarView(
                    model: model,
                    workspace: workspace
                )
                    .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 310)
            } detail: {
                plannerSurface
            }
            .navigationSplitViewStyle(.balanced)
        }
    }

    private var showsMacWorkspaceToolbar: Bool {
        if model.viewMode == .workList { return false }
        if model.viewMode == .peopleSchedule && model.isReadOnlyAggregate { return false }
        return true
    }

    private var macWorkspaceDetail: some View {
        VStack(spacing: 0) {
            if usesFullHeightMacShell, showsMacWorkspaceToolbar {
                macWorkspaceToolbar
            }

            if let tab = workspace.activeTab,
               let binding = tab.githubBinding,
               shouldShowGitHubBanner(binding: binding, sync: tab.githubSync) {
                GitHubSyncStatusBanner(workspace: workspace, tab: tab)
            }

            personalAggregateStatusBar
            WorkspaceGuideTipBar(
                workspace: workspace,
                surface: workspaceGuideSurface
            )
            planner
        }
    }

    private var plannerSurface: some View {
        VStack(spacing: 0) {
            personalAggregateStatusBar
            WorkspaceGuideTipBar(
                workspace: workspace,
                surface: workspaceGuideSurface
            )
            planner
        }
    }

    private var workspaceGuideSurface: WorkspaceGuideSurface {
        if isPersonalAggregate {
            switch model.viewMode {
            case .board: .personalAggregateBoard
            case .workList: .personalAggregateWorkList
            case .calendar: .personalAggregateCalendar
            case .peopleSchedule: .personalAggregatePeopleSchedule
            }
        } else {
            switch model.viewMode {
            case .board: .projectBoard
            case .workList: .projectWorkList
            case .calendar: .projectCalendar
            case .peopleSchedule: .projectPeopleSchedule
            }
        }
    }

    @ViewBuilder
    private var personalAggregateStatusBar: some View {
        if isPersonalAggregate {
            if workspace.isLoadingPersonalWork {
                aggregateStatusRow(
                    symbol: nil,
                    message: workspace.personalWorkSnapshots.isEmpty
                        ? "正在加载个人空间详情…"
                        : "正在刷新个人空间详情…",
                    identifier: "personal-work-aggregate-loading"
                )
            } else if let message = workspace.personalWorkLoadMessage {
                aggregateStatusRow(
                    symbol: "exclamationmark.triangle.fill",
                    message: message,
                    identifier: "personal-work-aggregate-error",
                    showsRetry: true
                )
            } else if workspace.personalAccessibleProjects.isEmpty {
                aggregateStatusRow(
                    symbol: "folder.badge.plus",
                    message: "还没有可用项目。从顶部「项目」切换器创建或导入项目后，这里会显示汇总。",
                    identifier: "personal-work-aggregate-empty"
                )
            } else if model.tasks.isEmpty {
                aggregateStatusRow(
                    symbol: "tray",
                    message: "当前个人项目中还没有任务。",
                    identifier: "personal-work-aggregate-empty"
                )
            }
        }
    }

    private func aggregateStatusRow(
        symbol: String?,
        message: String,
        identifier: String,
        showsRetry: Bool = false
    ) -> some View {
        HStack(spacing: 8) {
            if let symbol {
                Image(systemName: symbol)
                    .foregroundStyle(symbol == "exclamationmark.triangle.fill" ? Color.orange : Color.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 8)
            if showsRetry {
                Button("重试") {
                    Swift.Task { await workspace.loadPersonalWorkSnapshots(force: true) }
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .accessibilityIdentifier("personal-work-aggregate-retry")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }

    private var macWorkspaceToolbar: some View {
        ViewThatFits(in: .horizontal) {
            macWorkspaceToolbarSingleRow
            macWorkspaceToolbarTwoRow
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .frame(minHeight: 44)
        .background(.bar)
        .overlay(alignment: .bottom) {
            Divider()
                .opacity(0.6)
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: model.viewMode)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-workspace-toolbar")
    }

    private var macWorkspaceToolbarSingleRow: some View {
        HStack(spacing: 10) {
            macWorkspaceNavigation
            Spacer(minLength: 8)
            macWorkspaceSearch
            macWorkspacePrimaryGroup
        }
        .frame(minHeight: 44)
    }

    private var macWorkspaceToolbarTwoRow: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                macWorkspaceNavigation
                Spacer(minLength: 8)
                macWorkspacePrimaryGroup
            }
            HStack(spacing: 10) {
                macWorkspaceSearch
                Spacer(minLength: 8)
            }
        }
    }

    @ViewBuilder
    private var macWorkspaceNavigation: some View {
        if model.viewMode == .board || model.viewMode == .calendar {
            KshiftToolbarGroup(
                role: .navigation,
                surface: .plain,
                identifier: "mac-workspace-navigation-group"
            ) {
                HStack(spacing: 8) {
                    if model.viewMode == .calendar {
                        macCalendarDateControls
                        macCalendarPresentationMenu
                    } else {
                        macPlannerDateControls
                    }
                    macWorkspaceFilterButton
                }
            }
        }
    }

    private var macWorkspaceFilterButton: some View {
        Button {
            isShowingFilters.toggle()
        } label: {
            Image(systemName: model.filter.isActive
                ? "line.3.horizontal.decrease.circle.fill"
                : "line.3.horizontal.decrease.circle")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(model.filter.isActive ? Color.accentColor : Color.primary)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help("筛选任务")
        .accessibilityLabel("筛选任务")
        .accessibilityValue(model.filter.isActive ? "已启用" : "未启用")
        .accessibilityIdentifier("mac-workspace-filter-button")
        .popover(isPresented: $isShowingFilters, arrowEdge: .bottom) {
            FilterPopover(model: model)
        }
    }

    private var macWorkspaceSearch: some View {
        ZStack {
            WorkspaceSearchField(text: $model.searchText)
        }
        .frame(minWidth: 170, idealWidth: 230, maxWidth: 300)
        .layoutPriority(1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("搜索任务")
        .accessibilityIdentifier("mac-workspace-search-group")
    }

    private var macWorkspacePrimaryGroup: some View {
        KshiftToolbarGroup(
            role: .primary,
            surface: .plain,
            identifier: "mac-workspace-primary-group"
        ) {
            HStack(spacing: 6) {
                macWorkspaceOverflowMenu

                if !model.isTaskReadOnly {
                    Button {
                        model.presentNewTaskForCurrentView(assigneeIDs: [])
                    } label: {
                        Label("新建任务", systemImage: "plus")
                            .font(.callout.weight(.semibold))
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .taskEditorPopover(
                        model: model,
                        draft: newTaskDraftBinding,
                        arrowEdge: .top
                    )
                    .help("在当前项目中新建任务")
                    .accessibilityLabel("新建任务")
                    .accessibilityHint("在当前项目中创建任务")
                    .accessibilityValue("当前项目")
                    .accessibilityIdentifier(
                        dynamicTypeSize.isAccessibilitySize ? "add-task" : "toolbar-add-task"
                    )
                }
            }
        }
    }

    private var macWorkspaceOverflowMenu: some View {
        Menu {
            if model.viewMode == .board {
                BoardGroupingPicker(model: model, fallback: .status)
                Divider()
            }
            Button {
                Swift.Task { await model.refresh() }
            } label: {
                Label("刷新共享快照", systemImage: "arrow.clockwise")
            }
            .accessibilityIdentifier("mac-workspace-refresh-button")
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("更多操作")
        .accessibilityLabel("更多操作")
        .accessibilityHint(model.viewMode == .board ? "看板分组、刷新共享快照" : "包含刷新共享快照")
        .accessibilityIdentifier("mac-workspace-overflow")
    }

    private var macCalendarDateControls: some View {
        HStack(spacing: 4) {
            Button {
                model.shiftCalendarRange(-1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(model.calendarPresentation.navigationStep)
            .accessibilityLabel("上一范围")
            .accessibilityIdentifier("calendar-previous")

            Text(model.calendarRangeTitle)
                .font(.callout.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(minWidth: 132, minHeight: 32)
                .contentTransition(.numericText())
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("calendar-range-title")
                .padding(.horizontal, 2)

            Button {
                model.shiftCalendarRange(1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(model.calendarPresentation.navigationStep)
            .accessibilityLabel("下一范围")
            .accessibilityIdentifier("calendar-next")

            Button {
                model.selectCalendarToday()
            } label: {
                Label("今天", systemImage: "calendar")
                    .labelStyle(.titleAndIcon)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 6)
                    .frame(minWidth: 60, minHeight: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("回到今天")
            .accessibilityLabel("今天")
            .accessibilityIdentifier("calendar-today")
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var macCalendarPresentationMenu: some View {
        Picker("日历视图", selection: $model.calendarPresentation) {
            ForEach(CalendarPresentation.allCases) { presentation in
                Text(presentation.title).tag(presentation)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize(horizontal: true, vertical: false)
        .frame(minWidth: 68, minHeight: 32)
        .help("日历视图：\(model.calendarPresentation.title)")
        .accessibilityLabel("日历视图")
        .accessibilityValue(model.calendarPresentation.title)
        .accessibilityIdentifier("calendar-presentation")
    }

    private var macPlannerDateControls: some View {
        HStack(spacing: 4) {
            Button {
                model.addDaysToSelection(-1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("前一天")
            .accessibilityLabel("前一天")

            Button {
                model.selectScheduleToday()
            } label: {
                Label("今天", systemImage: "calendar")
                    .labelStyle(.titleAndIcon)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 6)
                    .frame(minWidth: 60, minHeight: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("回到项目今天")
            .accessibilityLabel("今天")

            Button {
                model.addDaysToSelection(1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("后一天")
            .accessibilityLabel("后一天")

            KshiftProjectDatePickerButton(
                title: "选择日期",
                selection: Binding(
                    get: { model.selectedDate },
                    set: { model.selectDate($0) }
                ),
                calendar: model.projectCalendar,
                identifier: "planner-date-picker"
            )
            .padding(.leading, 4)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var usesCompactProjectAudit: Bool {
        horizontalSizeClass == .compact
    }

    @ViewBuilder
    private var workflowSheet: some View {
        if usesPlannerWorkflowEntry {
            workflowContent.presentationDetents([.large])
        } else {
            workflowContent
                .frame(width: min(1_120, max(640, workflowHostSize.width - 64)),
                       height: min(760, max(500, workflowHostSize.height - 24)))
                .presentationSizing(.fitted)
        }
    }

    private var workflowContent: some View {
        Group {
            if let projectID = workflowProjectID {
                if let makeWorkflowBoundary {
                    WorkflowCockpitLiveView(projectID: projectID, makeBoundary: makeWorkflowBoundary, isReadOnly: usesPlannerWorkflowEntry)
                        .id(projectID)
                } else if showsWorkflowCockpitDemo {
                    WorkflowCockpitDemoView().id(projectID)
                }
            }
        }
    }

    private var planner: some View {
        PlannerView(
            model: model,
            workspace: workspace,
            project: model.selectedProject,
            workListSession: workListSession,
            onOpenPlanDepth: { isShowingPlanDepth = true },
            onOpenProjectAudit: usesCompactProjectAudit && !model.isReadOnlyAggregate
                ? { isShowingProjectAudit = true }
                : nil,
            onOpenWorkListAudit: model.isReadOnlyAggregate ? nil : { isShowingProjectAudit = true },
            workflowEntryTitle: (usesPlannerWorkflowEntry || horizontalSizeClass == .compact)
                && !model.isReadOnlyAggregate
                ? workflowEntryTitle
                : nil,
            workListWorkflowTitle: model.isReadOnlyAggregate ? nil : workflowEntryTitle,
            onOpenWorkflow: { isShowingWorkflowCockpit = true },
            hidesPlannerHeader: usesFullHeightMacShell
        )
    }

}

private struct WorkspaceSearchModifier: ViewModifier {
    @Binding var text: String
    let isEnabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content.searchable(text: $text, placement: .toolbar, prompt: "搜索任务")
        } else {
            content
        }
    }
}

struct WorkspaceSearchField: View {
    @Binding var text: String
    @FocusState private var isFocused: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.callout)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField("搜索任务", text: $text)
                .textFieldStyle(.plain)
                .focused($isFocused)
                .accessibilityLabel("搜索任务")
                .accessibilityIdentifier("workspace-search-field")

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(
            Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.045),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(
                    isFocused
                        ? Color.accentColor.opacity(0.52)
                        : Color.primary.opacity(colorScheme == .dark ? 0.20 : 0.14),
                    lineWidth: isFocused ? 1 : 0.5
                )
        }
        .contentShape(Rectangle())
        .onTapGesture { isFocused = true }
    }
}
