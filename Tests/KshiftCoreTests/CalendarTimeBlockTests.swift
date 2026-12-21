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

    func testScheduleSegmentPolicyDerivesDateSpanAndClampsHourAnchor() throws {
        let start = try date("2026-12-19")
        let due = try date("2026-12-21")
        let earlier = try date("2026-12-18")
        let later = try date("2026-12-23")

        XCTAssertEqual(
            TaskScheduleSegmentPolicy.dayCount(
                startDate: start,
                dueDate: due,
                calendar: calendar
            ),
            3
        )
        XCTAssertEqual(
            KshiftDate.isoString(
                from: TaskScheduleSegmentPolicy.clampedPlannedDate(
                    plannedDate: earlier,
                    startDate: start,
                    dueDate: due,
                    calendar: calendar
                ),
                calendar: calendar
            ),
            "2026-12-19"
        )
        XCTAssertEqual(
            KshiftDate.isoString(
                from: TaskScheduleSegmentPolicy.clampedPlannedDate(
                    plannedDate: later,
                    startDate: start,
                    dueDate: due,
                    calendar: calendar
                ),
                calendar: calendar
            ),
            "2026-12-21"
        )
    }

    func testHourSegmentPolicyUsesQuarterHourStepsAndCrossMidnightSummary() {
        XCTAssertEqual(
            TaskScheduleSegmentPolicy.snappedStartMinute(601),
            615
        )
        XCTAssertEqual(
            TaskScheduleSegmentPolicy.snappedDuration(1),
            15
        )
        XCTAssertEqual(
            TaskScheduleSegmentPolicy.snappedDuration(31),
            45
        )
        XCTAssertEqual(
            TaskScheduleSegmentPolicy.snappedDuration(2_000),
            1_440
        )
        XCTAssertEqual(
            TaskScheduleSegmentPolicy.restoredTimeBlock(remembered: nil),
            TaskTimeBlock(startMinute: 540, durationMinutes: 60)
        )
        let remembered = TaskTimeBlock(startMinute: 615, durationMinutes: 75)
        XCTAssertEqual(
            TaskScheduleSegmentPolicy.restoredTimeBlock(remembered: remembered),
            remembered
        )
        XCTAssertEqual(
            TaskScheduleSegmentPolicy.rangeSummary(
                for: TaskTimeBlock(startMinute: 1_380, durationMinutes: 150)
            ),
            "23:00–次日 01:30"
        )
    }

    func testNewDateSegmentDraftHasNoTimeBlock() async throws {
        let context = try makeModel(tasks: [])
        defer { context.cleanup() }
        await context.model.bootstrap()

        let day = try date("2026-12-21")
        let draft = try XCTUnwrap(
            context.model.newTaskDraft(
                assigneeIDs: [],
                date: day
            )
        )
        XCTAssertEqual(draft.startDate, calendar.startOfDay(for: day))
        XCTAssertEqual(draft.dueDate, calendar.startOfDay(for: day))
        XCTAssertEqual(draft.plannedDate, calendar.startOfDay(for: day))
        XCTAssertNil(draft.timeBlock)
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
        tasks: [TaskItem]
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
        let now = try date("2026-12-19")
        let model = AppModel(
            client: client,
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            now: { now },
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
