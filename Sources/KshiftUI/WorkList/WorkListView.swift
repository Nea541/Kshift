import KshiftCore
import KshiftPresentation
import SwiftUI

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

    private let initialLayout: WorkListLayout?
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
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.model = model
        self.session = session
        self.workflowActionTitle = workflowActionTitle
        self.onOpenWorkflow = onOpenWorkflow
        self.onOpenProjectAudit = onOpenProjectAudit
        self.initialLayout = environment["KSHIFT_WORK_LIST_LAYOUT"].flatMap(WorkListLayout.init(rawValue:))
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
        .onChange(of: model.workItems) { _, _ in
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
        .accessibilityIdentifier("work-list-view")
    }

    private var toolbar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("需求工单")
                        .font(.title2.weight(.bold))
                    Text("统一事项 · 当前以\(selectedLayoutTitle)查看")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                toolbarActions
            }

            HStack(spacing: 8) {
                layoutPicker
                Spacer(minLength: 8)
                savedViewsMenu
                groupingMenu
                if session.query.layout == .table {
                    columnsMenu
                }
                expandCollapseMenu
            }

            HStack(spacing: 8) {
                searchField
                sourceScopePicker
                filterButton
                Text("\(session.presentation.flatRows.count) 项")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 26)
                    .background(Color.secondary.opacity(0.07), in: Capsule())
                Text("Revision \(model.snapshot?.project.revision ?? 0)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 26)
                    .background(Color.secondary.opacity(0.05), in: Capsule())
            }

            WorkListSummaryBar(aggregate: session.aggregate, demandMode: sourceScope == .demand)
        }
        .padding(.horizontal, horizontalSizeClass == .compact ? 12 : 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(.bar)
    }

    private var selectedLayoutTitle: String {
        workListLayoutTitle(session.query.layout)
    }

    private var toolbarActions: some View {
        HStack(spacing: 6) {
            if let workflowActionTitle, let onOpenWorkflow {
                toolbarIconButton(
                    title: workflowActionTitle,
                    symbol: "point.3.connected.trianglepath.dotted",
                    identifier: "workflow-open",
                    action: onOpenWorkflow
                )
            }
            toolbarIconButton(
                title: "刷新",
                symbol: "arrow.clockwise",
                identifier: "work-list-refresh",
                action: { Swift.Task { await model.refresh() } }
            )
            if let onOpenProjectAudit {
                toolbarIconButton(
                    title: "项目审计",
                    symbol: "clock.arrow.circlepath",
                    identifier: "project-audit",
                    action: onOpenProjectAudit
                )
            }
            githubCreateButton
        }
    }

    private func toolbarIconButton(
        title: String,
        symbol: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.callout.weight(.semibold))
                .frame(width: 34, height: 34)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(
                "搜索事项、编号、作者",
                text: Binding(
                    get: { session.query.filter.searchText },
                    set: { session.query.filter.searchText = $0 }
                )
            )
            .textFieldStyle(.plain)
        }
        .padding(.horizontal, 10)
        .frame(minWidth: horizontalSizeClass == .compact ? 150 : 210, maxWidth: 430)
        .frame(height: 34)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.secondary.opacity(0.12), lineWidth: 1)
        }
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
        .frame(width: horizontalSizeClass == .compact ? 150 : 176)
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
        HStack(spacing: 3) {
            ForEach(orderedLayouts, id: \.self) { layout in
                Button {
                    session.query.layout = layout
                } label: {
                    Label(workListLayoutTitle(layout), systemImage: layout.symbol)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .frame(minHeight: 30)
                        .foregroundStyle(session.query.layout == layout ? Color.white : Color.secondary)
                        .background(
                            session.query.layout == layout ? Color.accentColor : Color.clear,
                            in: RoundedRectangle(cornerRadius: 7)
                        )
                }
                .buttonStyle(.plain)
                .help(workListLayoutTitle(layout))
                .accessibilityLabel(workListLayoutTitle(layout))
                .accessibilityAddTraits(session.query.layout == layout ? .isSelected : [])
                .accessibilityIdentifier("work-layout-\(layout.rawValue)")
            }
        }
        .padding(3)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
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

    private var groupingMenu: some View {
        Menu {
            Toggle(
                "层级优先",
                isOn: Binding(
                    get: { session.query.groupingMode == .hierarchy },
                    set: { if $0 { session.query.groupingMode = .hierarchy } }
                )
            )
            Toggle(
                "字段优先",
                isOn: Binding(
                    get: { session.query.groupingMode == .field },
                    set: { if $0 { session.query.groupingMode = .field } }
                )
            )
            Divider()
            Picker("字段", selection: $session.query.groupField) {
                ForEach(WorkListGroupField.allCases) { field in
                    Text(field.title).tag(field)
                }
            }
            .disabled(session.query.groupingMode != .field)
            Divider()
            Picker("排序", selection: $session.query.sort) {
                ForEach(WorkItemSortOption.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
        } label: {
            if horizontalSizeClass == .compact {
                Image(systemName: "square.stack.3d.up")
                    .frame(width: 28, height: 28)
            } else {
                Label(
                    session.query.groupingMode == .hierarchy
                        ? "层级优先"
                        : "按\(session.query.groupField.title)",
                    systemImage: "square.stack.3d.up"
                )
                .font(.caption.weight(.semibold))
            }
        }
        .menuStyle(.button)
        .fixedSize()
        .help(session.query.groupingMode == .hierarchy ? "层级优先" : "按\(session.query.groupField.title)分组")
        .accessibilityLabel("分组与排序")
        .accessibilityIdentifier("work-list-grouping")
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
        .buttonStyle(.plain)
        .padding(.horizontal, 9)
        .frame(height: 32)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
        .popover(isPresented: $isShowingFilter, arrowEdge: .bottom) {
            WorkListFilterPopover(model: model, session: session)
        }
        .accessibilityIdentifier("work-list-filter")
    }

    private var savedViewsMenu: some View {
        Menu {
            Button("保存当前视图…") {
                isShowingSaveView = true
            }
            if !session.savedViews.isEmpty {
                Divider()
            }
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
        } label: {
            Label("视图", systemImage: "bookmark")
                .font(.caption.weight(.semibold))
        }
        .menuStyle(.button)
        .fixedSize()
        .accessibilityIdentifier("work-list-saved-views")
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
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .frame(minHeight: 34)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8))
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

    private var columnsMenu: some View {
        Menu {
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
        } label: {
            Label("列", systemImage: "rectangle.split.3x1")
                .font(.caption.weight(.semibold))
        }
        .menuStyle(.button)
        .fixedSize()
        .accessibilityIdentifier("work-table-columns")
    }

    private var expandCollapseMenu: some View {
        Menu {
            Button("全部展开") { session.expandAll() }
            Button("全部折叠") { session.collapseAll() }
            Button("重新载入视图") { session.synchronizeWithProject() }
        } label: {
            Image(systemName: "chevron.up.chevron.down")
                .frame(width: 28, height: 28)
        }
        .menuStyle(.button)
        .accessibilityLabel("展开与折叠")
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

private struct WorkListSummaryBar: View {
    let aggregate: WorkItemAggregate
    let demandMode: Bool

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                if demandMode {
                    metric("需求工单", value: "\(aggregate.total)", symbol: "bubble.left.and.bubble.right.fill", tint: Color(hex: "#FF9F0A"))
                    metric("待评审", value: "\(aggregate.review)", symbol: "eye.fill", tint: .purple)
                    metric("阻塞", value: "\(aggregate.blocked)", symbol: "exclamationmark.octagon.fill", tint: .orange)
                    metric("待同步", value: "\(aggregate.stale)", symbol: "arrow.triangle.2.circlepath", tint: .orange)
                } else {
                    metric("事项", value: "\(aggregate.total)", symbol: "square.stack.3d.up", tint: .blue)
                    metric("完成", value: "\(aggregate.done)", symbol: "checkmark.circle.fill", tint: .green)
                    metric("阻塞", value: "\(aggregate.blocked)", symbol: "exclamationmark.octagon.fill", tint: .orange)
                    metric("逾期", value: "\(aggregate.overdue)", symbol: "clock.badge.exclamationmark", tint: .red)
                    metric("评审", value: "\(aggregate.review)", symbol: "eye.fill", tint: .purple)
                    metric("已过期", value: "\(aggregate.stale)", symbol: "arrow.triangle.2.circlepath", tint: .orange)
                    metric(
                        "完成率",
                        value: "\(Int((aggregate.progress * 100).rounded()))%",
                        symbol: "chart.line.uptrend.xyaxis",
                        tint: .green
                    )
                }
            }
        }
    }

    private func metric(_ title: String, value: String, symbol: String, tint: Color) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .font(.title3.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Image(systemName: symbol)
                .font(.callout.weight(.semibold))
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 12)
        .frame(width: 142)
        .frame(minHeight: 58, alignment: .leading)
        .background(Color.secondary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.secondary.opacity(0.12), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
    }
}
