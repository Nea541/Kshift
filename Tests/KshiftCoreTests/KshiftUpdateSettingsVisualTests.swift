#if os(macOS)
import AppKit
import Foundation
import KshiftPresentation
import SwiftUI
import XCTest
@testable import KshiftCore
@testable import KshiftUI

private final class KshiftSettingsVisualWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class KshiftUpdateSettingsVisualTests: XCTestCase {
    func testSettingsRendersNativeStructureAndUpdateStates() async throws {
        guard let output = ProcessInfo.processInfo.environment["KSHIFT_UPDATE_SETTINGS_VISUAL_DIR"] else {
            throw XCTSkip("Set KSHIFT_UPDATE_SETTINGS_VISUAL_DIR for settings visual evidence.")
        }

        let macOSSize = CGSize(width: 920, height: 700)
        let iOSSize = CGSize(width: 390, height: 700)

        let idle = makeController()
        for (name, colorScheme, appearance) in [
            ("settings-macos-schedule-light", ColorScheme.light, NSAppearance.Name.aqua),
            ("settings-macos-schedule-dark", ColorScheme.dark, NSAppearance.Name.darkAqua),
        ] {
            let model = await makeModel(controller: idle)
            _ = try await capture(
                KshiftAppSettingsView(model: model, initialCategory: .schedule)
                    .preferredColorScheme(colorScheme),
                size: macOSSize,
                name: name,
                appearance: appearance,
                output: output
            )
        }

        let accessibilityModel = await makeModel(controller: idle)
        _ = try await capture(
            KshiftAppSettingsView(model: accessibilityModel, initialCategory: .schedule)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: macOSSize,
            name: "settings-macos-schedule-accessibility3",
            appearance: .aqua,
            output: output
        )

        for (name, colorScheme, appearance) in [
            ("settings-macos-update-idle-light", ColorScheme.light, NSAppearance.Name.aqua),
            ("settings-macos-update-idle-dark", ColorScheme.dark, NSAppearance.Name.darkAqua),
        ] {
            let model = await makeModel(controller: idle)
            _ = try await capture(
                KshiftAppSettingsView(model: model, initialCategory: .updates)
                    .preferredColorScheme(colorScheme),
                size: macOSSize,
                name: name,
                appearance: appearance,
                output: output
            )
        }

        let accessibilityUpdateModel = await makeModel(controller: idle)
        _ = try await capture(
            KshiftAppSettingsView(model: accessibilityUpdateModel, initialCategory: .updates)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: macOSSize,
            name: "settings-macos-update-idle-accessibility3",
            appearance: .aqua,
            output: output
        )

        let available = makeController()
        await available.checkForUpdates()
        let availableModel = await makeModel(controller: available)
        _ = try await capture(
            KshiftAppSettingsView(model: availableModel, initialCategory: .updates)
                .preferredColorScheme(.light),
            size: macOSSize,
            name: "settings-macos-update-available-light",
            appearance: .aqua,
            output: output
        )
        guard case .available = available.state else {
            return XCTFail("Expected available update state, got \(available.state)")
        }

        let downloading = makeController(delayAsset: true)
        await downloading.checkForUpdates()
        let downloadTask = Task { await downloading.prepareDownload() }
        try await Task.sleep(for: .milliseconds(120))
        let downloadingModel = await makeModel(controller: downloading)
        _ = try await capture(
            KshiftAppSettingsView(model: downloadingModel, initialCategory: .updates)
                .preferredColorScheme(.light),
            size: macOSSize,
            name: "settings-macos-update-downloading-light",
            appearance: .aqua,
            output: output
        )
        guard case .downloading = downloading.state else {
            downloadTask.cancel()
            return XCTFail("Expected downloading update state, got \(downloading.state)")
        }
        downloadTask.cancel()
        _ = await downloadTask.value

        let ready = makeController()
        await ready.checkForUpdates()
        await ready.prepareDownload()
        let readyModel = await makeModel(controller: ready)
        let readyImage = try await capture(
            KshiftAppSettingsView(model: readyModel, initialCategory: .updates)
                .preferredColorScheme(.light),
            size: macOSSize,
            name: "settings-macos-update-ready-light",
            appearance: .aqua,
            output: output
        )
        XCTAssertEqual(ready.state.candidate?.version.description, "1.1.0")
        XCTAssertGreaterThan(readyImage.count, 20_000)

        for (name, colorScheme, appearance) in [
            ("settings-macos-update-scheduled-light", ColorScheme.light, NSAppearance.Name.aqua),
            ("settings-macos-update-scheduled-dark", ColorScheme.dark, NSAppearance.Name.darkAqua),
        ] {
            let scheduled = makeController(automatic: true, prepareResult: .scheduled)
            await scheduled.checkForUpdates()
            let scheduledModel = await makeModel(controller: scheduled)
            _ = try await capture(
                KshiftAppSettingsView(model: scheduledModel, initialCategory: .updates)
                    .preferredColorScheme(colorScheme),
                size: macOSSize,
                name: name,
                appearance: appearance,
                output: output
            )
            XCTAssertTrue(scheduled.automaticInstallScheduled)
        }

        let scheduledAccessibility = makeController(automatic: true, prepareResult: .scheduled)
        await scheduledAccessibility.checkForUpdates()
        let scheduledAccessibilityModel = await makeModel(controller: scheduledAccessibility)
        _ = try await capture(
            KshiftAppSettingsView(model: scheduledAccessibilityModel, initialCategory: .updates)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: macOSSize,
            name: "settings-macos-update-scheduled-accessibility3",
            appearance: .aqua,
            output: output
        )

        let unavailable = makeController(
            automatic: true,
            prepareResult: .unsupported("当前构建位于只读位置，无法在退出时自动替换；请手动打开安装程序或发布页。")
        )
        await unavailable.checkForUpdates()
        let unavailableModel = await makeModel(controller: unavailable)
        _ = try await capture(
            KshiftAppSettingsView(model: unavailableModel, initialCategory: .updates)
                .preferredColorScheme(.light),
            size: macOSSize,
            name: "settings-macos-update-unavailable-light",
            appearance: .aqua,
            output: output
        )
        XCTAssertNotNil(unavailable.automaticInstallUnavailableReason)

        let failed = makeController(assetData: Data("corrupt".utf8))
        await failed.checkForUpdates()
        await failed.prepareDownload()
        let failedModel = await makeModel(controller: failed)
        _ = try await capture(
            KshiftAppSettingsView(model: failedModel, initialCategory: .updates)
                .preferredColorScheme(.light),
            size: macOSSize,
            name: "settings-macos-update-failed-light",
            appearance: .aqua,
            output: output
        )
        guard case .failed = failed.state else {
            return XCTFail("Expected failed update state, got \(failed.state)")
        }

        for (category, name) in [
            (KshiftSettingsCategory.accessibility, "settings-macos-accessibility-light"),
            (KshiftSettingsCategory.about, "settings-macos-about-light"),
        ] {
            let model = await makeModel(controller: idle)
            _ = try await capture(
                KshiftAppSettingsView(model: model, initialCategory: category)
                    .preferredColorScheme(.light),
                size: macOSSize,
                name: name,
                appearance: .aqua,
                output: output
            )
        }

        let iOSController = makeController(platform: .iOS)
        let iOSRootModel = await makeModel(controller: iOSController, platform: .iOS)
        _ = try await capture(
            KshiftAppSettingsView(model: iOSRootModel)
                .preferredColorScheme(.light),
            size: iOSSize,
            name: "settings-compact-categories-light",
            appearance: .aqua,
            output: output
        )

        let iOSScheduleModel = await makeModel(controller: iOSController, platform: .iOS)
        _ = try await capture(
            KshiftAppSettingsView(model: iOSScheduleModel, initialCategory: .schedule)
                .preferredColorScheme(.light),
            size: iOSSize,
            name: "settings-compact-schedule-light",
            appearance: .aqua,
            output: output
        )

        let iOSUpdateModel = await makeModel(controller: iOSController, platform: .iOS)
        _ = try await capture(
            KshiftAppSettingsView(model: iOSUpdateModel, initialCategory: .updates)
                .preferredColorScheme(.light),
            size: iOSSize,
            name: "settings-compact-update-light",
            appearance: .aqua,
            output: output
        )

        for (name, colorScheme, appearance) in [
            ("settings-macos-more-light", ColorScheme.light, NSAppearance.Name.aqua),
            ("settings-macos-more-dark", ColorScheme.dark, NSAppearance.Name.darkAqua),
            ("settings-macos-appearance-light", ColorScheme.light, NSAppearance.Name.aqua),
            ("settings-macos-appearance-dark", ColorScheme.dark, NSAppearance.Name.darkAqua),
        ] {
            let model = await makeModel(controller: idle)
            let category: KshiftSettingsCategory = name.contains("appearance") ? .appearance : .more
            _ = try await capture(
                KshiftAppSettingsView(model: model, initialCategory: category)
                    .preferredColorScheme(colorScheme),
                size: macOSSize,
                name: name,
                appearance: appearance,
                output: output
            )
        }

        let appearanceAccessibilityModel = await makeModel(controller: idle)
        _ = try await capture(
            KshiftAppSettingsView(model: appearanceAccessibilityModel, initialCategory: .appearance)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: macOSSize,
            name: "settings-macos-appearance-accessibility3",
            appearance: .aqua,
            output: output
        )

        let iOSMoreModel = await makeModel(controller: iOSController, platform: .iOS)
        _ = try await capture(
            KshiftAppSettingsView(model: iOSMoreModel)
                .preferredColorScheme(.light),
            size: iOSSize,
            name: "settings-compact-more-light",
            appearance: .aqua,
            output: output
        )

        let iOSAppearanceModel = await makeModel(controller: iOSController, platform: .iOS)
        _ = try await capture(
            KshiftAppSettingsView(model: iOSAppearanceModel, initialCategory: .appearance)
                .preferredColorScheme(.light),
            size: iOSSize,
            name: "settings-compact-appearance-light",
            appearance: .aqua,
            output: output
        )

        let iOSAvailableController = makeController(platform: .iOS)
        await iOSAvailableController.checkForUpdates()
        let iOSAvailableModel = await makeModel(controller: iOSAvailableController, platform: .iOS)
        _ = try await capture(
            KshiftAppSettingsView(model: iOSAvailableModel, initialCategory: .updates)
                .preferredColorScheme(.light),
            size: iOSSize,
            name: "settings-compact-update-available-light",
            appearance: .aqua,
            output: output
        )
    }

    private func makeController(
        assetData: Data? = nil,
        delayAsset: Bool = false,
        platform: KshiftPlatform = .macOS,
        automatic: Bool = false,
        prepareResult: KshiftUpdateInstallationResult = .scheduled
    ) -> KshiftUpdateController {
        let payload = Data("update-payload".utf8)
        let servedPayload = assetData ?? payload
        let updatePlatform: KshiftUpdatePlatform = platform == .macOS ? .macOS : .iOS
        let manifest = try! UpdateFixture.manifestData(
            version: "1.1.0",
            platform: updatePlatform,
            assetData: payload
        )
        let fetch: KshiftUpdateService.Fetch = { url in
            if url.lastPathComponent == "release-manifest.json" {
                return (manifest, 200)
            }
            if delayAsset {
                try? await Task.sleep(for: .seconds(10))
            }
            return (servedPayload, 200)
        }
        let delayedDownload: KshiftUpdateService.Download = { _, progress in
            progress(KshiftUpdateDownloadProgress(
                receivedBytes: Int64(payload.count / 2),
                totalBytes: Int64(payload.count)
            ))
            try? await Task.sleep(for: .seconds(10))
            progress(KshiftUpdateDownloadProgress(
                receivedBytes: Int64(payload.count),
                totalBytes: Int64(payload.count)
            ))
            return (servedPayload, 200)
        }
        let download: KshiftUpdateService.Download? = delayAsset ? delayedDownload : nil
        let service = KshiftUpdateService(
            configuration: KshiftUpdateConfiguration(
                manifestURL: URL(string: "https://example.test/release-manifest.json")!,
                releaseBaseURL: URL(string: "https://example.test/releases")!,
                platform: updatePlatform,
                architecture: "arm64",
                operatingSystemVersion: try! KshiftVersion("26.0"),
                installed: KshiftInstalledAppInfo(version: try! KshiftVersion("1.0.0"), build: "100")
            ),
            fetch: fetch,
            download: download
        )
        let suite = "KshiftUpdateSettingsVisualTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let capabilities = VisualUpdatePlatform(
            platform: platform,
            fetchReleaseResource: fetch,
            prepareResult: prepareResult
        )
        let controller = KshiftUpdateController(
            service: service,
            platform: capabilities,
            preferences: KshiftUpdatePreferences(defaults: defaults),
            store: isolatedStore(),
            allowsAutomaticChecks: automatic
        )
        if !automatic {
            controller.automaticallyChecksForUpdates = false
        }
        return controller
    }

    private func isolatedStore() -> KshiftUpdateStore {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("KshiftUpdateSettingsVisualTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return KshiftUpdateStore(root: root)
    }

    private func makeModel(
        controller: KshiftUpdateController,
        platform: KshiftPlatform = .macOS
    ) async -> AppModel {
        let client = Fixture.client()
        let capabilities = KshiftNoopPlatformCapabilities(platform: platform)
        let model = AppModel(
            client: client,
            platform: capabilities,
            updateController: controller
        )
        await model.bootstrap()
        return model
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
        let window = KshiftSettingsVisualWindow(
            contentRect: NSRect(origin: CGPoint(x: 40, y: 40), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        window.setContentSize(size)
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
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

@MainActor
private final class VisualUpdatePlatform: KshiftPlatformCapabilities {
    let platform: KshiftPlatform
    let fetchReleaseResource: KshiftUpdateService.Fetch
    let prepareResult: KshiftUpdateInstallationResult

    init(
        platform: KshiftPlatform,
        fetchReleaseResource: @escaping KshiftUpdateService.Fetch,
        prepareResult: KshiftUpdateInstallationResult
    ) {
        self.platform = platform
        self.fetchReleaseResource = fetchReleaseResource
        self.prepareResult = prepareResult
    }

    func openExternalURL(_ url: URL) async -> Bool {
        _ = url
        return true
    }

    func perform(_ feedback: KshiftPlatformFeedback) {
        _ = feedback
    }

    func prepareAutomaticInstall(
        _ candidate: KshiftUpdateCandidate,
        data: Data
    ) async -> KshiftUpdateInstallationResult {
        _ = candidate
        _ = data
        return prepareResult
    }

    func installUpdate(
        _ candidate: KshiftUpdateCandidate,
        data: Data
    ) async -> KshiftUpdateInstallationResult {
        _ = candidate
        _ = data
        return .installed
    }
}
#endif
