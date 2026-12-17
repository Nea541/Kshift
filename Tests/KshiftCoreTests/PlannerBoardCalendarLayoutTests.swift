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
