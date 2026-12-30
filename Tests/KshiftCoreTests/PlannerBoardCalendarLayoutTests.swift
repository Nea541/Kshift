import XCTest
@testable import KshiftCore
@testable import KshiftUI
import KshiftPresentation

@MainActor
final class PlannerBoardCalendarLayoutTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .gmt
        calendar.firstWeekday = 2
        return calendar
    }

    func testBoardColumnsUseAllFilteredTasksInFixedStatusOrder() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "PlannerBoardCalendar.\(UUID().uuidString)"))
        let model = AppModel(
            client: Fixture.client(),
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            now: { KshiftDate.date(from: "2026-12-13", calendar: self.calendar) ?? .now },
            preferencesStore: PlannerViewPreferencesStore(defaults: defaults)
        )
        await model.bootstrap()

        var columns = PlannerBoardLayout.columns(from: model.filteredTasks)
        XCTAssertEqual(columns.map(\.status), [.todo, .inProgress, .blocked, .done])
        XCTAssertEqual(columns.map(\.tasks.count), [2, 0, 1, 1])

        model.filter.statuses = [.done]
        columns = PlannerBoardLayout.columns(from: model.filteredTasks)
        XCTAssertEqual(columns.map(\.tasks.count), [0, 0, 0, 1])
    }

    func testQuadrantsShowEveryMatchingTaskWithCompletedItemsLast() {
        let tasks = [
            Fixture.task(id: "done", projectID: Fixture.focus.id, title: "Old", status: .done, priority: .high),
            Fixture.task(id: "late", projectID: Fixture.focus.id, title: "Beta", priority: .high),
            Fixture.task(id: "now", projectID: Fixture.focus.id, title: "Urgent", status: .blocked, priority: .urgent),
            Fixture.task(id: "next", projectID: Fixture.focus.id, title: "Alpha", priority: .high),
            Fixture.task(id: "low", projectID: Fixture.focus.id, title: "Low", priority: .low),
        ]
        let board = MobileBoardProjection(matches: tasks, scope: MobileBoardScope())
        let priorities = MobileBoardProjection.priorities
        XCTAssertEqual(priorities, [.urgent, .high, .medium, .low])
        XCTAssertEqual(MobileBoardScope().navigationTitle, "优先级")
        XCTAssertEqual(priorities.map(\.boardHeading), [
            "P0 重要且紧急", "P1 重要不紧急", "P2 不重要但紧急", "P3 不重要不紧急",
        ])
        XCTAssertEqual(priorities.map { board.groups[$0]?.count ?? 0 }, [1, 3, 0, 1])
        XCTAssertEqual(board.groups[.high]?.map(\.id), ["late", "next", "done"])
        XCTAssertEqual(board.groups.values.flatMap { $0 }.map(\.id).sorted(), tasks.map(\.id).sorted())

        var scope = MobileBoardScope(mode: .list(.high))
        XCTAssertTrue(scope.showsList)
        XCTAssertEqual(scope.navigationTitle, "任务列表")
        XCTAssertEqual(MobileBoardProjection(matches: tasks, scope: scope).tasks.map(\.id), ["done", "late", "next"])
        scope.status = .todo
        XCTAssertEqual(MobileBoardProjection(matches: tasks, scope: scope).tasks.map(\.id), ["late", "next"])
        scope.mode = .list(.medium)
        XCTAssertTrue(MobileBoardProjection(matches: tasks, scope: scope).tasks.isEmpty)
        scope.mode = .list(nil)
        XCTAssertEqual(MobileBoardProjection(matches: tasks, scope: scope).tasks.map(\.id), ["late", "next", "low"])
    }

    func testMobileBoardSelectionStaysLocalAndRespectsProjectSearch() async throws {
        let suite = "MobileBoard.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(
            client: Fixture.client(),
            platform: KshiftNoopPlatformCapabilities(platform: .iOS),
            preferencesStore: PlannerViewPreferencesStore(defaults: defaults)
        )
        await model.bootstrap()
        model.viewMode = .board
        model.mobileBoardScope.mode = .list(.high)
        model.searchText = "VoiceOver"
        let projection = MobileBoardProjection(matches: model.filteredTasks, scope: model.mobileBoardScope)
        XCTAssertTrue(projection.tasks.isEmpty)
        let matrix = MobileBoardProjection(matches: model.filteredTasks, scope: MobileBoardScope())
        XCTAssertNil(matrix.groups[.high])
        XCTAssertEqual(matrix.groups[.medium]?.map(\.title), ["VoiceOver"])
        model.viewMode = .workList
        XCTAssertEqual(model.filteredTasks.map(\.id), ["task-2"])
        XCTAssertFalse(model.filter.isActive)
        model.viewMode = .board
        XCTAssertEqual(model.mobileBoardScope.priority, .high)
        await model.selectProject(Fixture.customer.id)
        XCTAssertEqual(model.mobileBoardScope, MobileBoardScope())
        XCTAssertEqual(model.filteredTasks.map(\.id), ["customer-1"])
    }

    func testMobileBoardPrefillsDraftAndFollowsOnlyActiveSelections() {
        var scope = MobileBoardScope(mode: .list(.urgent), status: .inProgress)
        var draft = TaskDraft(projectID: Fixture.focus.id, assigneeIDs: [], dueDate: .now)
        scope.apply(to: &draft)
        XCTAssertEqual(draft.priority, .urgent)
        XCTAssertEqual(draft.status, .inProgress)
        draft.priority = .low
        draft.status = .blocked
        scope.revealCreatedTask(draft)
        XCTAssertEqual(scope, MobileBoardScope(mode: .list(.low), status: .blocked))

        scope = MobileBoardScope()
        scope.revealCreatedTask(draft)
        XCTAssertEqual(scope, MobileBoardScope())
        scope.mode = .list(nil)
        scope.status = .done
        var newDraft = TaskDraft(projectID: Fixture.focus.id, assigneeIDs: [], dueDate: .now)
        scope.apply(to: &newDraft)
        XCTAssertEqual(newDraft.status, .todo)
        XCTAssertEqual(newDraft.priority, .medium)
        scope.revealCreatedTask(newDraft)
        XCTAssertEqual(scope, MobileBoardScope(mode: .list(nil), status: .todo))
    }

    func testBoardColumnWidthFillsRegularLayoutAndClampsNarrowLayout() {
        XCTAssertEqual(
            PlannerBoardLayout.columnWidth(availableWidth: 1_200),
            282.5,
            accuracy: 0.001
        )
        XCTAssertEqual(PlannerBoardLayout.columnWidth(availableWidth: 906), 282, accuracy: 0.001)
        XCTAssertEqual(PlannerBoardLayout.columnWidth(availableWidth: 704), 327, accuracy: 0.001)
        XCTAssertEqual(PlannerBoardLayout.columnWidth(availableWidth: 500), 360, accuracy: 0.001)
        XCTAssertEqual(PlannerBoardLayout.columnWidth(availableWidth: 1_440), 342.5, accuracy: 0.001)
    }

    func testCalendarBuildsSixWeekGridWithLeadingAndTrailingDays() throws {
        let selected = try XCTUnwrap(KshiftDate.date(from: "2026-12-13", calendar: calendar))
        let days = PlannerCalendarLayout.displayedDays(for: selected, calendar: calendar)

        XCTAssertEqual(days.count, 42)
        XCTAssertEqual(KshiftDate.isoString(from: days[0].date, calendar: calendar), "2026-11-30")
        XCTAssertFalse(days[0].belongsToDisplayedMonth)
        XCTAssertEqual(KshiftDate.isoString(from: days[41].date, calendar: calendar), "2027-01-10")
        XCTAssertFalse(days[41].belongsToDisplayedMonth)
        XCTAssertTrue(days.contains {
            KshiftDate.isoString(from: $0.date, calendar: calendar) == "2026-12-01"
                && $0.belongsToDisplayedMonth
        })
    }

    func testDayInspectorCompactMonthUsesFiveOrSixWeeksAndDropsExtraTrailingWeek() throws {
        let december = try XCTUnwrap(KshiftDate.date(from: "2026-12-13", calendar: calendar))
        let compactDecember = PlannerCalendarLayout.compactDisplayedDays(
            for: december,
            calendar: calendar
        )
        XCTAssertEqual(compactDecember.count, 35)
        XCTAssertEqual(
            KshiftDate.isoString(from: compactDecember[0].date, calendar: calendar),
            "2026-11-30"
        )
        XCTAssertEqual(
            KshiftDate.isoString(from: compactDecember[34].date, calendar: calendar),
            "2027-01-03"
        )

        let august = try XCTUnwrap(KshiftDate.date(from: "2026-08-15", calendar: calendar))
        let compactAugust = PlannerCalendarLayout.compactDisplayedDays(
            for: august,
            calendar: calendar
        )
        XCTAssertEqual(compactAugust.count, 42)
        XCTAssertEqual(
            KshiftDate.isoString(from: compactAugust[0].date, calendar: calendar),
            "2026-07-27"
        )
        XCTAssertEqual(
            KshiftDate.isoString(from: compactAugust[41].date, calendar: calendar),
            "2026-09-06"
        )

        for month in 1...12 {
            let date = try XCTUnwrap(KshiftDate.date(from: "2026-\(String(format: "%02d", month))-15", calendar: calendar))
            let count = PlannerCalendarLayout.compactDisplayedDays(for: date, calendar: calendar).count
            XCTAssertTrue(count == 35 || count == 42, "Unexpected compact month row count: \(count)")
        }
    }

    func testCalendarPresentationsComputeRangesAndNavigationSteps() throws {
        let calendar = self.calendar
        let selected = try XCTUnwrap(KshiftDate.date(from: "2026-12-16", calendar: calendar))

        XCTAssertEqual(CalendarPresentation.allCases.map(\.rawValue), [
            "day", "three_day", "week", "month", "year", "list",
        ])
        XCTAssertEqual(
            PlannerCalendarProjection.days(for: .day, selectedDate: selected, calendar: calendar)
                .map { KshiftDate.isoString(from: $0, calendar: calendar) },
            ["2026-12-16"]
        )
        XCTAssertEqual(
            PlannerCalendarProjection.days(for: .threeDay, selectedDate: selected, calendar: calendar)
                .map { KshiftDate.isoString(from: $0, calendar: calendar) },
            ["2026-12-16", "2026-12-17", "2026-12-18"]
        )
        XCTAssertEqual(
            PlannerCalendarProjection.days(for: .week, selectedDate: selected, calendar: calendar)
                .map { KshiftDate.isoString(from: $0, calendar: calendar) },
            [
                "2026-12-14", "2026-12-15", "2026-12-16", "2026-12-17",
                "2026-12-18", "2026-12-19", "2026-12-20",
            ]
        )
        XCTAssertEqual(
            PlannerCalendarProjection.days(for: .list, selectedDate: selected, calendar: calendar)
                .count,
            14
        )
        XCTAssertTrue(
            PlannerCalendarProjection.days(for: .month, selectedDate: selected, calendar: calendar)
                .isEmpty
        )

        var sundayCalendar = calendar
        sundayCalendar.firstWeekday = 1
        XCTAssertEqual(
            PlannerCalendarProjection.days(for: .week, selectedDate: selected, calendar: sundayCalendar)
                .first.map { KshiftDate.isoString(from: $0, calendar: sundayCalendar) },
            "2026-12-13"
        )

        XCTAssertEqual(
            KshiftDate.isoString(
                from: PlannerCalendarProjection.shift(selected, presentation: .day, by: 1, calendar: calendar),
                calendar: calendar
            ),
            "2026-12-17"
        )
        XCTAssertEqual(
            KshiftDate.isoString(
                from: PlannerCalendarProjection.shift(selected, presentation: .threeDay, by: 1, calendar: calendar),
                calendar: calendar
            ),
            "2026-12-19"
        )
        XCTAssertEqual(
            KshiftDate.isoString(
                from: PlannerCalendarProjection.shift(selected, presentation: .week, by: 1, calendar: calendar),
                calendar: calendar
            ),
            "2026-12-23"
        )
        XCTAssertEqual(
            KshiftDate.isoString(
                from: PlannerCalendarProjection.shift(selected, presentation: .list, by: 1, calendar: calendar),
                calendar: calendar
            ),
            "2026-12-30"
        )
        XCTAssertEqual(
            KshiftDate.isoString(
                from: PlannerCalendarProjection.shift(selected, presentation: .month, by: 1, calendar: calendar),
                calendar: calendar
            ),
            "2027-01-16"
        )
    }

    func testCalendarYearCoversProjectYearAndClampsLeapDayOnNavigation() throws {
        let calendar = self.calendar
        let leap = try XCTUnwrap(KshiftDate.date(from: "2028-02-29", calendar: calendar))
        let days = PlannerCalendarProjection.days(for: .year, selectedDate: leap, calendar: calendar)
        XCTAssertEqual(days.count, 366)
        XCTAssertEqual(Set(days).count, 366)
        XCTAssertEqual(days.first, KshiftDate.date(from: "2028-01-01", calendar: calendar))
        XCTAssertEqual(days.last, KshiftDate.date(from: "2028-12-31", calendar: calendar))
        XCTAssertTrue(days.contains(leap))
        for offset in [-1, 1, 4] {
            let shifted = PlannerCalendarProjection.shift(leap, presentation: .year, by: offset, calendar: calendar)
            let day = offset == 4 ? 29 : 28
            XCTAssertEqual(KshiftDate.isoString(from: shifted, calendar: calendar), "\(2028 + offset)-02-\(day)")
            let shiftedDays = PlannerCalendarProjection.days(for: .year, selectedDate: shifted, calendar: calendar)
            XCTAssertEqual(shiftedDays.count, offset == 4 ? 366 : 365)
        }
    }

    func testCalendarSwitchingPreservesSelectionAndOpensMonthOnClosestDay() async throws {
        let suite = "CalendarMonthSelection.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // Midnight in Shanghai falls on the previous UTC year.
        let today = try XCTUnwrap(KshiftDate.date(from: "2028-01-01", calendar: calendar))
        let model = AppModel(
            client: Fixture.client(),
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            userTimeZone: .gmt,
            now: { today },
            scheduleFirstWeekday: 2,
            preferencesStore: PlannerViewPreferencesStore(defaults: defaults)
        )
        await model.bootstrap()
        XCTAssertEqual(model.calendarDays.first, KshiftDate.date(from: "2027-12-27", calendar: calendar))
        for presentation in CalendarPresentation.allCases {
            model.setCalendarPresentation(presentation)
            XCTAssertEqual(model.selectedDateString, "2028-01-01")
        }
        model.setCalendarPresentation(.year)
        XCTAssertEqual(model.calendarRangeTitle, "2028年")
        XCTAssertEqual(model.calendarDays.first, today)
        model.selectDate(try XCTUnwrap(KshiftDate.date(from: "2028-01-31", calendar: calendar)))
        model.openCalendarMonth(try XCTUnwrap(KshiftDate.date(from: "2028-02-01", calendar: calendar)))
        XCTAssertEqual(model.calendarPresentation, .month)
        XCTAssertEqual(model.selectedDateString, "2028-02-29")
        XCTAssertEqual(model.calendarDays.first, KshiftDate.date(from: "2028-01-31", calendar: calendar))
        model.setCalendarPresentation(.year)
        model.shiftCalendarRange(1)
        XCTAssertEqual(model.selectedDateString, "2029-02-28")
        model.openCalendarMonth(try XCTUnwrap(KshiftDate.date(from: "2029-07-01", calendar: calendar)))
        XCTAssertEqual(model.selectedDateString, "2029-07-28")
        model.selectCalendarToday()
        XCTAssertEqual(model.selectedDate, today)
    }

    func testCalendarListGroupsCoveredNaturalDaysAndPreservesTaskOrder() throws {
        let calendar = self.calendar
        let selected = try XCTUnwrap(KshiftDate.date(from: "2026-12-16", calendar: calendar))
        let days = PlannerCalendarProjection.days(for: .list, selectedDate: selected, calendar: calendar)
        let spanning = TaskItem(
            id: "spanning",
            projectID: Fixture.focus.id,
            title: "Spanning",
            notes: "",
            status: .inProgress,
            priority: .high,
            assigneeIDs: ["person-mia"],
            dueDate: "2026-12-18",
            startsOn: "2026-12-16",
            tags: [],
            parentID: nil,
            dependencyTaskIDs: [],
            position: 1_024,
            version: 1,
            updatedAt: "2026-12-16T00:00:00Z",
            updatedBy: "person-mia",
            history: []
        )
        let second = TaskItem(
            id: "second",
            projectID: Fixture.focus.id,
            title: "Second",
            notes: "",
            status: .todo,
            priority: .medium,
            assigneeIDs: [],
            dueDate: "2026-12-17",
            startsOn: nil,
            tags: [],
            parentID: nil,
            dependencyTaskIDs: [],
            position: 2_048,
            version: 1,
            updatedAt: "2026-12-16T00:00:00Z",
            updatedBy: "person-mia",
            history: []
        )
        let later = TaskItem(
            id: "later",
            projectID: Fixture.focus.id,
            title: "Later",
            notes: "",
            status: .blocked,
            priority: .low,
            assigneeIDs: ["person-noah"],
            dueDate: "2026-12-19",
            startsOn: nil,
            tags: [],
            parentID: nil,
            dependencyTaskIDs: [],
            position: 3_072,
            version: 1,
            updatedAt: "2026-12-16T00:00:00Z",
            updatedBy: "person-mia",
            history: []
        )
        let sections = PlannerCalendarProjection.listSections(
            for: [spanning, second, later],
            days: days,
            calendar: calendar
        )
        XCTAssertEqual(sections.map(\.dayKey), [
            "2026-12-16", "2026-12-17", "2026-12-18", "2026-12-19",
        ])
        XCTAssertEqual(sections[0].tasks.map(\.id), ["spanning"])
        XCTAssertEqual(sections[1].tasks.map(\.id), ["spanning", "second"])
        XCTAssertEqual(sections[2].tasks.map(\.id), ["spanning"])
        XCTAssertEqual(sections[3].tasks.map(\.id), ["later"])
    }

    func testCalendarPresentationPreferencesRoundTripAndDefaultCompatibly() throws {
        let encoded = try JSONEncoder().encode(
            PlannerViewPreferences(viewMode: .calendar, calendarPresentation: .threeDay)
        )
        let decoded = try JSONDecoder().decode(PlannerViewPreferences.self, from: encoded)
        XCTAssertEqual(decoded.viewMode, .calendar)
        XCTAssertEqual(decoded.calendarPresentation, .threeDay)

        let legacy = try JSONDecoder().decode(
            PlannerViewPreferences.self,
            from: Data(#"{"viewMode":"calendar"}"#.utf8)
        )
        XCTAssertEqual(legacy.viewMode, .calendar)
        XCTAssertEqual(legacy.calendarPresentation, .week)
    }

    func testCalendarPresentationPersistsPerProjectSession() async throws {
        let suite = "CalendarPresentationPersist.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PlannerViewPreferencesStore(defaults: defaults)
        let now = { try! XCTUnwrap(KshiftDate.date(from: "2026-12-19", calendar: self.calendar)) }

        let first = AppModel(
            client: Fixture.client(),
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            now: now,
            preferencesStore: store
        )
        await first.bootstrap()
        first.viewMode = .calendar
        first.calendarPresentation = .threeDay

        let restored = AppModel(
            client: Fixture.client(),
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            now: now,
            preferencesStore: store
        )
        await restored.bootstrap()
        XCTAssertEqual(restored.viewMode, .calendar)
        XCTAssertEqual(restored.calendarPresentation, .threeDay)
    }

    func testCalendarYearRestoresOnlyForTheSameWorkspaceTabAndProject() async throws {
        let suite = "CalendarYearSession.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PlannerViewPreferencesStore(defaults: defaults)
        let tab = UUID()
        func session(workspace: String, tab: UUID) -> AppModel {
            AppModel(
                client: Fixture.client(),
                platform: KshiftNoopPlatformCapabilities(platform: .macOS),
                workspaceID: workspace,
                tabID: tab,
                preferencesStore: store
            )
        }

        let first = session(workspace: "home", tab: tab)
        await first.bootstrap()
        first.viewMode = .calendar
        first.selectDate(try XCTUnwrap(KshiftDate.date(from: "2028-02-29", calendar: calendar)))
        first.setCalendarPresentation(.year)

        let restored = session(workspace: "home", tab: tab)
        await restored.bootstrap()
        XCTAssertEqual(restored.viewMode, .calendar)
        XCTAssertEqual(restored.calendarPresentation, .year)
        XCTAssertEqual(restored.selectedDateString, "2028-02-29")
        await restored.selectProject(Fixture.customer.id)
        XCTAssertEqual(restored.calendarPresentation, .week)
        for other in [session(workspace: "home", tab: UUID()), session(workspace: "office", tab: tab)] {
            await other.bootstrap()
            XCTAssertEqual(other.calendarPresentation, .week)
        }
    }

    func testCalendarProjectsSpanningTaskOnEveryCoveredNaturalDay() throws {
        let task = TaskItem(
            id: "spanning-task",
            projectID: Fixture.focus.id,
            title: "Spanning task",
            notes: "",
            status: .inProgress,
            priority: .high,
            assigneeIDs: ["person-mia"],
            dueDate: "2026-12-14",
            startsOn: "2026-12-12",
            tags: [],
            parentID: nil,
            dependencyTaskIDs: [],
            position: 1_024,
            version: 1,
            updatedAt: "2026-12-13T00:00:00Z",
            updatedBy: "person-mia",
            history: []
        )

        for dateString in ["2026-12-12", "2026-12-13", "2026-12-14"] {
            let date = try XCTUnwrap(KshiftDate.date(from: dateString, calendar: calendar))
            XCTAssertEqual(
                PlannerCalendarLayout.tasks(on: date, from: [task], calendar: calendar).map(\.id),
                [task.id]
            )
        }

        let outside = try XCTUnwrap(KshiftDate.date(from: "2026-12-15", calendar: calendar))
        XCTAssertTrue(
            PlannerCalendarLayout.tasks(on: outside, from: [task], calendar: calendar).isEmpty
        )
    }
}
