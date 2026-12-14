import XCTest
import KshiftPresentation

#if os(macOS)
import AppKit
import SwiftUI
#endif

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
            ProjectDatePickerPresentation.dateLabel(date, calendar: projectCalendar, locale: locale),
            "November 15, 2026"
        )
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = .gmt
        let ordinary = try XCTUnwrap(KshiftDate.date(from: "2026-11-15", calendar: utcCalendar))
        XCTAssertEqual(
            ProjectDatePickerPresentation.dateLabel(ordinary, calendar: utcCalendar, locale: locale),
            "November 15, 2026"
        )
    }

    #if os(macOS)
    func testNativeDatePickersUseProjectCalendarInThaiBuddhistEnvironment() async throws {
        let project = ProjectSummary(
            id: "thai-calendar", name: "Thai calendar", code: "THAI", colorHex: "#0A84FF",
            timeZone: "Pacific/Kiritimati", memberIDs: Fixture.people.map(\.id), revision: 1
        )
        let task = Fixture.task(
            id: "calendar-task", projectID: project.id, title: "Natural date",
            dateValue: "2026-11-15", startValue: "2026-11-14"
        )
        let snapshot = ProjectSnapshot(project: project, people: Fixture.people, tasks: [task], audit: [])
        let client = FakeKshiftClient(projects: [project], snapshots: [project.id: snapshot])
        let platform = KshiftNoopPlatformCapabilities(platform: .macOS)
        let preferences = PlannerViewPreferencesStore(keyPrefix: "kshift.tests.\(UUID())")
        defer { preferences.remove(projectID: project.id) }
        let model = AppModel(
            client: client, platform: platform, userTimeZone: .gmt,
            initialViewMode: .table, preferencesStore: preferences
        )
        await model.bootstrap()
        let draft = model.editDraft(for: task)
        model.selectDate(draft.dueDate)
        let workspace = WorkspaceModel(client: client, platform: platform, tabModelFactory: { _ in model })
        let locale = Locale(identifier: "th_TH")
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = model.projectTimeZone
        XCTAssertEqual(buddhist.component(.year, from: draft.dueDate), 2569, "fixture reproduces the wrong year")

        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: -2_000, y: 0, width: 1_180, height: 800),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        defer { window.close() }
        let host = NSHostingView(rootView: VStack {
            PlannerView(model: model, workspace: workspace, project: project, workListSession: WorkListSession(model: model))
            TaskEditorView(model: model, initialDraft: draft, presentation: .popover)
                .frame(width: 590, height: 600)
        }
        .environment(\.locale, locale)
        .environment(\.calendar, buddhist))
        window.contentView = host
        window.orderBack(nil)

        func datePickers(in view: NSView) -> [NSDatePicker] {
            if let picker = view as? NSDatePicker { return [picker] }
            return view.subviews.flatMap { datePickers(in: $0) }
        }
        var pickers: [NSDatePicker] = []
        for _ in 0..<20 {
            host.layoutSubtreeIfNeeded()
            pickers = datePickers(in: host)
            if pickers.count == 3 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(pickers.count, 3)
        var renderedDays: [Int] = []
        for picker in pickers {
            let nativeCalendar = try XCTUnwrap(picker.calendar)
            XCTAssertEqual(nativeCalendar.identifier, .gregorian)
            XCTAssertEqual(picker.locale?.identifier, locale.identifier)
            XCTAssertEqual(picker.timeZone?.identifier, model.projectTimeZone.identifier)
            XCTAssertEqual(nativeCalendar.component(.year, from: picker.dateValue), 2026)
            XCTAssertEqual(nativeCalendar.component(.month, from: picker.dateValue), 11)
            renderedDays.append(nativeCalendar.component(.day, from: picker.dateValue))
            let accessibilityDate = ProjectDatePickerPresentation.dateLabel(
                picker.dateValue, calendar: model.projectCalendar, locale: locale
            )
            XCTAssertTrue(accessibilityDate.contains("2026"))
            XCTAssertFalse(accessibilityDate.contains("2569"))
        }
        XCTAssertEqual(renderedDays.sorted(), [14, 15, 15])
        let recorded = await client.recordedEnvelopes
        XCTAssertTrue(recorded.isEmpty)
    }
    #endif

    func testFormattedMarkdownNotesAreSavedAsVerbatimSource() async throws {
        let project = ProjectSummary(
            id: "project-markdown", name: "Markdown", code: "MD", colorHex: "#0A84FF",
            timeZone: "UTC", memberIDs: Fixture.people.map(\.id), revision: 1
        )
        let task = Fixture.task(
            id: "markdown-task", projectID: project.id, title: "Live Preview",
            dateValue: "2026-11-15"
        )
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
        draft.notes = "# Release\n\n- Confirm **stage**\n- Update `copy`"
        let saved = await model.saveTask(draft)
        XCTAssertTrue(saved)
        let envelopes = await client.recordedEnvelopes
        guard case let .update(update)? = envelopes.last?.command else {
            return XCTFail("expected update")
        }
        XCTAssertEqual(update.notes, draft.notes)
        XCTAssertEqual(MarkdownBlockParser.parse(update.notes).first, .heading(level: 1, text: "Release"))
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
