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
final class TaskEditorPriorityLayoutVisualTests: XCTestCase {
    func testPeopleScheduleTaskBarsAndTaskEditorRenderAcrossAcceptedLayouts() async throws {
        guard let output = ProcessInfo.processInfo.environment["KSHIFT_TASK_EDITOR_VISUAL_DIR"] else {
            throw XCTSkip("Set KSHIFT_TASK_EDITOR_VISUAL_DIR for task editor visual evidence.")
        }

        let workspace = try await makePeopleScheduleWorkspace()

        let scheduleRegular = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_142, height: 845),
            name: "people-schedule-1142-light",
            appearance: .aqua,
            output: output
        )
        let scheduleNarrow = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.light),
            size: CGSize(width: 940, height: 760),
            name: "people-schedule-940-light",
            appearance: .aqua,
            output: output
        )
        let scheduleDark = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.dark),
            size: CGSize(width: 1_142, height: 845),
            name: "people-schedule-1142-dark",
            appearance: .darkAqua,
            output: output
        )
        let scheduleAccessibility = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_142, height: 845),
            name: "people-schedule-1142-accessibility3",
            appearance: .aqua,
            output: output
        )

        let model = try XCTUnwrap(workspace.activeModel)
        var draft = try XCTUnwrap(model.tasks.first.map { model.editDraft(for: $0) })
        draft.tags = ["launch", "review"]
        var allDayDraft = draft
        allDayDraft.timeBlock = nil
        var timedDraft = draft
        timedDraft.timeBlock = TaskTimeBlock(startMinute: 540, durationMinutes: 90)
        timedDraft.reminderMinutesBefore = 45
        timedDraft.repeatRule = .every(interval: 2, unit: .week)
        timedDraft.travelMinutesBefore = 45
        var markdownDraft = draft
        markdownDraft.notes = """
        # Launch checklist

        - [ ] Confirm stage
        - [x] Finish rehearsal
        1. [ ] Review brief
        2. [x] Send invites

        > Ship at 09:00
        """
        let editorCompactLight = try await capture(
            TaskEditorView(model: model, initialDraft: allDayDraft, presentation: .popover, layoutMode: .compact)
                .preferredColorScheme(.light),
            size: CGSize(width: 420, height: 680),
            name: "editor-compact-420x680-light",
            appearance: .aqua,
            output: output
        )
        let editorCompactDark = try await capture(
            TaskEditorView(model: model, initialDraft: timedDraft, presentation: .popover, layoutMode: .compact)
                .preferredColorScheme(.dark),
            size: CGSize(width: 420, height: 680),
            name: "editor-compact-420x680-dark",
            appearance: .darkAqua,
            output: output
        )
        let editorCompactTimedLight = try await capture(
            TaskEditorView(model: model, initialDraft: timedDraft, presentation: .popover, layoutMode: .compact)
                .preferredColorScheme(.light),
            size: CGSize(width: 420, height: 680),
            name: "editor-compact-420x680-timed-light",
            appearance: .aqua,
            output: output
        )
        let editorSimpleSheet = try await capture(
            TaskEditorView(model: model, initialDraft: allDayDraft, presentation: .sheet, layoutMode: .compact)
                .preferredColorScheme(.light),
            size: CGSize(width: 680, height: 720),
            name: "editor-simple-sheet-680x720-light",
            appearance: .aqua,
            output: output
        )
        let editorCompactAccessibility = try await capture(
            TaskEditorView(model: model, initialDraft: timedDraft, presentation: .popover, layoutMode: .compact)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: CGSize(width: 420, height: 680),
            name: "editor-compact-420x680-accessibility3",
            appearance: .aqua,
            output: output
        )
        let editorDetailLight = try await capture(
            TaskEditorView(model: model, initialDraft: allDayDraft, presentation: .popover, layoutMode: .detail)
                .preferredColorScheme(.light),
            size: CGSize(width: 720, height: 720),
            name: "editor-detail-720x720-light",
            appearance: .aqua,
            output: output
        )
        let editorDetailDark = try await capture(
            TaskEditorView(model: model, initialDraft: timedDraft, presentation: .popover, layoutMode: .detail)
                .preferredColorScheme(.dark),
            size: CGSize(width: 720, height: 720),
            name: "editor-detail-720x720-dark",
            appearance: .darkAqua,
            output: output
        )
        let editorDetailAccessibility = try await capture(
            TaskEditorView(model: model, initialDraft: allDayDraft, presentation: .popover, layoutMode: .detail)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: CGSize(width: 720, height: 720),
            name: "editor-detail-720x720-accessibility3",
            appearance: .aqua,
            output: output
        )
        let editorDetailTimed = try await capture(
            TaskEditorView(model: model, initialDraft: timedDraft, presentation: .popover, layoutMode: .detail)
                .preferredColorScheme(.light),
            size: CGSize(width: 720, height: 720),
            name: "editor-detail-720x720-timed-light",
            appearance: .aqua,
            output: output
        )
        let editorDetailMarkdownLight = try await capture(
            TaskEditorView(model: model, initialDraft: markdownDraft, presentation: .popover, layoutMode: .detail)
                .preferredColorScheme(.light),
            size: CGSize(width: 720, height: 720),
            name: "editor-detail-720x720-markdown-light",
            appearance: .aqua,
            output: output
        )
        let editorDetailMarkdownDark = try await capture(
            TaskEditorView(model: model, initialDraft: markdownDraft, presentation: .popover, layoutMode: .detail)
                .preferredColorScheme(.dark),
            size: CGSize(width: 720, height: 720),
            name: "editor-detail-720x720-markdown-dark",
            appearance: .darkAqua,
            output: output
        )
        let editorDetailMarkdownAccessibility = try await capture(
            TaskEditorView(model: model, initialDraft: markdownDraft, presentation: .popover, layoutMode: .detail)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: CGSize(width: 720, height: 720),
            name: "editor-detail-720x720-markdown-accessibility3",
            appearance: .aqua,
            output: output
        )

        for image in [
            scheduleRegular, scheduleNarrow, scheduleDark, scheduleAccessibility,
            editorCompactLight, editorCompactDark, editorCompactTimedLight, editorCompactAccessibility,
            editorSimpleSheet,
            editorDetailLight, editorDetailDark, editorDetailAccessibility, editorDetailTimed,
            editorDetailMarkdownLight, editorDetailMarkdownDark, editorDetailMarkdownAccessibility,
        ] {
            XCTAssertGreaterThan(image.count, 20_000)
        }
        XCTAssertNotEqual(scheduleRegular, scheduleNarrow)
        XCTAssertNotEqual(scheduleRegular, scheduleDark)
        XCTAssertNotEqual(editorCompactLight, editorCompactDark)
        XCTAssertNotEqual(editorCompactLight, editorDetailLight)
        XCTAssertNotEqual(editorDetailLight, editorDetailDark)
        XCTAssertNotEqual(editorDetailMarkdownLight, editorDetailMarkdownDark)
        XCTAssertNotEqual(editorDetailMarkdownLight, editorDetailMarkdownAccessibility)
    }

    private func makePeopleScheduleWorkspace() async throws -> WorkspaceModel {
        let suiteName = "TaskEditorPriorityLayoutVisualTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        let client = Fixture.client()
        let platform = KshiftNoopPlatformCapabilities(platform: .macOS)
        let plannerStore = PlannerViewPreferencesStore(defaults: defaults)
        let workspace = WorkspaceModel(
            client: client,
            platform: platform,
            tabModelFactory: { _ in
                AppModel(
                    client: client,
                    platform: platform,
                    now: { Date(timeIntervalSince1970: 1_794_528_000) },
                    scheduleFirstWeekday: 2,
                    initialViewMode: .peopleSchedule,
                    preferencesStore: plannerStore
                )
            },
            preferencesStore: WorkspacePreferencesStore(defaults: defaults),
            workListPreferencesStore: WorkListPreferencesStore(defaults: defaults)
        )
        await workspace.bootstrap()
        XCTAssertEqual(workspace.activeModel?.viewMode, .peopleSchedule)
        return workspace
    }

    private func capture<V: View>(
        _ view: V,
        size: CGSize,
        name: String,
        appearance: NSAppearance.Name,
        output: String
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
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try png.write(to: directory.appendingPathComponent("\(name).png"))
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
#endif
