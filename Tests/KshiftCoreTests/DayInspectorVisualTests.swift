#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import KshiftPresentation
import SwiftUI
import XCTest
@testable import KshiftCore
@testable import KshiftUI

@MainActor
final class DayInspectorVisualTests: XCTestCase {
    private let fixtureDate = "2026-12-21"

    func testDayInspectorAndEventEditorRenderLightDarkAccessibility() async throws {
        guard ProcessInfo.processInfo.environment["KSHIFT_DAY_INSPECTOR_VISUAL_DIR"] != nil else {
            throw XCTSkip("Set KSHIFT_DAY_INSPECTOR_VISUAL_DIR for day-inspector visual evidence.")
        }
        let model = try await makeModel()
        let draft = try XCTUnwrap(model.tasks.first.map { model.editDraft(for: $0) })

        let inspectorLight = try await capture(
            DayInspectorFixture(model: model, selectedTaskID: "task-day-inspector")
                .preferredColorScheme(.light),
            size: CGSize(width: 300, height: 760),
            name: "day-inspector-light",
            appearance: .aqua
        )
        let inspectorDark = try await capture(
            DayInspectorFixture(model: model, selectedTaskID: "task-day-inspector")
                .preferredColorScheme(.dark),
            size: CGSize(width: 300, height: 760),
            name: "day-inspector-dark",
            appearance: .darkAqua
        )
        let inspectorAccessibility = try await capture(
            DayInspectorFixture(model: model, selectedTaskID: "task-day-inspector")
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: CGSize(width: 300, height: 760),
            name: "day-inspector-accessibility3",
            appearance: .aqua
        )

        let editorLight = try await capture(
            TaskEditorView(model: model, initialDraft: draft, presentation: .popover)
                .preferredColorScheme(.light),
            size: CGSize(width: 420, height: 640),
            name: "task-editor-light",
            appearance: .aqua
        )
        let editorDark = try await capture(
            TaskEditorView(model: model, initialDraft: draft, presentation: .popover)
                .preferredColorScheme(.dark),
            size: CGSize(width: 420, height: 640),
            name: "task-editor-dark",
            appearance: .darkAqua
        )
        let editorAccessibility = try await capture(
            TaskEditorView(model: model, initialDraft: draft, presentation: .popover)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: CGSize(width: 420, height: 640),
            name: "task-editor-accessibility3",
            appearance: .aqua
        )

        model.setCalendarPresentation(.week)
        let weekTravelLight = try await capture(
            CalendarView(model: model)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_000, height: 620),
            name: "calendar-travel-week-light",
            appearance: .aqua
        )
        let weekTravelDark = try await capture(
            CalendarView(model: model)
                .preferredColorScheme(.dark),
            size: CGSize(width: 1_000, height: 620),
            name: "calendar-travel-week-dark",
            appearance: .darkAqua
        )
        let weekTravelAccessibility = try await capture(
            CalendarView(model: model)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_000, height: 760),
            name: "calendar-travel-week-accessibility3",
            appearance: .aqua
        )
        model.setCalendarPresentation(.month)
        let monthTravelLight = try await capture(
            CalendarView(model: model)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_000, height: 700),
            name: "calendar-travel-month-light",
            appearance: .aqua
        )
        model.setCalendarPresentation(.year)
        let yearLight = try await capture(
            CalendarView(model: model).preferredColorScheme(.light),
            size: CGSize(width: 1_142, height: 720),
            name: "calendar-year-light",
            appearance: .aqua
        )
        let yearDark = try await capture(
            MobileCalendarView(model: model)
                .environment(\.horizontalSizeClass, .compact)
                .preferredColorScheme(.dark),
            size: CGSize(width: 402, height: 720),
            name: "calendar-year-compact-dark",
            appearance: .darkAqua
        )
        let yearAccessibility = try await capture(
            MobileCalendarView(model: model)
                .environment(\.horizontalSizeClass, .compact)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: CGSize(width: 402, height: 720),
            name: "calendar-year-compact-accessibility3",
            appearance: .aqua
        )
        model.setCalendarPresentation(.list)
        let listTravelLight = try await capture(
            CalendarView(model: model)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_000, height: 620),
            name: "calendar-travel-list-light",
            appearance: .aqua
        )

        for image in [
            inspectorLight, inspectorDark, inspectorAccessibility,
            editorLight, editorDark, editorAccessibility,
            weekTravelLight, weekTravelDark, weekTravelAccessibility,
            monthTravelLight, listTravelLight, yearLight, yearDark, yearAccessibility,
        ] {
            XCTAssertGreaterThan(image.count, 20_000)
        }
        XCTAssertNotEqual(inspectorLight, inspectorDark)
        XCTAssertNotEqual(inspectorLight, inspectorAccessibility)
        XCTAssertNotEqual(editorLight, editorDark)
        XCTAssertNotEqual(editorLight, editorAccessibility)
        XCTAssertNotEqual(weekTravelLight, weekTravelDark)
        XCTAssertNotEqual(weekTravelLight, weekTravelAccessibility)
    }

    private func makeModel() async throws -> AppModel {
        let project = ProjectSummary(
            id: "project-day-inspector",
            name: "Launch Room",
            code: "FOCUS",
            colorHex: "#0A84FF",
            timeZone: "Asia/Shanghai",
            memberIDs: Fixture.people.map(\.id),
            revision: 1
        )
        let task = TaskItem(
            id: "task-day-inspector",
            projectID: project.id,
            title: "Ship brief",
            notes: """
            ## 发布准备

            - [ ] 确认舞台与音响
            - [x] 完成最终彩排

            **负责人：** Mia
            """,
            status: .inProgress,
            priority: .high,
            assigneeIDs: ["person-mia"],
            dueDate: fixtureDate,
            startsOn: fixtureDate,
            plannedOn: fixtureDate,
            tags: ["launch", "review"],
            position: 1_024,
            version: 1,
            updatedAt: "2026-12-20T08:00:00Z",
            updatedBy: "person-mia",
            history: [],
            timeBlock: TaskTimeBlock(startMinute: 540, durationMinutes: 90),
            reminderMinutesBefore: 45,
            repeatRule: .every(interval: 2, unit: .week),
            travelMinutesBefore: 30
        )
        let snapshot = ProjectSnapshot(
            project: project,
            people: Fixture.people,
            tasks: [task],
            audit: []
        )
        let client = FakeKshiftClient(
            projects: [project],
            snapshots: [project.id: snapshot]
        )
        let suiteName = "DayInspectorVisualTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        var projectCalendar = Calendar(identifier: .gregorian)
        projectCalendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .gmt
        let fixedDate = try XCTUnwrap(
            KshiftDate.date(from: fixtureDate, calendar: projectCalendar)
        )
        let model = AppModel(
            client: client,
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            now: { fixedDate },
            scheduleFirstWeekday: 1,
            initialViewMode: .calendar,
            initialCalendarPresentation: .day,
            preferencesStore: PlannerViewPreferencesStore(defaults: defaults)
        )
        await model.bootstrap()
        model.selectDate(fixedDate)
        return model
    }

    private func capture<V: View>(
        _ view: V,
        size: CGSize,
        name: String,
        appearance: NSAppearance.Name
    ) async throws -> Data {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view)
        let window = NSWindow(
            contentRect: NSRect(origin: CGPoint(x: 40, y: 40), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        window.setContentSize(size)
        window.orderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(450))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let image = try XCTUnwrap(windowImage(window))
        let bitmap = NSBitmapImageRep(cgImage: image)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        if let output = ProcessInfo.processInfo.environment["KSHIFT_DAY_INSPECTOR_VISUAL_DIR"] {
            let directory = URL(fileURLWithPath: output, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try png.write(to: directory.appendingPathComponent("\(name).png"))
        }
        return png
    }

    private func windowImage(_ window: NSWindow) -> CGImage? {
        typealias WindowImageFunction = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let handle = dlopen(
            "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics",
            RTLD_LAZY
        ), let symbol = dlsym(handle, "CGWindowListCreateImage") else {
            return nil
        }
        defer { dlclose(handle) }
        let createImage = unsafeBitCast(symbol, to: WindowImageFunction.self)
        return createImage(.null, 8, UInt32(window.windowNumber), 9)?.takeRetainedValue()
    }
}

private struct DayInspectorFixture: View {
    @ObservedObject var model: AppModel
    @State var selectedTaskID: String?

    init(model: AppModel, selectedTaskID: String) {
        self.model = model
        _selectedTaskID = State(initialValue: selectedTaskID)
    }

    var body: some View {
        PlannerCalendarDayInspector(model: model, selectedTaskID: $selectedTaskID)
            .frame(width: 300, height: 760)
    }
}
#endif
