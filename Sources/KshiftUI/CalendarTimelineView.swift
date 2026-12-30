import KshiftCore
import SwiftUI

private struct PlannerTimelineManipulation: Equatable {
    enum Kind: Equatable {
        case move
        case resize(PlannerTimelineResizeEdge)
    }

    let segmentID: String
    let taskID: String
    let targetDayIndex: Int
    let startMinute: Int
    let durationMinutes: Int
    let kind: Kind
}

private struct PlannerPositionedSegment: Identifiable {
    let dayIndex: Int
    let layout: PlannerSegmentLayout

    var id: String { layout.id }
}

struct PlannerCalendarTimelineView: View {
    @ObservedObject var model: AppModel
    let presentation: CalendarPresentation
    let opensDetailsOnTap: Bool
    let onSelectTask: ((TaskItem) -> Void)?

    init(
        model: AppModel,
        presentation: CalendarPresentation,
        opensDetailsOnTap: Bool = true,
        onSelectTask: ((TaskItem) -> Void)? = nil
    ) {
        self._model = ObservedObject(wrappedValue: model)
        self.presentation = presentation
        self.opensDetailsOnTap = opensDetailsOnTap
        self.onSelectTask = onSelectTask
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.kshiftForceReduceTransparency) private var forceReduceTransparency
    @State private var manipulation: PlannerTimelineManipulation?
    @State private var selectedSegmentID: String?
    @State private var newTimedEventDraft: TaskDraft?
    @State private var newAllDayDraft: TaskDraft?

    private var calendar: Calendar { model.projectCalendar }
    private var days: [Date] {
        if presentation == .day {
            return [KshiftDate.startOfDay(model.selectedDate, calendar: calendar)]
        }
        return model.calendarDays
    }
    private var rangeAccessibilityTitle: String {
        if presentation == .day, let day = days.first {
            return day.formatted(
                Date.FormatStyle(timeZone: model.projectTimeZone)
                    .year()
                    .month()
                    .day()
                    .weekday(.wide)
            )
        }
        return model.calendarRangeTitle
    }
    private var hourHeight: CGFloat { dynamicTypeSize.isAccessibilitySize ? 64 : 52 }
    private var pointsPerMinute: CGFloat { hourHeight / 60 }
    @ScaledMetric(relativeTo: .caption2) private var mobileGutter: CGFloat = 50
    @ScaledMetric(relativeTo: .caption2) private var mobileHeader: CGFloat = 58
    @ScaledMetric(relativeTo: .caption) private var mobileColumn: CGFloat = 110

    /// A week is an overview on a phone. Reserve at least 44 points for each
    /// date, and keep the scrollable wider columns at larger text sizes.
    private var compactWeek: Bool {
        horizontalSizeClass == .compact && presentation == .week && dynamicTypeSize <= .xLarge
    }

    private var gutterWidth: CGFloat {
        horizontalSizeClass == .compact ? max(50, mobileGutter) : (dynamicTypeSize.isAccessibilitySize ? 60 : 50)
    }
    private var headerHeight: CGFloat {
        horizontalSizeClass == .compact ? max(58, mobileHeader) : 58
    }
    // Mobile date navigation already identifies the only visible day.
    private var compactDay: Bool { horizontalSizeClass == .compact && presentation == .day }

    private var timeZoneLabel: String {
        model.projectTimeZone.abbreviation(for: model.selectedDate) ?? model.projectTimeZone.identifier
    }
    private var totalHeight: CGFloat { 24 * hourHeight }
    private var timeSpaceName: String { "calendar-timeline-\(presentation.rawValue)" }

    var body: some View {
        GeometryReader { proxy in
            let days = self.days
            let minimumWidth = PlannerCalendarMetrics.minimumColumnWidth(
                for: presentation,
                accessibility: dynamicTypeSize.isAccessibilitySize,
                compact: horizontalSizeClass == .compact
            )
            let mobileWidth = horizontalSizeClass == .compact && presentation != .day
                ? gutterWidth + mobileColumn * CGFloat(days.count) : 0
            let contentWidth = compactWeek
                ? max(proxy.size.width, gutterWidth + 44 * CGFloat(days.count))
                : max(proxy.size.width, minimumWidth, mobileWidth)
            let daysWidth = max(contentWidth - gutterWidth, 1)
            let columnWidth = daysWidth / CGFloat(max(days.count, 1))

            ScrollViewReader { horizontalProxy in
                ScrollView(.horizontal) {
                    VStack(spacing: 0) {
                        if !compactDay {
                            timelineHeader(
                                days: days,
                                daysWidth: daysWidth,
                                columnWidth: columnWidth
                            )
                            Divider().opacity(0.55)
                        }
                        allDayBand(
                            days: days,
                            daysWidth: daysWidth,
                            columnWidth: columnWidth
                        )
                        Divider().opacity(0.55)
                        timelineBody(
                            days: days,
                            daysWidth: daysWidth,
                            columnWidth: columnWidth
                        )
                    }
                    .frame(width: contentWidth, height: proxy.size.height, alignment: .topLeading)
                }
                .scrollIndicators(.visible)
                .onAppear {
                    Swift.Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(80))
                        scrollToSelectedDay(
                            horizontalProxy,
                            days: days,
                            viewportWidth: proxy.size.width,
                            columnWidth: columnWidth
                        )
                    }
                }
                .onChange(of: model.selectedDate) { _, _ in
                    Swift.Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(80))
                        scrollToSelectedDay(
                            horizontalProxy,
                            days: days,
                            viewportWidth: proxy.size.width,
                            columnWidth: columnWidth
                        )
                    }
                }
                .onChange(of: presentation) { _, _ in
                    Swift.Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(80))
                        scrollToSelectedDay(
                            horizontalProxy,
                            days: days,
                            viewportWidth: proxy.size.width,
                            columnWidth: columnWidth
                        )
                    }
                }
            }
        }
        .background(.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-\(presentation.rawValue)-view")
        .accessibilityLabel("\(presentation.title)时间轴，\(rangeAccessibilityTitle)")
    }

    private func timelineHeader(
        days: [Date],
        daysWidth: CGFloat,
        columnWidth: CGFloat
    ) -> some View {
        HStack(spacing: 0) {
            Text(timeZoneLabel)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: gutterWidth, height: headerHeight, alignment: .center)
                .modifier(PinnedMobileGutter())

            ForEach(days, id: \.self) { day in
                dayHeader(day, columnWidth: columnWidth)
                    .frame(width: columnWidth)
                    .id("timeline-day-\(dayKey(day))")
            }
        }
        .frame(width: gutterWidth + daysWidth, height: headerHeight, alignment: .leading)
    }

    private func dayHeader(_ day: Date, columnWidth: CGFloat) -> some View {
        let isSelected = calendar.isDate(day, inSameDayAs: model.selectedDate)
        let isToday = calendar.isDate(day, inSameDayAs: model.projectToday)
        let occurrences = PlannerCalendarTimeLayout.occurrences(
            on: day,
            from: model.filteredTasks,
            calendar: calendar
        )

        return Button {
            model.selectDate(day)
            if compactWeek { model.setCalendarPresentation(.day) }
        } label: {
            VStack(spacing: 2) {
                Text(day.formatted(Date.FormatStyle(timeZone: model.projectTimeZone).weekday(.abbreviated)))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isToday ? Color.accentColor : Color.secondary)
                    .lineLimit(1)
                if compactWeek {
                    Text("\(calendar.component(.day, from: day))")
                        .font(.body.monospacedDigit().weight(isSelected || isToday ? .bold : .regular))
                        .foregroundStyle(isToday ? Color.white : .primary)
                        .frame(width: 30, height: 30)
                        .background(isToday ? Color.accentColor : .clear, in: Circle())
                        .overlay {
                            if isSelected && !isToday { Circle().strokeBorder(Color.accentColor, lineWidth: 2) }
                        }
                    Circle()
                        .fill(occurrences.isEmpty ? Color.clear : .secondary)
                        .frame(width: 4, height: 4)
                } else {
                    HStack(spacing: 4) {
                        Text(day.formatted(Date.FormatStyle(timeZone: model.projectTimeZone).month(.abbreviated).day()))
                            .font(.callout.monospacedDigit().weight(isSelected || isToday ? .bold : .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        if isToday {
                            Text("今天")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                                .lineLimit(1)
                        }
                    }
                    Text(occurrences.isEmpty ? "暂无任务" : "\(occurrences.count) 项")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .center)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(dayAccessibilityLabel(day, occurrences: occurrences, isToday: isToday, isSelected: isSelected))
        .accessibilityHint(compactWeek ? "打开这一天的日视图" : "选择日期")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("calendar-day-\(dayKey(day))")
    }

    private func allDayBand(
        days: [Date],
        daysWidth: CGFloat,
        columnWidth: CGFloat
    ) -> some View {
        let tasksByDay = days.map { day in
            PlannerCalendarTimeLayout.allDayTasks(for: model.filteredTasks, on: day, calendar: calendar)
        }
        let emptyDay = compactDay && newAllDayDraft == nil && tasksByDay.first?.isEmpty == true
        let base: CGFloat = dynamicTypeSize.isAccessibilitySize ? 76 : (emptyDay ? 44 : 58)
        let height = newAllDayDraft == nil ? base : base + 28
        return HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 2) {
                Text("全天")
                if compactDay {
                    Text(timeZoneLabel)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(width: gutterWidth, height: height)
            .modifier(PinnedMobileGutter())

            ForEach(days.indices, id: \.self) { index in
                allDayColumn(
                    day: days[index],
                    tasks: tasksByDay[index],
                    columnWidth: columnWidth
                )
                .frame(width: columnWidth, height: height, alignment: .topLeading)
            }
        }
        .frame(width: gutterWidth + daysWidth, height: height, alignment: .topLeading)
    }

    private func allDayColumn(
        day: Date,
        tasks: [TaskItem],
        columnWidth: CGFloat
    ) -> some View {
        let draft = allDayDraft(for: day)
        let narrow = compactWeek && columnWidth < 90
        let limit = narrow && (tasks.count > 1 || draft != nil) ? 0 : (draft == nil ? 2 : 1)
        let visible = Array(tasks.prefix(limit))
        let hidden = Array(tasks.dropFirst(limit))
        let key = dayKey(day)

        let dayTitle = day.formatted(
            Date.FormatStyle(timeZone: model.projectTimeZone)
                .year()
                .month()
                .day()
                .weekday(.wide)
        )

        return ZStack(alignment: .topLeading) {
            if !model.isTaskReadOnly {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        SpatialTapGesture(count: 2)
                            .onEnded { _ in createAllDayDraft(for: day) }
                    )
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("在 \(dayTitle) 新建全天事件")
                    .accessibilityValue("双击空白区域")
                    .accessibilityHint("双击空白区域，或激活此辅助功能操作来新建全天事件。")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { createAllDayDraft(for: day) }
                    .accessibilityIdentifier("calendar-all-day-create-\(key)")
            }

            VStack(alignment: .leading, spacing: 3) {
                if let draft {
                    PlannerCalendarAllDayDraftChip(draft: draft, dayKey: key)
                        .taskEditorPopover(
                            model: model,
                            draft: $newAllDayDraft,
                            arrowEdge: .top
                        )
                }
                ForEach(visible) { task in
                    PlannerCalendarAllDayChip(
                        model: model,
                        task: task,
                        dayKey: key,
                        narrow: narrow,
                        isSelected: selectedSegmentID == "all-day-\(task.id)",
                        opensDetailsOnTap: opensDetailsOnTap,
                        onSelected: {
                            selectedSegmentID = "all-day-\(task.id)"
                            onSelectTask?(task)
                        }
                    )
                }
                if !hidden.isEmpty {
                    MobileMenu("全天任务") {
                        ForEach(hidden) { task in
                            MobileActionButton {
                                model.presentDetails(task)
                            } label: {
                                Label(task.title, systemImage: task.status.symbol)
                            }
                        }
                    } label: {
                        Text(narrow ? "\(hidden.count) 项" : "+\(hidden.count)")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .frame(minWidth: narrow ? 44 : 28, minHeight: narrow && draft == nil ? 44 : 24)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .accessibilityLabel("另有 \(hidden.count) 项全天任务")
                    .accessibilityIdentifier("calendar-all-day-overflow-\(key)")
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, narrow ? 0 : 4)
        .padding(.vertical, compactDay && tasks.isEmpty && draft == nil ? 0 : 4)
        .background(Color.primary.opacity(0.015))
        .overlay(alignment: .trailing) {
            Rectangle().fill(.separator.opacity(0.45)).frame(width: 0.5)
        }
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { taskIDs, _ in
            guard !model.isTaskReadOnly,
                  let taskID = taskIDs.first,
                  model.task(withID: taskID) != nil
            else { return false }
            Swift.Task {
                await model.moveCalendarTask(taskID: taskID, toDate: day)
            }
            return true
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-all-day-column-\(key)")
    }

    private func timelineBody(
        days: [Date],
        daysWidth: CGFloat,
        columnWidth: CGFloat
    ) -> some View {
        ScrollViewReader { verticalProxy in
            ScrollView(.vertical) {
                HStack(spacing: 0) {
                    hourGutter
                        .modifier(PinnedMobileGutter())
                    daysGrid(days: days, daysWidth: daysWidth, columnWidth: columnWidth)
                        .frame(width: daysWidth, height: totalHeight)
                }
                .frame(height: totalHeight, alignment: .topLeading)
            }
            .scrollIndicators(.visible)
            .accessibilityIdentifier("calendar-timeline-scroll")
            .onAppear {
                Swift.Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(80))
                    scrollToInitialHour(verticalProxy, days: days)
                }
            }
            .onChange(of: model.selectedDate) { _, _ in
                Swift.Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(80))
                    scrollToInitialHour(verticalProxy, days: days)
                }
            }
        }
    }

    private var hourGutter: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { hour in
                Text(String(format: "%02d:00", hour))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 6)
                    .frame(
                        width: gutterWidth,
                        height: hourHeight,
                        alignment: .topTrailing
                    )
            }
        }
        .frame(width: gutterWidth, height: totalHeight, alignment: .top)
    }

    private func daysGrid(
        days: [Date],
        daysWidth: CGFloat,
        columnWidth: CGFloat
    ) -> some View {
        let positioned = positionedSegments(days: days, columnWidth: columnWidth)

        return ZStack(alignment: .topLeading) {
            gridLines(days: days, daysWidth: daysWidth, columnWidth: columnWidth)
            scrollAnchors()
            blankSlotLayer(days: days, columnWidth: columnWidth)

            ForEach(positioned) { item in
                travelTimeBlock(item, columnWidth: columnWidth)
            }

            ForEach(positioned) { item in
                timeBlock(item, days: days, columnWidth: columnWidth)
            }

            draftTimeBlock(days: days, columnWidth: columnWidth)

            if let manipulation {
                manipulationPreview(manipulation, columnWidth: columnWidth)
            }

            currentTimeIndicator(days: days, columnWidth: columnWidth)

            if model.filteredTasks.isEmpty, !model.isLoading, newTimedEventDraft == nil {
                emptyTimelineState
                    .frame(width: min(daysWidth - 20, 320))
                    .position(x: daysWidth / 2, y: totalHeight / 2)
            }
        }
        .frame(width: daysWidth, height: totalHeight, alignment: .topLeading)
        .coordinateSpace(name: timeSpaceName)
        .dropDestination(for: String.self) { taskIDs, location in
            handleTimedDrop(
                taskIDs,
                location: location,
                days: days,
                columnWidth: columnWidth
            )
        }
    }

    private func gridLines(
        days: [Date],
        daysWidth: CGFloat,
        columnWidth: CGFloat
    ) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(0...24, id: \.self) { hour in
                Rectangle()
                    .fill(.separator.opacity(hour % 6 == 0 ? 0.55 : 0.26))
                    .frame(width: daysWidth, height: 0.5)
                    .offset(y: CGFloat(hour) * hourHeight)
            }
            ForEach(0...days.count, id: \.self) { index in
                Rectangle()
                    .fill(.separator.opacity(0.42))
                    .frame(width: 0.5, height: totalHeight)
                    .offset(x: CGFloat(index) * columnWidth)
            }
        }
    }

    private func scrollAnchors() -> some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { hour in
                Color.clear
                    .frame(height: hourHeight)
                    .id("timeline-hour-\(hour)")
            }
        }
        .frame(height: totalHeight, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func createTimedDraft(
        at location: CGPoint,
        days: [Date],
        columnWidth: CGFloat
    ) {
        guard !model.isTaskReadOnly, !days.isEmpty else { return }
        let dayIndex = min(
            max(Int(location.x / max(columnWidth, 1)), 0),
            days.count - 1
        )
        let minute = PlannerCalendarTimeLayout.snapStartMinute(
            Double(location.y / pointsPerMinute)
        )
        guard let draft = model.newTaskDraft(
            assigneeIDs: [],
            date: days[dayIndex],
            timeBlock: TaskTimeBlock(
                startMinute: minute,
                durationMinutes: TaskEventSchedulePolicy.defaultDurationMinutes
            )
        ) else { return }
        newTimedEventDraft = draft
    }

    private func createAllDayDraft(for day: Date) {
        guard !model.isTaskReadOnly else { return }
        guard let draft = model.newCalendarEventDraft(
            assigneeIDs: [],
            date: day,
            forcedAllDay: true
        ) else { return }
        newAllDayDraft = draft
    }

    private func allDayDraft(for day: Date) -> TaskDraft? {
        guard let draft = newAllDayDraft,
              draft.timeBlock == nil,
              let draftDay = draft.plannedDate ?? draft.startDate,
              calendar.isDate(draftDay, inSameDayAs: day)
        else { return nil }
        return draft
    }

    @ViewBuilder
    private func draftTimeBlock(
        days: [Date],
        columnWidth: CGFloat
    ) -> some View {
        if let draft = newTimedEventDraft,
           let block = draft.timeBlock,
           let draftDay = draft.plannedDate ?? draft.startDate,
           let dayIndex = days.firstIndex(where: {
               calendar.isDate($0, inSameDayAs: draftDay)
           }) {
            let blockWidth = max(columnWidth - 4, 20)
            let blockHeight = max(
                CGFloat(block.durationMinutes) * pointsPerMinute - 2,
                22
            )
            let x = CGFloat(dayIndex) * columnWidth + 2
            let y = CGFloat(block.startMinute) * pointsPerMinute
            PlannerCalendarDraftTimeBlock(
                draft: draft,
                dayKey: dayKey(draftDay)
            )
            .frame(width: blockWidth, height: blockHeight)
            .taskEditorPopover(
                model: model,
                draft: $newTimedEventDraft,
                arrowEdge: .leading
            )
            .offset(x: x, y: y)
        }
    }

    private func blankSlotLayer(days: [Date], columnWidth: CGFloat) -> some View {
        let gridWidth = max(columnWidth * CGFloat(days.count), 1)
        return Color.clear
            .frame(width: gridWidth, height: totalHeight)
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture(count: 2, coordinateSpace: .named(timeSpaceName))
                    .onEnded { value in
                        createTimedDraft(
                            at: value.location,
                            days: days,
                            columnWidth: columnWidth
                        )
                    }
            )
            .accessibilityHidden(true)
    }

    private func positionedSegments(
        days: [Date],
        columnWidth: CGFloat
    ) -> [PlannerPositionedSegment] {
        days.enumerated().flatMap { index, day in
            PlannerCalendarTimeLayout.overlapLayout(
                for: PlannerCalendarTimeLayout.timedSegments(
                    for: model.filteredTasks,
                    on: day,
                    calendar: calendar
                )
            ).map { layout in
                PlannerPositionedSegment(dayIndex: index, layout: layout)
            }
        }
    }

    @ViewBuilder
    private func travelTimeBlock(
        _ item: PlannerPositionedSegment,
        columnWidth: CGFloat
    ) -> some View {
        if let travel = PlannerCalendarTravelLayout.block(for: item.layout.segment) {
            let laneWidth = columnWidth / CGFloat(max(item.layout.laneCount, 1))
            let blockWidth = max(laneWidth - 4, compactWeek ? 1 : 20)
            let rawHeight = CGFloat(travel.visibleEndMinute - travel.visibleStartMinute) * pointsPerMinute - 2
            let blockHeight = max(rawHeight, 18)
            let eventStartY = CGFloat(travel.visibleEndMinute) * pointsPerMinute
            let y = max(0, eventStartY - blockHeight)
            let x = CGFloat(item.dayIndex) * columnWidth
                + CGFloat(item.layout.lane) * laneWidth
                + 2
            PlannerCalendarTravelTimeBlock(
                task: travel.task,
                configuredDurationMinutes: travel.configuredDurationMinutes
            )
            .frame(width: blockWidth, height: blockHeight)
            .position(x: x + blockWidth / 2, y: y + blockHeight / 2)
            .allowsHitTesting(false)
        }
    }

    private func timeBlock(
        _ item: PlannerPositionedSegment,
        days: [Date],
        columnWidth: CGFloat
    ) -> some View {
        let segment = item.layout.segment
        let laneWidth = columnWidth / CGFloat(max(item.layout.laneCount, 1))
        let blockWidth = max(laneWidth - 4, compactWeek ? 1 : 20)
        let blockHeight = max(
            CGFloat(segment.visibleEndMinute - segment.visibleStartMinute) * pointsPerMinute - 2,
            22
        )
        let x = CGFloat(item.dayIndex) * columnWidth
            + CGFloat(item.layout.lane) * laneWidth
            + 2
        let y = CGFloat(segment.visibleStartMinute) * pointsPerMinute

        return PlannerCalendarTimeBlock(
            model: model,
            segment: segment,
            blockWidth: blockWidth,
            blockHeight: blockHeight,
            isSelected: selectedSegmentID == segment.id,
            isDimmed: manipulation?.segmentID == segment.id,
            opensDetailsOnTap: opensDetailsOnTap,
            onSelected: {
                selectedSegmentID = segment.id
                onSelectTask?(segment.task)
            },
            onMoveChanged: { translation in
                updateMovePreview(
                    segment: segment,
                    sourceDayIndex: item.dayIndex,
                    translation: translation,
                    dayCount: days.count,
                    columnWidth: columnWidth
                )
            },
            onMoveEnded: { translation in
                finishMove(
                    segment: segment,
                    sourceDayIndex: item.dayIndex,
                    translation: translation,
                    days: days,
                    columnWidth: columnWidth
                )
            },
            onResizeChanged: { edge, translation in
                updateResizePreview(
                    segment: segment,
                    sourceDayIndex: item.dayIndex,
                    edge: edge,
                    translation: translation
                )
            },
            onResizeEnded: { edge, translation in
                finishResize(
                    segment: segment,
                    sourceDayIndex: item.dayIndex,
                    edge: edge,
                    translation: translation
                )
            }
        )
        .frame(width: blockWidth, height: blockHeight)
        .offset(x: x, y: y)
    }

    private func manipulationPreview(
        _ manipulation: PlannerTimelineManipulation,
        columnWidth: CGFloat
    ) -> some View {
        let visibleStart = min(max(manipulation.startMinute, 0), 23 * 60 + 45)
        let visibleEnd = min(
            max(manipulation.startMinute + manipulation.durationMinutes, visibleStart + 15),
            24 * 60
        )
        let height = max(
            CGFloat(visibleEnd - visibleStart) * pointsPerMinute - 2,
            22
        )
        let width = max(columnWidth - 8, 20)
        let x = CGFloat(manipulation.targetDayIndex) * columnWidth + 4
        let y = CGFloat(visibleStart) * pointsPerMinute
        let task = model.task(withID: manipulation.taskID)

        return VStack(alignment: .leading, spacing: 1) {
            Text(task?.title ?? "时间块")
                .font(.caption.weight(.semibold))
                .lineLimit(2)
            if height >= 34 {
                Text(
                    PlannerCalendarTimeLayout.timeRangeLabel(
                        startMinute: manipulation.startMinute,
                        durationMinutes: manipulation.durationMinutes
                    )
                )
                .font(.caption2.monospacedDigit())
                .lineLimit(1)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .frame(width: width, height: height, alignment: .topLeading)
        .background(Color.accentColor.opacity(0.24), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: 1)
        }
        .offset(x: x, y: y)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func currentTimeIndicator(
        days: [Date],
        columnWidth: CGFloat
    ) -> some View {
        TimelineView(.periodic(from: .now, by: 60)) { _ in
            if let index = days.firstIndex(where: { calendar.isDate($0, inSameDayAs: model.projectToday) }) {
                let minute = model.currentProjectMinuteOfDay
                let y = CGFloat(minute) * pointsPerMinute
                Rectangle()
                    .fill(Color.red)
                    .frame(width: max(columnWidth - 8, 1), height: 1)
                    .overlay(alignment: .leading) {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 6, height: 6)
                    }
                    .offset(
                        x: CGFloat(index) * columnWidth + 4,
                        y: y
                    )
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private var emptyTimelineState: some View {
        VStack(spacing: 8) {
            Image(systemName: "calendar.badge.plus")
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("暂无已排期任务")
                .font(.headline.weight(.semibold))
            Text(model.isTaskReadOnly
                ? "当前视图为只读，已安排的时间块会显示在这里。"
                : (horizontalSizeClass == .compact ? "轻点右上角的加号新建任务。" : "双击空白时段新建时间块，双击全天区域新建全天事件；拖拽可改期或调整时长。"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if !model.isTaskReadOnly && horizontalSizeClass != .compact {
                TaskCreationButton(
                    model: model,
                    assigneeIDs: [],
                    date: model.selectedDate,
                    arrowEdge: .top
                ) {
                    Text("新建任务")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("calendar-timeline-empty-new-task")
            }
        }
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.separator.opacity(0.6), lineWidth: 0.5)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-timeline-empty")
    }

    private func updateMovePreview(
        segment: PlannerTimedSegment,
        sourceDayIndex: Int,
        translation: CGSize,
        dayCount: Int,
        columnWidth: CGFloat
    ) {
        guard !model.isTaskReadOnly else { return }
        guard !segment.isContinuation else { return }
        let target = targetPosition(
            segment: segment,
            sourceDayIndex: sourceDayIndex,
            translation: translation,
            dayCount: dayCount,
            columnWidth: columnWidth
        )
        manipulation = PlannerTimelineManipulation(
            segmentID: segment.id,
            taskID: segment.task.id,
            targetDayIndex: target.dayIndex,
            startMinute: target.startMinute,
            durationMinutes: segment.fullDurationMinutes,
            kind: .move
        )
    }

    private func finishMove(
        segment: PlannerTimedSegment,
        sourceDayIndex: Int,
        translation: CGSize,
        days: [Date],
        columnWidth: CGFloat
    ) {
        guard !model.isTaskReadOnly else { return }
        guard !segment.isContinuation else {
            manipulation = nil
            return
        }
        let target = targetPosition(
            segment: segment,
            sourceDayIndex: sourceDayIndex,
            translation: translation,
            dayCount: days.count,
            columnWidth: columnWidth
        )
        manipulation = nil
        guard target.dayIndex != sourceDayIndex
                || target.startMinute != segment.visibleStartMinute
        else { return }

        let targetDate = days[target.dayIndex]
        Swift.Task {
            _ = await model.moveTimeBlock(
                taskID: segment.task.id,
                toDate: targetDate,
                startMinute: target.startMinute
            )
        }
    }

    private func targetPosition(
        segment: PlannerTimedSegment,
        sourceDayIndex: Int,
        translation: CGSize,
        dayCount: Int,
        columnWidth: CGFloat
    ) -> (dayIndex: Int, startMinute: Int) {
        let dayDelta = Int((translation.width / max(columnWidth, 1)).rounded())
        let targetDayIndex = min(max(sourceDayIndex + dayDelta, 0), max(dayCount - 1, 0))
        let minuteDelta = Double(translation.height / pointsPerMinute)
        let targetStart = PlannerCalendarTimeLayout.snapStartMinute(
            Double(segment.visibleStartMinute) + minuteDelta
        )
        return (targetDayIndex, targetStart)
    }

    private func updateResizePreview(
        segment: PlannerTimedSegment,
        sourceDayIndex: Int,
        edge: PlannerTimelineResizeEdge,
        translation: CGSize
    ) {
        guard !model.isTaskReadOnly else { return }
        guard !segment.isContinuation else { return }
        let values = resizedValues(segment: segment, edge: edge, translation: translation)
        manipulation = PlannerTimelineManipulation(
            segmentID: segment.id,
            taskID: segment.task.id,
            targetDayIndex: sourceDayIndex,
            startMinute: values.startMinute,
            durationMinutes: values.durationMinutes,
            kind: .resize(edge)
        )
    }

    private func finishResize(
        segment: PlannerTimedSegment,
        sourceDayIndex: Int,
        edge: PlannerTimelineResizeEdge,
        translation: CGSize
    ) {
        guard !model.isTaskReadOnly else { return }
        guard !segment.isContinuation else {
            manipulation = nil
            return
        }
        let values = resizedValues(segment: segment, edge: edge, translation: translation)
        manipulation = nil
        guard values.startMinute != segment.visibleStartMinute
                || values.durationMinutes != segment.fullDurationMinutes
        else { return }

        Swift.Task {
            _ = await model.resizeTimeBlock(
                taskID: segment.task.id,
                startMinute: values.startMinute,
                durationMinutes: values.durationMinutes
            )
        }
    }

    private func resizedValues(
        segment: PlannerTimedSegment,
        edge: PlannerTimelineResizeEdge,
        translation: CGSize
    ) -> (startMinute: Int, durationMinutes: Int) {
        PlannerCalendarTimeLayout.resizedValues(
            visibleStartMinute: segment.visibleStartMinute,
            fullDurationMinutes: segment.fullDurationMinutes,
            edge: edge,
            translationMinutes: Double(translation.height / pointsPerMinute)
        )
    }

    private func handleTimedDrop(
        _ taskIDs: [String],
        location: CGPoint,
        days: [Date],
        columnWidth: CGFloat
    ) -> Bool {
        guard !model.isTaskReadOnly,
              let taskID = taskIDs.first,
              let task = model.task(withID: taskID),
              !days.isEmpty
        else { return false }
        let dayIndex = min(
            max(Int(location.x / max(columnWidth, 1)), 0),
            days.count - 1
        )
        let minute = PlannerCalendarTimeLayout.snapStartMinute(
            Double(location.y / pointsPerMinute)
        )
        let duration = task.timeBlock?.durationMinutes ?? 60
        let targetDate = days[dayIndex]
        Swift.Task {
            _ = await model.setTimeBlock(
                taskID: task.id,
                toDate: targetDate,
                startMinute: minute,
                durationMinutes: duration
            )
        }
        return true
    }

    private func scrollToInitialHour(_ proxy: ScrollViewProxy, days: [Date]) {
        let hasToday = days.contains { calendar.isDate($0, inSameDayAs: model.projectToday) }
        let targetHour = hasToday
            ? max(0, model.currentProjectMinuteOfDay / 60 - 1)
            : 8
        let target = "timeline-hour-\(min(max(targetHour, 0), 23))"
        proxy.scrollTo(target, anchor: .top)
    }

    private func scrollToSelectedDay(
        _ proxy: ScrollViewProxy,
        days: [Date],
        viewportWidth: CGFloat,
        columnWidth: CGFloat
    ) {
        guard !days.isEmpty else { return }
        let key = dayKey(model.selectedDate)
        let selectedIndex = days.firstIndex(where: { dayKey($0) == key }) ?? 0
        let visibleDaysWidth = max(viewportWidth - gutterWidth, 1)
        let initialVisibleDayCount = max(
            1,
            Int(floor(visibleDaysWidth / max(columnWidth, 1)))
        )
        // Keep the initial columns visible if they already include the selection.
        // In compact layouts the fixed gutter takes up part of the viewport.
        guard selectedIndex >= initialVisibleDayCount else { return }
        let anchor = horizontalSizeClass == .compact
            ? min(1, 0.5 + gutterWidth / (2 * max(1, viewportWidth - columnWidth))) : 0.5
        proxy.scrollTo("timeline-day-\(key)", anchor: UnitPoint(x: anchor, y: 0))
    }

    private func dayKey(_ date: Date) -> String {
        KshiftDate.isoString(from: date, calendar: calendar)
    }

    private func dayAccessibilityLabel(
        _ date: Date,
        occurrences: [PlannerCalendarOccurrence],
        isToday: Bool,
        isSelected: Bool
    ) -> String {
        let formatted = date.formatted(
            Date.FormatStyle(timeZone: model.projectTimeZone)
                .year()
                .month()
                .day()
                .weekday(.wide)
        )
        var parts = ["\(formatted)", "\(occurrences.count) 项任务"]
        if isToday { parts.append("今天") }
        if isSelected { parts.append("已选择") }
        return parts.joined(separator: "，")
    }
}

/// Counter the outer scroll only. The hour labels still move with their rows vertically.
private struct PinnedMobileGutter: ViewModifier {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    func body(content: Content) -> some View {
        if horizontalSizeClass == .compact {
            content
                .background(.background)
                .visualEffect { view, geometry in
                    view.offset(x: -geometry.frame(in: .scrollView(axis: .horizontal)).minX)
                }
                .zIndex(1)
        } else {
            content
        }
    }
}

private struct PlannerCalendarAllDayDraftChip: View {
    let draft: TaskDraft
    let dayKey: String

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.kshiftForceReduceTransparency) private var forceReduceTransparency

    private var displayTitle: String {
        let trimmed = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "新建任务" : trimmed
    }

    private var fillOpacity: Double {
        PlannerCalendarTaskSurface.fillOpacity(
            priority: draft.priority,
            isSelectedOrFocused: true,
            isHovering: false,
            isDark: colorScheme == .dark,
            reduceTransparency: reduceTransparency || forceReduceTransparency
        )
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: draft.status.symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(draft.status.tint)
                .accessibilityHidden(true)
            Text(displayTitle)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 0)
            Text(draft.priority.code)
                .font(.caption2.monospaced().weight(.semibold))
                .foregroundStyle(draft.priority.tint)
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
        .background(
            draft.priority.tint.opacity(fillOpacity),
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(draft.priority.tint)
                .frame(
                    width: PlannerCalendarTaskSurface.allDaySpineWidth(
                        isSelectedOrFocused: true
                    )
                )
                .padding(.vertical, 2)
        }
        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("新建全天任务")
        .accessibilityValue("\(displayTitle)，\(draft.priority.code)")
        .accessibilityIdentifier("calendar-all-day-draft-\(dayKey)")
    }
}

private struct PlannerCalendarDraftTimeBlock: View {
    let draft: TaskDraft
    let dayKey: String

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.kshiftForceReduceTransparency) private var forceReduceTransparency

    private var displayTitle: String {
        let trimmed = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "新建任务" : trimmed
    }

    private var timeLabel: String? {
        guard let block = draft.timeBlock else { return nil }
        return PlannerCalendarTimeLayout.timeRangeLabel(
            startMinute: block.startMinute,
            durationMinutes: block.durationMinutes
        )
    }

    private var fillOpacity: Double {
        PlannerCalendarTaskSurface.fillOpacity(
            priority: draft.priority,
            isSelectedOrFocused: true,
            isHovering: false,
            isDark: colorScheme == .dark,
            reduceTransparency: reduceTransparency || forceReduceTransparency
        )
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            VStack(alignment: .leading, spacing: 1) {
                titleRow
                timeLabelView
                    .font(.caption2.monospacedDigit().weight(.medium))
                    .foregroundStyle(Color.primary.opacity(0.82))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            titleRow
            titleText
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            draft.priority.tint.opacity(fillOpacity),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(draft.priority.tint)
                .frame(
                    width: PlannerCalendarTaskSurface.timeBlockSpineWidth(
                        isSelectedOrFocused: true
                    )
                )
                .padding(.vertical, 2)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(draft.priority.tint.opacity(0.26), lineWidth: 0.75)
        }
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("新建任务")
        .accessibilityValue("\(displayTitle)，\(timeLabel ?? "")，\(draft.priority.code)")
        .accessibilityIdentifier(
            "calendar-time-block-draft-\(dayKey)-\(draft.timeBlock?.startMinute ?? 0)"
        )
    }

    private var titleRow: some View {
        HStack(spacing: 4) {
            Image(systemName: draft.status.symbol)
                .font(.caption2.weight(.bold))
                .foregroundStyle(draft.status.tint)
                .accessibilityHidden(true)
            Text(displayTitle)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
    }

    private var titleText: some View {
        Text(displayTitle)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
    }

    @ViewBuilder
    private var timeLabelView: some View {
        if let timeLabel {
            Text(timeLabel)
        }
    }
}

private struct PlannerCalendarAllDayChip: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ObservedObject var model: AppModel
    let task: TaskItem
    let dayKey: String
    let narrow: Bool
    let isSelected: Bool
    let opensDetailsOnTap: Bool
    let onSelected: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.kshiftForceReduceTransparency) private var forceReduceTransparency
    @FocusState private var isFocused: Bool
    @State private var isPointerHovering = false
    @State private var editDraft: TaskDraft?

    private var isSelectedOrFocused: Bool {
        isSelected || isFocused
    }

    private var fillOpacity: Double {
        PlannerCalendarTaskSurface.fillOpacity(
            priority: task.priority,
            isSelectedOrFocused: isSelectedOrFocused,
            isHovering: isPointerHovering,
            isDark: colorScheme == .dark,
            reduceTransparency: reduceTransparency || forceReduceTransparency
        )
    }

    private var travelAccessibilitySuffix: String {
        PlannerCalendarTimeLayout.travelLabel(for: task).map { "，行程时间 \($0)" } ?? ""
    }

    var body: some View {
        Button {
            onSelected()
            if model.isTaskReadOnly || horizontalSizeClass == .compact {
                model.presentDetails(task)
            } else if opensDetailsOnTap {
                editDraft = model.editDraft(for: task)
            }
        } label: {
            Group {
                if narrow {
                    Text(task.title)
                        .font(.caption2.weight(.medium))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, minHeight: 44)
                } else {
                    HStack(spacing: 4) {
                        Image(systemName: task.status.symbol)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(task.status.tint)
                            .accessibilityHidden(true)
                        Text(task.title)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if let travel = task.travelMinutesBefore {
                            PlannerCalendarTravelBadge(minutes: travel, compact: true)
                        }
                        Text(task.priority.code)
                            .font(.caption2.monospaced().weight(.semibold))
                            .foregroundStyle(task.priority.tint)
                    }
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                }
            }
            .background(
                task.priority.tint.opacity(fillOpacity),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(task.priority.tint)
                    .frame(
                        width: PlannerCalendarTaskSurface.allDaySpineWidth(
                            isSelectedOrFocused: isSelectedOrFocused
                        )
                    )
                    .padding(.vertical, isSelectedOrFocused ? 2 : 4)
            }
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .focused($isFocused)
        .focusEffectDisabled()
        .onHover { isPointerHovering = $0 }
        .simultaneousGesture(
            TapGesture(count: 2).onEnded {
                if !opensDetailsOnTap { model.presentDetails(task) }
            }
        )
        .kshiftDraggableTask(task.id, enabled: !model.isTaskReadOnly)
        .mobileContextMenu {
            MobileActionButton("打开详情") {
                model.presentDetails(task)
            }
            if !model.isTaskReadOnly {
                MobileActionButton("编辑任务") {
                    editDraft = model.editDraft(for: task)
                }
            }
        }
        .help("\(task.title) · 全天 · \(task.status.title) · \(model.assigneeNames(for: task))\(travelAccessibilitySuffix)")
        .accessibilityLabel("\(task.title)，全天，\(task.status.title)，\(task.priority.code)，\(model.assigneeNames(for: task))\(travelAccessibilitySuffix)")
        .accessibilityHint(model.isTaskReadOnly
            ? "只读任务；打开任务详情。"
            : (opensDetailsOnTap
                ? "打开任务快速编辑浮层。拖拽到其他日期或时间轴时段可改期。"
                : "选择事项并在右侧预览；双击、详情按钮或“打开详情”辅助功能动作打开任务详情。拖拽到其他日期或时间轴时段可改期。"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("calendar-all-day-task-\(dayKey)-\(task.id)")
        .taskEditorPopover(model: model, draft: $editDraft, arrowEdge: .top)
    }
}

struct PlannerCalendarTravelBadge: View {
    let minutes: Int
    var compact = true

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) {
                Image(systemName: "car.fill")
                Text(label)
            }
            Image(systemName: "car.fill")
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .accessibilityHidden(true)
    }

    private var label: String {
        guard compact else {
            return "行程 \(PlannerCalendarTimeLayout.durationLabel(minutes: minutes))"
        }
        return PlannerCalendarTimeLayout.compactDurationLabel(minutes: minutes)
    }
}

private struct PlannerCalendarTravelTimeBlock: View {
    let task: TaskItem
    let configuredDurationMinutes: Int

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.kshiftForceReduceTransparency) private var forceReduceTransparency

    private var reducedTransparency: Bool {
        reduceTransparency || forceReduceTransparency
    }

    private var fillOpacity: Double {
        if reducedTransparency {
            return colorScheme == .dark ? 0.18 : 0.11
        }
        return colorScheme == .dark ? 0.12 : 0.07
    }

    private var hatchOpacity: Double {
        if contrast == .increased {
            return colorScheme == .dark ? 0.40 : 0.30
        }
        return colorScheme == .dark ? 0.20 : 0.12
    }

    private var borderOpacity: Double {
        contrast == .increased ? 0.72 : (colorScheme == .dark ? 0.46 : 0.34)
    }

    private var fullLabel: String {
        "行程 \(PlannerCalendarTimeLayout.durationLabel(minutes: configuredDurationMinutes))"
    }

    private var compactLabel: String {
        PlannerCalendarTimeLayout.compactDurationLabel(minutes: configuredDurationMinutes)
    }

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.accentColor.opacity(fillOpacity))
            PlannerTravelTimeHatch(opacity: hatchOpacity)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    contrast == .increased
                        ? AnyShapeStyle(.primary)
                        : AnyShapeStyle(Color.accentColor.opacity(borderOpacity)),
                    style: StrokeStyle(
                        lineWidth: contrast == .increased ? 1.5 : 1,
                        dash: [4, 3]
                    )
                )
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    Image(systemName: "car.fill")
                    Text(fullLabel)
                }
                HStack(spacing: 3) {
                    Image(systemName: "car.fill")
                    Text(compactLabel)
                }
                Image(systemName: "car.fill")
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .lineLimit(1)
            .padding(.horizontal, 5)
        }
        .accessibilityHidden(true)
    }
}

private struct PlannerTravelTimeHatch: View {
    let opacity: Double

    var body: some View {
        Canvas { context, size in
            var path = Path()
            let spacing: CGFloat = 8
            for offset in stride(from: -size.height, through: size.width + size.height, by: spacing) {
                path.move(to: CGPoint(x: offset, y: size.height))
                path.addLine(to: CGPoint(x: offset + size.height, y: 0))
            }
            context.stroke(
                path,
                with: .color(Color.accentColor.opacity(opacity)),
                lineWidth: 0.75
            )
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct PlannerCalendarTimeBlock: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ObservedObject var model: AppModel
    let segment: PlannerTimedSegment
    let blockWidth: CGFloat
    let blockHeight: CGFloat
    let isSelected: Bool
    let isDimmed: Bool
    let opensDetailsOnTap: Bool
    let onSelected: () -> Void
    let onMoveChanged: (CGSize) -> Void
    let onMoveEnded: (CGSize) -> Void
    let onResizeChanged: (PlannerTimelineResizeEdge, CGSize) -> Void
    let onResizeEnded: (PlannerTimelineResizeEdge, CGSize) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.kshiftForceReduceTransparency) private var forceReduceTransparency
    @FocusState private var isFocused: Bool
    @State private var isPointerHovering = false
    @State private var editDraft: TaskDraft?

    private var task: TaskItem { segment.task }

    private var isSelectedOrFocused: Bool {
        isSelected || isFocused
    }

    private var fillOpacity: Double {
        PlannerCalendarTaskSurface.fillOpacity(
            priority: task.priority,
            isSelectedOrFocused: isSelectedOrFocused,
            isHovering: isPointerHovering,
            isDark: colorScheme == .dark,
            reduceTransparency: reduceTransparency || forceReduceTransparency
        )
    }

    private var timeLabel: String {
        let range = PlannerCalendarTimeLayout.timeRangeLabel(
            startMinute: segment.visibleStartMinute,
            durationMinutes: segment.visibleEndMinute - segment.visibleStartMinute
        )
        return segment.isContinuation ? "\(range)（续）" : range
    }

    private var compactTimeLabel: String {
        let clock = PlannerCalendarTimeLayout.clockLabel(segment.visibleStartMinute)
        return segment.isContinuation ? "\(clock) 续" : clock
    }

    private var fullTimeLabel: String {
        PlannerCalendarTimeLayout.timeRangeLabel(
            startMinute: segment.task.timeBlock?.startMinute ?? segment.visibleStartMinute,
            durationMinutes: segment.fullDurationMinutes
        )
    }

    private var durationText: String {
        PlannerCalendarTimeLayout.durationLabel(minutes: segment.fullDurationMinutes)
    }

    private var timeBlockHelpText: String {
        let travel = PlannerCalendarTimeLayout.travelLabel(for: task).map { " · 行程 \($0)" } ?? ""
        return "\(task.title) · \(timeLabel) · \(task.status.title)\(travel)"
    }

    private var accessibilityText: String {
        let dateText = segment.date.formatted(
            Date.FormatStyle(timeZone: model.projectTimeZone)
                .year()
                .month()
                .day()
                .weekday(.wide)
        )
        var parts = [
            task.title,
            dateText,
            fullTimeLabel,
            durationText,
            task.status.title,
            task.priority.code,
            model.assigneeNames(for: task),
        ]
        if let travel = PlannerCalendarTimeLayout.travelLabel(for: task) {
            parts.append("行程时间 \(travel)")
        }
        if segment.isContinuation {
            parts.append("续段")
        }
        return parts.joined(separator: "，")
    }

    var body: some View {
        blockLabel
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onTapGesture {
                if opensDetailsOnTap {
                    openEditor()
                } else {
                    selectOnly()
                }
            }
            .simultaneousGesture(
                TapGesture(count: 2).onEnded {
                    if !opensDetailsOnTap { openDetails() }
                }
            )
            .gesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { value in
                        guard !model.isTaskReadOnly, !segment.isContinuation else { return }
                        onMoveChanged(value.translation)
                    }
                    .onEnded { value in
                        guard !model.isTaskReadOnly, !segment.isContinuation else { return }
                        onMoveEnded(value.translation)
                    }
            )
            .overlay {
                if !model.isTaskReadOnly, !segment.isContinuation {
                    resizeHandles
                }
            }
            .opacity(isDimmed ? 0.22 : 1)
            .onHover { isPointerHovering = $0 }
            .focusable()
            .focused($isFocused)
            .focusEffectDisabled()
            .onKeyPress(.return) {
                if opensDetailsOnTap {
                    openEditor()
                } else {
                    openDetails()
                }
                return .handled
            }
            .onKeyPress(.space) {
                if opensDetailsOnTap {
                    openEditor()
                } else {
                    openDetails()
                }
                return .handled
            }
            .mobileContextMenu {
                MobileActionButton("打开详情") {
                    model.presentDetails(task)
                }
                if !model.isTaskReadOnly {
                    MobileActionButton("编辑时间块") {
                        openEditor()
                    }
                    MobileActionButton("设为全天") {
                        Swift.Task { _ = await model.clearTimeBlock(taskID: task.id) }
                    }
                }
            }
            .help(timeBlockHelpText)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityLabel(accessibilityText)
            .accessibilityHint(model.isTaskReadOnly
                ? "只读任务；打开任务详情。"
                : (opensDetailsOnTap
                    ? "打开任务快速编辑浮层。拖拽移动时间块，拖动上下边缘调整时长。"
                    : "选择事项并在右侧预览；双击、详情按钮或“打开详情”辅助功能动作打开任务详情。拖拽移动时间块，拖动上下边缘调整时长。"))
            .accessibilityIdentifier("calendar-time-block-\(segment.dayKey)-\(task.id)-\(segment.visibleStartMinute)")
            .accessibilityAction {
                if opensDetailsOnTap {
                    openEditor()
                } else {
                    selectOnly()
                }
            }
            .accessibilityAction(named: Text("打开详情")) {
                openDetails()
            }
            .kshiftAccessibilityAction(
                named: "编辑时间块",
                enabled: !model.isTaskReadOnly
            ) { openEditor() }
            .kshiftAccessibilityAction(
                named: "提前 15 分钟",
                enabled: !model.isTaskReadOnly
            ) { moveBy(-15) }
            .kshiftAccessibilityAction(
                named: "延后 15 分钟",
                enabled: !model.isTaskReadOnly
            ) { moveBy(15) }
            .kshiftAccessibilityAction(
                named: "延长 15 分钟",
                enabled: !model.isTaskReadOnly
            ) { resizeBy(15) }
            .kshiftAccessibilityAction(
                named: "缩短 15 分钟",
                enabled: !model.isTaskReadOnly
            ) { resizeBy(-15) }
            .taskEditorPopover(
                model: model,
                draft: $editDraft,
                arrowEdge: .leading
            )
    }

    private func selectOnly() {
        onSelected()
    }

    private func openEditor() {
        if model.isTaskReadOnly || horizontalSizeClass == .compact {
            openDetails()
            return
        }
        selectOnly()
        editDraft = model.editDraft(for: task)
    }

    private func openDetails() {
        selectOnly()
        model.presentDetails(task)
    }

    @ViewBuilder
    private var blockLabel: some View {
        Group {
            if horizontalSizeClass == .compact && blockWidth < 72 {
                if blockWidth < 18 {
                    Color.clear
                } else if blockWidth < 29 {
                    titleIcon
                } else {
                    Text(task.title)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(max(1, min(3, Int(blockHeight / 15))))
                        .multilineTextAlignment(.leading)
                }
            } else {
                ViewThatFits(in: .vertical) {
                    VStack(alignment: .leading, spacing: 1) {
                        titleRow
                        timeLabelView
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .foregroundStyle(
                                isSelectedOrFocused
                                    ? Color.primary.opacity(0.82)
                                    : Color.secondary
                            )
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    titleRow
                    titleText
                }
            }
        }
        .padding(.horizontal, horizontalSizeClass == .compact && blockWidth < 72 ? 3 : 5)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            task.priority.tint.opacity(fillOpacity),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(task.priority.tint)
                .frame(
                    width: PlannerCalendarTaskSurface.timeBlockSpineWidth(
                        isSelectedOrFocused: isSelectedOrFocused
                    )
                )
                .padding(.vertical, isSelectedOrFocused ? 2 : 3)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    contrast == .increased
                        ? AnyShapeStyle(.primary)
                        : AnyShapeStyle(task.priority.tint.opacity(0.26)),
                    lineWidth: contrast == .increased ? 1.5 : 0.75
                )
        }
    }

    @ViewBuilder
    private var timeLabelView: some View {
        if dynamicTypeSize.isAccessibilitySize {
            ViewThatFits(in: .horizontal) {
                Text(timeLabel)
                    .fixedSize(horizontal: true, vertical: false)
                Text(compactTimeLabel)
                    .fixedSize(horizontal: true, vertical: false)
            }
        } else {
            Text(timeLabel)
        }
    }

    private var titleRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                titleIcon
                titleText
            }
            titleText
        }
    }

    private var titleIcon: some View {
        Image(systemName: segment.isContinuation ? "arrow.turn.down.right" : task.status.symbol)
            .font(.caption2.weight(.bold))
            .foregroundStyle(task.status.tint)
            .accessibilityHidden(true)
    }

    private var titleText: some View {
        let isNarrow = blockWidth < 110
        return Text(task.title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.primary)
            .lineLimit(isNarrow ? 1 : 2)
            .minimumScaleFactor(isNarrow ? 0.62 : 0.8)
            .allowsTightening(true)
    }

    private var resizeHandles: some View {
        let handleHeight = min(14, max(blockHeight * 0.25, 6))
        return VStack(spacing: 0) {
            resizeHandle(.start, height: handleHeight)
            Spacer(minLength: 0)
            resizeHandle(.end, height: handleHeight)
        }
    }

    private func resizeHandle(
        _ edge: PlannerTimelineResizeEdge,
        height: CGFloat
    ) -> some View {
        Rectangle()
            .fill(.clear)
            .frame(width: blockWidth, height: height)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { value in
                        onResizeChanged(edge, value.translation)
                    }
                    .onEnded { value in
                        onResizeEnded(edge, value.translation)
                    }
            )
            .overlay(alignment: edge == .start ? .top : .bottom) {
                if isSelectedOrFocused || isPointerHovering {
                    Capsule()
                        .fill(.primary.opacity(0.35))
                        .frame(width: min(24, max(blockWidth * 0.35, 8)), height: 2)
                        .padding(.vertical, 2)
                }
            }
            .accessibilityHidden(true)
    }

    private func moveBy(_ minutes: Int) {
        guard !model.isTaskReadOnly else { return }
        let baseStart = segment.task.timeBlock?.startMinute ?? segment.visibleStartMinute
        let target = PlannerCalendarTimeLayout.snapStartMinute(
            Double(baseStart + minutes)
        )
        let anchor = task.timeBlockDate
        guard let anchorDate = KshiftDate.date(from: anchor, calendar: model.projectCalendar) else { return }
        Swift.Task {
            _ = await model.moveTimeBlock(
                taskID: task.id,
                toDate: anchorDate,
                startMinute: target
            )
        }
    }

    private func resizeBy(_ delta: Int) {
        guard !model.isTaskReadOnly else { return }
        let start = segment.task.timeBlock?.startMinute ?? segment.visibleStartMinute
        let duration = min(
            max(segment.fullDurationMinutes + delta, 15),
            1_440
        )
        Swift.Task {
            _ = await model.resizeTimeBlock(
                taskID: task.id,
                startMinute: start,
                durationMinutes: duration
            )
        }
    }
}
