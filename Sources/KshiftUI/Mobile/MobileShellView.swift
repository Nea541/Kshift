import KshiftCore
import KshiftPresentation
import SwiftUI

private enum MobileDestination: String, CaseIterable, Identifiable {
    case todos
    case calendar
    case board
    case schedule

    var id: String { rawValue }

    var title: String {
        switch self {
        case .todos: "待办"
        case .calendar: "日历"
        case .board: "看板"
        case .schedule: "排期"
        }
    }

    var symbol: String {
        switch self {
        case .todos: "checklist"
        case .calendar: "calendar"
        case .board: "rectangle.3.group"
        case .schedule: "person.3"
        }
    }

    var viewMode: PlannerViewMode {
        switch self {
        case .todos: .workList
        case .calendar: .calendar
        case .board: .board
        case .schedule: .peopleSchedule
        }
    }

    init(viewMode: PlannerViewMode) {
        switch viewMode {
        case .workList: self = .todos
        case .calendar: self = .calendar
        case .board: self = .board
        case .peopleSchedule: self = .schedule
        }
    }
}

private enum MobilePanel: String, Identifiable {
    case context
    case filters
    case settings
    case management
    case guide
    case newWorkspace

    var id: String { rawValue }
}

private enum MobilePresentedSheet: Identifiable {
    case panel(MobilePanel)
    case editor(TaskDraft)
    case detail(String)

    var id: String {
        switch self {
        case let .panel(panel):
            return "panel-\(panel.id)"
        case let .editor(draft):
            return "editor-\(draft.taskID ?? "new")"
        case let .detail(taskID):
            return "detail-\(taskID)"
        }
    }
}

struct MobileShellView: View {
    @ObservedObject var workspace: WorkspaceModel
    @StateObject private var launcherState: ProjectLauncherState
    @State private var activePanel: MobilePanel?
    @State private var isSearchPresented = false
    @State private var searchQuery = ""
    @State private var modelRevision = 0
    @FocusState private var isSearchFieldFocused: Bool
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(workspace: WorkspaceModel) {
        self.workspace = workspace
        _launcherState = StateObject(
            wrappedValue: ProjectLauncherState(workspace: workspace)
        )
    }

    private var isMacOSWindow: Bool {
        workspace.platform.platform == .macOS
    }

    private var contentModel: AppModel? {
        if workspace.currentWorkspace?.kind == .personal,
           workspace.pendingPersonalViewMode != nil,
           let personalModel = workspace.personalWorkModel {
            return personalModel
        }
        guard let tab = workspace.activeTab,
              tab.utilityKind == nil,
              tab.state.isReady
        else { return nil }
        return tab.model
    }

    private var sheetModel: AppModel? {
        contentModel ?? workspace.activeModel
    }

    private var selectedDestination: MobileDestination? {
        guard let model = contentModel else { return nil }
        return MobileDestination(viewMode: model.viewMode)
    }

    private var showsTabBar: Bool {
        contentModel != nil && activeUtilityKind == nil
    }

    private var showsFloatingAddButton: Bool {
        guard let model = contentModel else { return false }
        return !model.isReadOnlyAggregate
    }

    private var activeUtilityKind: WorkspaceUtilityTabKind? {
        workspace.activeTab?.utilityKind
    }

    var body: some View {
        let _ = modelRevision
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                if let activeUtilityKind {
                    utilityNavigationBar(activeUtilityKind)
                } else {
                    topNavigationBar
                }

                ZStack(alignment: .bottomTrailing) {
                    mainContent

                    if showsFloatingAddButton {
                        MobileFloatingAddButton {
                            contentModel?.presentNewTaskForCurrentView(assigneeIDs: [])
                        }
                        .padding(.trailing, 16)
                        .padding(.bottom, showsTabBar ? 78 : 20)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if showsTabBar {
                mobileTabBar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(Color.primary.opacity(0.035).background(.background))
        .background {
            if let model = contentModel {
                MobileModelChangeObserver(model: model) {
                    modelRevision &+= 1
                }
            }
        }
        .sheet(item: presentedSheetBinding) { sheet in
            sheetContent(sheet)
        }
        .overlay(alignment: .top) {
            if let model = contentModel, let conflict = model.conflict {
                ConflictBanner(model: model, notice: conflict)
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.2), value: contentModel?.conflict?.id)
        .confirmationDialog(
            "删除任务？",
            isPresented: Binding(
                get: { contentModel?.taskPendingDeletion != nil },
                set: { if !$0 { contentModel?.cancelDelete() } }
            ),
            presenting: contentModel?.taskPendingDeletion
        ) { task in
            Button("删除“\(task.title)”", role: .destructive) {
                Swift.Task { _ = await contentModel?.deleteTask(task) }
            }
            Button("取消", role: .cancel) {
                contentModel?.cancelDelete()
            }
        } message: { _ in
            Text("删除会写入项目审计记录，且不能静默撤销。")
        }
        .alert("操作失败", isPresented: Binding(
            get: { contentModel?.errorMessage != nil },
            set: { if !$0 { contentModel?.clearError() } }
        )) {
            Button("关闭", role: .cancel) { contentModel?.clearError() }
        } message: {
            Text(contentModel?.errorMessage ?? "")
        }
        .onAppear {
            synchronizeGuidePresentation()
        }
        .onChange(of: workspace.isWorkspaceGuidePresented) { _, _ in
            synchronizeGuidePresentation()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mobile-shell")
        .accessibilityLabel("Kshift iOS 移动界面")
        .accessibilityValue(selectedDestination?.title ?? "工作区")
    }

    // MARK: - Navigation

    private var topNavigationBar: some View {
        Group {
            if isSearchPresented {
                inlineSearchBar
            } else {
                standardNavigationBar
            }
        }
        .background(.bar)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(.separator.opacity(0.55))
                .frame(height: 0.5)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mobile-navigation-bar")
    }

    private var standardNavigationBar: some View {
        HStack(spacing: 4) {
            contextButton
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                beginSearch()
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.headline)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(contentModel == nil)
            .foregroundStyle(contentModel == nil ? .tertiary : .primary)
            .help("搜索任务")
            .accessibilityLabel("搜索任务")
            .accessibilityIdentifier("mobile-search-button")

            overflowMenu
        }
        .padding(.leading, isMacOSWindow ? 72 : 12)
        .padding(.trailing, 6)
        .frame(minHeight: 52)
    }

    private var contextButton: some View {
        Button {
            presentPanel(.context)
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(Color(hex: currentWorkspaceColorHex))
                    .frame(width: 9, height: 9)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text(contextPrimaryTitle)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.76)

                    Text(contextSecondaryTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("切换工作区与项目")
        .accessibilityLabel("切换工作区与项目，当前 \(contextPrimaryTitle)，\(contextSecondaryTitle)")
        .accessibilityValue(workspace.currentWorkspace?.kind.title ?? "无工作区")
        .accessibilityHint("打开工作区与项目列表")
        .accessibilityIdentifier("mobile-context-button")
    }

    private var inlineSearchBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                TextField("搜索任务", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .focused($isSearchFieldFocused)
                    .submitLabel(.search)
                    .onChange(of: searchQuery) { _, value in
                        contentModel?.searchText = value
                    }
                    .accessibilityLabel("搜索任务")
                    .accessibilityIdentifier("mobile-search-field")

                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                        contentModel?.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜索")
                    .accessibilityIdentifier("mobile-search-clear")
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 44)
            .background(
                Color.primary.opacity(0.07),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )

            Button {
                searchQuery = ""
                contentModel?.searchText = ""
                isSearchFieldFocused = false
                isSearchPresented = false
            } label: {
                Text("取消")
                    .font(.subheadline)
                    .foregroundStyle(Color.accentColor)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("mobile-search-cancel")
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 56)
    }

    private var overflowMenu: some View {
        Menu {
            if let model = contentModel {
                Button {
                    schedulePanel(.filters)
                } label: {
                    Label("筛选与排序…", systemImage: "line.3.horizontal.decrease.circle")
                }
                .accessibilityIdentifier("mobile-overflow-filters")

                Button {
                    Swift.Task { await model.refresh() }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .accessibilityIdentifier("mobile-overflow-refresh")

                Divider()
            }

            Button {
                schedulePanel(.guide)
            } label: {
                Label("操作指南", systemImage: "questionmark.circle")
            }
            .accessibilityIdentifier("mobile-overflow-guide")

            Button {
                schedulePanel(.settings)
            } label: {
                Label(
                    WorkspaceUtilityTabKind.settings.title(for: workspace.currentWorkspace?.kind),
                    systemImage: "gearshape"
                )
            }
            .accessibilityIdentifier("mobile-overflow-settings")

            Button {
                schedulePanel(.management)
            } label: {
                Label("管理工作区", systemImage: "slider.horizontal.3")
            }
            .disabled(workspace.currentWorkspace == nil)
            .accessibilityIdentifier("mobile-overflow-management")
        } label: {
            Image(systemName: "ellipsis")
                .font(.headline)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .help("更多操作")
        .accessibilityLabel("更多操作")
        .accessibilityIdentifier("mobile-overflow-menu")
    }

    private func utilityNavigationBar(_ kind: WorkspaceUtilityTabKind) -> some View {
        HStack(spacing: 8) {
            Button("完成") {
                guard let activeTab = workspace.activeTab else { return }
                Swift.Task { await workspace.closeTab(activeTab.id) }
            }
            .font(.callout.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .frame(minWidth: 44, minHeight: 44)
            .buttonStyle(.plain)
            .accessibilityIdentifier("mobile-utility-done")

            Spacer(minLength: 8)

            Text(kind.title(for: workspace.currentWorkspace?.kind))
                .font(.headline)
                .lineLimit(1)

            Spacer(minLength: 8)

            Color.clear
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 52)
        .background(.bar)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(.separator.opacity(0.55))
                .frame(height: 0.5)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mobile-utility-navigation-bar")
    }

    private var mobileTabBar: some View {
        mobileTabBarSurface
            .frame(maxWidth: 348)
            .frame(minHeight: 56)
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("mobile-tab-bar")
    }

    @ViewBuilder
    private var mobileTabBarSurface: some View {
        if reduceTransparency {
            mobileTabBarItems
                .background(Capsule(style: .continuous).fill(.background))
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(
                            Color.primary.opacity(colorSchemeContrast == .increased ? 1 : 0.18),
                            lineWidth: colorSchemeContrast == .increased ? 1.5 : 0.6
                        )
                }
                .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
        } else {
            GlassEffectContainer(spacing: 0) {
                mobileTabBarItems
                    .glassEffect(
                        .regular.interactive(),
                        in: Capsule(style: .continuous)
                    )
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(
                                Color.white.opacity(colorScheme == .dark ? 0.16 : 0.48),
                                lineWidth: 0.6
                            )
                            .allowsHitTesting(false)
                    }
                    .shadow(
                        color: .black.opacity(colorScheme == .dark ? 0.34 : 0.14),
                        radius: 14,
                        y: 7
                    )
            }
        }
    }

    private var mobileTabBarItems: some View {
        HStack(spacing: 2) {
            ForEach(MobileDestination.allCases) { destination in
                let isSelected = selectedDestination == destination
                Button {
                    selectDestination(destination)
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: destination.symbol)
                            .font(.system(size: 18, weight: isSelected ? .semibold : .regular))
                            .frame(height: 22)
                            .accessibilityHidden(true)

                        Text(destination.title)
                            .font(.caption2.weight(isSelected ? .semibold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background {
                        if isSelected {
                            Capsule(style: .continuous)
                                .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.13))
                                .overlay {
                                    Capsule(style: .continuous)
                                        .strokeBorder(Color.accentColor.opacity(0.16), lineWidth: 0.5)
                                }
                        }
                    }
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(destination.title)
                .accessibilityValue(isSelected ? "已选择" : "未选择")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier(tabIdentifier(destination))
            }
        }
        .padding(4)
    }

    private func tabIdentifier(_ destination: MobileDestination) -> String {
        switch destination {
        case .todos: "mobile-tab-todos"
        case .calendar: "mobile-tab-calendar"
        case .board: "mobile-tab-board"
        case .schedule: "mobile-tab-schedule"
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var mainContent: some View {
        if workspace.isSwitchingWorkspace || (workspace.isBootstrapping && workspace.activeTab == nil) {
            ProgressView("正在加载 \(workspace.currentWorkspace?.name ?? "工作区")…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("workspace-loading")
        } else if workspace.hasNoAccessibleWorkspaces {
            mobileWorkspaceRecovery
        } else if let utilityKind = activeUtilityKind {
            utilityContent(utilityKind)
        } else if let model = contentModel {
            modelContent(model)
        } else if let tab = workspace.activeTab {
            nonReadyTabContent(tab)
        } else {
            mobileEmptyWorkspace
        }
    }

    @ViewBuilder
    private func modelContent(_ model: AppModel) -> some View {
        switch model.viewMode {
        case .workList:
            MobileTaskListView(model: model)
        case .calendar:
            MobileCalendarView(model: model)
        case .board:
            MobileBoardView(model: model)
        case .peopleSchedule:
            MobilePeopleScheduleView(model: model)
        }
    }

    @ViewBuilder
    private func utilityContent(_ kind: WorkspaceUtilityTabKind) -> some View {
        switch kind {
        case .settings:
            KshiftAppSettingsView(
                workspace: workspace,
                title: kind.title(for: workspace.currentWorkspace?.kind),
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
    private func nonReadyTabContent(_ tab: ProjectTabSession) -> some View {
        switch tab.state {
        case .launcher:
            ProjectLauncherView(
                workspace: workspace,
                launcherState: launcherState,
                context: .tab,
                showsWorkspaceSwitcher: false
            )
        case .idle, .loading:
            ProgressView("正在加载 \(tab.projectName)…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("project-loading")
        case let .restricted(message):
            mobileProjectUnavailable(
                title: "无法打开项目",
                message: message,
                retryID: "project-access-retry"
            ) {
                Swift.Task { await workspace.retry(tab) }
            }
        case let .unavailable(message):
            mobileProjectUnavailable(title: "项目不可用", message: message) {
                workspace.openLauncherInNewTab()
            }
        case let .failed(message):
            mobileProjectUnavailable(title: "项目加载失败", message: message) {
                Swift.Task { await workspace.retry(tab) }
            }
        case .ready:
            if let model = tab.model {
                modelContent(model)
            } else {
                mobileProjectUnavailable(
                    title: "项目不可用",
                    message: "项目已标记为就绪，但缺少工作区状态。"
                ) { }
            }
        }
    }

    private func mobileProjectUnavailable(
        title: String,
        message: String,
        retryID: String = "project-retry",
        action: @escaping () -> Void
    ) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            if title != "项目不可用" {
                Button("重试", action: action)
                    .accessibilityIdentifier(retryID)
            }
            Button("打开项目列表") {
                workspace.openLauncherInNewTab()
            }
            .accessibilityIdentifier("open-project-launcher")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("project-access-unavailable")
    }

    private var mobileEmptyWorkspace: some View {
        ContentUnavailableView {
            Label("当前工作区没有打开的项目", systemImage: "rectangle.stack.badge.plus")
        } description: {
            Text("从工作区上下文打开或创建一个项目。")
        } actions: {
            Button("打开项目列表") {
                workspace.openLauncherInNewTab()
            }
            .accessibilityIdentifier("open-project-launcher")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("mobile-empty-workspace")
    }

    private var mobileWorkspaceRecovery: some View {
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("workspace-access-recovery")
    }

    // MARK: - Actions

    private var currentWorkspaceColorHex: String {
        let raw = workspace.currentWorkspace?.colorHex ?? "#8E8E93"
        return WorkspaceInputValidation.normalizedColorHex(raw) ?? "#8E8E93"
    }

    private var contextPrimaryTitle: String {
        if let tab = workspace.activeTab,
           tab.utilityKind == nil,
           tab.state != .launcher,
           let project = workspace.project(withID: tab.projectID) {
            return project.name
        }
        if let modal = contentModel,
           modal.isReadOnlyAggregate,
           let workspaceName = workspace.currentWorkspace?.name {
            return workspaceName
        }
        return workspace.currentWorkspace?.name ?? "Kshift"
    }

    private var contextSecondaryTitle: String {
        guard let current = workspace.currentWorkspace else { return "未选择工作区" }
        if let tab = workspace.activeTab,
           tab.utilityKind == nil,
           tab.state != .launcher,
           workspace.project(withID: tab.projectID) != nil {
            return current.kind == .personal ? "个人空间" : current.name
        }
        if contentModel?.isReadOnlyAggregate == true {
            return "个人空间"
        }
        if workspace.activeTab?.state == .launcher {
            return "选择项目"
        }
        return current.kind == .personal ? "个人空间" : current.kind.title
    }

    private func beginSearch() {
        guard let model = contentModel else { return }
        searchQuery = model.searchText
        isSearchPresented = true
        Swift.Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            isSearchFieldFocused = true
        }
    }

    private func selectDestination(_ destination: MobileDestination) {
        guard let model = contentModel else { return }
        if workspace.currentWorkspace?.kind == .personal {
            Swift.Task { await workspace.openPersonalWorkView(destination.viewMode) }
        } else {
            model.viewMode = destination.viewMode
            workspace.recordWorkspaceGuideTopic(.switchViews)
        }
    }

    private func presentPanel(_ panel: MobilePanel) {
        if panel == .guide {
            workspace.openWorkspaceGuide()
        }
        activePanel = panel
    }

    private func schedulePanel(_ panel: MobilePanel) {
        Swift.Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(170))
            presentPanel(panel)
        }
    }

    private func transitionFromContext(to panel: MobilePanel) {
        activePanel = nil
        Swift.Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(280))
            presentPanel(panel)
        }
    }

    private func selectWorkspaceFromContext(_ id: String) {
        activePanel = nil
        guard id != workspace.currentWorkspaceID else { return }
        Swift.Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(260))
            _ = await workspace.selectWorkspace(id)
        }
    }

    private func openProjectFromContext(_ project: ProjectSummary) {
        activePanel = nil
        Swift.Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(260))
            await workspace.openProject(project, behavior: .currentTab)
        }
    }

    private func openLauncherFromContext() {
        activePanel = nil
        Swift.Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(260))
            workspace.openLauncherInNewTab()
        }
    }

    private func synchronizeGuidePresentation() {
        if workspace.isWorkspaceGuidePresented {
            if activePanel == nil {
                activePanel = .guide
            }
        } else if activePanel == .guide {
            activePanel = nil
        }
    }

    private var presentedSheet: MobilePresentedSheet? {
        if let activePanel {
            return .panel(activePanel)
        }
        guard let model = sheetModel else { return nil }
        if let draft = model.editorDraft {
            return .editor(draft)
        }
        if let task = model.task(withID: model.detailTaskID) {
            return .detail(task.id)
        }
        return nil
    }

    private var presentedSheetBinding: Binding<MobilePresentedSheet?> {
        Binding(
            get: { presentedSheet },
            set: { next in
                guard next == nil else { return }
                if let panel = activePanel {
                    if panel == .guide {
                        workspace.dismissWorkspaceGuide()
                    }
                    activePanel = nil
                } else if let model = sheetModel, model.editorDraft != nil {
                    model.editorDraft = nil
                } else if let model = sheetModel, model.detailTaskID != nil {
                    model.detailTaskID = nil
                }
            }
        )
    }

    @ViewBuilder
    private func sheetContent(_ sheet: MobilePresentedSheet) -> some View {
        switch sheet {
        case let .panel(panel):
            panelContent(panel)
        case let .editor(draft):
            if let model = sheetModel {
                TaskEditorView(
                    model: model,
                    initialDraft: draft,
                    presentation: .sheet
                )
            } else {
                mobileSheetUnavailable("无法打开任务编辑器")
            }
        case let .detail(taskID):
            if let model = sheetModel {
                TaskDetailView(model: model, taskID: taskID)
            } else {
                mobileSheetUnavailable("任务已不存在")
            }
        }
    }

    @ViewBuilder
    private func panelContent(_ panel: MobilePanel) -> some View {
        switch panel {
        case .context:
            MobileContextSheet(
                workspace: workspace,
                onSelectWorkspace: selectWorkspaceFromContext,
                onOpenProject: openProjectFromContext,
                onOpenLauncher: openLauncherFromContext,
                onPresentPanel: transitionFromContext
            )
        case .filters:
            if let model = sheetModel {
                FilterPopover(model: model, adaptsToSheet: true)
                    .frame(minWidth: 360, idealWidth: 402, maxWidth: 402, minHeight: 560, maxHeight: .infinity)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            } else {
                mobileSheetUnavailable("当前没有可筛选的任务")
            }
        case .settings:
            KshiftAppSettingsView(
                workspace: workspace,
                title: WorkspaceUtilityTabKind.settings.title(for: workspace.currentWorkspace?.kind),
                embeddedInTab: false
            )
            .frame(minWidth: 360, idealWidth: 402, maxWidth: 402, minHeight: 540, maxHeight: .infinity)
        case .management:
            WorkspaceManagementView(
                workspace: workspace,
                workspaceID: workspace.currentWorkspaceID,
                embeddedInTab: false
            )
            .frame(minWidth: 360, idealWidth: 402, maxWidth: 402, minHeight: 560, maxHeight: .infinity)
        case .guide:
            WorkspaceGuidePopover(workspace: workspace)
                .frame(
                    minWidth: 340,
                    idealWidth: 402,
                    maxWidth: 402,
                    maxHeight: .infinity,
                    alignment: .top
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        case .newWorkspace:
            NewWorkspaceSheet(workspace: workspace)
                .frame(minWidth: 340, idealWidth: 402, maxWidth: 402)
        }
    }

    private func mobileSheetUnavailable(_ title: String) -> some View {
        ContentUnavailableView(
            title,
            systemImage: "exclamationmark.triangle",
            description: Text("请关闭此面板后重试。")
        )
        .frame(minWidth: 320, minHeight: 280)
    }
}

private struct MobileContextSheet: View {
    @ObservedObject var workspace: WorkspaceModel
    let onSelectWorkspace: (String) -> Void
    let onOpenProject: (ProjectSummary) -> Void
    let onOpenLauncher: () -> Void
    let onPresentPanel: (MobilePanel) -> Void
    @Environment(\.dismiss) private var dismiss

    private var accessibleProjects: [ProjectSummary] {
        workspace.projects.filter { !workspace.isProjectRestricted($0) }
    }

    var body: some View {
        NavigationStack {
            Form {
                currentContextSection
                workspacesSection
                projectsSection
                actionsSection
            }
            .formStyle(.grouped)
            .navigationTitle("工作区与项目")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") {
                        dismiss()
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("mobile-context-close")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("mobile-context-sheet")
        }
        .frame(minWidth: 360, idealWidth: 402, maxWidth: 402, minHeight: 560, idealHeight: 760, maxHeight: .infinity)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private var currentContextSection: some View {
        if let current = workspace.currentWorkspace {
            Section("当前") {
                LabeledContent {
                    Text(current.kind.title)
                        .foregroundStyle(.secondary)
                } label: {
                    Label(current.name, systemImage: current.kind == .personal ? "person.crop.circle" : "building.2")
                }

                if let tab = workspace.activeTab,
                   tab.utilityKind == nil,
                   let projectID = tab.projectID,
                   let project = workspace.project(withID: projectID) {
                    LabeledContent("当前项目", value: project.name)
                }
            }
        }
    }

    private var workspacesSection: some View {
        Section("工作区") {
            if workspace.workspaces.isEmpty {
                Text("暂无可访问的工作区")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(workspace.workspaces) { item in
                    Button {
                        onSelectWorkspace(item.id)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            Circle()
                                .fill(Color(hex: normalizedColor(item.colorHex)))
                                .frame(width: 10, height: 10)
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name)
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(workspaceSubtitle(item))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 8)

                            if item.id == workspace.currentWorkspaceID {
                                Image(systemName: "checkmark")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                                    .accessibilityHidden(true)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(item.name)，\(workspaceSubtitle(item))")
                    .accessibilityValue(item.id == workspace.currentWorkspaceID ? "当前工作区" : "未选择")
                    .accessibilityIdentifier("mobile-workspace-\(item.id)")
                }
            }
        }
    }

    private var projectsSection: some View {
        Section("项目") {
            if accessibleProjects.isEmpty {
                Text("当前工作区暂无可用项目")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(accessibleProjects) { project in
                    Button {
                        onOpenProject(project)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "square.stack.3d.up")
                                .font(.callout.weight(.medium))
                                .foregroundStyle(Color(hex: normalizedColor(project.colorHex)))
                                .frame(width: 24)
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(project.name)
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(project.code)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 8)

                            if workspace.activeTab?.projectID == project.id {
                                Image(systemName: "checkmark")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                                    .accessibilityHidden(true)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("打开项目 \(project.name)")
                    .accessibilityIdentifier("mobile-project-\(project.id)")
                }
            }

            Button {
                onOpenLauncher()
                dismiss()
            } label: {
                Label("浏览项目与新建项目…", systemImage: "rectangle.stack.badge.plus")
                    .frame(minHeight: 44, alignment: .leading)
            }
            .accessibilityIdentifier("mobile-open-project-list")
        }
    }

    private var actionsSection: some View {
        Section("管理与设置") {
            Button {
                onPresentPanel(.guide)
                dismiss()
            } label: {
                Label("操作指南", systemImage: "questionmark.circle")
                    .frame(minHeight: 44, alignment: .leading)
            }
            .accessibilityIdentifier("mobile-context-guide")

            Button {
                onPresentPanel(.settings)
                dismiss()
            } label: {
                Label(
                    WorkspaceUtilityTabKind.settings.title(for: workspace.currentWorkspace?.kind),
                    systemImage: "gearshape"
                )
                .frame(minHeight: 44, alignment: .leading)
            }
            .accessibilityIdentifier("mobile-context-settings")

            Button {
                onPresentPanel(.management)
                dismiss()
            } label: {
                Label("管理工作区", systemImage: "slider.horizontal.3")
                    .frame(minHeight: 44, alignment: .leading)
            }
            .disabled(workspace.currentWorkspace == nil)
            .accessibilityIdentifier("mobile-context-management")

            Button {
                onPresentPanel(.newWorkspace)
                dismiss()
            } label: {
                Label("新建工作区…", systemImage: "plus")
                    .frame(minHeight: 44, alignment: .leading)
            }
            .accessibilityIdentifier("mobile-context-new-workspace")
        }
    }

    private func workspaceSubtitle(_ item: Workspace) -> String {
        if item.isLegacyCompatibility {
            return item.kind == .personal ? "个人 · 兼容模式" : "兼容模式"
        }
        return "\(item.kind.title) · \(item.role?.title ?? "角色未知")"
    }

    private func normalizedColor(_ raw: String) -> String {
        WorkspaceInputValidation.normalizedColorHex(raw) ?? "#8E8E93"
    }
}

private struct MobileModelChangeObserver: View {
    @ObservedObject var model: AppModel
    let onChange: () -> Void

    var body: some View {
        Color.clear
            .onReceive(model.objectWillChange) { _ in
                onChange()
            }
            .accessibilityHidden(true)
    }
}
