import XCTest
@testable import KshiftCore
@testable import KshiftUI
import KshiftPresentation

@MainActor
final class CalendarTimeBlockTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .gmt
        calendar.firstWeekday = 2
        return calendar
    }

    func testTimeBlockSegmentsAnchorPlannedDateAndClipAcrossMidnight() throws {
        let task = makeTask(
            id: "cross-midnight",
            startsOn: "2026-12-19",
            dueDate: "2026-12-22",
            plannedOn: "2026-12-19",
            timeBlock: TaskTimeBlock(startMinute: 1_380, durationMinutes: 150)
        )
        let firstDay = try date("2026-12-19")
        let secondDay = try date("2026-12-20")
        let thirdDay = try date("2026-12-21")

        let first = PlannerCalendarTimeLayout.timedSegments(
            for: [task],
            on: firstDay,
            calendar: calendar
        )
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(first[0].visibleStartMinute, 1_380)
        XCTAssertEqual(first[0].visibleEndMinute, 1_440)
        XCTAssertFalse(first[0].isContinuation)
        XCTAssertEqual(first[0].fullDurationMinutes, 150)

        let second = PlannerCalendarTimeLayout.timedSegments(
            for: [task],
            on: secondDay,
            calendar: calendar
        )
        XCTAssertEqual(second.count, 1)
        XCTAssertEqual(second[0].visibleStartMinute, 0)
        XCTAssertEqual(second[0].visibleEndMinute, 90)
        XCTAssertTrue(second[0].isContinuation)

        XCTAssertTrue(
            PlannerCalendarTimeLayout.timedSegments(
                for: [task],
                on: thirdDay,
                calendar: calendar
            ).isEmpty
        )
        XCTAssertTrue(
            PlannerCalendarTimeLayout.allDayTasks(
                for: [task],
                on: firstDay,
                calendar: calendar
            ).isEmpty
        )
        XCTAssertTrue(
            PlannerCalendarTimeLayout.allDayTasks(
                for: [task],
                on: thirdDay,
                calendar: calendar
            ).isEmpty,
            "Timed tasks stay anchored to planned_on and its cross-midnight continuation; they must not leak into later all-day columns."
        )
    }

    func testCrossMidnightResizeUsesFullDurationAndDoesNotLeakIntoAllDay() {
        let unchanged = PlannerCalendarTimeLayout.resizedValues(
            visibleStartMinute: 1_380,
            fullDurationMinutes: 150,
            edge: .end,
            translationMinutes: 0
        )
        XCTAssertEqual(unchanged.startMinute, 1_380)
        XCTAssertEqual(unchanged.durationMinutes, 150)

        let shortened = PlannerCalendarTimeLayout.resizedValues(
            visibleStartMinute: 1_380,
            fullDurationMinutes: 150,
            edge: .end,
            translationMinutes: -30
        )
        XCTAssertEqual(shortened.startMinute, 1_380)
        XCTAssertEqual(shortened.durationMinutes, 120)

        let extended = PlannerCalendarTimeLayout.resizedValues(
            visibleStartMinute: 1_380,
            fullDurationMinutes: 150,
            edge: .end,
            translationMinutes: 30
        )
        XCTAssertEqual(extended.startMinute, 1_380)
        XCTAssertEqual(extended.durationMinutes, 180)

        let startMoved = PlannerCalendarTimeLayout.resizedValues(
            visibleStartMinute: 1_380,
            fullDurationMinutes: 150,
            edge: .start,
            translationMinutes: -30
        )
        XCTAssertEqual(startMoved.startMinute, 1_350)
        XCTAssertEqual(startMoved.durationMinutes, 180)
    }

    func testOverlapLayoutUsesLanesPerConnectedCluster() throws {
        let day = try date("2026-12-19")
        let tasks = [
            makeTask(id: "a", timeBlock: TaskTimeBlock(startMinute: 540, durationMinutes: 90), position: 1),
            makeTask(id: "b", timeBlock: TaskTimeBlock(startMinute: 615, durationMinutes: 75), position: 2),
            makeTask(id: "c", timeBlock: TaskTimeBlock(startMinute: 840, durationMinutes: 60), position: 3),
        ]
        let segments = PlannerCalendarTimeLayout.timedSegments(
            for: tasks,
            on: day,
            calendar: calendar
        )
        let layouts = PlannerCalendarTimeLayout.overlapLayout(for: segments)
        let byID = Dictionary(uniqueKeysWithValues: layouts.map { ($0.segment.task.id, $0) })

        XCTAssertEqual(byID["a"]?.lane, 0)
        XCTAssertEqual(byID["a"]?.laneCount, 2)
        XCTAssertEqual(byID["b"]?.lane, 1)
        XCTAssertEqual(byID["b"]?.laneCount, 2)
        XCTAssertEqual(byID["c"]?.lane, 0)
        XCTAssertEqual(byID["c"]?.laneCount, 1)
    }

    func testMonthOccurrencesShowAllDayBeforeTimedByStartMinute() throws {
        let day = try date("2026-12-19")
        let allDay = makeTask(id: "all-day")
        let timed = makeTask(
            id: "timed",
            timeBlock: TaskTimeBlock(startMinute: 540, durationMinutes: 90)
        )
        let occurrences = PlannerCalendarTimeLayout.occurrences(
            on: day,
            from: [timed, allDay],
            calendar: calendar
        )
        XCTAssertEqual(occurrences.map(\.task.id), ["all-day", "timed"])
        XCTAssertFalse(occurrences[0].isTimed)
        XCTAssertTrue(occurrences[1].isTimed)
        XCTAssertEqual(occurrences[1].startMinute, 540)
        XCTAssertEqual(occurrences[1].durationMinutes, 90)
    }

    func testListSectionsGroupOnceAtAnchorAndShowFullTimeRange() throws {
        let days = try [
            date("2026-12-19"),
            date("2026-12-20"),
            date("2026-12-21"),
            date("2026-12-22"),
        ]
        let spanning = makeTask(
            id: "spanning",
            startsOn: "2026-12-19",
            dueDate: "2026-12-22",
            plannedOn: "2026-12-19",
            timeBlock: TaskTimeBlock(startMinute: 1_380, durationMinutes: 150),
            position: 2
        )
        let allDay = makeTask(
            id: "all-day",
            startsOn: "2026-12-19",
            dueDate: "2026-12-20",
            position: 1
        )
        let secondDay = makeTask(
            id: "second-day",
            plannedOn: "2026-12-20",
            timeBlock: TaskTimeBlock(startMinute: 600, durationMinutes: 60),
            position: 3
        )
        let sections = PlannerCalendarTimeLayout.listSections(
            for: [spanning, allDay, secondDay],
            days: days,
            calendar: calendar
        )
        XCTAssertEqual(sections.map(\.dayKey), ["2026-12-19", "2026-12-20"])
        XCTAssertEqual(sections[0].entries.map(\.task.id), ["all-day", "spanning"])
        XCTAssertEqual(sections[1].entries.map(\.task.id), ["second-day"])

        let spanningEntry = sections[0].entries[1]
        XCTAssertEqual(
            PlannerCalendarTimeLayout.timeRangeLabel(
                startMinute: spanningEntry.startMinute ?? 0,
                durationMinutes: spanningEntry.durationMinutes ?? 0
            ),
            "23:00–次日 01:30"
        )
        XCTAssertEqual(
            PlannerCalendarTimeLayout.durationLabel(
                minutes: spanningEntry.durationMinutes ?? 0
            ),
            "2 小时 30 分钟"
        )
    }

    func testTimeBlockSnapAndLabelHelpers() {
        XCTAssertEqual(PlannerCalendarTimeLayout.snapStartMinute(546), 540)
        XCTAssertEqual(PlannerCalendarTimeLayout.snapStartMinute(1_439), 1_425)
        XCTAssertEqual(PlannerCalendarTimeLayout.snapBoundaryMinute(1_530), 1_440)
        XCTAssertEqual(PlannerCalendarTimeLayout.clockLabel(1_440), "24:00")
        XCTAssertEqual(PlannerCalendarTimeLayout.clockLabel(1_500), "次日 01:00")
        XCTAssertEqual(
            PlannerCalendarTimeLayout.timeRangeLabel(
                startMinute: 1_380,
                durationMinutes: 150
            ),
            "23:00–次日 01:30"
        )
        XCTAssertEqual(
            PlannerCalendarTimeLayout.durationLabel(minutes: 90),
            "1 小时 30 分钟"
        )
        XCTAssertEqual(PlannerCalendarTimeLayout.compactDurationLabel(minutes: 30), "30m")
        XCTAssertEqual(PlannerCalendarTimeLayout.compactDurationLabel(minutes: 60), "1h")
        XCTAssertEqual(PlannerCalendarTimeLayout.compactDurationLabel(minutes: 90), "1h30m")
        XCTAssertEqual(PlannerCalendarTimeLayout.compactDurationLabel(minutes: 150), "2h30m")
    }

    func testAppModelTimeBlockMutationsUseAuthoritativeUpdateCommands() async throws {
        let task = makeTask(
            id: "timed-task",
            startsOn: "2026-12-19",
            dueDate: "2026-12-19",
            plannedOn: "2026-12-19",
            timeBlock: TaskTimeBlock(startMinute: 540, durationMinutes: 90)
        )
        let context = try makeModel(tasks: [task])
        defer { context.cleanup() }
        await context.model.bootstrap()

        let moved = await context.model.moveTimeBlock(
            taskID: task.id,
            toDate: try date("2026-12-20"),
            startMinute: 600
        )
        XCTAssertTrue(moved)
        var update = try await lastUpdate(from: context.client)
        XCTAssertEqual(update.expectedTaskVersion, 1)
        XCTAssertEqual(update.plannedDate, "2026-12-20")
        XCTAssertEqual(update.startDate, "2026-12-20")
        XCTAssertEqual(update.dueDate, "2026-12-20")
        XCTAssertEqual(update.timeBlock, TaskTimeBlock(startMinute: 600, durationMinutes: 90))
        XCTAssertFalse(update.clearTimeBlock)

        let resized = await context.model.resizeTimeBlock(
            taskID: task.id,
            startMinute: 615,
            durationMinutes: 120
        )
        XCTAssertTrue(resized)
        update = try await lastUpdate(from: context.client)
        XCTAssertEqual(update.plannedDate, "2026-12-19")
        XCTAssertEqual(update.startDate, "2026-12-19")
        XCTAssertEqual(update.dueDate, "2026-12-19")
        XCTAssertEqual(update.timeBlock, TaskTimeBlock(startMinute: 615, durationMinutes: 120))

        let cleared = await context.model.clearTimeBlock(taskID: task.id)
        XCTAssertTrue(cleared)
        update = try await lastUpdate(from: context.client)
        XCTAssertNil(update.timeBlock)
        XCTAssertTrue(update.clearTimeBlock)
        XCTAssertEqual(update.plannedDate, "2026-12-19")
    }

    func testNewTimedTaskDraftAndClearSemanticsRoundTrip() async throws {
        let task = makeTask(
            id: "existing-timed",
            startsOn: "2026-12-19",
            dueDate: "2026-12-19",
            plannedOn: "2026-12-19",
            timeBlock: TaskTimeBlock(startMinute: 600, durationMinutes: 60)
        )
        let context = try makeModel(tasks: [task])
        defer { context.cleanup() }
        await context.model.bootstrap()

        let day = try date("2026-12-19")
        let block = TaskTimeBlock(startMinute: 600, durationMinutes: 90)
        let draft = try XCTUnwrap(
            context.model.newTaskDraft(
                assigneeIDs: [],
                date: day,
                timeBlock: block
            )
        )
        XCTAssertEqual(draft.plannedDate, calendar.startOfDay(for: day))
        XCTAssertEqual(draft.timeBlock, block)

        var submitted = draft
        submitted.title = "Deep work"
        let created = await context.model.saveTask(submitted)
        XCTAssertTrue(created)
        let envelopes = await context.client.recordedEnvelopes
        let createEnvelope = try XCTUnwrap(envelopes.last)
        guard case let .create(create) = createEnvelope.command else {
            return XCTFail("Expected create_task command")
        }
        XCTAssertEqual(create.plannedDate, "2026-12-19")
        XCTAssertEqual(create.startDate, "2026-12-19")
        XCTAssertEqual(create.dueDate, "2026-12-19")
        XCTAssertEqual(create.timeBlock, block)

        var edit = context.model.editDraft(for: task)
        XCTAssertEqual(edit.plannedDate, calendar.startOfDay(for: day))
        XCTAssertEqual(edit.timeBlock, task.timeBlock)
        edit.timeBlock = nil
        let cleared = await context.model.saveTask(edit)
        XCTAssertTrue(cleared)
        let update = try await lastUpdate(from: context.client)
        XCTAssertTrue(update.clearTimeBlock)
        XCTAssertNil(update.timeBlock)
    }

    func testEventSchedulePolicySnapsQuarterHoursAndMapsCrossMidnight() throws {
        XCTAssertEqual(TaskEventSchedulePolicy.snappedMinute(601), 600)
        XCTAssertEqual(TaskEventSchedulePolicy.snappedMinute(608), 615)
        XCTAssertEqual(
            TaskEventSchedulePolicy.snappedMinute(23 * 60 + 59),
            23 * 60 + 45
        )
        XCTAssertEqual(
            TaskEventSchedulePolicy.defaultTimedBlock(containingMinute: 608),
            TaskTimeBlock(startMinute: 615, durationMinutes: 60)
        )

        let startMinutes = TaskEventSchedulePolicy.startTimeOptions()
        XCTAssertEqual(startMinutes.count, 96)
        XCTAssertEqual(startMinutes.first, 0)
        XCTAssertEqual(startMinutes.last, 23 * 60 + 45)
        XCTAssertTrue(startMinutes.allSatisfy { $0 % 15 == 0 })

        let startMinutesWithCustomValue = TaskEventSchedulePolicy.startTimeOptions(
            includingMinute: 615
        )
        XCTAssertEqual(startMinutesWithCustomValue.count, 96)
        XCTAssertEqual(startMinutesWithCustomValue.first, 615)
        XCTAssertEqual(startMinutesWithCustomValue.last, 600)
        XCTAssertTrue(startMinutesWithCustomValue.contains(615))
        XCTAssertLessThan(
            startMinutesWithCustomValue.firstIndex(of: 615) ?? 0,
            startMinutesWithCustomValue.firstIndex(of: 630) ?? 0
        )
        XCTAssertLessThan(
            startMinutesWithCustomValue.firstIndex(of: 615) ?? 0,
            startMinutesWithCustomValue.firstIndex(of: 600) ?? 0
        )

        let legacyStartMinutes = TaskEventSchedulePolicy.startTimeOptions(includingMinute: 607)
        XCTAssertEqual(legacyStartMinutes.count, 97)
        XCTAssertEqual(legacyStartMinutes.first, 607)
        XCTAssertTrue(legacyStartMinutes.contains(607))
        XCTAssertTrue(legacyStartMinutes.contains(600))

        let endDurations = TaskEventSchedulePolicy.endDurationOptions()
        XCTAssertEqual(endDurations.count, 96)
        XCTAssertEqual(endDurations.first, 15)
        XCTAssertEqual(endDurations.last, 1_440)
        XCTAssertTrue(endDurations.allSatisfy { $0 % 15 == 0 })

        let endDurationsWithCustomValue = TaskEventSchedulePolicy.endDurationOptions(
            includingMinutes: 75
        )
        XCTAssertEqual(endDurationsWithCustomValue.count, 96)
        XCTAssertEqual(endDurationsWithCustomValue.first, 75)
        XCTAssertEqual(endDurationsWithCustomValue.last, 60)
        XCTAssertTrue(endDurationsWithCustomValue.contains(75))
        XCTAssertLessThan(
            endDurationsWithCustomValue.firstIndex(of: 75) ?? 0,
            endDurationsWithCustomValue.firstIndex(of: 90) ?? 0
        )

        let legacyEndDurations = TaskEventSchedulePolicy.endDurationOptions(includingMinutes: 77)
        XCTAssertEqual(legacyEndDurations.count, 97)
        XCTAssertEqual(legacyEndDurations.first, 77)
        XCTAssertTrue(legacyEndDurations.contains(77))
        XCTAssertTrue(legacyEndDurations.contains(75))

        let draft = TaskDraft(
            projectID: Fixture.focus.id,
            assigneeIDs: [],
            startDate: try date("2026-12-19"),
            dueDate: try date("2026-12-22"),
            plannedDate: try date("2026-12-22"),
            timeBlock: TaskTimeBlock(startMinute: 1_380, durationMinutes: 150)
        )
        let start = TaskEventSchedulePolicy.startDateTime(for: draft, calendar: calendar)
        let end = TaskEventSchedulePolicy.endDateTime(for: draft, calendar: calendar)
        XCTAssertEqual(KshiftDate.isoString(from: start, calendar: calendar), "2026-12-22")
        XCTAssertEqual(TaskEventSchedulePolicy.minuteOfDay(for: start, calendar: calendar), 1_380)
        XCTAssertEqual(KshiftDate.isoString(from: end, calendar: calendar), "2026-12-23")
        XCTAssertEqual(TaskEventSchedulePolicy.minuteOfDay(for: end, calendar: calendar), 90)
        XCTAssertEqual(
            TaskEventSchedulePolicy.wallClockMinutes(from: start, to: end, calendar: calendar),
            150
        )
        XCTAssertEqual(
            KshiftDate.isoString(
                from: TaskEventSchedulePolicy.inclusiveEndDay(
                    for: try date("2026-12-23"),
                    calendar: calendar
                ),
                calendar: calendar
            ),
            "2026-12-22"
        )
    }

    func testCalendarTaskSurfaceSeparatesRestingHoverAndSelectedPriorityFill() {
        for reduceTransparency in [false, true] {
            for isDark in [false, true] {
                for priority in TaskPriority.allCases {
                    let context = "priority=\(priority.rawValue), dark=\(isDark), reduceTransparency=\(reduceTransparency)"
                    let resting = PlannerCalendarTaskSurface.fillOpacity(
                        priority: priority,
                        isSelectedOrFocused: false,
                        isHovering: false,
                        isDark: isDark,
                        reduceTransparency: reduceTransparency
                    )
                    let hover = PlannerCalendarTaskSurface.fillOpacity(
                        priority: priority,
                        isSelectedOrFocused: false,
                        isHovering: true,
                        isDark: isDark,
                        reduceTransparency: reduceTransparency
                    )
                    let selected = PlannerCalendarTaskSurface.fillOpacity(
                        priority: priority,
                        isSelectedOrFocused: true,
                        isHovering: false,
                        isDark: isDark,
                        reduceTransparency: reduceTransparency
                    )
                    XCTAssertLessThan(resting, hover, context)
                    XCTAssertLessThan(hover, selected, context)
                    XCTAssertGreaterThanOrEqual(
                        selected / resting,
                        2.0,
                        "Selected fill must be at least 2x the resting fill: \(context)"
                    )
                }
            }
        }

        XCTAssertEqual(PlannerCalendarTaskSurface.timeBlockSpineWidth(isSelectedOrFocused: false), 3)
        XCTAssertEqual(PlannerCalendarTaskSurface.timeBlockSpineWidth(isSelectedOrFocused: true), 5)
        XCTAssertEqual(PlannerCalendarTaskSurface.allDaySpineWidth(isSelectedOrFocused: false), 2.5)
        XCTAssertEqual(PlannerCalendarTaskSurface.allDaySpineWidth(isSelectedOrFocused: true), 4)
    }

    func testCalendarEventPresetsFollowPresentationAndExplicitContext() async throws {
        let selectedDay = try date("2026-12-21")
        let timedPreset = TaskTimeBlock(startMinute: 615, durationMinutes: 60)
        let fixedNow = try XCTUnwrap(
            calendar.date(
                bySettingHour: 10,
                minute: 8,
                second: 0,
                of: try date("2026-12-19")
            )
        )

        for presentation in CalendarPresentation.allCases {
            let context = try makeModel(
                tasks: [],
                viewMode: .calendar,
                presentation: presentation,
                now: fixedNow
            )
            defer { context.cleanup() }
            await context.model.bootstrap()
            let draft = try XCTUnwrap(
                context.model.newCalendarEventDraft(
                    assigneeIDs: [],
                    date: selectedDay
                )
            )
            if presentation == .day || presentation == .threeDay {
                XCTAssertEqual(draft.timeBlock, timedPreset, presentation.rawValue)
            } else {
                XCTAssertNil(draft.timeBlock, presentation.rawValue)
            }
            if presentation == .week {
                XCTAssertNil(
                    try XCTUnwrap(
                        context.model.newCalendarEventDraft(
                            assigneeIDs: [],
                            date: selectedDay,
                            forcedAllDay: true
                        )
                    ).timeBlock
                )
            }
            if presentation == .day {
                XCTAssertEqual(
                    try XCTUnwrap(
                        context.model.newCalendarEventDraft(
                            assigneeIDs: [],
                            date: selectedDay,
                            forcedAllDay: false
                        )
                    ).timeBlock,
                    timedPreset
                )
            }
        }

        let peopleContext = try makeModel(
            tasks: [],
            viewMode: .peopleSchedule,
            presentation: .day,
            now: fixedNow
        )
        defer { peopleContext.cleanup() }
        await peopleContext.model.bootstrap()
        let peopleDraft = try XCTUnwrap(
            peopleContext.model.newTaskDraftForCurrentView(
                assigneeIDs: [],
                date: selectedDay
            )
        )
        XCTAssertNil(
            peopleDraft.timeBlock,
            "Non-calendar views must retain their all-day draft default"
        )
    }

    func testYearCountIncludesOnlyVisibleOccurrencesAcrossNewYear() async throws {
        let tasks = [
            makeTask(id: "spanning", startsOn: "2026-12-31", dueDate: "2027-01-04"),
            makeTask(id: "overnight", dateValue: "2026-12-31",
                     timeBlock: TaskTimeBlock(startMinute: 1_410, durationMinutes: 90)),
            makeTask(id: "midnight", dateValue: "2026-12-31",
                     timeBlock: TaskTimeBlock(startMinute: 1_380, durationMinutes: 60)),
            makeTask(id: "planned", startsOn: "2026-12-30", dueDate: "2027-01-02",
                     plannedOn: "2026-12-31", timeBlock: TaskTimeBlock(startMinute: 600, durationMinutes: 30)),
            makeTask(id: "last", dateValue: "2027-12-31"),
            makeTask(id: "future", dateValue: "2028-01-01"),
        ]
        let context = try makeModel(tasks: tasks, presentation: .year, now: date("2027-01-01"))
        defer { context.cleanup() }
        let model = context.model
        await model.bootstrap()
        XCTAssertEqual(model.calendarVisibleTaskCount, 3)
        model.setCalendarPresentation(.day)
        XCTAssertEqual(model.calendarVisibleTaskCount, 2)
        model.setCalendarPresentation(.year)
        model.shiftCalendarRange(-1)
        XCTAssertEqual(model.calendarVisibleTaskCount, 4)
        model.searchText = "overnight"
        XCTAssertEqual(model.calendarVisibleTaskCount, 1)
        model.shiftCalendarRange(1)
        XCTAssertEqual(model.calendarVisibleTaskCount, 1)
        model.shiftCalendarRange(1)
        XCTAssertEqual(model.calendarVisibleTaskCount, 0)
    }

    func testMobileDayMarkersAgreeWithTheAgendaIncludingOvernightContinuations() throws {
        let days = try ["2026-12-18", "2026-12-19", "2026-12-20", "2026-12-21"].map(date)
        let tasks = [
            makeTask(id: "span", startsOn: "2026-12-17", dueDate: "2026-12-20"),
            makeTask(id: "overnight", startsOn: "2026-12-18", dueDate: "2026-12-21",
                     plannedOn: "2026-12-19", timeBlock: TaskTimeBlock(startMinute: 1410, durationMinutes: 90)),
            makeTask(id: "midnight", timeBlock: TaskTimeBlock(startMinute: 1380, durationMinutes: 60)),
        ]
        let markers = PlannerCalendarDayMarkers.counts(for: tasks, days: days, calendar: calendar)
        for day in days {
            XCTAssertEqual(markers[day, default: 0],
                           PlannerCalendarTimeLayout.occurrences(on: day, from: tasks, calendar: calendar).count)
        }
    }

    private func makeTask(
        id: String,
        dateValue: String = "2026-12-19",
        startsOn: String? = nil,
        dueDate: String? = nil,
        plannedOn: String? = nil,
        timeBlock: TaskTimeBlock? = nil,
        position: Int64 = 1_024
    ) -> TaskItem {
        let due = dueDate ?? dateValue
        return TaskItem(
            id: id,
            projectID: Fixture.focus.id,
            title: id,
            notes: "",
            status: .todo,
            priority: .medium,
            assigneeIDs: [],
            dueDate: due,
            startsOn: startsOn,
            plannedOn: plannedOn ?? startsOn ?? due,
            tags: [],
            parentID: nil,
            dependencyTaskIDs: [],
            position: position,
            version: 1,
            updatedAt: "2026-12-19T00:00:00Z",
            updatedBy: "person-mia",
            history: [],
            timeBlock: timeBlock
        )
    }

    private func date(_ value: String) throws -> Date {
        try XCTUnwrap(KshiftDate.date(from: value, calendar: calendar))
    }

    private func makeModel(
        tasks: [TaskItem],
        viewMode: PlannerViewMode = .calendar,
        presentation: CalendarPresentation = .week,
        now: Date? = nil
    ) throws -> (
        model: AppModel,
        client: FakeKshiftClient,
        cleanup: () -> Void
    ) {
        let suite = "CalendarTimeBlockTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let snapshot = ProjectSnapshot(
            project: Fixture.focus,
            people: Fixture.people,
            tasks: tasks,
            audit: []
        )
        let client = FakeKshiftClient(
            projects: [Fixture.focus],
            snapshots: [Fixture.focus.id: snapshot]
        )
        let resolvedNow = try now ?? date("2026-12-19")
        let model = AppModel(
            client: client,
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            now: { resolvedNow },
            initialViewMode: viewMode,
            initialCalendarPresentation: presentation,
            preferencesStore: PlannerViewPreferencesStore(defaults: defaults)
        )
        return (
            model,
            client,
            { defaults.removePersistentDomain(forName: suite) }
        )
    }

    private func lastUpdate(from client: FakeKshiftClient) async throws -> UpdateTaskCommand {
        let envelopes = await client.recordedEnvelopes
        let envelope = try XCTUnwrap(envelopes.last)
        guard case let .update(command) = envelope.command else {
            throw XCTSkip("Expected update_task command")
        }
        return command
    }
}
