import XCTest
import KshiftPresentation

@testable import KshiftCore
@testable import KshiftUI

@MainActor
final class ProjectNaturalDateTests: XCTestCase {
    func testAccessibilityFormatsProjectDayNotDeviceOrUserDay() throws {
        let locale = Locale(identifier: "en_US")
        var projectCalendar = Calendar(identifier: .gregorian)
        projectCalendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Pacific/Kiritimati"))
        let date = try XCTUnwrap(KshiftDate.date(from: "2026-11-15", calendar: projectCalendar))

        for identifier in ["Asia/Shanghai", "UTC"] {
            var otherCalendar = projectCalendar
            otherCalendar.timeZone = try XCTUnwrap(TimeZone(identifier: identifier))
            XCTAssertEqual(KshiftDate.isoString(from: date, calendar: otherCalendar), "2026-11-14", identifier)
        }
        XCTAssertEqual(
            ProjectDateAccessibility.dateLabel(date, calendar: projectCalendar, locale: locale),
            "November 15, 2026"
        )
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = .gmt
        let ordinary = try XCTUnwrap(KshiftDate.date(from: "2026-11-15", calendar: utcCalendar))
        XCTAssertEqual(
            ProjectDateAccessibility.dateLabel(ordinary, calendar: utcCalendar, locale: locale),
            "November 15, 2026"
        )
    }

    func testReadingAndSavingTaskKeepsUnsetStartUntilExplicitEdit() async throws {
        let project = ProjectSummary(
            id: "project-kiritimati", name: "Kiritimati", code: "KIRI", colorHex: "#0A84FF",
            timeZone: "Pacific/Kiritimati", memberIDs: Fixture.people.map(\.id), revision: 1
        )
        let task = Fixture.task(id: "task-1", projectID: project.id, title: "Natural date", dateValue: "2026-11-15")
        let snapshot = ProjectSnapshot(project: project, people: Fixture.people, tasks: [task], audit: [])
        let client = FakeKshiftClient(projects: [project], snapshots: [project.id: snapshot])
        let preferences = PlannerViewPreferencesStore(keyPrefix: "kshift.tests.\(UUID())")
        defer { preferences.remove(projectID: project.id) }
        let model = AppModel(
            client: client, platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            userTimeZone: .gmt, preferencesStore: preferences
        )
        await model.bootstrap()

        var draft = model.editDraft(for: task)
        XCTAssertNil(draft.startDate)
        XCTAssertEqual(KshiftDate.isoString(from: draft.dueDate, calendar: model.projectCalendar), "2026-11-15")
        model.selectDate(draft.dueDate)
        XCTAssertEqual(model.selectedDateString, "2026-11-15")
        let afterRead = await client.recordedEnvelopes
        XCTAssertTrue(afterRead.isEmpty)

        draft.title = "Title only"
        let savedWithoutStart = await model.saveTask(draft)
        XCTAssertTrue(savedWithoutStart)
        let afterSave = await client.recordedEnvelopes
        guard case let .update(first)? = afterSave.last?.command else { return XCTFail("expected update") }
        XCTAssertNil(first.startDate)
        XCTAssertEqual(first.dueDate, "2026-11-15")

        draft.startDate = KshiftDate.addingDays(-1, to: draft.dueDate, calendar: model.projectCalendar)
        draft.dueDate = KshiftDate.addingDays(1, to: draft.dueDate, calendar: model.projectCalendar)
        let savedWithStart = await model.saveTask(draft)
        XCTAssertTrue(savedWithStart)
        let afterEdit = await client.recordedEnvelopes
        XCTAssertEqual(afterEdit.count, 2)
        guard case let .update(second)? = afterEdit.last?.command else { return XCTFail("expected update") }
        XCTAssertEqual(second.startDate, "2026-11-14")
        XCTAssertEqual(second.dueDate, "2026-11-16")
    }
}
