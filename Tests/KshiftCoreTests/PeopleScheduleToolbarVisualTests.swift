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
final class PeopleScheduleToolbarVisualTests: XCTestCase {
    private let fixtureDate = "2026-11-13"

    func testPeopleScheduleTopAreaRendersAcrossWidthsAndAppearances() async throws {
        guard ProcessInfo.processInfo.environment["KSHIFT_SCHEDULE_TOOLBAR_VISUAL_DIR"] != nil else {
            throw XCTSkip("Set KSHIFT_SCHEDULE_TOOLBAR_VISUAL_DIR for People Schedule toolbar visual evidence.")
        }
        let workspace = try await makeWorkspace()

        let regular = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_142, height: 800),
            name: "schedule-toolbar-1142-light",
            appearance: .aqua
        )
        let compact = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.light),
            size: CGSize(width: 940, height: 760),
            name: "schedule-toolbar-940-light",
            appearance: .aqua
        )
        let narrow = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.light),
            size: CGSize(width: 820, height: 760),
            name: "schedule-toolbar-820-narrow",
            appearance: .aqua
        )
        let dark = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.dark),
            size: CGSize(width: 1_142, height: 800),
            name: "schedule-toolbar-1142-dark",
            appearance: .darkAqua
        )
        let accessibility = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_142, height: 800),
            name: "schedule-toolbar-1142-accessibility3",
            appearance: .aqua
        )

        XCTAssertGreaterThan(regular.count, 20_000)
        XCTAssertGreaterThan(compact.count, 20_000)
        XCTAssertGreaterThan(narrow.count, 20_000)
        XCTAssertGreaterThan(dark.count, 20_000)
        XCTAssertGreaterThan(accessibility.count, 20_000)
        XCTAssertNotEqual(regular, compact)
        XCTAssertNotEqual(compact, narrow)
        XCTAssertNotEqual(regular, dark)
    }

    private func makeWorkspace() async throws -> WorkspaceModel {
        let suiteName = "PeopleScheduleToolbarVisualTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        let client = Fixture.client()
        let platform = KshiftNoopPlatformCapabilities(platform: .macOS)
        let dateString = fixtureDate
        let plannerStore = PlannerViewPreferencesStore(defaults: defaults)
        let workspace = WorkspaceModel(
            client: client,
            platform: platform,
            tabModelFactory: { _ in
                AppModel(
                    client: client,
                    platform: platform,
                    now: {
                        KshiftDate.date(
                            from: dateString,
                            calendar: Calendar(identifier: .gregorian)
                        ) ?? Date(timeIntervalSince1970: 1_794_528_000)
                    },
                    scheduleFirstWeekday: 2,
                    initialViewMode: .peopleSchedule,
                    preferencesStore: plannerStore
                )
            },
            preferencesStore: WorkspacePreferencesStore(defaults: defaults),
            workListPreferencesStore: WorkListPreferencesStore(defaults: defaults)
        )
        await workspace.bootstrap()
        let model = try XCTUnwrap(workspace.activeModel)
        model.viewMode = .peopleSchedule
        model.schedulePresentation = .matrix
        model.setSchedulePeriod(.month)
        model.scheduleDensity = .compact
        let projectCalendar = model.projectCalendar
        if let date = KshiftDate.date(from: fixtureDate, calendar: projectCalendar) {
            model.selectDate(date)
        }
        return workspace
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
        if let output = ProcessInfo.processInfo.environment["KSHIFT_SCHEDULE_TOOLBAR_VISUAL_DIR"] {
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
#endif
