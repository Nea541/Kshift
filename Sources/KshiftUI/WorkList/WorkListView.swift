import KshiftCore
import KshiftPresentation
import SwiftUI

private enum WorkListToolbarMetrics {
    static let compactContentWidthThreshold: CGFloat = 860
    static let regularSearchMinWidth: CGFloat = 160
    static let regularSearchIdealWidth: CGFloat = 260
    static let regularSearchMaxWidth: CGFloat = 360
}

private enum WorkItemSourceScope: String, CaseIterable, Identifiable {
    case demand
    case all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .demand: "需求单"
        case .all: "全部事项"
        }
    }
}

struct WorkListView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var session: WorkListSession
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isShowingFilter = false
    @State private var isShowingSaveView = false
    @State private var isShowingGitHubCreate = false
    @State private var newViewName = ""
    @FocusState private var listHasFocus: Bool
    @Namespace private var toolbarGlassNamespace

    private let initialLayout: WorkListLayout?
    private let availableWidth: CGFloat?
    private let initialSelectedObjectID: String?
    private let workflowActionTitle: String?
    private let onOpenWorkflow: (() -> Void)?
    private let onOpenProjectAudit: (() -> Void)?

    init(
        model: AppModel,
        session: WorkListSession,
        workflowActionTitle: String? = nil,
        onOpenWorkflow: (() -> Void)? = nil,
        onOpenProjectAudit: (() -> Void)? = nil,
        availableWidth: CGFloat? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.model = model
        self.session = session
        self.workflowActionTitle = workflowActionTitle
        self.onOpenWorkflow = onOpenWorkflow
        self.onOpenProjectAudit = onOpenProjectAudit
        self.initialLayout = environment["KSHIFT_WORK_LIST_LAYOUT"].flatMap(WorkListLayout.init(rawValue:))
        self.availableWidth = availableWidth
        self.initialSelectedObjectID = environment["KSHIFT_WORK_LIST_INITIAL_ITEM"]
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if let error = model.workItemProjectionError {
                projectionErrorBanner(error)
            }
            if let notice = session.restorationNotice {
                restorationNoticeBanner(notice)
            }
            content
            if !session.checkedItemIDs.isEmpty {
                checkedBar
            }
            statusBar
        }
        .background(.clear)
        .sheet(isPresented: peekPresentationBinding) {
            peekSheet
        }
        .onAppear {
            session.synchronizeWithProject()
            session.applyInitialConfiguration(
                layout: initialLayout,
                selectedObjectID: initialSelectedObjectID
            )
        }
        .onChange(of: model.selectedProjectID) { _, _ in
            session.synchronizeWithProject()
        }
        .onChange(of: model.workItemProjectionRevision) { _, _ in
            session.synchronizeWithProject()
        }
        .onDisappear { session.saveCurrentPreferences() }
        .sheet(isPresented: $isShowingGitHubCreate) {
            GitHubCreateWorkItemEntry(
                model: model,
                bindings: githubBindings,
                onDismiss: { isShowingGitHubCreate = false },
                onRefreshProjection: {
                    Task { await model.refresh() }
                }
            )
        }
        .alert("保存当前视图", isPresented: $isShowingSaveView) {
            TextField("视图名称", text: $newViewName)
            Button("保存") {
                session.saveView(named: newViewName)
                newViewName = ""
            }
            Button("取消", role: .cancel) { newViewName = "" }
        } message: {
            Text("保存筛选、分组、排序、布局、列配置和展开状态。")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("work-list-view")
    }

    private var toolbar: some View {
        Group {
            if usesCompactToolbar {
                compactToolbar
            } else {
                regularToolbar
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, horizontalSizeClass == .compact ? 12 : 16)
        .padding(.vertical, horizontalSizeClass == .compact ? 8 : 10)
        .background(.bar)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("work-list-toolbar")
    }

    private var usesCompactToolbar: Bool {
        if horizontalSizeClass == .compact || dynamicTypeSize.isAccessibilitySize {
            return true
        }
        guard let availableWidth else { return false }
        return availableWidth < WorkListToolbarMetrics.compactContentWidthThreshold
    }

    private var usesMacOSPointerChrome: Bool {
        model.platformCapabilities.platform == .macOS && horizontalSizeClass == .regular
    }

    private var regularToolbar: some View {
        KshiftToolbarGlassRow(groupSpacing: 12) {
            layoutToolbarGroup

            searchField
                .frame(
                    minWidth: WorkListToolbarMetrics.regularSearchMinWidth,
                    idealWidth: WorkListToolbarMetrics.regularSearchIdealWidth,
                    maxWidth: WorkListToolbarMetrics.regularSearchMaxWidth
                )
                .layoutPriority(1)

            Spacer(minLength: 8)

            scopeToolbarGroup
            filteringToolbarGroup
            primaryToolbarGroup
        }
        .frame(minHeight: 44)
    }

    private var compactToolbar: some View {
        VStack(spacing: 8) {
            KshiftToolbarGlassRow(groupSpacing: 10) {
                layoutToolbarGroup
                Spacer(minLength: 8)
                primaryToolbarGroup
            }

            KshiftToolbarGlassRow(groupSpacing: 10) {
                searchField
                    .layoutPriority(1)
                scopeToolbarGroup
                filteringToolbarGroup
            }
        }
    }

    @ViewBuilder
    private var layoutToolbarGroup: some View {
        if usesMacOSPointerChrome {
            KshiftToolbarGroup(
                role: .display,
                identifier: "work-list-layout-group",
                namespace: toolbarGlassNamespace
            ) {
                layoutMenu
            }
        } else {
            KshiftToolbarGroup(
                role: .display,
                surface: .plain,
                identifier: "work-list-layout-group",
                namespace: toolbarGlassNamespace
            ) {
                layoutPicker
            }
        }
    }

    @ViewBuilder
    private var scopeToolbarGroup: some View {
        if usesMacOSPointerChrome {
            KshiftToolbarGroup(
                role: .display,
                identifier: "work-list-scope-group",
                namespace: toolbarGlassNamespace
            ) {
                sourceScopeMenu
            }
        } else {
            KshiftToolbarGroup(
                role: .display,
                surface: .plain,
                identifier: "work-list-scope-group",
                namespace: toolbarGlassNamespace
            ) {
                sourceScopePicker
            }
        }
    }

    private var filteringToolbarGroup: some View {
        KshiftToolbarGroup(
            role: .utility,
            identifier: "work-list-filter-group",
            namespace: toolbarGlassNamespace
        ) {
            HStack(spacing: 0) {
                filterButton
                    .labelStyle(.iconOnly)
                workListOptionsMenu
            }
        }
    }

    @ViewBuilder
    private var primaryToolbarGroup: some View {
        if !model.isReadOnlyAggregate {
            KshiftToolbarGroup(
                role: .primary,
                identifier: "work-list-primary-group",
                namespace: toolbarGlassNamespace
            ) {
                githubCreateButton
            }
        }
    }

    private var statusBar: some View {
        WorkListStatusBar(
            aggregate: session.aggregate,
            demandMode: sourceScope == .demand
        )
    }

    private var selectedLayoutTitle: String {
        workListLayoutTitle(session.query.layout)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(
                "搜索事项或编号",
                text: Binding(
                    get: { session.query.filter.searchText },
                    set: { session.query.filter.searchText = $0 }
                )
            )
            .textFieldStyle(.plain)
            .frame(height: 20)
            .accessibilityIdentifier("work-list-search-field")
        }
        .padding(.horizontal, 10)
        .frame(minWidth: 0, maxWidth: .infinity)
        .frame(height: 34)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.separator, lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("work-list-search")
    }

    private var sourceScopePicker: some View {
        Picker("事项范围", selection: sourceScopeBinding) {
            ForEach(WorkItemSourceScope.allCases) { scope in
                Text(scope.title).tag(scope)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: horizontalSizeClass == .compact ? 126 : 150)
        .help("需求单只显示 Discussion；Issue、PR、Check 和 Commit 可在「全部事项」中筛选和分组")
        .accessibilityLabel("事项范围")
        .accessibilityValue(sourceScope.title)
        .accessibilityIdentifier("work-list-source-scope")
    }

    private var sourceScopeMenu: some View {
        Menu {
            ForEach(WorkItemSourceScope.allCases) { scope in
                Button {
                    sourceScopeBinding.wrappedValue = scope
                } label: {
                    HStack {
                        Label(scope.title, systemImage: scope == .demand ? "tray.full" : "square.stack.3d.up")
                        if sourceScope == scope {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            toolbarMenuLabel(sourceScope.title, symbol: sourceScope == .demand ? "tray.full" : "square.stack.3d.up")
        }
        .menuStyle(.button)
        .buttonStyle(KshiftCompactGlassButtonStyle())
        .help("需求单只显示 Discussion；Issue、PR、Check 和 Commit 可在「全部事项」中筛选和分组")
        .accessibilityLabel("事项范围")
        .accessibilityValue(sourceScope.title)
        .accessibilityIdentifier("work-list-source-scope")
    }

    private var sourceScope: WorkItemSourceScope {
        session.query.filter.sourceKinds == [.discussion] ? .demand : .all
    }

    private var sourceScopeBinding: Binding<WorkItemSourceScope> {
        Binding(
            get: { sourceScope },
            set: { scope in
                var filter = session.query.filter
                filter.sourceKinds = scope == .demand ? [.discussion] : []
                session.applyFilter(filter)
            }
        )
    }

    private var layoutPicker: some View {
        Picker("展示形态", selection: $session.query.layout) {
            ForEach(orderedLayouts, id: \.self) { layout in
                Label(workListLayoutTitle(layout), systemImage: layout.symbol)
                    .tag(layout)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.large)
        .fixedSize()
        .help("切换当前业务对象的展示形态")
        .accessibilityLabel("展示形态")
        .accessibilityValue(selectedLayoutTitle)
    }

    private var layoutMenu: some View {
        Menu {
            ForEach(orderedLayouts, id: \.self) { layout in
                Button {
                    session.query.layout = layout
                } label: {
                    HStack {
                        Label(workListLayoutTitle(layout), systemImage: layout.symbol)
                        if session.query.layout == layout {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            toolbarMenuLabel(selectedLayoutTitle, symbol: session.query.layout.symbol)
        }
        .menuStyle(.button)
        .buttonStyle(KshiftCompactGlassButtonStyle())
        .help("切换当前业务对象的展示形态")
        .accessibilityLabel("展示形态")
        .accessibilityValue(selectedLayoutTitle)
        .accessibilityIdentifier("work-list-layout-picker")
    }

    private func toolbarMenuLabel(_ title: String, symbol: String) -> some View {
        HStack(spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.callout.weight(.semibold))
            Image(systemName: "chevron.down")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .padding(.horizontal, 8)
        .frame(minHeight: 34)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var orderedLayouts: [WorkListLayout] {
        [.list, .board, .timeline, .table]
    }

    private func workListLayoutTitle(_ layout: WorkListLayout) -> String {
        switch layout {
        case .list: return "列表"
        case .table: return "表格"
        case .board: return "看板"
        case .timeline: return "时间线"
        }
    }

    private var filterButton: some View {
        Button {
            isShowingFilter.toggle()
        } label: {
            Label(
                "筛选",
                systemImage: session.query.filter.isActive
                    ? "line.3.horizontal.decrease.circle.fill"
                    : "line.3.horizontal.decrease.circle"
            )
            .font(.caption.weight(.semibold))
        }
        .buttonStyle(KshiftCompactGlassButtonStyle())
        .popover(isPresented: $isShowingFilter, arrowEdge: .bottom) {
            WorkListFilterPopover(model: model, session: session)
        }
        .accessibilityIdentifier("work-list-filter")
    }

    private var githubBindings: [GitHubBindingOption] {
        GitHubBindingOption.options(from: session.projection.items)
    }

    private var canCreateGitHubItem: Bool {
        !githubBindings.isEmpty
            && model.client is any KshiftGitHubWriteBoundary
            && model.externalGitHubAccess.canWrite
    }

    private var githubCreateButton: some View {
        Button {
            isShowingGitHubCreate = true
        } label: {
            if horizontalSizeClass == .compact {
                Image(systemName: "plus")
                    .frame(width: 34, height: 34)
            } else {
                Label("新建", systemImage: "plus")
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 4)
            }
        }
        .buttonStyle(KshiftCompactAccentGlassButtonStyle())
        .controlSize(.large)
        .accessibilityLabel("新建 GitHub 事项")
        .accessibilityIdentifier("work-list-create-github-item")
        .accessibilityValue(canCreateGitHubItem ? "可用" : "等待 GitHub binding 或写权限")
        .opacity(canCreateGitHubItem ? 1 : 0.7)
        .help(
            githubBindings.isEmpty
                ? "当前项目没有可写的 GitHub binding"
                : "从当前 binding/repository 创建 Issue、Discussion 或已有分支 PR"
        )
    }

    private var workListOptionsMenu: some View {
        Menu {
            if let workflowActionTitle, let onOpenWorkflow {
                Button(workflowActionTitle, systemImage: "point.3.connected.trianglepath.dotted") {
                    onOpenWorkflow()
                }
                .accessibilityIdentifier("workflow-open")
                Divider()
            }

            Button("刷新", systemImage: "arrow.clockwise") {
                Swift.Task { await model.refresh() }
            }
            .accessibilityIdentifier("work-list-refresh")

            if let onOpenProjectAudit {
                Button("项目审计", systemImage: "clock.arrow.circlepath", action: onOpenProjectAudit)
            }

            Divider()
            Button("保存当前视图…", systemImage: "bookmark") {
                isShowingSaveView = true
            }
            if !session.savedViews.isEmpty {
                Menu("已保存视图", systemImage: "bookmark.fill") {
                    ForEach(session.savedViews) { view in
                        Button {
                            session.applySavedView(view.id)
                        } label: {
                            if session.activeSavedViewID == view.id {
                                Label(view.name, systemImage: "checkmark")
                            } else {
                                Text(view.name)
                            }
                        }
                        Button("删除 \(view.name)", role: .destructive) {
                            session.deleteSavedView(view.id)
                        }
                    }
                }
            }

            Divider()

            Picker(
                "分组方式",
                selection: Binding(
                    get: { session.query.groupingMode },
                    set: { session.query.groupingMode = $0 }
                )
            ) {
                Text("层级优先").tag(WorkListGroupingMode.hierarchy)
                Text("字段优先").tag(WorkListGroupingMode.field)
            }

            Picker("分组字段", selection: $session.query.groupField) {
                ForEach(WorkListGroupField.allCases) { field in
                    Text(field.title).tag(field)
                }
            }
            .disabled(session.query.groupingMode != .field)

            Picker("排序", selection: $session.query.sort) {
                ForEach(WorkItemSortOption.allCases) { option in
                    Text(option.title).tag(option)
                }
            }

            if session.query.layout == .table {
                Divider()
                Menu("显示列", systemImage: "rectangle.split.3x1") {
                    ForEach(WorkListColumn.allCases) { column in
                        Toggle(
                            column.title,
                            isOn: Binding(
                                get: { session.query.visibleColumns.contains(column) },
                                set: { selected in
                                    if selected {
                                        session.query.visibleColumns.insert(column)
                                    } else if session.query.visibleColumns.count > 1 {
                                        session.query.visibleColumns.remove(column)
                                    }
                                }
                            )
                        )
                    }
                }
            }

            Divider()
            Menu("展开与折叠", systemImage: "chevron.up.chevron.down") {
                Button("全部展开") { session.expandAll() }
                Button("全部折叠") { session.collapseAll() }
                Button("重新载入视图") { session.synchronizeWithProject() }
            }
        } label: {
            Image(systemName: "ellipsis")
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(.primary)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 20, height: 20)
        }
        .menuStyle(.button)
        .buttonStyle(KshiftCompactGlassButtonStyle())
        .tint(.secondary)
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityLabel("更多操作")
        .help("刷新、交付链路、项目审计、保存视图、排序、分组与列配置")
        .accessibilityIdentifier("work-list-more")
    }

    @ViewBuilder
    private var content: some View {
        if horizontalSizeClass == .compact {
            compactContent
        } else {
            interactiveLayoutContent
        }
    }

    private var peekPresentationBinding: Binding<Bool> {
        Binding(
            get: { session.isPeekPresented && session.selectedItem != nil },
            set: { if !$0 { session.closePeek() } }
        )
    }

    @ViewBuilder
    private var peekSheet: some View {
        if let item = session.selectedItem {
            if horizontalSizeClass == .regular {
                WorkItemPeek(model: model, session: session, item: item) {
                    session.closePeek()
                }
                .frame(
                    minWidth: 960,
                    idealWidth: 1120,
                    maxWidth: 1280,
                    minHeight: 680,
                    idealHeight: 800,
                    maxHeight: 900
                )
                .presentationBackground(.regularMaterial)
            } else {
                WorkItemPeek(model: model, session: session, item: item) {
                    session.closePeek()
                }
                .presentationDetents([.large])
                .presentationCompactAdaptation(.fullScreenCover)
            }
        }
    }

    private var interactiveLayoutContent: some View {
        layoutContent
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .focusable()
            .focused($listHasFocus)
            .onKeyPress(.downArrow) {
                session.selectNext(1)
                return .handled
            }
            .onKeyPress(.upArrow) {
                session.selectNext(-1)
                return .handled
            }
            .onKeyPress(.rightArrow) {
                if let id = session.selectedItemID, session.projection.childIDs(of: id).isEmpty == false {
                    session.expandedItemIDs.insert(id)
                }
                return .handled
            }
            .onKeyPress(.leftArrow) {
                if let id = session.selectedItemID, session.expandedItemIDs.contains(id) {
                    session.expandedItemIDs.remove(id)
                }
                return .handled
            }
            .onKeyPress(.escape) {
                session.clearSelection()
                return .handled
            }
            .onTapGesture { listHasFocus = true }
    }

    private var compactContent: some View {
        layoutContent
            .focusable()
            .focused($listHasFocus)
            .onKeyPress(.downArrow) {
                session.selectNext(1)
                return .handled
            }
            .onKeyPress(.upArrow) {
                session.selectNext(-1)
                return .handled
            }
            .onTapGesture { listHasFocus = true }
    }

    @ViewBuilder
    private var layoutContent: some View {
        switch session.query.layout {
        case .list:
            WorkListHierarchyList(
                model: model,
                session: session,
                compact: horizontalSizeClass == .compact
            )
        case .table:
            if horizontalSizeClass == .compact {
                VStack(spacing: 0) {
                    compactTableNotice
                    WorkListHierarchyList(model: model, session: session, compact: true)
                }
            } else {
                WorkTableLayout(model: model, session: session)
            }
        case .board:
            WorkBoardLayout(model: model, session: session)
        case .timeline:
            WorkTimelineLayout(model: model, session: session)
        }
    }

    private var compactTableNotice: some View {
        Text("窄屏使用层级卡片；Table 仅在常规宽度显示完整列。")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(.thinMaterial, in: Capsule())
            .padding(.top, 5)
            .accessibilityIdentifier("work-table-compact-fallback")
    }

    private var checkedBar: some View {
        HStack(spacing: 10) {
            Label("\(session.checkedItemIDs.count) 项已选择", systemImage: "checkmark.circle")
                .font(.caption.weight(.semibold))
            Spacer()
            Button("清除选择") { session.clearChecked() }
                .buttonStyle(.glass)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(.bar)
        .accessibilityIdentifier("work-list-checked-bar")
    }

    private func projectionErrorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color(hex: "#FF9F0A"))
            Text("GitHub projection 不可用：\(message)")
                .font(.caption)
                .lineLimit(2)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(hex: "#FF9F0A").opacity(0.08))
        .accessibilityIdentifier("work-list-projection-error")
    }

    private func restorationNoticeBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.uturn.backward.circle")
                .foregroundStyle(Color(hex: "#FF9F0A"))
            Text(message)
                .font(.caption)
                .lineLimit(2)
            Spacer()
            Button("关闭") { session.dismissRestorationNotice() }
                .buttonStyle(.plain)
                .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(hex: "#FF9F0A").opacity(0.08))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("work-list-restoration-notice")
    }
}

private struct WorkListStatusBar: View {
    let aggregate: WorkItemAggregate
    let demandMode: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) {
            fullStatus
            compactStatus
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 32)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityIdentifier("work-list-status-bar")
    }

    private var fullStatus: some View {
        HStack(spacing: 12) {
            total
            progress
            Spacer(minLength: 12)
            metric("已完成", value: aggregate.done, tint: .green)
            metric("待评审", value: aggregate.review, tint: .purple)
            metric("受阻", value: aggregate.blocked, tint: .orange)
            if aggregate.stale > 0 {
                metric("待同步", value: aggregate.stale, tint: Color(hex: "#FF9F0A"))
            }
        }
    }

    private var compactStatus: some View {
        HStack(spacing: 10) {
            total
            progress
            Spacer(minLength: 4)
            metric("完成", value: aggregate.done, tint: .green)
            metric("评审", value: aggregate.review, tint: .purple)
            metric("受阻", value: aggregate.blocked, tint: .orange)
        }
    }

    private var total: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text("\(aggregate.total)")
                .font(.callout.monospacedDigit().weight(.semibold))
            Text(demandMode ? "需求单" : "事项")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .fixedSize()
    }

    private var progress: some View {
        HStack(spacing: 7) {
            ProgressView(value: aggregate.progress)
                .frame(width: 76)
            Text("\(Int((aggregate.progress * 100).rounded()))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
        }
    }

    private func metric(_ title: String, value: Int, tint: Color) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            Text(title)
                .foregroundStyle(.secondary)
            Text("\(value)")
                .monospacedDigit()
                .foregroundStyle(.primary)
        }
        .font(.caption)
        .fixedSize()
    }

    private var accessibilitySummary: String {
        let scope = demandMode ? "需求单" : "事项"
        return "\(aggregate.total) 个\(scope)，完成率 \(Int((aggregate.progress * 100).rounded()))%，已完成 \(aggregate.done)，待评审 \(aggregate.review)，受阻 \(aggregate.blocked)，待同步 \(aggregate.stale)"
    }
}
