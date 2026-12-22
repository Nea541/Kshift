#if os(macOS)
import AppKit
import Foundation
import KshiftPresentation
import SwiftUI
import XCTest
@testable import KshiftCore
@testable import KshiftUI

@MainActor
final class KshiftUpdateSettingsVisualTests: XCTestCase {
    func testSettingsUpdateSectionRendersNativeStates() async throws {
        guard let output = ProcessInfo.processInfo.environment["KSHIFT_UPDATE_SETTINGS_VISUAL_DIR"] else {
            throw XCTSkip("Set KSHIFT_UPDATE_SETTINGS_VISUAL_DIR for update settings visual evidence.")
        }

        let idle = makeController()
        _ = try await capture(
            KshiftAppSettingsView(model: makeModel(controller: idle)).preferredColorScheme(.light),
            size: CGSize(width: 560, height: 680),
            name: "settings-update-idle-light",
            appearance: .aqua,
            output: output
        )
        _ = try await capture(
            KshiftAppSettingsView(model: makeModel(controller: idle)).preferredColorScheme(.dark),
            size: CGSize(width: 560, height: 680),
            name: "settings-update-idle-dark",
            appearance: .darkAqua,
            output: output
        )
        _ = try await capture(
            KshiftAppSettingsView(model: makeModel(controller: idle))
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: CGSize(width: 560, height: 680),
            name: "settings-update-idle-accessibility3",
            appearance: .aqua,
            output: output
        )

        let available = makeController()
        await available.checkForUpdates()
        _ = try await capture(
            KshiftAppSettingsView(model: makeModel(controller: available)).preferredColorScheme(.light),
            size: CGSize(width: 560, height: 680),
            name: "settings-update-available-light",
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
        _ = try await capture(
            KshiftAppSettingsView(model: makeModel(controller: downloading)).preferredColorScheme(.light),
            size: CGSize(width: 560, height: 680),
            name: "settings-update-downloading-light",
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
        let readyImage = try await capture(
            KshiftAppSettingsView(model: makeModel(controller: ready)).preferredColorScheme(.light),
            size: CGSize(width: 560, height: 680),
            name: "settings-update-ready-light",
            appearance: .aqua,
            output: output
        )
        XCTAssertEqual(ready.state.candidate?.version.description, "1.1.0")
        XCTAssertGreaterThan(readyImage.count, 20_000)

        let failed = makeController(assetData: Data("corrupt".utf8))
        await failed.checkForUpdates()
        await failed.prepareDownload()
        _ = try await capture(
            KshiftAppSettingsView(model: makeModel(controller: failed)).preferredColorScheme(.light),
            size: CGSize(width: 560, height: 680),
            name: "settings-update-failed-light",
            appearance: .aqua,
            output: output
        )
        guard case .failed = failed.state else {
            return XCTFail("Expected failed update state, got \(failed.state)")
        }
    }

    private func makeController(assetData: Data? = nil, delayAsset: Bool = false) -> KshiftUpdateController {
        let payload = Data("update-payload".utf8)
        let servedPayload = assetData ?? payload
        let manifest = try! UpdateFixture.manifestData(
            version: "1.1.0",
            platform: .macOS,
            assetData: payload
        )
        let service = KshiftUpdateService(
            configuration: KshiftUpdateConfiguration(
                manifestURL: URL(string: "https://example.test/release-manifest.json")!,
                releaseBaseURL: URL(string: "https://example.test/releases")!,
                platform: .macOS,
                architecture: "arm64",
                operatingSystemVersion: try! KshiftVersion("26.0"),
                installed: KshiftInstalledAppInfo(version: try! KshiftVersion("1.0.0"), build: "100")
            ),
            fetch: { url in
                if url.lastPathComponent == "release-manifest.json" {
                    return (manifest, 200)
                }
                if delayAsset {
                    try? await Task.sleep(for: .seconds(10))
                }
                return (servedPayload, 200)
            }
        )
        let suite = "KshiftUpdateSettingsVisualTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let controller = KshiftUpdateController(
            service: service,
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            preferences: KshiftUpdatePreferences(defaults: defaults),
            allowsAutomaticChecks: false
        )
        controller.automaticallyChecksForUpdates = false
        return controller
    }

    private func makeModel(controller: KshiftUpdateController) -> AppModel {
        let client = Fixture.client()
        let platform = KshiftNoopPlatformCapabilities(platform: .macOS)
        return AppModel(client: client, platform: platform, updateController: controller)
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
