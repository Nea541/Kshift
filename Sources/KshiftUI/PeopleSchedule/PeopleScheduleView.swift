import KshiftCore
import SwiftUI

struct PeopleScheduleView: View {
    @ObservedObject var model: AppModel
    let onOpenProjectAudit: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var horizontalOffset: CGFloat = 0
    @State private var viewportWidth: CGFloat = 0
    @State private var isShowingSettings = false
    @State private var isShowingFilters = false
    @State private var hasRestoredScroll = false
    @State private var weekScrollPosition: String?
    @Namespace private var toolbarGlassNamespace

    private var rows: [RuntimeScheduleRow] {
        model.runtimeScheduleRows()
    }

    private var personCount: Int {
        rows.filter { $0.person != nil }.count
    }

    private var dateWidth: CGFloat {
        dynamicTypeSize.isAccessibilitySize
            ? max(model.scheduleDateColumnWidth, 160)
            : model.scheduleDateColumnWidth
    }
    private var peopleWidth: CGFloat {
        dynamicTypeSize.isAccessibilitySize
            ? max(model.schedulePeopleColumnWidth, 240)
            : model.schedulePeopleColumnWidth
    }
    private var headerHeight: CGFloat { 62 * typeScale }
    private var strongTextColor: Color { colorScheme == .dark ? .white : .black }
    private var isAccessibilityTextSize: Bool { dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        VStack(spacing: 0) {
            scheduleToolbar
            Divider().opacity(0.5)

            if horizontalSizeClass == .compact {
                if model.schedulePresentation.isCalendarStyle {
                    PeopleScheduleCalendarContentView(model: model)
                } else {
                    compactSchedule
                }
            } else {
                regularScheduleContent
            }
        }
        .background(.background)
        // Establish the container first so the identifier and label describe
        // the container itself instead of propagating onto every child control.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("people-schedule-view")
        .accessibilityLabel("人员排期，\(personCount) 人，\(model.scheduleRangeTitle)")
    }

    private var regularScheduleContent: some View {
        Group {
            if model.schedulePresentation.isCalendarStyle {
                PeopleScheduleCalendarContentView(model: model)
            } else if model.schedulePresentation == .matrix {
                scheduleLoadMatrix
            } else {
                GeometryReader { proxy in
                    ScrollView(.vertical) {
                        HStack(alignment: .top, spacing: 0) {
                            peopleColumn
                                .frame(width: peopleWidth)

                            Divider()
                                .overlay(.separator)

                            timelineColumn(width: max(proxy.size.width - peopleWidth - 1, 1))
                        }
                        .frame(minHeight: proxy.size.height, alignment: .topLeading)
                    }
                    .scrollIndicators(.visible)
                }
            }
        }
    }

    private var scheduleLoadMatrix: some View {
        GeometryReader { proxy in
            let columnWidth = matrixColumnWidth(availableWidth: proxy.size.width)
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(spacing: 0) {
                    HStack(spacing: 0) {
                        matrixPeopleHeader

                        ForEach(Array(model.scheduleDays.enumerated()), id: \.offset) { _, day in
                            PeopleScheduleMatrixDayHeader(
                                model: model,
                                day: day,
                                isToday: model.isProjectToday(day),
                                isSelected: model.projectCalendar.isDate(day, inSameDayAs: model.selectedDate),
                                width: columnWidth,
                                height: headerHeight
                            )
                            .frame(width: columnWidth)
                        }
                    }

                    ForEach(rows) { row in
                        HStack(spacing: 0) {
                            PeopleSchedulePersonHeader(
                                model: model,
                                row: row,
                                height: matrixRowHeight,
                                laneHeight: laneHeight
                            )
                            .frame(width: peopleWidth)

                            ForEach(Array(model.scheduleDays.enumerated()), id: \.offset) { index, day in
                                PeopleScheduleMatrixCell(
                                    model: model,
                                    row: row,
                                    day: day,
                                    dayIndex: index,
                                    width: columnWidth,
                                    height: matrixRowHeight,
                                    usesPointerDensity: usesPointerDensity,
                                    typeScale: typeScale
                                )
                            }
                        }
                        Divider().opacity(0.5)
                    }
                }
                .frame(
                    minWidth: peopleWidth + CGFloat(model.scheduleDays.count) * columnWidth,
                    alignment: .topLeading
                )
            }
            .scrollIndicators(.visible)
            .defaultScrollAnchor(.topLeading)
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func matrixColumnWidth(availableWidth: CGFloat) -> CGFloat {
        guard !model.scheduleDays.isEmpty else { return dateWidth }
        let remainingWidth = max(availableWidth - peopleWidth, dateWidth)
        return max(dateWidth, floor(remainingWidth / CGFloat(model.scheduleDays.count)))
    }

    private var matrixPeopleHeader: some View {
        HStack(spacing: 8) {
            Image(systemName: "person.3.sequence.fill")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("人员")
                .font(.caption.weight(.bold))
                .foregroundStyle(strongTextColor)
            Spacer()
            Text("\(personCount)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(strongTextColor)
        }
        .padding(.horizontal, 14)
        .frame(width: peopleWidth, height: headerHeight)
        .background(.background)
    }

    private var matrixRowHeight: CGFloat {
        ScheduleTaskMetrics.matrixRowHeight(
            density: model.scheduleDensity,
            macOSPointer: usesPointerDensity,
            typeScale: typeScale
        )
    }

    private var compactSchedule: some View {
        VStack(spacing: 0) {
            compactWeekStrip
                .padding(.horizontal, 12)

            Divider().opacity(0.4)

            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 10) {
                    compactTaskSummary

                    ForEach(rows) { row in
                        CompactSchedulePersonSection(model: model, row: row)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
                // Keep the last person card scrollable above the floating
                // add button (#176).
                .padding(.bottom, FloatingAddButtonMetrics.clearance)
            }
            .scrollIndicators(.visible)
            .accessibilityLabel("人员排期，\(personCount) 人，\(model.scheduleRangeTitle)")
            .accessibilityIdentifier("schedule-content-scroll")
        }
    }

    /// Counts tasks inside the shown range, so the number matches the week
    /// strip. A task with several assignees appears in several rows but
    /// counts once.
    private var compactTaskSummary: some View {
        let visibleTaskCount = Set(rows.flatMap { $0.tasks.map(\.id) }).count
        return Text("\(visibleTaskCount) 项任务 · \(personCount) 人")
            .font(.caption.weight(.medium))
            .foregroundStyle(strongTextColor)
            .accessibilityIdentifier("schedule-task-summary")
    }

    /// Weeks that have tasks, plus the current and selected weeks.
    private var compactWeekBuckets: [PeopleScheduleWeekBucket] {
        PeopleScheduleLayout.weekBuckets(
            for: model.filteredTasks,
            alwaysInclude: [model.projectToday, model.selectedDate],
            calendar: model.scheduleCalendar
        )
    }

    /// The selected chip exists only in week scope. Month scope shows a whole
    /// month, so no single week is selected there.
    private var compactSelectedWeekStart: Date? {
        guard model.schedulePeriod == .week else { return nil }
        return model.scheduleRangeStart
    }

    private var compactSelectedWeekID: String? {
        compactSelectedWeekStart.map { weekBucketID($0) }
    }

    private func weekBucketID(_ date: Date) -> String {
        KshiftDate.isoString(from: date, calendar: model.projectCalendar)
    }

    private var compactWeekChipWidth: CGFloat? { isAccessibilityTextSize ? 280 : nil }

    /// Week-level quick filter. Each chip is one week that has tasks; tapping
    /// it shows that week. The strip scrolls horizontally and keeps the
    /// selected week in view.
    private var compactWeekStrip: some View {
        let buckets = compactWeekBuckets
        let selectedWeekID = compactSelectedWeekID
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 6) {
                ForEach(buckets) { bucket in
                    compactWeekChip(
                        bucket,
                        isSelected: weekBucketID(bucket.start) == selectedWeekID
                    )
                    .id(weekBucketID(bucket.start))
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 2)
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $weekScrollPosition, anchor: .leading)
        .onAppear {
            weekScrollPosition = selectedWeekID
        }
        .onChange(of: selectedWeekID) { _, newValue in
            weekScrollPosition = newValue
        }
        .onChange(of: isAccessibilityTextSize) { _, _ in
            weekScrollPosition = selectedWeekID
        }
        // A horizontal scroll view is vertically flexible; fix it to the chip
        // height so the chips can still grow with Dynamic Type.
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 4)
        .background(.background)
        .accessibilityIdentifier("schedule-week-strip")
    }

    private func compactWeekChip(_ bucket: PeopleScheduleWeekBucket, isSelected: Bool) -> some View {
        let isCurrentWeek = bucket.contains(model.projectToday)
        return Button {
            selectWeek(bucket)
        } label: {
            VStack(spacing: 1) {
                Text(weekRangeLabel(bucket))
                    .font(.footnote.monospacedDigit().weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Text(weekDetailLabel(bucket, isCurrentWeek: isCurrentWeek))
                    .font(.caption.weight(isCurrentWeek ? .bold : .medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            // Text keeps the strong color in every state; the selected week is
            // marked by the tinted fill and accent border, which keeps text
            // contrast independent of the accent color.
            .foregroundStyle(strongTextColor)
            .lineLimit(isAccessibilityTextSize ? 2 : 1)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .frame(width: compactWeekChipWidth)
            .clipped()
            .frame(minHeight: 44)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.clear)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.separator),
                        lineWidth: isSelected ? 1.5 : 1
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(width: compactWeekChipWidth)
        .accessibilityLabel(weekAccessibilityLabel(bucket, isCurrentWeek: isCurrentWeek, isSelected: isSelected))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(
            "schedule-week-\(KshiftDate.isoString(from: bucket.start, calendar: model.projectCalendar))"
        )
    }

    /// Shows the tapped week. Month scope switches to week scope, so a chip
    /// tap always narrows the list to one week. Inside the current week the
    /// selection stays on today; other weeks select their first day.
    private func selectWeek(_ bucket: PeopleScheduleWeekBucket) {
        model.setSchedulePeriod(.week)
        let today = model.projectToday
        model.selectDate(bucket.contains(today) ? today : bucket.start)
    }

    private func weekRangeLabel(_ bucket: PeopleScheduleWeekBucket) -> String {
        let calendar = model.projectCalendar
        let startMonth = calendar.component(.month, from: bucket.start)
        let startDay = calendar.component(.day, from: bucket.start)
        let endMonth = calendar.component(.month, from: bucket.end)
        let endDay = calendar.component(.day, from: bucket.end)
        if startMonth == endMonth {
            return "\(startMonth)/\(startDay)–\(endDay)"
        }
        return "\(startMonth)/\(startDay)–\(endMonth)/\(endDay)"
    }

    private func weekDetailLabel(_ bucket: PeopleScheduleWeekBucket, isCurrentWeek: Bool) -> String {
        let count = bucket.taskCount == 0 ? "无任务" : "\(bucket.taskCount) 项"
        return isCurrentWeek ? "本周 · \(count)" : count
    }

    private func weekAccessibilityLabel(
        _ bucket: PeopleScheduleWeekBucket,
        isCurrentWeek: Bool,
        isSelected: Bool
    ) -> String {
        let style = Date.FormatStyle(timeZone: model.projectTimeZone).month(.wide).day()
        var parts = [
            "\(bucket.start.formatted(style)) 至 \(bucket.end.formatted(style))",
            bucket.taskCount == 0 ? "无任务" : "\(bucket.taskCount) 项任务",
        ]
        if isCurrentWeek { parts.append("本周") }
        if isSelected { parts.append("已选择") }
        return parts.joined(separator: "，")
    }

    @ViewBuilder
    private var scheduleToolbar: some View {
        if horizontalSizeClass == .compact {
            compactScheduleToolbar
        } else {
            regularScheduleToolbar
        }
    }

    /// Compact chrome: one row. Period navigation on the left, the two
    /// selection controls in the middle, and an overflow menu for the
    /// low-frequency actions. Nine controls cannot share one phone-width row
    /// without truncation, so the menu absorbs the rest.
    private var compactScheduleToolbar: some View {
        KshiftToolbarGlassRow(groupSpacing: 10) {
            KshiftToolbarGroup(
                role: .navigation,
                identifier: "schedule-navigation-group",
                namespace: toolbarGlassNamespace
            ) {
                HStack(spacing: 0) {
                    compactStepButton(
                        symbol: "chevron.left",
                        label: "上一周期",
                        identifier: "schedule-previous"
                    ) {
                        model.moveSchedulePeriod(-1)
                    }

                    compactTodayControl

                    compactStepButton(
                        symbol: "chevron.right",
                        label: "下一周期",
                        identifier: "schedule-next"
                    ) {
                        model.moveSchedulePeriod(1)
                    }
                }
            }

            Spacer(minLength: 4)

            KshiftToolbarGroup(
                role: .utility,
                identifier: "schedule-utility-group",
                namespace: toolbarGlassNamespace
            ) {
                HStack(spacing: 0) {
                    compactSchedulePresentationMenu
                    sortControl
                    filterControl
                    compactOverflowMenu
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .frame(minHeight: 52)
    }

    private var compactTodayControl: some View {
        Button {
            model.selectScheduleToday()
        } label: {
            if isAccessibilityTextSize {
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 30, height: 30)
            } else {
                Label("今天", systemImage: "calendar.badge.clock")
                    .labelStyle(.titleAndIcon)
                    .font(.system(size: 15, weight: .semibold))
                    .frame(minHeight: 34)
                    .foregroundStyle(strongTextColor)
            }
        }
        .buttonStyle(KshiftCompactGlassButtonStyle())
        .accessibilityLabel("今天")
        .accessibilityIdentifier("schedule-today")
    }

    private var sortControl: some View {
        Menu {
            ForEach(TaskSortOption.allCases) { option in
                Toggle(option.title, isOn: Binding(
                    get: { model.sortOption == option },
                    set: { isSelected in
                        if isSelected { model.sortOption = option }
                    }
                ))
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 30, height: 30)
        }
        .menuStyle(.button)
        .buttonStyle(KshiftCompactGlassButtonStyle())
        .accessibilityLabel("排序")
        .accessibilityIdentifier("sort-menu")
    }

    private var filterControl: some View {
        Button {
            isShowingFilters.toggle()
        } label: {
            Image(systemName: model.filter.isActive
                ? "line.3.horizontal.decrease.circle.fill"
                : "line.3.horizontal.decrease.circle")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 30, height: 30)
        }
        .buttonStyle(KshiftCompactGlassButtonStyle())
        .accessibilityLabel("筛选任务")
        .accessibilityIdentifier("filter-button")
        .popover(isPresented: $isShowingFilters, arrowEdge: .bottom) {
            FilterPopover(model: model)
        }
    }

    /// Keeps secondary actions off the single compact toolbar row.
    private var compactOverflowMenu: some View {
        Menu {
            if let onOpenProjectAudit {
                Button("项目审计", systemImage: "clock.arrow.circlepath", action: onOpenProjectAudit)
                    .accessibilityIdentifier("schedule-project-audit")
            }

            if model.schedulePresentation.usesSchedulePeriod {
                Picker("周期", selection: Binding(
                    get: { model.schedulePeriod },
                    set: { model.setSchedulePeriod($0) }
                )) {
                    ForEach(SchedulePeriod.allCases) { period in
                        Text(period.title).tag(period)
                    }
                }
            }

            Button {
                Swift.Task { await model.refresh() }
            } label: {
                Label("刷新共享快照", systemImage: "arrow.clockwise")
            }
            .accessibilityIdentifier("refresh-button")

            Button {
                isShowingSettings = true
            } label: {
                Label("排期布局设置", systemImage: "slider.horizontal.3")
            }
            .accessibilityIdentifier("schedule-settings")
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 30, height: 30)
        }
        .menuStyle(.button)
        .buttonStyle(KshiftCompactGlassButtonStyle())
        .accessibilityLabel("更多操作")
        .accessibilityHint(onOpenProjectAudit == nil ? "" : "包含项目审计等操作")
        .accessibilityIdentifier("schedule-overflow")
        .popover(isPresented: $isShowingSettings, arrowEdge: .bottom) {
            PeopleScheduleSettingsPopover(model: model)
        }
    }

    private func compactStepButton(
        symbol: String,
        label: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 30, height: 30)
        }
        .buttonStyle(KshiftCompactGlassButtonStyle())
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    private var embedsWorkspaceSearch: Bool {
        model.isReadOnlyAggregate
            && model.platformCapabilities.platform == .macOS
            && horizontalSizeClass == .regular
    }

    private var regularScheduleToolbar: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                if embedsWorkspaceSearch {
                    accessibilityEmbeddedSearchScheduleToolbar
                } else {
                    twoRowScheduleToolbar
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    singleRowScheduleToolbar
                    if embedsWorkspaceSearch {
                        twoRowEmbeddedSearchScheduleToolbar
                    } else {
                        twoRowScheduleToolbar
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .frame(minHeight: 52)
    }

    private var singleRowScheduleToolbar: some View {
        KshiftToolbarGlassRow(groupSpacing: 12) {
            scheduleNavigationGroup
            scheduleDisplayGroup
            if embedsWorkspaceSearch {
                scheduleWorkspaceSearch
            }
            scheduleCountLabel
            scheduleUtilityGroup
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var twoRowScheduleToolbar: some View {
        VStack(spacing: 8) {
            KshiftToolbarGlassRow(groupSpacing: 12) {
                scheduleNavigationGroup
                Spacer(minLength: 8)
                scheduleCountLabel
            }
            KshiftToolbarGlassRow(groupSpacing: 12) {
                scheduleDisplayGroup
                Spacer(minLength: 8)
                scheduleUtilityGroup
            }
        }
    }

    private var twoRowEmbeddedSearchScheduleToolbar: some View {
        VStack(spacing: 8) {
            KshiftToolbarGlassRow(groupSpacing: 12) {
                scheduleNavigationGroup
                Spacer(minLength: 8)
                scheduleWorkspaceSearch
                scheduleCountLabel
                scheduleOverflowMenu
            }
            KshiftToolbarGlassRow(groupSpacing: 12) {
                scheduleDisplayGroup
                Spacer(minLength: 8)
                scheduleUtilityGroup
            }
        }
    }

    private var accessibilityEmbeddedSearchScheduleToolbar: some View {
        VStack(spacing: 8) {
            KshiftToolbarGlassRow(groupSpacing: 12) {
                scheduleNavigationGroup
                Spacer(minLength: 8)
                scheduleCountLabel
            }
            KshiftToolbarGlassRow(groupSpacing: 12) {
                scheduleDisplayGroup
                Spacer(minLength: 8)
                scheduleWorkspaceSearch
            }
            KshiftToolbarGlassRow(groupSpacing: 12) {
                Spacer(minLength: 8)
                scheduleUtilityGroup
                scheduleOverflowMenu
            }
        }
    }

    private var scheduleWorkspaceSearch: some View {
        ZStack {
            WorkspaceSearchField(text: $model.searchText)
        }
        .frame(minWidth: 150, idealWidth: 220, maxWidth: 280)
        .layoutPriority(1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("搜索任务")
        .accessibilityIdentifier("mac-workspace-search-group")
    }

    private var scheduleOverflowMenu: some View {
        Menu {
            Button {
                Swift.Task { await model.refresh() }
            } label: {
                Label("刷新共享快照", systemImage: "arrow.clockwise")
            }
            .accessibilityIdentifier("mac-workspace-refresh-button")
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 30, height: 30)
        }
        .menuStyle(.button)
        .buttonStyle(KshiftCompactGlassButtonStyle())
        .accessibilityLabel("更多操作")
        .accessibilityHint("包含刷新共享快照")
        .accessibilityIdentifier("mac-workspace-overflow")
    }

    private var scheduleNavigationGroup: some View {
        KshiftToolbarGroup(
            role: .navigation,
            identifier: "schedule-navigation-group",
            namespace: toolbarGlassNamespace
        ) {
            HStack(spacing: 0) {
                compactStepButton(
                    symbol: "chevron.left",
                    label: "上一周期",
                    identifier: "schedule-previous"
                ) {
                    model.moveSchedulePeriod(-1)
                }

                Button {
                    model.selectScheduleToday()
                } label: {
                    if model.platformCapabilities.platform == .macOS {
                        Image(systemName: "calendar.badge.clock")
                            .frame(width: 30, height: 30)
                    } else {
                        Label("今天", systemImage: "calendar.badge.clock")
                            .frame(minHeight: 34)
                    }
                }
                .buttonStyle(KshiftCompactGlassButtonStyle())
                .foregroundStyle(strongTextColor)
                .accessibilityLabel("今天")
                .accessibilityIdentifier("schedule-today")

                compactStepButton(
                    symbol: "chevron.right",
                    label: "下一周期",
                    identifier: "schedule-next"
                ) {
                    model.moveSchedulePeriod(1)
                }

                KshiftProjectDatePickerButton(
                    title: "选择日期",
                    selection: Binding(
                        get: { model.selectedDate },
                        set: { model.selectDate($0) }
                    ),
                    calendar: model.projectCalendar,
                    identifier: "schedule-date-picker",
                    usesTouchMetrics: model.platformCapabilities.platform == .iOS
                )
                .environment(\.timeZone, model.projectTimeZone)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private var scheduleDisplayGroup: some View {
        if model.platformCapabilities.platform == .macOS {
            KshiftToolbarGroup(
                role: .display,
                identifier: "schedule-display-group",
                namespace: toolbarGlassNamespace
            ) {
                HStack(spacing: 4) {
                    schedulePresentationMenu
                    if model.schedulePresentation.usesSchedulePeriod {
                        schedulePeriodSegmentedControl
                    }
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        } else {
            KshiftToolbarGroup(
                role: .display,
                surface: .plain,
                identifier: "schedule-display-group",
                namespace: toolbarGlassNamespace
            ) {
                HStack(spacing: 8) {
                    plainSchedulePresentationMenu

                    if model.schedulePresentation.usesSchedulePeriod {
                        Picker("周期", selection: Binding(
                            get: { model.schedulePeriod },
                            set: { model.setSchedulePeriod($0) }
                        )) {
                            ForEach(SchedulePeriod.allCases) { period in
                                Text(period.title).tag(period)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 132)
                        .accessibilityIdentifier("schedule-period")
                    }

                    Picker("密度", selection: $model.scheduleDensity) {
                        ForEach(ScheduleDensity.allCases) { density in
                            Text(density.title).tag(density)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 100)
                    .accessibilityLabel("显示密度")
                    .accessibilityIdentifier("schedule-density")
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private var schedulePresentationMenu: some View {
        Menu {
            presentationMenuContent
        } label: {
            scheduleMenuLabel(
                model.schedulePresentation.title,
                symbol: model.schedulePresentation.symbol
            )
        }
        .menuStyle(.button)
        .buttonStyle(KshiftCompactGlassButtonStyle())
        .accessibilityLabel("排期视图")
        .accessibilityValue(model.schedulePresentation.title)
        .accessibilityIdentifier("schedule-presentation")
    }

    private var plainSchedulePresentationMenu: some View {
        Menu {
            presentationMenuContent
        } label: {
            scheduleMenuLabel(
                model.schedulePresentation.title,
                symbol: model.schedulePresentation.symbol
            )
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("排期视图")
        .accessibilityValue(model.schedulePresentation.title)
        .accessibilityIdentifier("schedule-presentation")
    }

    private var compactSchedulePresentationMenu: some View {
        Menu {
            presentationMenuContent
        } label: {
            HStack(spacing: 2) {
                Image(systemName: model.schedulePresentation.symbol)
                    .font(.system(size: 15, weight: .semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .frame(width: 30, height: 30)
        }
        .menuStyle(.button)
        .buttonStyle(KshiftCompactGlassButtonStyle())
        .accessibilityLabel("排期视图")
        .accessibilityValue(model.schedulePresentation.title)
        .accessibilityIdentifier("schedule-presentation")
    }

    @ViewBuilder
    private var presentationMenuContent: some View {
        Section("人员排期") {
            ForEach(PeopleSchedulePresentation.allCases.filter(\.usesSchedulePeriod)) { presentation in
                Toggle(isOn: Binding(
                    get: { model.schedulePresentation == presentation },
                    set: { isSelected in
                        if isSelected {
                            model.setSchedulePresentation(presentation)
                        }
                    }
                )) {
                    Label(presentation.title, systemImage: presentation.symbol)
                }
            }
        }

        Section("日历视图") {
            ForEach(PeopleSchedulePresentation.allCases.filter(\.isCalendarStyle)) { presentation in
                Toggle(isOn: Binding(
                    get: { model.schedulePresentation == presentation },
                    set: { isSelected in
                        if isSelected {
                            model.setSchedulePresentation(presentation)
                        }
                    }
                )) {
                    Label(presentation.title, systemImage: presentation.symbol)
                }
            }
        }
    }

    private var schedulePeriodSegmentedControl: some View {
        Picker("周期", selection: Binding(
            get: { model.schedulePeriod },
            set: { model.setSchedulePeriod($0) }
        )) {
            ForEach(SchedulePeriod.allCases) { period in
                Text(period.title).tag(period)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 88)
        .fixedSize()
        .accessibilityLabel("周期")
        .accessibilityValue(model.schedulePeriod.title)
        .accessibilityIdentifier("schedule-period")
    }

    private var scheduleDensityMenu: some View {
        Menu {
            ForEach(ScheduleDensity.allCases) { density in
                Button {
                    model.scheduleDensity = density
                } label: {
                    HStack {
                        Text(density.title)
                        if model.scheduleDensity == density {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            scheduleMenuLabel(model.scheduleDensity.title, symbol: "slider.horizontal.3")
        }
        .menuStyle(.button)
        .buttonStyle(KshiftCompactGlassButtonStyle())
        .accessibilityLabel("显示密度")
        .accessibilityValue(model.scheduleDensity.title)
        .accessibilityIdentifier("schedule-density")
    }

    private func scheduleMenuLabel(_ title: String, symbol: String) -> some View {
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

    private var scheduleCountLabel: some View {
        let text = model.schedulePresentation.isCalendarStyle
            ? "\(model.scheduleRangeTitle) · \(model.scheduleVisibleTaskCount) 项"
            : "\(model.filteredTasks.count) 项任务 · \(personCount) 人"
        return Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(minWidth: 86, idealWidth: 110, alignment: .leading)
            .padding(.horizontal, 2)
            .help(text)
            .accessibilityLabel(text)
    }

    private var scheduleUtilityGroup: some View {
        KshiftToolbarGroup(
            role: .utility,
            identifier: "schedule-utility-group",
            namespace: toolbarGlassNamespace
        ) {
            HStack(spacing: 0) {
                if model.platformCapabilities.platform == .macOS {
                    scheduleDensityMenu
                }

                PlannerUtilityControls(model: model)

                Button {
                    isShowingSettings.toggle()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(KshiftCompactGlassButtonStyle())
                .accessibilityLabel("排期布局设置")
                .accessibilityIdentifier("schedule-settings")
                .popover(isPresented: $isShowingSettings, arrowEdge: .bottom) {
                    PeopleScheduleSettingsPopover(model: model)
                }
            }
        }
    }

    private var peopleColumn: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "person.3.sequence.fill")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("人员")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(strongTextColor)
                Spacer()
                Text("\(personCount)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(strongTextColor)
            }
            .padding(.horizontal, 14)
            .frame(height: headerHeight)
            .background(.background)

            ForEach(rows) { row in
                PeopleSchedulePersonHeader(
                    model: model,
                    row: row,
                    height: rowHeight(for: row),
                    laneHeight: laneHeight
                )
                Divider().opacity(0.5)
            }
        }
        .background(.background)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(.separator)
                .frame(width: 1)
                .accessibilityHidden(true)
        }
    }

    private func timelineColumn(width: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    PeopleScheduleDateHeader(
                        days: model.scheduleDays,
                        model: model,
                        dateWidth: dateWidth,
                        height: headerHeight,
                        horizontalOffset: horizontalOffset,
                        viewportWidth: width
                    )

                    ForEach(rows) { row in
                        PeopleScheduleTimelineRow(
                            model: model,
                            row: row,
                            days: model.scheduleDays,
                            dateWidth: dateWidth,
                            height: rowHeight(for: row),
                            laneHeight: laneHeight,
                            horizontalOffset: horizontalOffset,
                            viewportWidth: width,
                            scrollProxy: proxy,
                            scrollToDay: scrollToDay
                        )
                        Divider().opacity(0.5)
                    }
                }
                .frame(width: CGFloat(model.scheduleDays.count) * dateWidth, alignment: .leading)
            }
            .scrollIndicators(.visible)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.x + geometry.contentInsets.leading
            } action: { _, value in
                let clamped = max(0, value)
                if abs(horizontalOffset - clamped) > 0.5 {
                    horizontalOffset = clamped
                }
                guard hasRestoredScroll else { return }
                let dayIndex = min(
                    Int(clamped / max(dateWidth, 1)),
                    max(model.scheduleDays.count - 1, 0)
                )
                if model.scheduleDays.indices.contains(dayIndex) {
                    model.setScheduleScrollAnchor(model.scheduleDays[dayIndex])
                }
            }
            .onAppear {
                viewportWidth = width
                Swift.Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(80))
                    scrollToStoredAnchor(proxy, animated: false)
                    try? await Task.sleep(for: .milliseconds(80))
                    hasRestoredScroll = true
                }
            }
            .onChange(of: width) { _, newValue in
                viewportWidth = newValue
            }
            .onChange(of: model.scheduleRangeStart) { _, _ in
                scrollToDay(model.scheduleRangeStart, proxy, animated: false)
            }
            .onChange(of: model.selectedDate) { _, date in
                guard date >= model.scheduleRangeStart, date <= model.scheduleRangeEnd else { return }
                scrollToDay(date, proxy, animated: !reduceMotion)
            }
        }
    }

    private var usesPointerDensity: Bool {
        model.platformCapabilities.platform == .macOS && horizontalSizeClass == .regular
    }

    private var laneHeight: CGFloat {
        ScheduleTaskMetrics.lanePitch(
            density: model.scheduleDensity,
            macOSPointer: usesPointerDensity
        ) * typeScale
    }

    private var typeScale: CGFloat {
        ScheduleTaskMetrics.typeScale(dynamicTypeSize)
    }

    private func rowHeight(for row: RuntimeScheduleRow) -> CGFloat {
        if model.collapsedSchedulePersonIDs.contains(row.id) {
            return ScheduleTaskMetrics.collapsedRowHeight(macOSPointer: usesPointerDensity) * typeScale
        }
        let laneCount = CGFloat(max(row.laneCount, 1))
        return ScheduleTaskMetrics.rowHeight(
            laneCount: laneCount,
            laneHeight: laneHeight,
            macOSPointer: usesPointerDensity
        )
    }

    private func scrollToStoredAnchor(_ proxy: ScrollViewProxy, animated: Bool) {
        let anchorID = model.scheduleScrollAnchorDayID ?? model.selectedDateString
        guard let date = KshiftDate.date(from: anchorID, calendar: model.projectCalendar) else {
            scrollToDay(model.selectedDate, proxy, animated: animated)
            return
        }
        scrollToDay(date, proxy, animated: animated)
    }

    private func scrollToDay(_ date: Date, _ proxy: ScrollViewProxy, animated: Bool) {
        let id = KshiftDate.isoString(from: date, calendar: model.projectCalendar)
        guard model.scheduleDays.contains(where: {
            KshiftDate.isoString(from: $0, calendar: model.projectCalendar) == id
        }) else { return }
        if animated {
            withAnimation(.snappy(duration: 0.25)) {
                proxy.scrollTo(id, anchor: .leading)
            }
        } else {
            proxy.scrollTo(id, anchor: .leading)
        }
    }
}

private struct PeopleScheduleMatrixDayHeader: View {
    @ObservedObject var model: AppModel
    let day: Date
    let isToday: Bool
    let isSelected: Bool
    let width: CGFloat
    let height: CGFloat

    private var weekday: String {
        day.formatted(Date.FormatStyle(timeZone: model.projectTimeZone).weekday(.narrow))
    }

    private var dayNumber: String {
        day.formatted(Date.FormatStyle(timeZone: model.projectTimeZone).day())
    }

    var body: some View {
        VStack(spacing: 2) {
            Text(weekday)
                .font(.caption2.weight(.bold))
            Text(dayNumber)
                .font(.callout.monospacedDigit().weight(.bold))
        }
        .foregroundStyle(isSelected ? Color.accentColor : .primary)
        .frame(width: width, height: height)
        .background(isToday ? Color.accentColor.opacity(0.10) : Color.clear)
        .overlay(alignment: .trailing) {
            Rectangle().fill(.separator.opacity(0.55)).frame(width: 0.5)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            day.formatted(Date.FormatStyle(timeZone: model.projectTimeZone).month(.wide).day().weekday(.wide))
                + (isToday ? "，今天" : "")
                + (isSelected ? "，已选择" : "")
        )
    }
}

private struct PeopleScheduleMatrixCell: View {
    @ObservedObject var model: AppModel
    let row: RuntimeScheduleRow
    let day: Date
    let dayIndex: Int
    let width: CGFloat
    let height: CGFloat
    let usesPointerDensity: Bool
    let typeScale: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @State private var draft: TaskDraft?
    @State private var isHovering = false

    private var tasks: [TaskItem] {
        row.tasks(onDayIndex: dayIndex)
    }

    private var taskPartition: (visible: [TaskItem], overflow: [TaskItem]) {
        ScheduleTaskMetrics.matrixTaskPartition(
            tasks,
            density: model.scheduleDensity
        )
    }

    private var taskRowHeight: CGFloat {
        ScheduleTaskMetrics.matrixTaskRowHeight(
            density: model.scheduleDensity,
            macOSPointer: usesPointerDensity,
            typeScale: typeScale
        )
    }

    private var cellSpacing: CGFloat {
        ScheduleTaskMetrics.matrixCellSpacing(density: model.scheduleDensity)
    }

    private var cellVerticalPadding: CGFloat {
        ScheduleTaskMetrics.matrixCellVerticalPadding(
            density: model.scheduleDensity,
            macOSPointer: usesPointerDensity
        )
    }

    private var daySelected: Bool {
        model.projectCalendar.isDate(day, inSameDayAs: model.selectedDate)
    }

    private var dayToday: Bool {
        model.isProjectToday(day)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if tasks.isEmpty {
                if !model.isReadOnlyAggregate {
                    Button {
                        draft = model.newTaskDraft(assigneeIDs: assigneeIDs, date: day)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 22, height: 22)
                            .background(.quaternary, in: Circle())
                            .foregroundStyle(.secondary)
                            .opacity(isHovering ? 1 : 0)
                            .frame(width: width, height: height)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(accessibilityLabel)
                    .accessibilityHint("创建任务")
                    .accessibilityIdentifier("schedule-matrix-add-\(row.id)-\(dayIdentifier)")
                }
            } else {
                VStack(alignment: .leading, spacing: cellSpacing) {
                    ForEach(taskPartition.visible) { task in
                        if task.id == taskPartition.visible.last?.id, !taskPartition.overflow.isEmpty {
                            HStack(spacing: 4) {
                                taskButton(task)
                                overflowTaskMenu
                            }
                        } else {
                            taskButton(task)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, cellVerticalPadding)
                .frame(width: width, height: height, alignment: .topLeading)

                if !model.isReadOnlyAggregate {
                    Button {
                        draft = model.newTaskDraft(assigneeIDs: assigneeIDs, date: day)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 9, weight: .bold))
                            .frame(width: 20, height: 20)
                            .background(.quaternary, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .opacity(isHovering ? 1 : 0.45)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(5)
                    .accessibilityLabel("为\(rowTitle)在\(dayLabel)添加任务")
                    .accessibilityIdentifier("schedule-matrix-add-\(row.id)-\(dayIdentifier)")
                }
            }
        }
        .background(cellBackground)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .overlay(alignment: .trailing) {
            Rectangle().fill(.separator.opacity(0.55)).frame(width: 0.5)
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(.separator.opacity(0.35)).frame(height: 0.5)
        }
        .popover(item: $draft, attachmentAnchor: .rect(.bounds), arrowEdge: .top) { draft in
            TaskEditorView(model: model, initialDraft: draft, presentation: .popover)
        }
        .dropDestination(for: String.self) { taskIDs, _ in
            guard !model.isReadOnlyAggregate,
                  let taskID = taskIDs.first
            else { return false }
            Swift.Task {
                await model.moveScheduleTask(
                    taskID: taskID,
                    toAssigneeID: row.person?.id,
                    date: day
                )
            }
            return true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(cellIdentifier)
    }

    private func taskButton(_ task: TaskItem) -> some View {
        Button {
            draft = model.editDraft(for: task)
        } label: {
            HStack(spacing: 4) {
                Circle()
                    .fill(task.priority.tint)
                    .frame(width: 6, height: 6)
                Text(task.title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: taskRowHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .kshiftDraggableTask(task.id, enabled: !model.isReadOnlyAggregate)
        .accessibilityLabel("\(task.title)，\(task.status.title)，\(task.priority.title)")
        .accessibilityHint("编辑任务")
        .accessibilityIdentifier("schedule-matrix-task-\(row.id)-\(dayIdentifier)-\(task.id)")
    }

    private var overflowTaskMenu: some View {
        Menu {
            ForEach(taskPartition.overflow) { task in
                Button {
                    draft = model.editDraft(for: task)
                } label: {
                    Label(task.title, systemImage: task.status.symbol)
                }
            }
        } label: {
            Text("+\(taskPartition.overflow.count)")
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
                .frame(minWidth: 28, minHeight: taskRowHeight)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("另有 \(taskPartition.overflow.count) 项任务")
        .accessibilityIdentifier("schedule-matrix-overflow-\(row.id)-\(dayIdentifier)")
    }

    private var assigneeIDs: [String] {
        row.person.map { [$0.id] } ?? []
    }

    private var cellBackground: Color {
        if dayToday {
            return Color.accentColor.opacity(0.10)
        }
        if daySelected {
            return Color.accentColor.opacity(0.045)
        }
        if !tasks.isEmpty {
            return Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.035)
        }
        return .clear
    }

    private var accessibilityLabel: String {
        if tasks.isEmpty { return "\(dayLabel)，无任务" }
        return "\(dayLabel)，\(tasks.count) 项任务：" + tasks.map(\.title).joined(separator: "，")
    }

    private var dayLabel: String {
        day.formatted(Date.FormatStyle(timeZone: model.projectTimeZone).month(.abbreviated).day())
    }

    private var dayIdentifier: String {
        KshiftDate.isoString(from: day, calendar: model.projectCalendar)
    }

    private var cellIdentifier: String {
        "schedule-matrix-\(row.id)-\(dayIdentifier)"
    }

    private var rowTitle: String {
        row.person?.name ?? "未分配"
    }
}

private struct CompactSchedulePersonSection: View {
    @ObservedObject var model: AppModel
    let row: RuntimeScheduleRow

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Namespace private var glassNamespace

    private var strongTextColor: Color {
        colorScheme == .dark ? .white : .black
    }
    private var isAccessibilityTextSize: Bool { dynamicTypeSize.isAccessibilitySize }

    private var collapsed: Bool {
        model.collapsedSchedulePersonIDs.contains(row.id)
    }

    private var sortedTasks: [TaskItem] {
        row.tasks.sorted { lhs, rhs in
            if lhs.scheduleStartDate != rhs.scheduleStartDate {
                return lhs.scheduleStartDate < rhs.scheduleStartDate
            }
            return priorityOrder(lhs.priority) < priorityOrder(rhs.priority)
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            header

            if !collapsed {
                if sortedTasks.isEmpty {
                    Text("本周期暂无任务")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                } else {
                    GlassEffectContainer(spacing: 4) {
                        LazyVStack(spacing: 4) {
                            ForEach(sortedTasks) { task in
                                CompactScheduleTaskCapsule(model: model, task: task)
                                    .glassEffectID(task.id, in: glassNamespace)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.separator.opacity(0.6), lineWidth: 1)
        }
        .dropDestination(for: String.self) { taskIDs, _ in
            guard !model.isReadOnlyAggregate,
                  let taskID = taskIDs.first,
                  let task = model.task(withID: taskID),
                  let date = KshiftDate.date(
                      from: task.scheduleStartDate,
                      calendar: model.projectCalendar
                  )
            else {
                return false
            }
            Swift.Task {
                await model.moveScheduleTask(
                    taskID: taskID,
                    toAssigneeID: row.person?.id,
                    date: date
                )
            }
            return true
        }
    }

    private var header: some View {
        Button {
            model.toggleSchedulePersonCollapsed(row.id)
        } label: {
            Group {
                if isAccessibilityTextSize {
                    accessibilityHeader
                } else {
                    standardHeader
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(rowAccessibilityLabel)
        .accessibilityValue(collapsed ? "已折叠" : "已展开")
        .accessibilityIdentifier("schedule-person-\(row.id)")
    }

    private var accessibilityHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                avatar

                Text(row.person?.name ?? "未分配")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(strongTextColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(strongTextColor)
                    .fixedSize()
            }

            personSummary
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    private var standardHeader: some View {
        HStack(spacing: 8) {
            avatar

            VStack(alignment: .leading, spacing: 1) {
                Text(row.person?.name ?? "未分配")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(strongTextColor)
                    .fixedSize(horizontal: false, vertical: true)
                personSummary
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 4)

            Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                .font(.caption.weight(.semibold))
                .foregroundStyle(strongTextColor)
                .fixedSize()
        }
        .frame(minHeight: 36)
    }

    @ViewBuilder
    private var personSummary: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 3) {
                Text(personAndTaskCount)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(strongTextColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !collapsed {
                    VStack(alignment: .leading, spacing: 2) {
                        if row.inProgressCount > 0 {
                            compactCountBadge(row.inProgressCount, label: "进行中")
                        }
                        if row.urgentCount > 0 {
                            compactCountBadge(row.urgentCount, label: "P0")
                        }
                    }
                }
            }
        } else {
            HStack(spacing: 6) {
                Text(personAndTaskCount)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(strongTextColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)

                Spacer(minLength: 2)

                if !collapsed {
                    if row.inProgressCount > 0 {
                        compactCountBadge(row.inProgressCount, label: "进行中")
                    }
                    if row.urgentCount > 0 {
                        compactCountBadge(row.urgentCount, label: "P0")
                    }
                }
            }
        }
    }

    private var personAndTaskCount: String {
        "\(row.person?.role.title ?? "无负责人") · \(row.tasks.count) 项任务"
    }

    private var avatar: some View {
        Group {
            if let person = row.person {
                PersonAvatar(person: person, size: 26)
            } else {
                Image(systemName: "person.crop.circle.badge.questionmark")
                    .font(.body)
                    .foregroundStyle(strongTextColor)
                    .frame(width: 26, height: 26)
            }
        }
        .accessibilityHidden(true)
    }

    private var rowAccessibilityLabel: String {
        let name = row.person?.name ?? "未分配"
        let role = row.person?.role.title ?? "无负责人"
        return "\(name)，\(role)，\(row.tasks.count) 项任务，\(row.inProgressCount) 项进行中，\(row.urgentCount) 项 P0"
    }

    private func compactCountBadge(_ value: Int, label: String) -> some View {
        Text("\(value) \(label)")
            .font(.caption2.monospacedDigit().weight(.semibold))
            .foregroundStyle(strongTextColor)
            .fixedSize()
            .accessibilityHidden(true)
    }

    private func priorityOrder(_ priority: TaskPriority) -> Int {
        switch priority {
        case .urgent: 0
        case .high: 1
        case .medium: 2
        case .low: 3
        }
    }
}

private struct CompactScheduleTaskCapsule: View {
    @ObservedObject var model: AppModel
    let task: TaskItem

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var editDraft: TaskDraft?
    @State private var isStatusHovering = false
    @FocusState private var isStatusFocused: Bool

    private var isAccessibilityTextSize: Bool { dynamicTypeSize.isAccessibilitySize }
    private var visualHeight: CGFloat {
        isAccessibilityTextSize ? 132 : ScheduleTaskMetrics.visualHeight
    }
    private var hitHeight: CGFloat {
        isAccessibilityTextSize ? max(visualHeight + 8, ScheduleTaskMetrics.hitHeight) : ScheduleTaskMetrics.hitHeight
    }

    private var palette: SchedulePriorityPalette {
        SchedulePriorityPalette(priority: task.priority)
    }

    private var taskShape: Capsule {
        Capsule(style: .continuous)
    }

    private var glassTint: Color {
        palette.fill.opacity(colorScheme == .dark ? 0.45 : 0.28)
    }

    private var dateLabel: String {
        let start = task.scheduleStartDate.split(separator: "-")
        let end = task.scheduleEndDate.split(separator: "-")
        guard start.count == 3, end.count == 3 else {
            return task.scheduleStartDate
        }
        if start == end {
            return "\(start[1])/\(start[2])"
        }
        if start[1] == end[1] {
            return "\(start[1])/\(start[2])–\(end[2])"
        }
        return "\(start[1])/\(start[2])–\(end[1])/\(end[2])"
    }

    /// Canvas text has no intrinsic size, so the frame follows the label
    /// length instead of reserving the widest possible range.
    private var dateWidth: CGFloat {
        CGFloat(dateLabel.count) * ScheduleTaskMetrics.dateCharacterWidth + 4
    }

    var body: some View {
        ZStack(alignment: .leading) {
            Button {
                if model.isReadOnlyAggregate {
                    model.presentDetails(task)
                } else {
                    editDraft = model.editDraft(for: task)
                }
            } label: {
                taskButtonContent
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .frame(height: visualHeight)
            .glassEffect(
                .regular.tint(glassTint).interactive(),
                in: taskShape
            )
            .frame(height: hitHeight)
            .contentShape(Rectangle())
            .accessibilityLabel("\(task.title)，\(task.priority.code)，\(task.status.title)，\(dateLabel)")
            .accessibilityHint(model.isReadOnlyAggregate ? "打开只读任务详情" : "编辑任务")
            .accessibilityIdentifier("schedule-task-\(task.id)")
            .modifier(ScheduleTaskHoverPreviewModifier(model: model, task: task, isEditing: editDraft != nil))
            .contextMenu {
                Button("查看历史和详情") { model.presentDetails(task) }
            }
            .kshiftDraggableTask(task.id, enabled: !model.isReadOnlyAggregate)
        }
        .overlay(alignment: .leading) {
            ScheduleTaskStatusMenu(
                model: model,
                task: task,
                hitSize: ScheduleTaskMetrics.hitHeight,
                isHovering: $isStatusHovering,
                focus: $isStatusFocused
            )
        }
        .contentShape(Rectangle())
        .taskEditorPopover(model: model, draft: $editDraft)
    }

    @ViewBuilder
    private var taskButtonContent: some View {
        if isAccessibilityTextSize {
            HStack(alignment: .center, spacing: 6) {
                statusGlyph

                VStack(alignment: .leading, spacing: 3) {
                    Text(task.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Text(dateLabel)
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
            }
            .padding(.leading, ScheduleTaskMetrics.statusLeadingInset)
            .padding(.trailing, ScheduleTaskMetrics.trailingInset)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: visualHeight, alignment: .leading)
            .clipShape(taskShape)
            .contentShape(Rectangle())
        } else {
            HStack(spacing: ScheduleTaskMetrics.contentSpacing) {
                statusGlyph

                Text(task.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .minimumScaleFactor(0.88)
                    .allowsTightening(true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .clipped()
                    .accessibilityHidden(true)

                Canvas { context, size in
                    context.draw(
                        Text(dateLabel)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.primary),
                        at: CGPoint(x: size.width / 2, y: size.height / 2),
                        anchor: .center
                    )
                }
                .frame(width: dateWidth, height: 18)
                .padding(.leading, ScheduleTaskMetrics.titleSpacing)
                .accessibilityHidden(true)
            }
            .padding(.leading, ScheduleTaskMetrics.statusLeadingInset)
            .padding(.trailing, ScheduleTaskMetrics.trailingInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: ScheduleTaskMetrics.visualHeight)
            .clipShape(taskShape)
            .contentShape(Rectangle())
        }
    }

    private var statusGlyph: some View {
        ScheduleTaskStatusGlyph(
            status: task.status,
            visualSize: ScheduleTaskMetrics.statusFrame,
            glyphSize: ScheduleTaskMetrics.statusGlyphSize(macOSPointer: false),
            isHovering: isStatusHovering,
            isFocused: isStatusFocused,
            colorScheme: colorScheme,
            contrast: contrast
        )
    }
}

private struct PeopleSchedulePersonHeader: View {
    @ObservedObject var model: AppModel
    let row: RuntimeScheduleRow
    let height: CGFloat
    let laneHeight: CGFloat
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme

    private var strongTextColor: Color { colorScheme == .dark ? .white : .black }

    private var collapsed: Bool {
        model.collapsedSchedulePersonIDs.contains(row.id)
    }

    var body: some View {
        Button {
            model.toggleSchedulePersonCollapsed(row.id)
        } label: {
            HStack(spacing: 8) {
                avatar
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(row.person?.name ?? "未分配")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(strongTextColor)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .layoutPriority(1)

                        Spacer(minLength: 0)

                        Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(strongTextColor)
                            .fixedSize()
                    }

                    HStack(spacing: 6) {
                        Text(detailLine)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(strongTextColor)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .layoutPriority(1)

                        Spacer(minLength: 0)

                        if shouldShowMetrics {
                            metrics
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 44, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .foregroundStyle(strongTextColor)
        .frame(height: height)
        .background(.background)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(rowAccessibilityLabel)
        .accessibilityValue(collapsed ? "已折叠" : "已展开")
        .accessibilityIdentifier("schedule-person-\(row.id)")
    }

    private var avatar: some View {
        Group {
            if let person = row.person {
                PersonAvatar(person: person, size: 30)
            } else {
                Image(systemName: "person.crop.circle.badge.questionmark")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
            }
        }
        .accessibilityHidden(true)
    }

    private var shouldShowMetrics: Bool {
        !collapsed && !dynamicTypeSize.isAccessibilitySize
    }

    private var detailLine: String {
        let role = row.person?.role.title ?? "无负责人"
        if collapsed || dynamicTypeSize.isAccessibilitySize {
            return "\(role) · \(row.tasks.count) 项任务"
        }
        return role
    }

    private var metrics: some View {
        HStack(spacing: 4) {
            countBadge("\(row.tasks.count)", symbol: "list.bullet")
            if row.inProgressCount > 0 {
                countBadge("\(row.inProgressCount)", symbol: "circle.lefthalf.filled")
            }
            if row.urgentCount > 0 {
                countBadge("\(row.urgentCount)", symbol: "flag.fill")
            }
        }
    }

    private var rowAccessibilityLabel: String {
        let name = row.person?.name ?? "未分配"
        let role = row.person?.role.title ?? "无负责人"
        return "\(name)，\(role)，\(row.tasks.count) 项任务，\(row.inProgressCount) 项进行中，\(row.urgentCount) 项 P0"
    }

    private func countBadge(_ value: String, symbol: String) -> some View {
        Label(value, systemImage: symbol)
            .labelStyle(.titleAndIcon)
            .font(.caption2.monospacedDigit().weight(.semibold))
            .foregroundStyle(strongTextColor)
    }
}

private struct PeopleScheduleDateHeader: View {
    let days: [Date]
    let model: AppModel
    let dateWidth: CGFloat
    let height: CGFloat
    let horizontalOffset: CGFloat
    let viewportWidth: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    private var strongTextColor: Color { colorScheme == .dark ? .white : .black }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(days.enumerated()), id: \.element) { index, day in
                let isToday = model.isProjectToday(day)
                let isSelected = model.projectCalendar.isDate(day, inSameDayAs: model.selectedDate)
                let rawVisibleStart = Int(horizontalOffset / max(dateWidth, 1))
                let fractionalOffset = horizontalOffset.truncatingRemainder(
                    dividingBy: max(dateWidth, 1)
                )
                let visibleStart = rawVisibleStart + (fractionalOffset > 4 ? 1 : 0)
                let visibleCount = max(Int(ceil(viewportWidth / max(dateWidth, 1))), 1)
                let visibleEnd = min(visibleStart + visibleCount - 1, days.count - 1)
                let isFullyVisible = index >= visibleStart && index <= visibleEnd
                Button {
                    model.selectDate(day)
                } label: {
                    VStack(spacing: 3) {
                        Text(day.formatted(
                            Date.FormatStyle(timeZone: model.projectTimeZone).weekday(.abbreviated)
                        ))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(strongTextColor)
                        Text(day.formatted(
                            Date.FormatStyle(timeZone: model.projectTimeZone).day()
                        ))
                        .font(.callout.monospacedDigit().weight(isToday || isSelected ? .bold : .medium))
                        .foregroundStyle(strongTextColor)
                    }
                    .frame(width: dateWidth, height: height)
                    .background {
                        if isToday {
                            Color.accentColor.opacity(0.12)
                        } else if isSelected {
                            Color.accentColor.opacity(0.06)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if isToday {
                            Capsule()
                                .fill(Color.accentColor)
                                .frame(width: min(dateWidth - 24, 46), height: 3)
                                .padding(.bottom, 3)
                        }
                    }
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(.separator.opacity(0.7)).frame(width: 0.5)
                    }
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .foregroundStyle(strongTextColor)
                .accessibilityElement(children: .ignore)
                .opacity(isFullyVisible ? 1 : 0)
                .id(KshiftDate.isoString(from: day, calendar: model.projectCalendar))
                .accessibilityLabel(dateAccessibilityLabel(day, isToday: isToday, isSelected: isSelected))
                .accessibilityHidden(!isFullyVisible)
            }
        }
        .frame(width: CGFloat(days.count) * dateWidth, height: height, alignment: .leading)
        .background(.background)
    }

    private func dateAccessibilityLabel(_ day: Date, isToday: Bool, isSelected: Bool) -> String {
        var parts = [day.formatted(Date.FormatStyle(timeZone: model.projectTimeZone).month(.wide).day().weekday(.wide))]
        if isToday { parts.append("今天") }
        if isSelected { parts.append("已选择") }
        return parts.joined(separator: "，")
    }
}

private struct PeopleScheduleTimelineRow: View {
    @ObservedObject var model: AppModel
    let row: RuntimeScheduleRow
    let days: [Date]
    let dateWidth: CGFloat
    let height: CGFloat
    let laneHeight: CGFloat
    let horizontalOffset: CGFloat
    let viewportWidth: CGFloat
    let scrollProxy: ScrollViewProxy
    let scrollToDay: (Date, ScrollViewProxy, Bool) -> Void

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Namespace private var glassNamespace

    private var usesPointerDensity: Bool {
        model.platformCapabilities.platform == .macOS && horizontalSizeClass == .regular
    }

    private var taskVisualHeight: CGFloat {
        ScheduleTaskMetrics.visualHeight(
            for: model.scheduleDensity,
            macOSPointer: usesPointerDensity
        )
    }

    private var taskHitHeight: CGFloat {
        ScheduleTaskMetrics.hitHeight(
            for: model.scheduleDensity,
            macOSPointer: usesPointerDensity
        )
    }

    private var taskHorizontalInset: CGFloat {
        ScheduleTaskMetrics.horizontalInset(macOSPointer: usesPointerDensity)
    }

    private var collapsed: Bool {
        model.collapsedSchedulePersonIDs.contains(row.id)
    }

    private var visibleStartIndex: Int {
        min(Int(horizontalOffset / max(dateWidth, 1)), max(days.count - 1, 0))
    }

    private var visibleDayCount: Int {
        max(Int(ceil(viewportWidth / max(dateWidth, 1))), 1)
    }

    private var visibleEndIndex: Int {
        min(visibleStartIndex + visibleDayCount - 1, max(days.count - 1, 0))
    }

    private var markers: [Int: PeopleScheduleTaskSlice] {
        guard !collapsed else { return [:] }
        let values = PeopleScheduleLayout.hiddenSuccessorMarkers(
            in: row.slices,
            visibleStartIndex: visibleStartIndex,
            visibleEndIndex: visibleEndIndex
        )
        return values
    }

    var body: some View {
        GlassEffectContainer(spacing: 4) {
            ZStack(alignment: .topLeading) {
                PeopleScheduleDayGrid(
                    model: model,
                    personID: row.person?.id,
                    days: days,
                    dateWidth: dateWidth,
                    height: height
                )

                if !collapsed {
                    ForEach(row.slices) { slice in
                        PeopleScheduleTaskCapsule(
                            model: model,
                            task: slice.task,
                            slice: slice,
                            dateWidth: dateWidth,
                            laneHeight: laneHeight,
                            taskVisualHeight: taskVisualHeight,
                            horizontalOffset: horizontalOffset,
                            viewportWidth: viewportWidth,
                            scrollProxy: scrollProxy,
                            scrollToDay: scrollToDay
                        )
                        .frame(
                            width: max(
                                CGFloat(slice.dayCount) * dateWidth - taskHorizontalInset * 2,
                                32
                            ),
                            height: taskHitHeight
                        )
                        .offset(
                            x: CGFloat(slice.startIndex) * dateWidth + taskHorizontalInset,
                            y: CGFloat(slice.lane) * laneHeight + max((laneHeight - taskHitHeight) / 2, 0)
                        )
                        .glassEffectID(slice.id, in: glassNamespace)
                    }

                    ForEach(markers.keys.sorted(), id: \.self) { lane in
                        if let marker = markers[lane] {
                            PeopleScheduleOverflowMarker(
                                model: model,
                                task: marker.task,
                                scrollProxy: scrollProxy,
                                scrollToDay: scrollToDay
                            )
                            .frame(
                                width: min(max(viewportWidth * 0.34, 260), 380),
                                height: max(laneHeight - 10, 26)
                            )
                            .offset(
                                x: max(horizontalOffset + viewportWidth - min(max(viewportWidth * 0.34, 260), 380) - 10, 6),
                                y: CGFloat(lane) * laneHeight + 4
                            )
                        }
                    }
                }
            }
        }
        .frame(width: CGFloat(days.count) * dateWidth, height: height, alignment: .topLeading)
        .clipped()
        .accessibilityElement(children: .contain)
        .accessibilityLabel((row.person?.name ?? "未分配") + " 的时间轴")
        .accessibilityIdentifier("schedule-row-\(row.id)")
    }
}

private struct PeopleScheduleDayGrid: View {
    @ObservedObject var model: AppModel
    let personID: String?
    let days: [Date]
    let dateWidth: CGFloat
    let height: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            ForEach(days, id: \.self) { day in
                PeopleScheduleBlankDayCell(
                    model: model,
                    personID: personID,
                    day: day,
                    dateWidth: dateWidth,
                    height: height
                )
            }
        }
        .frame(width: CGFloat(days.count) * dateWidth, height: height, alignment: .leading)
    }
}

private struct PeopleScheduleBlankDayCell: View {
    @ObservedObject var model: AppModel
    let personID: String?
    let day: Date
    let dateWidth: CGFloat
    let height: CGFloat

    @State private var draft: TaskDraft?

    var body: some View {
        Rectangle()
            .fill(dayBackground)
            .overlay(alignment: .trailing) {
                Rectangle().fill(.separator.opacity(0.55)).frame(width: 0.5)
            }
            .frame(width: dateWidth, height: height)
            .contentShape(Rectangle())
            .onTapGesture {
                guard !model.isReadOnlyAggregate else { return }
                let assigneeIDs = personID.map { [$0] } ?? []
                draft = model.newTaskDraft(assigneeIDs: assigneeIDs, date: day)
            }
            .dropDestination(for: String.self) { taskIDs, _ in
                guard !model.isReadOnlyAggregate,
                      let taskID = taskIDs.first
                else { return false }
                Swift.Task {
                    await model.moveScheduleTask(
                        taskID: taskID,
                        toAssigneeID: personID,
                        date: day
                    )
                }
                return true
            }
            .popover(item: $draft, attachmentAnchor: .rect(.bounds), arrowEdge: .top) { draft in
                TaskEditorView(
                    model: model,
                    initialDraft: draft,
                    presentation: .popover
                )
            }
            .accessibilityHidden(true)
    }

    private var dayBackground: Color {
        if model.isProjectToday(day) {
            return Color.accentColor.opacity(0.08)
        }
        if model.projectCalendar.isDate(day, inSameDayAs: model.selectedDate) {
            return Color.accentColor.opacity(0.035)
        }
        return Color.clear
    }
}

private struct PeopleScheduleTaskCapsule: View {
    @ObservedObject var model: AppModel
    let task: TaskItem
    let slice: PeopleScheduleTaskSlice
    let dateWidth: CGFloat
    let laneHeight: CGFloat
    let taskVisualHeight: CGFloat
    let horizontalOffset: CGFloat
    let viewportWidth: CGFloat
    let scrollProxy: ScrollViewProxy
    let scrollToDay: (Date, ScrollViewProxy, Bool) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var editDraft: TaskDraft?
    @State private var isHovering = false
    @State private var isStatusHovering = false
    @FocusState private var isStatusFocused: Bool

    private var usesPointerDensity: Bool {
        model.platformCapabilities.platform == .macOS && horizontalSizeClass == .regular
    }

    private var taskHitHeight: CGFloat {
        ScheduleTaskMetrics.hitHeight(
            for: model.scheduleDensity,
            macOSPointer: usesPointerDensity
        )
    }

    private var taskHorizontalInset: CGFloat {
        ScheduleTaskMetrics.horizontalInset(macOSPointer: usesPointerDensity)
    }

    private var statusFrame: CGFloat {
        ScheduleTaskMetrics.statusSize(macOSPointer: usesPointerDensity)
    }

    private var contentLeading: CGFloat {
        ScheduleTaskMetrics.statusLeadingInset + statusFrame + ScheduleTaskMetrics.contentSpacing
    }

    private var taskWidth: CGFloat {
        CGFloat(slice.dayCount) * dateWidth - taskHorizontalInset * 2
    }

    private var titleLeading: CGFloat {
        let leading = PeopleScheduleLayout.stickyTitleLeading(
            taskStartIndex: slice.startIndex,
            dateColumnWidth: dateWidth,
            taskWidth: taskWidth,
            horizontalOffset: horizontalOffset,
            viewportWidth: viewportWidth
        )
        return min(
            max(leading, contentLeading),
            max(taskWidth - ScheduleTaskMetrics.trailingInset, 0)
        )
    }

    private var palette: SchedulePriorityPalette {
        SchedulePriorityPalette(priority: task.priority)
    }

    private var taskShape: RoundedRectangle {
        RoundedRectangle(
            cornerRadius: ScheduleTaskMetrics.taskCornerRadius(macOSPointer: usesPointerDensity),
            style: .continuous
        )
    }

    private var glassTint: Color {
        palette.fill.opacity(
            colorScheme == .dark
                ? ScheduleTaskMetrics.darkTintOpacity
                : ScheduleTaskMetrics.lightTintOpacity
        )
    }

    private var showsSpanLabel: Bool {
        ScheduleTaskMetrics.displaysSpanLabel(
            taskWidth: taskWidth,
            dayCount: slice.dayCount
        )
    }

    private var titleTrailingReservation: CGFloat {
        ScheduleTaskMetrics.trailingReservation(showSpanLabel: showsSpanLabel)
    }

    private var dateLabel: String {
        if slice.task.scheduleStartDate == slice.task.scheduleEndDate {
            return slice.task.scheduleEndDate
        }
        return "\(slice.task.scheduleStartDate) 至 \(slice.task.scheduleEndDate)"
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Button {
                    editDraft = model.editDraft(for: task)
                } label: {
                    ZStack(alignment: .leading) {
                        if slice.dayCount > 1 {
                            ForEach(
                                ScheduleTaskMetrics.dayDividerOffsets(
                                    dayCount: slice.dayCount,
                                    dateWidth: dateWidth,
                                    horizontalInset: taskHorizontalInset
                                ),
                                id: \.self
                            ) { offset in
                                Rectangle()
                                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.13 : 0.10))
                                    .frame(width: 0.5)
                                    .frame(height: taskVisualHeight)
                                    .padding(.vertical, 4)
                                    .offset(x: offset)
                                    .accessibilityHidden(true)
                            }
                        }

                        statusGlyph

                        Text(task.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .minimumScaleFactor(0.78)
                            .allowsTightening(true)
                            .frame(
                                width: PeopleScheduleLayout.clippedTitleWidth(
                                    taskWidth: geometry.size.width,
                                    leadingInset: max(titleLeading, contentLeading),
                                    trailingInset: titleTrailingReservation
                                ),
                                height: taskVisualHeight,
                                alignment: .leading
                            )
                            .clipped()
                            .offset(x: max(titleLeading, contentLeading))
                            .accessibilityHidden(true)

                        HStack {
                            if showsSpanLabel {
                                Text("\(slice.dayCount) 天")
                                    .font(.caption2.monospacedDigit().weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.trailing, ScheduleTaskMetrics.trailingPadding)
                        .frame(maxWidth: .infinity)
                        .frame(height: taskVisualHeight, alignment: .trailing)
                        .accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: taskVisualHeight, alignment: .leading)
                    .clipShape(taskShape)
                    .contentShape(taskShape)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .frame(height: taskVisualHeight)
                .glassEffect(
                    .regular.tint(glassTint).interactive(),
                    in: taskShape
                )
                .frame(height: taskHitHeight)
                .contentShape(Rectangle())
                .accessibilityLabel("\(task.title)，\(task.priority.code)，\(task.status.title)，\(dateLabel)")
                .accessibilityHint("编辑任务")
                .accessibilityIdentifier("schedule-task-\(task.id)")
                .modifier(ScheduleTaskHoverPreviewModifier(model: model, task: task, isEditing: editDraft != nil))
                .taskEditorPopover(model: model, draft: $editDraft)
                .contextMenu {
                    Button("查看历史和详情") { model.presentDetails(task) }
                }
                .kshiftDraggableTask(task.id, enabled: !model.isReadOnlyAggregate)
            }
            .overlay(alignment: .leading) {
                if isHovering {
                    Capsule()
                        .fill(palette.fill.opacity(0.85))
                        .frame(width: 3, height: max(taskVisualHeight - 8, 12))
                        .padding(.leading, 3)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .trailing) {
                if isHovering {
                    Capsule()
                        .fill(palette.fill.opacity(0.85))
                        .frame(width: 3, height: max(taskVisualHeight - 8, 12))
                        .padding(.trailing, 3)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .leading) {
                ScheduleTaskStatusMenu(
                    model: model,
                    task: task,
                    hitSize: taskHitHeight,
                    isHovering: $isStatusHovering,
                    focus: $isStatusFocused
                )
            }
            .overlay(alignment: .leading) {
                resizeHandle(edge: .start)
                    .frame(width: 12)
            }
            .overlay(alignment: .trailing) {
                resizeHandle(edge: .end)
                    .frame(width: 12)
            }
        }
        .contentShape(taskShape)
        .onHover { hovering in
            if reduceMotion {
                isHovering = hovering
            } else {
                withAnimation(.easeOut(duration: 0.12)) {
                    isHovering = hovering
                }
            }
        }
    }


    private var statusGlyph: some View {
        ScheduleTaskStatusGlyph(
            status: task.status,
            visualSize: statusFrame,
            glyphSize: ScheduleTaskMetrics.statusGlyphSize(macOSPointer: usesPointerDensity),
            isHovering: isStatusHovering,
            isFocused: isStatusFocused,
            colorScheme: colorScheme,
            contrast: contrast
        )
        .padding(.leading, ScheduleTaskMetrics.statusLeadingInset)
    }

    private func resizeHandle(edge: ScheduleResizeEdge) -> some View {
        Rectangle()
            .fill(Color.clear)
            .frame(width: 12)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 4)
                    .onEnded { value in
                        let dayDelta = Int((value.translation.width / max(dateWidth, 1)).rounded())
                        guard dayDelta != 0 else { return }
                        let startDate = KshiftDate.date(
                            from: task.scheduleStartDate,
                            calendar: model.projectCalendar
                        ) ?? model.selectedDate
                        let endDate = KshiftDate.date(
                            from: task.scheduleEndDate,
                            calendar: model.projectCalendar
                        ) ?? startDate
                        let target = edge == .start ? startDate : endDate
                        let adjusted = KshiftDate.addingDays(
                            dayDelta,
                            to: target,
                            calendar: model.projectCalendar
                        )
                        Swift.Task {
                            await model.resizeScheduleTask(taskID: task.id, edge: edge, date: adjusted)
                        }
                    }
            )
            .accessibilityHidden(true)
    }
}

private struct PeopleScheduleOverflowMarker: View {
    @ObservedObject var model: AppModel
    let task: TaskItem
    let scrollProxy: ScrollViewProxy
    let scrollToDay: (Date, ScrollViewProxy, Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShowingPreview = false

    var body: some View {
        Button {
            locateTask()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "signpost.right.fill")
                    .accessibilityHidden(true)
                Text("更多：\(task.title)")
                    .lineLimit(1)
                Spacer(minLength: 2)
                Image(systemName: "arrow.right")
                    .accessibilityHidden(true)
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .background(.background.opacity(0.96), in: Capsule())
        .overlay {
            Capsule().strokeBorder(.separator, lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.12), radius: 5, y: 2)
        .onHover { isShowingPreview = $0 }
        .popover(isPresented: $isShowingPreview, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text(task.title)
                    .font(.headline)
                Text("\(task.priority.code) · \(task.status.title)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(task.priority.tint)
                Text("\(task.scheduleStartDate) 至 \(task.scheduleEndDate)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("点击路标可切换到目标任务。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .frame(minWidth: 260, maxWidth: 380, alignment: .leading)
        }
        .accessibilityLabel("更多任务：\(task.title)，\(task.priority.code)，\(task.status.title)")
        .accessibilityHint("点击定位目标任务")
        .accessibilityIdentifier("schedule-marker-\(task.id)")
    }

    private func locateTask() {
        model.focusSchedule(on: task)
        guard let date = KshiftDate.date(
            from: task.scheduleStartDate,
            calendar: model.projectCalendar
        ) else { return }
        scrollToDay(date, scrollProxy, !reduceMotion)
    }
}

private struct PeopleScheduleSettingsPopover: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ScheduleLayoutSettingsSection(model: model)
    }
}

enum ScheduleTaskMetrics {
    // Touch defaults used by iPad and iPhone.
    static let horizontalInset: CGFloat = 8
    static let visualHeight: CGFloat = 36
    static let hitHeight: CGFloat = 44
    static let cornerRadius: CGFloat = 10
    static let statusFrame: CGFloat = 22

    static let statusLeadingInset: CGFloat = 4
    static let contentSpacing: CGFloat = 3
    static let titleSpacing: CGFloat = 6
    /// Advance width of one 10pt semibold monospaced character.
    static let dateCharacterWidth: CGFloat = 6.1
    static let trailingInset: CGFloat = 6
    static let lightTintOpacity: Double = 0.14
    static let darkTintOpacity: Double = 0.24
    static let spanLabelThreshold: CGFloat = 220
    static let spanLabelReservation: CGFloat = 32
    static let trailingPadding: CGFloat = 10

    static func lanePitch(density: ScheduleDensity, macOSPointer: Bool) -> CGFloat {
        if macOSPointer {
            return switch density {
            case .compact: 32
            case .standard: 38
            case .comfortable: 44
            }
        }
        return switch density {
        case .compact: 40
        case .standard: 48
        case .comfortable: 56
        }
    }

    static func visualHeight(for density: ScheduleDensity, macOSPointer: Bool) -> CGFloat {
        guard macOSPointer else { return visualHeight }
        return switch density {
        case .compact: 26
        case .standard: 30
        case .comfortable: 34
        }
    }

    static func hitHeight(for density: ScheduleDensity, macOSPointer: Bool) -> CGFloat {
        guard macOSPointer else { return hitHeight }
        return switch density {
        case .compact: 32
        case .standard: 36
        case .comfortable: 40
        }
    }

    static func horizontalInset(macOSPointer: Bool) -> CGFloat {
        macOSPointer ? 6 : horizontalInset
    }

    static func taskCornerRadius(macOSPointer: Bool) -> CGFloat {
        macOSPointer ? 8 : cornerRadius
    }

    static func statusSize(macOSPointer: Bool) -> CGFloat {
        macOSPointer ? 18 : statusFrame
    }

    static func statusGlyphSize(macOSPointer: Bool) -> CGFloat {
        macOSPointer ? 12 : 15
    }

    static func collapsedRowHeight(macOSPointer: Bool) -> CGFloat {
        macOSPointer ? 36 : 58
    }

    static func rowHeight(
        laneCount: CGFloat,
        laneHeight: CGFloat,
        macOSPointer: Bool
    ) -> CGFloat {
        if macOSPointer {
            return max(36, laneCount * laneHeight)
        }
        return max(56, laneCount * laneHeight + 8)
    }

    static func matrixRowHeight(
        density: ScheduleDensity,
        macOSPointer: Bool,
        typeScale: CGFloat
    ) -> CGFloat {
        let base: CGFloat
        if macOSPointer {
            base = switch density {
            case .compact: 48
            case .standard: 60
            case .comfortable: 84
            }
        } else {
            base = switch density {
            case .compact: 56
            case .standard: 64
            case .comfortable: 84
            }
        }
        return base * typeScale
    }

    static func matrixTaskRowHeight(
        density: ScheduleDensity,
        macOSPointer: Bool,
        typeScale: CGFloat
    ) -> CGFloat {
        let base: CGFloat
        if macOSPointer {
            base = switch density {
            case .compact: 20
            case .standard: 20
            case .comfortable: 22
            }
        } else {
            base = switch density {
            case .compact: 20
            case .standard: 22
            case .comfortable: 22
            }
        }
        return base * typeScale
    }

    static func matrixCellSpacing(density: ScheduleDensity) -> CGFloat {
        switch density {
        case .compact: 2
        case .standard: 3
        case .comfortable: 3
        }
    }

    static func matrixCellVerticalPadding(
        density: ScheduleDensity,
        macOSPointer: Bool
    ) -> CGFloat {
        if macOSPointer {
            return switch density {
            case .compact: 3
            case .standard: 4
            case .comfortable: 5
            }
        }
        return switch density {
        case .compact: 4
        case .standard: 5
        case .comfortable: 5
        }
    }

    static func matrixVisibleTaskLimit(density: ScheduleDensity) -> Int {
        switch density {
        case .compact, .standard: 2
        case .comfortable: 3
        }
    }

    static func matrixTaskPartition(
        _ tasks: [TaskItem],
        density: ScheduleDensity
    ) -> (visible: [TaskItem], overflow: [TaskItem]) {
        let limit = matrixVisibleTaskLimit(density: density)
        return (
            visible: Array(tasks.prefix(limit)),
            overflow: Array(tasks.dropFirst(limit))
        )
    }

    static func dayDividerOffsets(
        dayCount: Int,
        dateWidth: CGFloat,
        horizontalInset: CGFloat = horizontalInset
    ) -> [CGFloat] {
        guard dayCount > 1 else { return [] }
        return (1..<dayCount).map { CGFloat($0) * dateWidth - horizontalInset }
    }

    static func displaysSpanLabel(taskWidth: CGFloat, dayCount: Int) -> Bool {
        dayCount > 1 && taskWidth >= spanLabelThreshold
    }

    static func trailingReservation(showSpanLabel: Bool) -> CGFloat {
        (showSpanLabel ? spanLabelReservation : 0) + trailingPadding
    }

    static func typeScale(_ dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        switch dynamicTypeSize {
        case .xSmall: 0.86
        case .small: 0.92
        case .medium: 0.97
        case .large: 1
        case .xLarge: 1.08
        case .xxLarge: 1.16
        case .xxxLarge: 1.26
        case .accessibility1: 1.4
        case .accessibility2: 1.54
        case .accessibility3: 1.68
        case .accessibility4: 1.82
        case .accessibility5: 1.96
        @unknown default: 1
        }
    }
}

private struct ScheduleTaskStatusMenu: View {
    @ObservedObject var model: AppModel
    let task: TaskItem
    let hitSize: CGFloat
    @Binding var isHovering: Bool
    let focus: FocusState<Bool>.Binding

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder
    var body: some View {
        if model.isReadOnlyAggregate {
            Color.clear
                .frame(width: hitSize, height: hitSize)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else {
            statusMenu
        }
    }

    private var statusMenu: some View {
        Menu {
            ForEach(TaskStatus.allCases) { status in
                Toggle(
                    isOn: Binding(
                        get: { task.status == status },
                        set: { isSelected in
                            guard isSelected, task.status != status else { return }
                            Swift.Task { await model.setStatus(task, to: status) }
                        }
                    )
                ) {
                    Label(status.title, systemImage: status.symbol)
                }
            }
        } label: {
            Color.clear
                .frame(width: hitSize, height: hitSize)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(width: hitSize, height: hitSize)
        .fixedSize(horizontal: true, vertical: true)
        .contentShape(Rectangle())
        .onHover { hovering in
            if reduceMotion {
                isHovering = hovering
            } else {
                withAnimation(.easeOut(duration: 0.12)) {
                    isHovering = hovering
                }
            }
        }
        .focused(focus)
        .help("更改状态：\(task.status.title)")
        .accessibilityLabel("\(task.title)，\(task.priority.code)，状态 \(task.status.title)。更改状态")
        .accessibilityHint("打开状态菜单")
        .accessibilityIdentifier("schedule-status-\(task.id)")
    }
}

private struct ScheduleTaskStatusGlyph: View {
    let status: TaskStatus
    let visualSize: CGFloat
    let glyphSize: CGFloat
    let isHovering: Bool
    let isFocused: Bool
    let colorScheme: ColorScheme
    let contrast: ColorSchemeContrast

    private var feedbackOpacity: Double {
        if contrast == .increased {
            return colorScheme == .dark ? 0.20 : 0.14
        }
        return colorScheme == .dark ? 0.12 : 0.07
    }

    var body: some View {
        ZStack {
            if isHovering || isFocused {
                Circle()
                    .fill(Color.primary.opacity(feedbackOpacity))
            }

            Image(systemName: status.symbol)
                .font(.system(size: glyphSize, weight: .semibold))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(status.tint)
        }
        .frame(width: visualSize, height: visualSize)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct SchedulePriorityPalette {
    let priority: TaskPriority

    var fill: Color {
        switch priority {
        case .urgent: Color(hex: "#D92D3A")
        case .high: Color(hex: "#FFC400")
        case .medium: Color(hex: "#0066FF")
        case .low: Color(hex: "#5F6368")
        }
    }

    var foreground: Color {
        switch priority {
        case .high: .black
        default: .white
        }
    }
}
