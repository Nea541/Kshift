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
        case .board: "square.grid.2x2.fill"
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
    case detail(String)

    var id: String {
        switch self {
        case let .panel(panel):
            return "panel-\(panel.id)"
        case let .detail(taskID):
            return "detail-\(taskID)"
        }
    }
}

private enum MobileContextAction {
    case workspace(String)
    case project(String)
    case launcher
    case panel(MobilePanel)
}

struct MobileShellView: View {
    @ObservedObject var workspace: WorkspaceModel
    @StateObject private var launcherState: ProjectLauncherState
    @ScaledMetric(relativeTo: .headline) private var boardTitleSize: CGFloat = 17
    @State private var activePanel: MobilePanel?
    @State private var pendingContextAction: MobileContextAction?
    @State private var isSearchPresented = false
    @State private var modelRevision = 0
    @FocusState private var isSearchFieldFocused: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(workspace: WorkspaceModel) {
        self.workspace = workspace
        _launcherState = StateObject(
            wrappedValue: ProjectLauncherState(workspace: workspace)
        )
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

    private var activeUtilityKind: WorkspaceUtilityTabKind? {
        workspace.activeTab?.utilityKind
    }

    var body: some View {
        let _ = modelRevision
        let composer = quickDraft
        VStack(spacing: 0) {
            if let activeUtilityKind {
                utilityNavigationBar(activeUtilityKind)
            } else if let model = contentModel, model.viewMode == .board, !isSearchPresented {
                boardNavigationBar(model)
            } else if workspace.platform.platform == .macOS || contentModel == nil || isSearchPresented {
                topNavigationBar
            }
            if let model = contentModel, let conflict = model.conflict {
                ConflictBanner(model: model, notice: conflict)
                    .padding(.horizontal, 12)
            }
            mainContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(MobileGroupedPageBackground())
        .allowsHitTesting(composer == nil)
        .accessibilityHidden(composer != nil)
        .overlay(alignment: .bottom) {
            if let composer, let model = sheetModel {
                TaskEditorView(
                    model: model,
                    initialDraft: composer,
                    onQuickDismiss: {
                        model.editorDraft = nil
                        model.detailTaskID = nil
                    }
                )
                .id(composer.taskID ?? composer.id.uuidString)
                .environment(\.mobileTaskWorkspace, workspace.currentWorkspace)
            }
        }
        .onChange(of: composer != nil) { _, presented in
            if presented { isSearchFieldFocused = false }
        }
        .onChange(of: contentModel.map(ObjectIdentifier.init)) {
            isSearchFieldFocused = false
            isSearchPresented = false
        }
        .onChange(of: workspace.currentWorkspaceID) {
            pendingContextAction = nil
            isSearchPresented = false
            isSearchFieldFocused = false
            activePanel = nil
        }
        .background {
            if let model = contentModel {
                MobileModelChangeObserver(model: model) {
                    modelRevision &+= 1
                }
            }
        }
        .mobileSheet(item: presentedSheetBinding, onDismiss: finishContextAction) { sheet in
            sheetContent(sheet)
                .environment(\.horizontalSizeClass, .compact)
                .environment(\.kshiftAdaptiveLayoutMode, .mobile)
                .environment(\.mobileTaskWorkspace, workspace.currentWorkspace)
                .frame(idealWidth: 402, idealHeight: 680)
                .presentationDetents([.large])
        }
        .mobileAlert(
            "删除任务？",
            isPresented: Binding(
                get: { contentModel?.taskPendingDeletion != nil },
                set: { if !$0 { contentModel?.cancelDelete() } }
            ),
            presenting: contentModel?.taskPendingDeletion
        ) { task in
            MobileActionButton("删除", role: .destructive) {
                Swift.Task { _ = await contentModel?.deleteTask(task) }
            }
            MobileActionButton("取消", role: .cancel) {
                contentModel?.cancelDelete()
            }
        } message: { task in
            Text("删除“\(task.title)”后无法撤销。")
        }
        .mobileAlert("操作失败", isPresented: Binding(
            get: { contentModel?.errorMessage != nil },
            set: { if !$0 { contentModel?.clearError() } }
        )) {
            MobileActionButton("关闭", role: .cancel) { contentModel?.clearError() }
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
        .focusedSceneValue(\.kshiftMobileEditorPresented, composer != nil)
        .accessibilityIdentifier("mobile-shell")
        .accessibilityLabel("Kshift iOS 移动界面")
        .accessibilityValue(selectedDestination?.title ?? "工作区")
    }

    // MARK: - Navigation

    private func boardNavigationBar(_ model: AppModel) -> some View {
        let list = model.mobileBoardScope.showsList
        return ZStack {
            Text(model.mobileBoardScope.navigationTitle(for: model.mobileBoardGrouping))
                .font(.system(size: boardTitleSize, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 50)
                .accessibilityAddTraits(.isHeader)
            HStack {
                if list {
                    Button {
                        model.mobileBoardScope = MobileBoardScope()
                    } label: {
                        Image(systemName: "chevron.backward")
                            .font(.body.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("返回\(model.mobileBoardGrouping.title)")
                    .accessibilityIdentifier("mobile-board-back")
                }
                Spacer()
                MobileGlassActionGroup { overflowMenu }
                    .frame(width: 44, height: 44)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(MobileBoardBackground())
    }

    @ViewBuilder
    private func boardMenuActions(_ model: AppModel) -> some View {
        BoardGroupingPicker(model: model, fallback: .priority)
        Divider()
        if !model.mobileBoardScope.showsList {
            MobileActionButton("任务列表", systemImage: "list.bullet") {
                model.mobileBoardScope.mode = .list(nil)
            }
            .accessibilityIdentifier("mobile-board-list")
        }
        MobileActionButton("搜索任务", systemImage: "magnifyingglass") {
            isSearchPresented = true
        }
        .accessibilityIdentifier("mobile-search-button")
        MobileActionButton("切换项目 · \(contextPrimaryTitle)", systemImage: "square.stack.3d.up") {
            presentPanel(.context)
        }
        .accessibilityIdentifier("mobile-context-button")
        Divider()
    }

    private var topNavigationBar: some View {
        Group {
            if isSearchPresented, let model = contentModel {
                inlineSearchBar(model)
            } else {
                standardNavigationBar
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mobile-navigation-bar")
    }

    private var standardNavigationBar: some View {
        HStack(spacing: 10) {
            contextButton
                .layoutPriority(1)

            Spacer(minLength: 8)

            MobileGlassActionGroup {
                if contentModel != nil { searchButton }
                overflowMenu.frame(width: 44, height: 44)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("mobile-navigation-actions")

            if let model = contentModel, !model.isTaskReadOnly {
                addTaskButton(model)
            }
        }
        .frame(minHeight: 44)
    }

    private var searchButton: some View {
        Button {
            isSearchPresented = true
        } label: {
            Image(systemName: contentModel?.searchText.isEmpty == false ? "magnifyingglass.circle.fill" : "magnifyingglass")
                .font(.body.weight(.medium))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("搜索任务")
        .accessibilityLabel("搜索任务")
        .accessibilityValue(contentModel?.searchText ?? "")
        .accessibilityIdentifier("mobile-search-button")
    }

    private var usesProjectSubtitle: Bool {
        workspace.platform.platform == .iOS && contentModel != nil
            && dynamicTypeSize > .large
    }

    private var contextButton: some View {
        Button {
            presentPanel(.context)
        } label: {
            HStack(spacing: 8) {
                contextIdentityIcon

                if !usesProjectSubtitle {
                    Text(contextPrimaryTitle)
                        .font(.headline)
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .minimumScaleFactor(0.9)
                        .frame(maxWidth: workspace.platform.platform == .iOS && contentModel != nil ? 116 : nil)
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

    private var contextIdentityIcon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color(hex: contextIdentityColorHex))

            Image(systemName: contextIdentitySymbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .symbolRenderingMode(.monochrome)
        }
        .frame(width: 28, height: 28)
        .accessibilityHidden(true)
    }

    private func inlineSearchBar(_ model: AppModel) -> some View {
        MobileGlassCapsule(minHeight: 52, horizontalPadding: 2) {
            HStack(spacing: 2) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 8)
                    .accessibilityHidden(true)

                TextField("搜索任务", text: Binding(get: { model.searchText }, set: { model.searchText = $0 }))
                    .textFieldStyle(.plain)
                    .font(.body)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .disableAutocorrection(true)
                    .focused($isSearchFieldFocused)
                    .submitLabel(.search)
                    .onSubmit { isSearchFieldFocused = false }
                    .onAppear { isSearchFieldFocused = true }
                    .accessibilityLabel("搜索任务")
                    .accessibilityIdentifier("mobile-search-field")

                if !model.searchText.isEmpty {
                    Button {
                        model.searchText = ""
                        isSearchFieldFocused = true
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

                Button {
                    model.searchText = ""
                    isSearchFieldFocused = false
                    isSearchPresented = false
                } label: {
                    Text("取消")
                        .font(.subheadline)
                        .fixedSize()
                        .foregroundStyle(Color.accentColor)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("mobile-search-cancel")
            }
        }
    }

    private var hasActiveFilters: Bool {
        guard let model = contentModel else { return false }
        return model.filter.isActive || model.sortOption != .manual
    }

    private var overflowMenu: some View {
        MobileMenu("更多操作") {
            if let model = contentModel {
                if model.viewMode == .board { boardMenuActions(model) }
                MobileActionButton {
                    presentPanel(.filters)
                } label: {
                    Label("筛选与排序…", systemImage: "line.3.horizontal.decrease.circle")
                }
                .accessibilityIdentifier("mobile-overflow-filters")

                if hasActiveFilters {
                    MobileActionButton("重置筛选与排序", systemImage: "arrow.uturn.backward") {
                        model.filter.reset()
                        model.sortOption = .manual
                    }
                    .accessibilityIdentifier("mobile-overflow-reset-filters")
                }
                MobileActionButton {
                    Swift.Task { await model.refresh() }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .disabled(model.isLoading)
                .accessibilityIdentifier("mobile-overflow-refresh")

                Divider()
            }

            MobileActionButton {
                presentPanel(.guide)
            } label: {
                Label("操作指南", systemImage: "questionmark.circle")
            }
            .accessibilityIdentifier("mobile-overflow-guide")

            MobileActionButton {
                presentPanel(.settings)
            } label: {
                Label(
                    WorkspaceUtilityTabKind.settings.title(for: workspace.currentWorkspace?.kind),
                    systemImage: "gearshape"
                )
            }
            .accessibilityIdentifier("mobile-overflow-settings")

            MobileActionButton {
                presentPanel(.management)
            } label: {
                Label("管理工作区", systemImage: "slider.horizontal.3")
            }
            .disabled(workspace.currentWorkspace == nil)
            .accessibilityIdentifier("mobile-overflow-management")
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.medium))
                .frame(width: 44, height: 44)
                .overlay(alignment: .topTrailing) {
                    if hasActiveFilters {
                        Image(systemName: "line.3.horizontal.decrease.circle.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.accentColor)
                            .padding(2)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .help("更多操作")
        .accessibilityLabel("更多操作")
        .accessibilityValue(hasActiveFilters ? "已筛选或排序" : "")
        .accessibilityIdentifier("mobile-overflow-menu")
    }

    private func utilityNavigationBar(_ kind: WorkspaceUtilityTabKind) -> some View {
        MobileUtilityBar(
            title: kind.title(for: workspace.currentWorkspace?.kind),
            trailing: MobileBarAction(title: "完成", identifier: "mobile-utility-done") {
                guard let activeTab = workspace.activeTab else { return }
                Swift.Task { await workspace.closeTab(activeTab.id) }
            }
        )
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
        MobileGlassCapsule(minHeight: 56, horizontalPadding: 0) {
            mobileTabBarItems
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
        if workspace.platform.platform == .iOS {
            TabView(selection: Binding(
                get: { MobileDestination(viewMode: model.viewMode) },
                set: { destination in selectDestination(destination) }
            )) {
                ForEach(MobileDestination.allCases) { destination in
                    let compactTitle = (destination == .calendar || destination == .board) && !usesProjectSubtitle
                    Tab(destination.title, systemImage: destination.symbol, value: destination) {
                        NavigationStack {
                            Group {
                                if usesProjectSubtitle {
                                    page(destination, model: model)
                                        .navigationSubtitle(contextPrimaryTitle)
                                } else {
                                    page(destination, model: model)
                                }
                            }
                            .navigationTitle(compactTitle ? "" : destination.title)
                            .toolbarTitleDisplayMode(compactTitle ? .inline : .automatic)
                            .toolbar { projectToolbar(model) }
                            .toolbarVisibility(isSearchPresented || destination == .board ? .hidden : .automatic, for: .automatic)
                        }
                    }
                    .accessibilityIdentifier(tabIdentifier(destination))
                }
            }
            .id(ObjectIdentifier(model))
        } else {
            page(MobileDestination(viewMode: model.viewMode), model: model)
                .safeAreaInset(edge: .bottom, spacing: 0) { mobileTabBar }
        }
    }

    @ToolbarContentBuilder
    private func projectToolbar(_ model: AppModel) -> some ToolbarContent {
        if !isSearchPresented && model.viewMode != .board {
            ToolbarItem(placement: .navigation) {
                contextButton.fixedSize(horizontal: true, vertical: false)
            }
            .sharedBackgroundVisibility(.hidden)

            ToolbarItemGroup(placement: .primaryAction) {
                searchButton
                overflowMenu
            }
            if !model.isTaskReadOnly {
                ToolbarSpacer(.fixed, placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) {
                    addTaskButton(model)
                }
            }
        }
    }

    private func addTaskButton(_ model: AppModel) -> some View {
        Button {
            model.presentNewTaskForCurrentView(assigneeIDs: [])
        } label: {
            Label("新建任务", systemImage: "plus")
                .labelStyle(.iconOnly)
                .font(.title3.weight(.medium))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.circle)
        .accessibilityIdentifier("mobile-add-task")
    }

    @ViewBuilder
    private func page(_ destination: MobileDestination, model: AppModel) -> some View {
        VStack(spacing: 0) {
            if model.isTaskReadOnly {
                let description = model.isReadOnlyAggregate ? "个人项目汇总 · 只读" : "此项目仅可查看"
                Label(description, systemImage: "lock")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(description)
                    .accessibilityIdentifier("mobile-project-readonly")
            }
            destinationContent(destination, model: model)
        }
    }

    @ViewBuilder
    private func destinationContent(_ destination: MobileDestination, model: AppModel) -> some View {
        switch destination.viewMode {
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
            .id(workspace.currentWorkspaceID)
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
            mobileProjectUnavailable(title: "项目不可用", message: message)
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
                    message: "请重新加载这个项目，或返回列表选择其他项目。"
                ) {
                    Swift.Task { await workspace.retry(tab) }
                }
            }
        }
    }

    private func mobileProjectUnavailable(
        title: String,
        message: String,
        retryID: String = "project-retry",
        retry: (() -> Void)? = nil
    ) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            if let retry {
                Button("重试", action: retry)
                    .accessibilityIdentifier(retryID)
            }
            openProjectListButton
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("project-access-unavailable")
    }

    private var openProjectListButton: some View {
        Button("打开项目列表") { workspace.openLauncherInNewTab() }
            .accessibilityIdentifier("open-project-launcher")
    }

    private var mobileEmptyWorkspace: some View {
        ContentUnavailableView {
            Label("当前工作区没有打开的项目", systemImage: "rectangle.stack.badge.plus")
        } description: {
            Text(workspace.canCreateProject ? "从列表中选择项目，或创建新项目。" : "从列表中选择你有权查看的项目。")
        } actions: {
            openProjectListButton
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mobile-empty-workspace")
    }

    private var mobileWorkspaceRecovery: some View {
        ContentUnavailableView {
            Label("没有可访问的工作区", systemImage: "person.2.slash")
        } description: {
            Text(workspace.errorMessage ?? "请重新加载，或联系工作区所有者确认你的访问权限。")
        } actions: {
            Button("重新加载工作区") {
                Swift.Task { await workspace.refreshWorkspaces() }
            }
            .accessibilityIdentifier("workspace-reload")
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workspace-access-recovery")
    }

    // MARK: - Actions

    private var currentWorkspaceColorHex: String {
        let raw = workspace.currentWorkspace?.colorHex ?? "#8E8E93"
        return WorkspaceInputValidation.normalizedColorHex(raw) ?? "#8E8E93"
    }

    private var contextIdentityColorHex: String {
        if let tab = workspace.activeTab,
           tab.utilityKind == nil,
           tab.state != .launcher,
           let project = workspace.project(withID: tab.projectID) {
            let raw = project.colorHex
            return WorkspaceInputValidation.normalizedColorHex(raw) ?? currentWorkspaceColorHex
        }
        return currentWorkspaceColorHex
    }

    private var contextIdentitySymbol: String {
        if let tab = workspace.activeTab,
           tab.utilityKind == nil,
           tab.state != .launcher,
           workspace.project(withID: tab.projectID) != nil {
            return "square.stack.3d.up.fill"
        }
        if workspace.currentWorkspace?.kind == .personal {
            return "person.fill"
        }
        return "building.2.fill"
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

    private func selectDestination(_ destination: MobileDestination) {
        guard let model = contentModel, model.viewMode != destination.viewMode else { return }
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

    private func finishContextAction() {
        guard let action = pendingContextAction else { return }
        pendingContextAction = nil
        switch action {
        case let .panel(panel):
            presentPanel(panel)
        case let .workspace(id):
            guard id != workspace.currentWorkspaceID else { return }
            Swift.Task { _ = await workspace.selectWorkspace(id) }
        case let .project(id):
            guard let project = workspace.project(withID: id), !workspace.isProjectRestricted(project) else { return }
            Swift.Task { await workspace.openProject(project, behavior: .currentTab) }
        case .launcher:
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

    private var quickDraft: TaskDraft? {
        guard activePanel == nil, let model = sheetModel, !model.isTaskReadOnly else { return nil }
        if let draft = model.editorDraft { return draft }
        guard let task = model.task(withID: model.detailTaskID) else { return nil }
        return model.editDraft(for: task)
    }

    private var presentedSheet: MobilePresentedSheet? {
        if let activePanel {
            return .panel(activePanel)
        }
        guard let model = sheetModel, model.isTaskReadOnly else { return nil }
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
                onSelectWorkspace: { pendingContextAction = .workspace($0) },
                onOpenProject: { pendingContextAction = .project($0.id) },
                onOpenLauncher: { pendingContextAction = .launcher },
                onPresentPanel: { pendingContextAction = .panel($0) }
            )
        case .filters:
            if let model = sheetModel {
                FilterPopover(model: model, adaptsToSheet: true)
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
        case .management:
            WorkspaceManagementView(
                workspace: workspace,
                workspaceID: workspace.currentWorkspaceID,
                embeddedInTab: false
            )
        case .guide:
            WorkspaceGuidePopover(workspace: workspace)
                .presentationDragIndicator(.visible)
        case .newWorkspace:
            NewWorkspaceSheet(workspace: workspace)
        }
    }

    private func mobileSheetUnavailable(_ title: String) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: "exclamationmark.triangle")
        } actions: {
            Button { presentedSheetBinding.wrappedValue = nil } label: {
                Text("关闭").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityIdentifier("mobile-unavailable-close")
        }
    }
}

private struct MobileContextSheet: View {
    @ObservedObject var workspace: WorkspaceModel
    let onSelectWorkspace: (String) -> Void
    let onOpenProject: (ProjectSummary) -> Void
    let onOpenLauncher: () -> Void
    let onPresentPanel: (MobilePanel) -> Void
    @MobileDismiss private var dismiss

    @State private var query = ""
    private var keyword: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var matchingWorkspaces: [Workspace] {
        workspace.workspaces.filter { keyword.isEmpty || $0.name.localizedStandardContains(keyword) }
    }

    private var accessibleProjects: [ProjectSummary] {
        workspace.projects.filter { !workspace.isProjectRestricted($0) }
    }

    private var matchingProjects: [ProjectSummary] {
        accessibleProjects.filter {
            keyword.isEmpty || $0.name.localizedStandardContains(keyword) || $0.code.localizedStandardContains(keyword)
        }
    }

    var body: some View {
        MobileUtilityPage(
            title: "工作区与项目",
            isMac: workspace.platform.platform == .macOS,
            trailing: MobileBarAction(title: "完成", identifier: "mobile-context-close") { dismiss() }
        ) {
            Form {
                Group {
                    if workspace.workspaces.count + accessibleProjects.count > 6 || !query.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                            TextField("搜索工作区或当前空间的项目", text: $query)
                                .textFieldStyle(.plain)
                                .disableAutocorrection(true)
                                .submitLabel(.search)
                                .accessibilityIdentifier("mobile-context-search")
                            if !query.isEmpty {
                                Button { query = "" } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("清除搜索")
                                .accessibilityIdentifier("mobile-context-clear")
                            }
                        }
                        .frame(minHeight: 44)
                    }
                    if !keyword.isEmpty && matchingWorkspaces.isEmpty && matchingProjects.isEmpty {
                        Text("没有匹配的工作区或项目").foregroundStyle(.secondary)
                    }
                    if keyword.isEmpty || !matchingWorkspaces.isEmpty { workspacesSection }
                    if keyword.isEmpty || !matchingProjects.isEmpty { projectsSection }
                    if keyword.isEmpty { actionsSection }
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            }
            .formStyle(.grouped)
            .scrollDismissesKeyboard(.interactively)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("mobile-context-sheet")
        }
        .presentationDragIndicator(.visible)
    }

    private var workspacesSection: some View {
        Section("工作区") {
            if workspace.workspaces.isEmpty {
                Text("暂无可访问的工作区")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(matchingWorkspaces) { item in
                    Button {
                        onSelectWorkspace(item.id)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            MobileWorkspaceIdentity(workspace: item, role: item.role, compact: true)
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
                    .accessibilityAddTraits(item.id == workspace.currentWorkspaceID ? .isSelected : [])
                    .accessibilityIdentifier("mobile-workspace-\(item.id)")
                }
            }
            Button {
                onPresentPanel(.newWorkspace)
                dismiss()
            } label: {
                Label("新建团队工作区", systemImage: "plus")
                    .frame(minHeight: 44, alignment: .leading)
            }
            .accessibilityIdentifier("mobile-context-new-workspace")
        }
    }

    private var projectsSection: some View {
        Section(workspace.currentWorkspace.map { "\($0.name) 的项目" } ?? "项目") {
            if accessibleProjects.isEmpty {
                Text("当前工作区暂无可用项目")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(matchingProjects) { project in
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
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(project.code)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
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
                    .accessibilityAddTraits(workspace.activeTab?.projectID == project.id ? .isSelected : [])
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
