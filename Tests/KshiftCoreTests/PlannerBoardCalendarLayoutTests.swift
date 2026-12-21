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
