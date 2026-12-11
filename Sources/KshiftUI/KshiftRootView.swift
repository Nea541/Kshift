import KshiftCore
import KshiftPresentation
import SwiftUI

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

public struct KshiftRootView: View {
    @ObservedObject private var workspace: WorkspaceModel

    public init(model: WorkspaceModel) {
        self.workspace = model
    }

    public var body: some View {
        VStack(spacing: 0) {
            if workspace.isBootstrapping, workspace.activeTab == nil {
                ProgressView("正在加载项目…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let tab = workspace.activeTab {
                switch tab.state {
                case .ready:
                    WorkspaceTabContentView(workspace: workspace, tab: tab)
                default:
                    VStack(spacing: 0) {
                        ProjectTabBar(workspace: workspace)
                        if let binding = tab.githubBinding,
                           shouldShowGitHubBanner(binding: binding, sync: tab.githubSync) {
                            GitHubSyncStatusBanner(workspace: workspace, tab: tab)
                        }
                        WorkspaceTabContentView(workspace: workspace, tab: tab)
                    }
                }
            } else {
                VStack(spacing: 0) {
                    ProjectTabBar(workspace: workspace)
                    ContentUnavailableView(
                        "没有可打开的项目",
                        systemImage: "rectangle.stack.badge.plus",
                        description: Text("创建一个自定义项目，或从 GitHub 导入仓库。")
                    )
                }
            }
        }
        .task { await workspace.bootstrap() }
        .alert("操作失败", isPresented: Binding(
            get: { workspace.errorMessage != nil },
            set: { if !$0 { workspace.clearError() } }
        )) {
            Button("关闭", role: .cancel) { workspace.clearError() }
        } message: {
            Text(workspace.errorMessage ?? "")
        }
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

    var body: some View {
        switch tab.state {
        case .launcher:
            ProjectLauncherView(workspace: workspace, context: .tab)
        case .idle, .loading:
            ProgressView("正在加载 \(tab.projectName)…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready:
            if let model = tab.model, let workListSession = tab.workListSession {
                ProjectWorkspaceContentView(
                    model: model,
                    workspace: workspace,
                    tab: tab,
                    workListSession: workListSession
                )
            } else {
                unavailableView("项目已标记为就绪，但缺少工作区状态。")
            }
        case let .unavailable(message):
            unavailableView(message)
        case let .failed(message):
            unavailableView(message)
        }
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
            Button("关闭 Tab") {
                Swift.Task { await workspace.closeTab(tab.id) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ProjectWorkspaceContentView: View {
    @ObservedObject private var model: AppModel
    @ObservedObject private var workspace: WorkspaceModel
    @ObservedObject private var tab: ProjectTabSession
    @ObservedObject private var workListSession: WorkListSession
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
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
        tab: ProjectTabSession,
        workListSession: WorkListSession
    ) {
        self.model = model
        self.workspace = workspace
        self.tab = tab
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
        guard let id = model.snapshot?.project.id, model.selectedProjectID == id else { return nil }
        return id
    }

    private var workflowEntryTitle: String? {
        guard workflowProjectID != nil else { return nil }
        if makeWorkflowBoundary != nil { return "交付链路" }
        return showsWorkflowCockpitDemo ? "交付链路样例" : nil
    }

    private var usesPlannerWorkflowEntry: Bool { model.platformCapabilities.platform == .iOS }

    var body: some View {
        searchableRootContent
        .modifier(KshiftPlannerDynamicTypeSizeModifier(forcedSize: forcedDynamicTypeSize))
        .toolbar {
            if model.viewMode != .workList {
                ToolbarItemGroup(placement: .primaryAction) {
                    if !usesPlannerWorkflowEntry, let workflowEntryTitle {
                        Button {
                            isShowingWorkflowCockpit = true
                        } label: {
                            Label(workflowEntryTitle, systemImage: "point.3.connected.trianglepath.dotted")
                        }
                        .help(workflowEntryTitle)
                        .keyboardShortcut("w", modifiers: [.command, .option])
                        .accessibilityIdentifier("workflow-open")
                    }

                    Picker("视图", selection: $model.viewMode) {
                        ForEach(PlannerViewMode.allCases) { mode in
                            Label(mode.title, systemImage: mode.symbol)
                                .tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel("规划视图")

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

                    Button {
                        Swift.Task { await model.refresh() }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    .labelStyle(.iconOnly)
                    .help("刷新共享快照")

                    Button {
                        isShowingProjectAudit = true
                    } label: {
                        Label("审计", systemImage: "clock.arrow.circlepath")
                    }
                    .labelStyle(.iconOnly)
                    .help("查看项目审计")
                    .accessibilityIdentifier("project-audit")

                    Button {
                        model.presentNewTask(assigneeIDs: [])
                    } label: {
                        Label("新建任务", systemImage: "plus")
                            .foregroundStyle(Color.accentColor)
                    }
                    .labelStyle(.iconOnly)
                    .tint(Color.accentColor)
                    .popover(
                        item: newTaskDraftBinding,
                        attachmentAnchor: .rect(.bounds),
                        arrowEdge: .top
                    ) { draft in
                        TaskEditorView(
                            model: model,
                            initialDraft: draft,
                            presentation: .popover
                        )
                    }
                    .accessibilityIdentifier(
                        dynamicTypeSize.isAccessibilitySize ? "add-task" : "toolbar-add-task"
                    )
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
                .frame(minWidth: 420, minHeight: 320)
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
        .overlay(alignment: .bottom) {
            if !model.selectedTaskIDs.isEmpty {
                BulkActionBar(model: model)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.24), value: model.conflict?.id)
        .animation(.snappy(duration: 0.24), value: model.selectedTaskIDs.isEmpty)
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
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active, model.hasLoaded {
                Swift.Task { await model.refresh() }
            }
        }
    }

    @ViewBuilder
    private var searchableRootContent: some View {
        if model.viewMode == .workList {
            rootContent
        } else {
            rootContent.searchable(text: $model.searchText, placement: .toolbar, prompt: "搜索任务")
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
    private var rootContent: some View {
        if horizontalSizeClass == .compact {
            NavigationStack {
                VStack(spacing: 0) {
                    ProjectTabBar(workspace: workspace)
                    if let binding = tab.githubBinding,
                       shouldShowGitHubBanner(binding: binding, sync: tab.githubSync) {
                        GitHubSyncStatusBanner(workspace: workspace, tab: tab)
                    }
                    // PlannerView draws its own project title, and the toolbar
                    // items are attached above this stack, so the compact
                    // navigation bar stays hidden.
                    planner
                        .toolbarVisibility(.hidden, for: .automatic)
                }
            }
        } else {
            HStack(spacing: 0) {
                projectSidebar
                    .frame(width: 250)
                    .frame(maxHeight: .infinity)
                Divider()
                projectDetail
                    .frame(minWidth: 640, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var projectSidebar: some View {
        SidebarView(
            model: model,
            workspace: workspace,
            project: model.selectedProject
        )
    }

    private var projectDetail: some View {
        VStack(spacing: 0) {
            ProjectTabBar(workspace: workspace)
            if let binding = tab.githubBinding,
               shouldShowGitHubBanner(binding: binding, sync: tab.githubSync) {
                GitHubSyncStatusBanner(workspace: workspace, tab: tab)
            }
            planner
        }
    }

    private var usesCompactProjectAudit: Bool {
        model.platformCapabilities.platform == .iOS && horizontalSizeClass == .compact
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
            onOpenProjectAudit: usesCompactProjectAudit ? { isShowingProjectAudit = true } : nil,
            onOpenWorkListAudit: { isShowingProjectAudit = true },
            workflowEntryTitle: usesPlannerWorkflowEntry ? workflowEntryTitle : nil,
            workListWorkflowTitle: workflowEntryTitle,
            onOpenWorkflow: { isShowingWorkflowCockpit = true }
        )
    }

}
