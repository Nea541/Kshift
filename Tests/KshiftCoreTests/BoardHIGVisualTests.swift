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
final class BoardHIGVisualTests: XCTestCase {
    private let fixtureDate = "2026-11-13"

    func testBoardCardsAndDarkChromeRenderAcrossWidths() async throws {
        guard ProcessInfo.processInfo.environment["KSHIFT_BOARD_HIG_VISUAL_DIR"] != nil else {
            throw XCTSkip("Set KSHIFT_BOARD_HIG_VISUAL_DIR for Board HIG visual evidence.")
        }
        let workspace = try await makeWorkspace()

        let regular = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_142, height: 845),
            name: "board-1142-light",
            appearance: .aqua
        )
        let compact = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.light),
            size: CGSize(width: 940, height: 760),
            name: "board-940-light",
            appearance: .aqua
        )
        let wide = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_440, height: 900),
            name: "board-1440-light",
            appearance: .aqua
        )
        let dark = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.dark),
            size: CGSize(width: 1_142, height: 845),
            name: "board-1142-dark",
            appearance: .darkAqua
        )
        let accessibility = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_142, height: 845),
            name: "board-1142-accessibility3",
            appearance: .aqua
        )

        XCTAssertGreaterThan(regular.count, 20_000)
        XCTAssertGreaterThan(compact.count, 20_000)
        XCTAssertGreaterThan(wide.count, 20_000)
        XCTAssertGreaterThan(dark.count, 20_000)
        XCTAssertGreaterThan(accessibility.count, 20_000)
        XCTAssertNotEqual(regular, compact)
        XCTAssertNotEqual(regular, wide)
        XCTAssertNotEqual(regular, dark)
    }

    private func makeWorkspace() async throws -> WorkspaceModel {
        let suiteName = "BoardHIGVisualTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        let client = Fixture.client()
        let platform = KshiftNoopPlatformCapabilities(platform: .macOS)
        let dateString = fixtureDate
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
                    now: {
                        KshiftDate.date(
                            from: dateString,
                            calendar: Calendar(identifier: .gregorian)
                        ) ?? Date(timeIntervalSince1970: 1_794_528_000)
                    },
                    scheduleFirstWeekday: 2,
                    initialViewMode: .board,
                    preferencesStore: plannerStore
                )
            },
            preferencesStore: WorkspacePreferencesStore(defaults: defaults),
            onboardingStore: onboardingStore,
            guideStore: guideStore,
            workListPreferencesStore: WorkListPreferencesStore(defaults: defaults)
        )
        await workspace.bootstrap()
        let model = try XCTUnwrap(workspace.activeModel)
        model.viewMode = .board
        if let date = KshiftDate.date(from: fixtureDate, calendar: model.projectCalendar) {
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
        if let output = ProcessInfo.processInfo.environment["KSHIFT_BOARD_HIG_VISUAL_DIR"] {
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
