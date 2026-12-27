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
        model.setSchedulePresentation(.matrix)
        model.searchText = "Ship brief"
        let matrixShort = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_210, height: 613),
            name: "schedule-matrix-short-list-1210x613-light",
            appearance: .aqua,
            output: output
        )
        let matrixDark = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.dark),
            size: CGSize(width: 1_210, height: 613),
            name: "schedule-matrix-short-list-1210x613-dark",
            appearance: .darkAqua,
            output: output
        )
        let matrixAccessibility = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_210, height: 613),
            name: "schedule-matrix-short-list-1210x613-accessibility3",
            appearance: .aqua,
            output: output
        )
        XCTAssertGreaterThan(matrixShort.count, 20_000)
        XCTAssertGreaterThan(matrixDark.count, 20_000)
        XCTAssertGreaterThan(matrixAccessibility.count, 20_000)
        let matrixFirstDarkRow = try XCTUnwrap(
            firstDarkLogicalRow(
                in: matrixShort,
                size: CGSize(width: 1_210, height: 613),
                searchLogicalY: 104...300,
                logicalX: 420...1_180
            )
        )
        XCTAssertLessThanOrEqual(
            matrixFirstDarkRow,
            140,
            "The matrix header must anchor immediately below the schedule toolbar"
        )
        model.searchText = ""
        model.setSchedulePresentation(.timeline)

        var draft = try XCTUnwrap(model.tasks.first.map { model.editDraft(for: $0) })
        draft.tags = ["launch", "review"]
        var allDayDraft = draft
        allDayDraft.timeBlock = nil
        var timedDraft = draft
        timedDraft.timeBlock = TaskTimeBlock(startMinute: 540, durationMinutes: 90)
        timedDraft.reminderMinutesBefore = 45
        timedDraft.repeatRule = .every(interval: 2, unit: .week)
        timedDraft.travelMinutesBefore = 45
        var manyTagsDraft = draft
        manyTagsDraft.tags = ["launch", "review", "design", "ship", "blocked"]
        var overflowTagsDraft = draft
        overflowTagsDraft.tags = [
            "launch", "review", "design", "ship", "blocked",
            "mobile", "desktop", "accessibility", "release", "documentation",
        ]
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
        let editorCompactManyTagsLight = try await capture(
            TaskEditorView(model: model, initialDraft: manyTagsDraft, presentation: .popover, layoutMode: .compact)
                .preferredColorScheme(.light),
            size: CGSize(width: 420, height: 680),
            name: "editor-compact-many-tags-420x680-light",
            appearance: .aqua,
            output: output
        )
        let editorCompactOverflowTagsLight = try await capture(
            TaskEditorView(model: model, initialDraft: overflowTagsDraft, presentation: .popover, layoutMode: .compact)
                .preferredColorScheme(.light),
            size: CGSize(width: 420, height: 680),
            name: "editor-compact-overflow-tags-420x680-light",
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
            editorCompactLight, editorCompactManyTagsLight, editorCompactOverflowTagsLight,
            editorCompactDark,
            editorCompactTimedLight, editorCompactAccessibility,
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
        let onboardingStore = WorkspaceOnboardingStore(defaults: defaults)
        onboardingStore.markCompleted(actorID: client.actorID)
        let guideStore = WorkspaceGuideStore(defaults: defaults)
        guideStore.suppress(actorID: client.actorID)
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
            onboardingStore: onboardingStore,
            guideStore: guideStore,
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

    private func firstDarkLogicalRow(
        in png: Data,
        size: CGSize,
        searchLogicalY: ClosedRange<Int>,
        logicalX: ClosedRange<Int>
    ) throws -> Int? {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: png))
        let scaleX = CGFloat(bitmap.pixelsWide) / size.width
        let scaleY = CGFloat(bitmap.pixelsHigh) / size.height
        let xStart = Int(CGFloat(logicalX.lowerBound) * scaleX)
        let xEnd = Int(CGFloat(logicalX.upperBound) * scaleX)
        for logicalY in searchLogicalY {
            let y = Int(CGFloat(logicalY) * scaleY)
            var darkPixels = 0
            for x in stride(from: xStart, through: xEnd, by: 2) {
                guard let color = bitmap.colorAt(x: x, y: y)?
                    .usingColorSpace(.deviceRGB) else { continue }
                let red: CGFloat = color.redComponent
                let green: CGFloat = color.greenComponent
                let blue: CGFloat = color.blueComponent
                let luminance: CGFloat = red * 0.2126 + green * 0.7152 + blue * 0.0722
                if luminance < 0.55 { darkPixels += 1 }
            }
            if darkPixels >= 8 { return logicalY }
        }
        return nil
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
