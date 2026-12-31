import KshiftCore
import SwiftUI

struct PlannerView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var workspace: WorkspaceModel
    @ObservedObject var workListSession: WorkListSession
    let project: ProjectSummary?
    private let onOpenPlanDepth: () -> Void
    private let onOpenProjectAudit: (() -> Void)?
    private let onOpenWorkListAudit: (() -> Void)?
    private let workflowEntryTitle: String?
    private let workListWorkflowTitle: String?
    private let onOpenWorkflow: () -> Void
    private let hidesPlannerHeader: Bool
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isShowingFilters = false
    @State private var isShowingCompactSearch = false
    @State private var isShowingCompactViewMenu = false
    @Namespace private var toolbarGlassNamespace

    init(
        model: AppModel,
        workspace: WorkspaceModel,
        project: ProjectSummary?,
        workListSession: WorkListSession,
        onOpenPlanDepth: @escaping () -> Void = {},
        onOpenProjectAudit: (() -> Void)? = nil,
        onOpenWorkListAudit: (() -> Void)? = nil,
        workflowEntryTitle: String? = nil,
        workListWorkflowTitle: String? = nil,
        onOpenWorkflow: @escaping () -> Void = {},
        hidesPlannerHeader: Bool = false
    ) {
        self.model = model
        self.workspace = workspace
        self.workListSession = workListSession
        self.project = project
        self.onOpenPlanDepth = onOpenPlanDepth
        self.onOpenProjectAudit = onOpenProjectAudit
        self.onOpenWorkListAudit = onOpenWorkListAudit
        self.workflowEntryTitle = workflowEntryTitle
        self.workListWorkflowTitle = workListWorkflowTitle
        self.onOpenWorkflow = onOpenWorkflow
        self.hidesPlannerHeader = hidesPlannerHeader
    }

    private var usesAccessibilityLayout: Bool {
        dynamicTypeSize.isAccessibilitySize
    }

    private var projectTitleFont: Font {
        if usesAccessibilityLayout {
            return .title3.weight(.bold)
        }
        return horizontalSizeClass == .compact
            ? .title2.weight(.bold)
            : .title.weight(.bold)
    }

    private var selectedDateTitle: String {
        switch model.viewMode {
        case .workList:
            return "需求工作台"
        case .board:
            return "全部任务 · \(model.filteredTasks.count) 项"
        case .calendar:
            return model.calendarRangeTitle
        case .peopleSchedule:
            return model.selectedDate.formatted(
                Date.FormatStyle(timeZone: model.projectTimeZone)
                    .weekday(.wide)
                    .month(.wide)
                    .day()
            )
        }
    }

    var body: some View {
        GeometryReader { proxy in
            if usesAccessibilityLayout && model.viewMode == .board {
                VStack(alignment: .leading, spacing: 0) {
                    if !hidesPlannerHeader {
                        plannerHeader
                    }
                    BoardView(model: model)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                plannerLayout(in: proxy.size)
            }
        }
    }

    @ViewBuilder
    private var plannerHeader: some View {
        if model.viewMode != .workList {
            VStack(alignment: .leading, spacing: 0) {
                header
                    .padding(.horizontal, horizontalSizeClass == .compact ? 16 : 20)
                    .padding(.top, horizontalSizeClass == .compact ? 8 : 12)
                    .padding(.bottom, horizontalSizeClass == .compact ? 8 : 10)

                if horizontalSizeClass == .regular,
                   model.viewMode != .peopleSchedule,
                   model.viewMode != .calendar {
                    SummaryStrip(model: model)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 10)
                }

                Divider()
                    .opacity(0.5)
            }
        }
    }

    private func plannerLayout(in size: CGSize) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !hidesPlannerHeader,
               !(model.viewMode == .peopleSchedule && horizontalSizeClass == .regular) {
                plannerHeader
            }

            Group {
                switch model.viewMode {
                case .peopleSchedule:
                    PeopleScheduleView(model: model, onOpenProjectAudit: onOpenProjectAudit)
                case .workList:
                    WorkListView(
                        model: model,
                        session: workListSession,
                        workflowActionTitle: workListWorkflowTitle,
                        onOpenWorkflow: onOpenWorkflow,
                        onOpenProjectAudit: onOpenWorkListAudit,
                        availableWidth: size.width
                    )
                case .board:
                    BoardView(model: model)
                case .calendar:
                    CalendarView(model: model)
                }
            }
            .padding(.bottom, showsFloatingAddButton ? floatingAddButtonBottomPadding : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
        .background(.clear)
        .overlay(alignment: .bottomTrailing) {
            if showsFloatingAddButton {
                TaskCreationButton(
                    model: model,
                    assigneeIDs: [],
                    arrowEdge: .bottom
                ) {
                    Image(systemName: "plus")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(
                            width: FloatingAddButtonMetrics.diameter,
                            height: FloatingAddButtonMetrics.diameter
                        )
                        .background(Color(hex: "#003F80"), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular, in: Capsule())
                .padding(FloatingAddButtonMetrics.margin)
                .accessibilityLabel("添加任务")
                .accessibilityIdentifier("add-task")
            }
        }
    }

    private var showsFloatingAddButton: Bool {
        !model.isReadOnlyAggregate
            && horizontalSizeClass != .regular
            && model.viewMode != .workList
    }

    private var floatingAddButtonBottomPadding: CGFloat {
        usesAccessibilityLayout ? 132 : 76
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: usesAccessibilityLayout ? 12 : 8) {
            HStack(alignment: horizontalSizeClass == .compact ? .center : .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    projectHeading
                    Text(selectedDateTitle)
                        .font(horizontalSizeClass == .compact ? .body.weight(.semibold) : .title3.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("selected-date")
                }
                Spacer()
                if horizontalSizeClass == .compact {
                    if model.viewMode != .workList {
                        compactSearchButton
                    }
                    compactViewModeMenu
                }
                if horizontalSizeClass == .regular,
                   model.viewMode != .peopleSchedule,
                   !model.isReadOnlyAggregate {
                    planDepthButton
                }
                if model.isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("正在刷新")
                }
            }

            plannerControls
        }
    }

    private var compactSearchButton: some View {
        Button {
            isShowingCompactSearch.toggle()
        } label: {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 30, height: 30)
        }
        .buttonStyle(KshiftCompactGlassButtonStyle())
        .frame(minWidth: 44, minHeight: 44)
        .help("搜索任务")
        .accessibilityLabel("搜索任务")
        .accessibilityIdentifier("compact-search-button")
        .popover(isPresented: $isShowingCompactSearch, arrowEdge: .bottom) {
            WorkspaceSearchField(text: $model.searchText)
                .padding(12)
                .frame(width: 260)
                .accessibilityIdentifier("compact-search-popover")
        }
    }

    private var planDepthButton: some View {
        Button(action: onOpenPlanDepth) {
            Image(systemName: "chart.bar.doc.horizontal")
                .font(.title3.weight(.semibold))
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(KshiftCompactGlassButtonStyle())
        .accessibilityLabel("计划深度")
        .accessibilityHint("打开甘特、历史、附件和报告")
        .accessibilityIdentifier("open-plan-depth")
    }

    private var compactViewModeMenu: some View {
        Button {
            isShowingCompactViewMenu.toggle()
        } label: {
            HStack(spacing: 2) {
                Image(systemName: model.viewMode.symbol)
                    .font(.system(size: 15, weight: .semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .frame(width: 30, height: 30)
        }
        .buttonStyle(KshiftCompactGlassButtonStyle())
        .frame(minWidth: 44, minHeight: 44)
        .help("切换规划视图")
        .accessibilityLabel("切换规划视图")
        .accessibilityValue(model.viewMode.title)
        .accessibilityIdentifier("compact-view-mode-menu")
        .popover(isPresented: $isShowingCompactViewMenu, arrowEdge: .bottom) {
            compactViewModePopover
        }
    }

    private var compactViewModePopover: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(PlannerViewMode.allCases) { mode in
                Button {
                    model.viewMode = mode
                    isShowingCompactViewMenu = false
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: mode.symbol)
                            .frame(width: 20)
                        Text(mode.title)
                        Spacer(minLength: 16)
                        if model.viewMode == mode {
                            Image(systemName: "checkmark")
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换到\(mode.title)")
                .accessibilityValue(model.viewMode == mode ? "已选择" : "未选择")
                .accessibilityIdentifier("compact-view-mode-option-\(mode.rawValue)")
            }

            if model.viewMode != .peopleSchedule, !model.isReadOnlyAggregate {
                Divider()
                    .padding(.vertical, 4)
                Button {
                    isShowingCompactViewMenu = false
                    onOpenPlanDepth()
                } label: {
                    Label("计划深度", systemImage: "chart.bar.doc.horizontal")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("计划深度")
                .accessibilityIdentifier("compact-plan-depth")
            }
        }
        .padding(8)
        .frame(minWidth: 220)
    }

    // Keep the 44pt workflow target inside the title row. Baseline-aligning
    // a separate glass button with the entire heading pushes the date and list down.
    @ViewBuilder
    private var projectHeading: some View {
        if let workflowEntryTitle, horizontalSizeClass == .regular {
            HStack(spacing: 8) {
                projectTitle
                Spacer(minLength: 4)
                Button(action: onOpenWorkflow) {
                    Label(workflowEntryTitle, systemImage: "point.3.connected.trianglepath.dotted")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .glassEffect(.regular.interactive(), in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("workflow-open")
                .keyboardShortcut("w", modifiers: [.command, .option])
            }
        } else {
            projectTitle
        }
    }

    @ViewBuilder
    private var projectTitle: some View {
        if horizontalSizeClass == .regular {
            VStack(alignment: .leading, spacing: 2) {
                if workspace.platform.platform == .iOS {
                    Text(workspaceContextText)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .accessibilityLabel("当前工作区，\(workspaceContextText)")
                        .accessibilityIdentifier("current-workspace-context")
                }
                Text(project?.name ?? "Kshift")
                    .font(projectTitleFont)
                    .dynamicTypeSize(.large ... .accessibility1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
        } else {
            HStack(alignment: .center, spacing: 8) {
                WorkspaceSwitcherButton(workspace: workspace, style: .compact)
                    .fixedSize(horizontal: true, vertical: false)
                ProjectSwitcherButton(
                    workspace: workspace,
                    project: project,
                    style: .title
                )
                .layoutPriority(1)
            }
        }
    }

    private var workspaceContextText: String {
        guard let current = workspace.currentWorkspace else { return "未选择工作区" }
        let role = current.isLegacyCompatibility
            ? "兼容模式"
            : (current.role?.title ?? "角色未知")
        return "\(current.name) · \(current.kind.title) · \(role)"
    }

    @ViewBuilder
    private var plannerControls: some View {
        if model.viewMode == .calendar {
            calendarControls
        } else if model.viewMode == .workList || model.viewMode == .peopleSchedule {
            // Compact Work List carries its own toolbar and compact People
            // Schedule owns the unique schedule toolbar. The compact header
            // exposes view switching once, in `compactViewModeMenu`.
            EmptyView()
        } else if usesAccessibilityLayout {
            accessibilityControls
        } else if horizontalSizeClass == .regular {
            KshiftToolbarGlassRow(groupSpacing: 12) {
                KshiftToolbarGroup(
                    role: .navigation,
                    identifier: "planner-navigation-group",
                    namespace: toolbarGlassNamespace
                ) {
                    dateNavigation
                }

                Spacer(minLength: 8)

                KshiftToolbarGroup(
                    role: .utility,
                    identifier: "planner-utility-group",
                    namespace: toolbarGlassNamespace
                ) {
                    PlannerUtilityControls(model: model)
                }
            }
        } else {
            compactBoardToolbar
        }
    }

    private var compactBoardToolbar: some View {
        KshiftToolbarGlassRow(groupSpacing: 8) {
            KshiftToolbarGroup(
                role: .navigation,
                identifier: "planner-navigation-group",
                namespace: toolbarGlassNamespace
            ) {
                dateNavigation
            }

            Spacer(minLength: 0)

            KshiftToolbarGroup(
                role: .utility,
                surface: .plain,
                identifier: "planner-utility-group",
                namespace: toolbarGlassNamespace
            ) {
                HStack(spacing: 4) {
                    filterButton
                    compactBoardOverflowMenu
                }
            }
        }
    }

    private var compactBoardOverflowMenu: some View {
        Menu {
            BoardGroupingPicker(model: model, fallback: .status)
            Divider()
            Section("排序") {
                ForEach(TaskSortOption.allCases) { option in
                    Toggle(option.title, isOn: Binding(
                        get: { model.sortOption == option },
                        set: { isSelected in
                            if isSelected {
                                model.sortOption = option
                            }
                        }
                    ))
                    .accessibilityIdentifier("sort-option-\(option.rawValue)")
                }
            }

            Divider()

            Button {
                Swift.Task { await model.refresh() }
            } label: {
                Label("刷新共享快照", systemImage: "arrow.clockwise")
            }
            .accessibilityIdentifier("refresh-button")

            if let onOpenProjectAudit {
                Button {
                    onOpenProjectAudit()
                } label: {
                    Label("项目审计", systemImage: "clock.arrow.circlepath")
                }
                .accessibilityIdentifier("project-audit")
            }

            if let workflowEntryTitle {
                Button {
                    onOpenWorkflow()
                } label: {
                    Label(workflowEntryTitle, systemImage: "point.3.connected.trianglepath.dotted")
                }
                .accessibilityIdentifier("workflow-open")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 30, height: 30)
        }
        .menuStyle(.button)
        .buttonStyle(KshiftCompactGlassButtonStyle())
        .frame(minWidth: 44, minHeight: 44)
        .help("更多操作")
        .accessibilityLabel("更多操作")
        .accessibilityValue("看板分组、排序、刷新、审计与交付链路")
        .accessibilityIdentifier("planner-overflow")
    }

    private var usesCompactCalendarChrome: Bool {
        horizontalSizeClass == .compact || usesAccessibilityLayout
    }

    private var usesDesktopMacOSChrome: Bool {
        model.platformCapabilities.platform == .macOS
            && horizontalSizeClass == .regular
            && !usesAccessibilityLayout
    }

    private var calendarControls: some View {
        ViewThatFits(in: .horizontal) {
            KshiftToolbarGlassRow(groupSpacing: 10) {
                KshiftToolbarGroup(
                    role: .navigation,
                    identifier: "calendar-navigation-group",
                    namespace: toolbarGlassNamespace
                ) {
                    calendarRangeNavigation
                }

                KshiftToolbarGroup(
                    role: .display,
                    surface: usesDesktopMacOSChrome ? .glass : .plain,
                    identifier: "calendar-presentation-group",
                    namespace: toolbarGlassNamespace
                ) {
                    calendarPresentationControl
                }

                Spacer(minLength: 4)

                KshiftToolbarGroup(
                    role: .utility,
                    identifier: "calendar-utility-group",
                    namespace: toolbarGlassNamespace
                ) {
                    calendarUtilityControls
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                KshiftToolbarGlassRow(groupSpacing: 10) {
                    KshiftToolbarGroup(
                        role: .navigation,
                        identifier: "calendar-navigation-group",
                        namespace: toolbarGlassNamespace
                    ) {
                        calendarRangeNavigation
                    }
                }

                KshiftToolbarGlassRow(groupSpacing: 10) {
                    KshiftToolbarGroup(
                        role: .display,
                        identifier: "calendar-presentation-group-fallback",
                        namespace: toolbarGlassNamespace
                    ) {
                        calendarPresentationControl
                    }

                    KshiftToolbarGroup(
                        role: .utility,
                        identifier: "calendar-utility-group-fallback",
                        namespace: toolbarGlassNamespace
                    ) {
                        calendarUtilityControls
                    }
                }
            }
        }
    }

    private var calendarRangeNavigation: some View {
        HStack(spacing: 8) {
            Button {
                model.shiftCalendarRange(-1)
            } label: {
                Image(systemName: "chevron.left")
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(KshiftCompactGlassButtonStyle())
            .frame(minWidth: 44, minHeight: 44)
            .help(model.calendarPresentation.navigationStep)
            .accessibilityLabel("上一范围")
            .accessibilityIdentifier("calendar-previous")

            Button {
                model.selectCalendarToday()
            } label: {
                if usesCompactCalendarChrome {
                    Image(systemName: "calendar.badge.clock")
                        .frame(width: 30, height: 30)
                } else {
                    Label("今天", systemImage: "calendar.badge.clock")
                        .labelStyle(.titleAndIcon)
                        .font(.callout.weight(.semibold))
                        .frame(minHeight: 32)
                }
            }
            .buttonStyle(KshiftCompactGlassButtonStyle())
            .frame(minWidth: usesCompactCalendarChrome ? 44 : 60, minHeight: 44)
            .help("回到项目今天")
            .accessibilityLabel("今天")
            .accessibilityIdentifier("calendar-today")

            Button {
                model.shiftCalendarRange(1)
            } label: {
                Image(systemName: "chevron.right")
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(KshiftCompactGlassButtonStyle())
            .frame(minWidth: 44, minHeight: 44)
            .help(model.calendarPresentation.navigationStep)
            .accessibilityLabel("下一范围")
            .accessibilityIdentifier("calendar-next")

            if !usesCompactCalendarChrome {
                datePickerControl
            }
        }
    }

    @ViewBuilder
    private var calendarPresentationControl: some View {
        if usesCompactCalendarChrome {
            compactCalendarPresentationMenu
        } else if usesDesktopMacOSChrome {
            calendarPresentationMenu
        } else {
            calendarPresentationPicker
        }
    }

    private var calendarPresentationPicker: some View {
        Picker("日历视图", selection: $model.calendarPresentation) {
            ForEach(CalendarPresentation.allCases) { presentation in
                Text(presentation.title).tag(presentation)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: CGFloat(CalendarPresentation.allCases.count) * 50)
        .accessibilityLabel("日历视图")
        .accessibilityValue(model.calendarPresentation.title)
        .accessibilityIdentifier("calendar-presentation")
    }

    private var calendarPresentationMenu: some View {
        Menu {
            calendarPresentationMenuContent
        } label: {
            HStack(spacing: 6) {
                Image(systemName: model.calendarPresentation.symbol)
                Text(model.calendarPresentation.title)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .font(.callout.weight(.semibold))
            .frame(minHeight: 32)
        }
        .menuStyle(.button)
        .buttonStyle(KshiftCompactGlassButtonStyle())
        .accessibilityLabel("日历视图")
        .accessibilityValue(model.calendarPresentation.title)
        .accessibilityIdentifier("calendar-presentation")
    }

    private var compactCalendarPresentationMenu: some View {
        Menu {
            calendarPresentationMenuContent
        } label: {
            HStack(spacing: 2) {
                Text(model.calendarPresentation.title)
                    .font(.callout.weight(.semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(KshiftCompactGlassButtonStyle())
        .accessibilityLabel("切换日历视图")
        .accessibilityValue(model.calendarPresentation.title)
        .accessibilityIdentifier("calendar-presentation")
    }

    @ViewBuilder
    private var calendarPresentationMenuContent: some View {
        Section("日历视图") {
            ForEach(CalendarPresentation.allCases) { presentation in
                Toggle(isOn: Binding(
                    get: { model.calendarPresentation == presentation },
                    set: { isSelected in
                        if isSelected {
                            model.setCalendarPresentation(presentation)
                        }
                    }
                )) {
                    Label(presentation.title, systemImage: presentation.symbol)
                }
            }
        }
    }

    private var calendarUtilityControls: some View {
        HStack(spacing: 0) {
            PlannerUtilityControls(model: model, showsFilter: false)
            filterButton
        }
    }

    private var accessibilityControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            KshiftToolbarGroup(
                role: .navigation,
                identifier: "planner-navigation-group",
                namespace: toolbarGlassNamespace
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    dateStepButtons
                    datePickerControl
                }
            }

            if horizontalSizeClass == .regular {
                compactDisplayGroup
            }
            compactActionBar
        }
    }

    private var compactDisplayGroup: some View {
        KshiftToolbarGlassRow(groupSpacing: 10) {
            KshiftToolbarGroup(
                role: .display,
                surface: .plain,
                identifier: "planner-display-group",
                namespace: toolbarGlassNamespace
            ) {
                viewModePicker
            }
        }
    }

    private var viewModePicker: some View {
        Picker("规划视图", selection: $model.viewMode) {
            ForEach(PlannerViewMode.allCases) { mode in
                Label(mode.title, systemImage: mode.symbol)
                    .tag(mode)
            }
        }
        .pickerStyle(.segmented)
    }

    private var compactActionBar: some View {
        KshiftToolbarGlassRow(groupSpacing: 10) {
            KshiftToolbarGroup(
                role: .utility,
                identifier: "planner-utility-group",
                namespace: toolbarGlassNamespace
            ) {
                HStack(spacing: 0) {
                    filterButton
                    refreshButton
                    PlannerUtilityControls(model: model, showsFilter: false)
                }
            }
        }
    }

    private var filterButton: some View {
        Button {
            isShowingFilters.toggle()
        } label: {
            Image(systemName: model.filter.isActive
                ? "line.3.horizontal.decrease.circle.fill"
                : "line.3.horizontal.decrease.circle")
                .frame(width: 30, height: 30)
        }
        .buttonStyle(KshiftCompactGlassButtonStyle())
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityLabel("筛选任务")
        .accessibilityIdentifier("filter-button")
        .popover(isPresented: $isShowingFilters, arrowEdge: .bottom) {
            FilterPopover(model: model)
        }
    }

    private var refreshButton: some View {
        Button {
            Swift.Task { await model.refresh() }
        } label: {
            Image(systemName: "arrow.clockwise")
                .frame(width: 30, height: 30)
        }
        .buttonStyle(KshiftCompactGlassButtonStyle())
        .accessibilityLabel("刷新共享快照")
        .accessibilityIdentifier("refresh-button")
    }

    private var dateNavigation: some View {
        HStack(spacing: 8) {
            dateStepButtons
            datePickerControl
        }
    }

    private var dateStepButtons: some View {
        HStack(spacing: 8) {
            Button {
                model.addDaysToSelection(-1)
            } label: {
                Image(systemName: "chevron.left")
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(KshiftCompactGlassButtonStyle())
            .accessibilityLabel("前一天")

            Button {
                model.selectToday()
            } label: {
                Image(systemName: "calendar.badge.clock")
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(KshiftCompactGlassButtonStyle())
            .accessibilityLabel("今天")

            Button {
                model.addDaysToSelection(1)
            } label: {
                Image(systemName: "chevron.right")
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(KshiftCompactGlassButtonStyle())
            .accessibilityLabel("后一天")
        }
    }

    private var datePickerControl: some View {
        KshiftProjectDatePickerButton(
            title: "选择日期",
            selection: Binding(
                get: { model.selectedDate },
                set: { model.selectDate($0) }
            ),
            calendar: model.projectCalendar,
            identifier: "planner-date-picker"
        )
        .fixedSize()
    }


}

struct PlannerUtilityControls: View {
    @ObservedObject var model: AppModel
    var showsFilter: Bool = true
    @State private var isShowingFilters = false

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                if model.viewMode == .board {
                    BoardGroupingPicker(model: model, fallback: .status)
                    Divider()
                }
                ForEach(TaskSortOption.allCases) { option in
                    Toggle(option.title, isOn: Binding(
                        get: { model.sortOption == option },
                        set: { isSelected in
                            if isSelected {
                                model.sortOption = option
                            }
                        }
                    ))
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .frame(width: 30, height: 30)
            }
            .menuStyle(.button)
            .buttonStyle(KshiftCompactGlassButtonStyle())
            .accessibilityLabel(model.viewMode == .board ? "看板分组与排序" : "排序")
            .accessibilityIdentifier("sort-menu")

            if showsFilter {
                Button {
                    isShowingFilters.toggle()
                } label: {
                    Image(systemName: model.filter.isActive
                        ? "line.3.horizontal.decrease.circle.fill"
                        : "line.3.horizontal.decrease.circle")
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(KshiftCompactGlassButtonStyle())
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .help("筛选任务")
                .accessibilityLabel("筛选任务")
                .accessibilityIdentifier("filter-button")
                .popover(isPresented: $isShowingFilters, arrowEdge: .bottom) {
                    FilterPopover(model: model)
                }
            }
        }
    }
}

struct SummaryStrip: View {
    @ObservedObject var model: AppModel

    private var scopedTasks: [TaskItem] {
        switch model.viewMode {
        case .board, .calendar:
            model.filteredTasks
        case .peopleSchedule, .workList:
            model.selectedDateTasks
        }
    }

    private var completedCount: Int {
        scopedTasks.filter { $0.status == .done }.count
    }

    private var blockedCount: Int {
        scopedTasks.filter { $0.status == .blocked }.count
    }

    private var scopeTitle: String {
        switch model.viewMode {
        case .board, .calendar: "匹配任务"
        case .peopleSchedule, .workList: "当日任务"
        }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                SummaryMetric(
                    title: scopeTitle,
                    value: String(scopedTasks.count),
                    symbol: "checklist",
                    tint: .blue
                )
                .accessibilityIdentifier("daily-task-count")
                SummaryMetric(
                    title: "已完成",
                    value: String(completedCount),
                    symbol: "checkmark.circle.fill",
                    tint: .green
                )
                SummaryMetric(
                    title: "受阻",
                    value: String(blockedCount),
                    symbol: "exclamationmark.octagon.fill",
                    tint: .orange
                )
                SummaryMetric(
                    title: "完成率",
                    value: "\(completionPercent)%",
                    symbol: "chart.bar.fill",
                    tint: .purple
                )
            }
            .padding(.vertical, 2)
        }
    }

    private var completionPercent: Int {
        guard !scopedTasks.isEmpty else { return 0 }
        return Int(
            (Double(completedCount) / Double(scopedTasks.count) * 100)
                .rounded()
        )
    }
}

struct SummaryMetric: View {
    let title: String
    let value: String
    let symbol: String
    let tint: Color

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.kshiftForceReduceTransparency) private var forceReduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(
                    width: dynamicTypeSize.isAccessibilitySize ? 44 : 28,
                    height: dynamicTypeSize.isAccessibilitySize ? 44 : 28
                )
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.headline.monospacedDigit())
                    .lineLimit(1)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(
            minWidth: dynamicTypeSize.isAccessibilitySize ? 260 : 128,
            alignment: .leading
        )
        .fixedSize(horizontal: false, vertical: true)
        .background(
            reduceTransparency || forceReduceTransparency ? AnyShapeStyle(.background) : AnyShapeStyle(.thinMaterial),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) \(value)")
    }
}

/// Geometry of the compact floating add-task button. Scrolling lists that sit
/// under the button reserve `clearance` at their end so the last row can
/// scroll fully above it (#176).
enum FloatingAddButtonMetrics {
    static let diameter: CGFloat = 48
    static let margin: CGFloat = 20
    static var clearance: CGFloat { diameter + margin * 2 }
}
