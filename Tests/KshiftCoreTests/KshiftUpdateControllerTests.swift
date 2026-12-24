import CryptoKit
import Foundation
import XCTest
@testable import KshiftPresentation
@testable import KshiftUI

@MainActor
final class KshiftUpdateControllerTests: XCTestCase {
    func testAutomaticCheckIsDueAtLaunchAndThrottledForInterval() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let manifest = try UpdateFixture.manifestData(version: "1.0.0", platform: .macOS)
        let recorder = UpdateFetchRecorder(manifest: manifest, asset: Data("same".utf8))
        let platform = FakeUpdatePlatform(platform: .macOS) { url in
            await recorder.fetch(url)
        }
        let suiteName = "KshiftUpdateControllerTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let controller = KshiftUpdateController(
            service: service(platform: .macOS, fetch: platform.fetchReleaseResource),
            platform: platform,
            preferences: KshiftUpdatePreferences(defaults: defaults),
            allowsAutomaticChecks: true,
            checkInterval: 3_000,
            now: { now }
        )

        await controller.checkIfDue()
        let initialRequestCount = await recorder.requestCount
        XCTAssertEqual(initialRequestCount, 1)
        guard case .noUpdate = controller.state else {
            return XCTFail("Expected noUpdate, got \(controller.state)")
        }

        await controller.checkIfDue()
        let throttledRequestCount = await recorder.requestCount
        XCTAssertEqual(throttledRequestCount, 1, "A second check inside the interval must not hit the network")

        let later = KshiftUpdateController(
            service: service(platform: .macOS, fetch: platform.fetchReleaseResource),
            platform: platform,
            preferences: KshiftUpdatePreferences(defaults: defaults),
            allowsAutomaticChecks: true,
            checkInterval: 3_000,
            now: { now.addingTimeInterval(3_001) }
        )
        await later.checkIfDue()
        let laterRequestCount = await recorder.requestCount
        XCTAssertEqual(laterRequestCount, 2)
    }

    func testAutomaticCheckDownloadsVerifiesAndInstallsReadyUpdate() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let payload = Data("new-version-zip".utf8)
        let manifest = try UpdateFixture.manifestData(version: "1.1.0", platform: .macOS, assetData: payload)
        let recorder = UpdateFetchRecorder(manifest: manifest, asset: payload)
        let platform = FakeUpdatePlatform(platform: .macOS) { url in
            await recorder.fetch(url)
        }
        let preferences = isolatedPreferences()
        let controller = KshiftUpdateController(
            service: service(platform: .macOS, fetch: platform.fetchReleaseResource),
            platform: platform,
            preferences: preferences,
            allowsAutomaticChecks: true,
            now: { now }
        )

        await controller.checkIfDue()
        guard case let .ready(candidate) = controller.state else {
            return XCTFail("Expected a verified ready update, got \(controller.state)")
        }
        XCTAssertEqual(candidate.version.description, "1.1.0")
        let requestCount = await recorder.requestCount
        XCTAssertEqual(requestCount, 2)
        XCTAssertEqual(controller.lastCheckedAt, now)
        XCTAssertEqual(preferences.lastCheckedAt, now)
        XCTAssertEqual(preferences.pendingUpdateVersion, "1.1.0")
        XCTAssertTrue(controller.automaticInstallScheduled)
        XCTAssertEqual(platform.prepareCalls.count, 1)
        XCTAssertTrue(controller.state.hasUpdateNotice)

        await controller.installAvailableUpdate()
        XCTAssertEqual(controller.state, .installed)
        XCTAssertFalse(controller.automaticInstallScheduled)
        XCTAssertNil(preferences.pendingUpdateVersion)
        XCTAssertEqual(platform.installCalls.count, 1)
        XCTAssertEqual(platform.installCalls.first?.1, payload)
    }

    func testManualCheckWithAutomaticDisabledLeavesAvailableUntilDownload() async throws {
        let payload = Data("manual-zip".utf8)
        let manifest = try UpdateFixture.manifestData(version: "1.1.0", platform: .macOS, assetData: payload)
        let recorder = UpdateFetchRecorder(manifest: manifest, asset: payload)
        let platform = FakeUpdatePlatform(platform: .macOS) { url in
            await recorder.fetch(url)
        }
        let controller = KshiftUpdateController(
            service: service(platform: .macOS, fetch: platform.fetchReleaseResource),
            platform: platform,
            preferences: isolatedPreferences(),
            allowsAutomaticChecks: true,
            checkInterval: 3_000
        )
        controller.automaticallyChecksForUpdates = false

        await controller.checkForUpdates()
        guard case .available = controller.state else {
            return XCTFail("Expected available update, got \(controller.state)")
        }
        let manifestRequestCount = await recorder.requestCount
        XCTAssertEqual(manifestRequestCount, 1)

        await controller.prepareDownload()
        guard case .ready = controller.state else {
            return XCTFail("Expected ready update after download, got \(controller.state)")
        }
        let downloadRequestCount = await recorder.requestCount
        XCTAssertEqual(downloadRequestCount, 2)

        await controller.installAvailableUpdate()
        XCTAssertEqual(controller.state, .installed)
        XCTAssertEqual(platform.installCalls.count, 1)
    }

    func testOpenedInstallerResultDoesNotClaimSelfInstallCompleted() async throws {
        let payload = Data("opened-installer".utf8)
        let manifest = try UpdateFixture.manifestData(version: "1.1.0", platform: .macOS, assetData: payload)
        let platform = FakeUpdatePlatform(platform: .macOS) { url in
            if url.lastPathComponent == "release-manifest.json" {
                return (manifest, 200)
            }
            return (payload, 200)
        }
        platform.installResult = .opened
        let controller = KshiftUpdateController(
            service: service(platform: .macOS, fetch: platform.fetchReleaseResource),
            platform: platform,
            preferences: isolatedPreferences(),
            allowsAutomaticChecks: false
        )
        controller.automaticallyChecksForUpdates = false
        await controller.checkForUpdates()
        await controller.prepareDownload()
        await controller.installAvailableUpdate()
        XCTAssertEqual(controller.state, .opened)
    }

    func testManualCheckWithAutomaticUpdatesOnDownloadsRetriesAndSchedulesInstall() async throws {
        let payload = Data("manual-quiet-zip".utf8)
        let manifest = try UpdateFixture.manifestData(version: "1.1.0", platform: .macOS, assetData: payload)
        let recorder = UpdateFetchRecorder(manifest: manifest, asset: payload)
        await recorder.setFailNextAssetDownload(true)
        let platform = FakeUpdatePlatform(platform: .macOS) { url in
            await recorder.fetch(url)
        }
        let preferences = isolatedPreferences()
        let controller = KshiftUpdateController(
            service: service(platform: .macOS, fetch: platform.fetchReleaseResource),
            platform: platform,
            preferences: preferences,
            allowsAutomaticChecks: true,
            automaticDownloadRetryDelays: [0]
        )

        await controller.checkForUpdates()

        guard case .ready = controller.state else {
            return XCTFail("Expected manual check to finish quiet download, got \(controller.state)")
        }
        let requestCount = await recorder.requestCount
        XCTAssertEqual(requestCount, 3)
        XCTAssertTrue(controller.automaticInstallScheduled)
        XCTAssertEqual(platform.prepareCalls.count, 1)
        XCTAssertEqual(preferences.pendingUpdateVersion, "1.1.0")
    }

    func testChecksumFailureIsRetryableAndRetrySucceeds() async throws {
        let payload = Data("verified-zip".utf8)
        let manifest = try UpdateFixture.manifestData(version: "1.1.0", platform: .macOS, assetData: payload)
        let recorder = UpdateFetchRecorder(manifest: manifest, asset: payload)
        await recorder.setFailNextAssetDownload(true)
        let platform = FakeUpdatePlatform(platform: .macOS) { url in
            await recorder.fetch(url)
        }
        let controller = KshiftUpdateController(
            service: service(platform: .macOS, fetch: platform.fetchReleaseResource),
            platform: platform,
            preferences: isolatedPreferences(),
            allowsAutomaticChecks: true,
            automaticDownloadRetryDelays: []
        )

        await controller.checkIfDue()
        guard case .failed = controller.state else {
            return XCTFail("Expected failed checksum check, got \(controller.state)")
        }
        XCTAssertTrue(controller.state.isRetryable)

        await controller.checkForUpdates()
        guard case .ready = controller.state else {
            return XCTFail("Expected retry to prepare the verified update, got \(controller.state)")
        }
        let retryRequestCount = await recorder.requestCount
        XCTAssertEqual(retryRequestCount, 4)
    }

    func testAutomaticDownloadRetriesTransientFailureAndSchedulesQuietInstall() async throws {
        let payload = Data("verified-after-retry".utf8)
        let manifest = try UpdateFixture.manifestData(version: "1.1.0", platform: .macOS, assetData: payload)
        let recorder = UpdateFetchRecorder(manifest: manifest, asset: payload)
        await recorder.setFailNextAssetDownload(true)
        let platform = FakeUpdatePlatform(platform: .macOS) { url in
            await recorder.fetch(url)
        }
        let preferences = isolatedPreferences()
        let controller = KshiftUpdateController(
            service: service(platform: .macOS, fetch: platform.fetchReleaseResource),
            platform: platform,
            preferences: preferences,
            allowsAutomaticChecks: true,
            automaticDownloadRetryDelays: [0]
        )

        await controller.checkIfDue()
        guard case .ready = controller.state else {
            return XCTFail("Expected retry to ready the verified update, got \(controller.state)")
        }
        let requestCount = await recorder.requestCount
        XCTAssertEqual(requestCount, 3)
        XCTAssertTrue(controller.automaticInstallScheduled)
        XCTAssertEqual(preferences.pendingUpdateVersion, "1.1.0")
        XCTAssertEqual(platform.prepareCalls.count, 1)
    }

    func testDisablingAutomaticUpdatesCancelsScheduledQuietInstall() async throws {
        let payload = Data("quiet-zip".utf8)
        let manifest = try UpdateFixture.manifestData(version: "1.1.0", platform: .macOS, assetData: payload)
        let platform = FakeUpdatePlatform(platform: .macOS) { url in
            if url.lastPathComponent == "release-manifest.json" {
                return (manifest, 200)
            }
            return (payload, 200)
        }
        let preferences = isolatedPreferences()
        let controller = KshiftUpdateController(
            service: service(platform: .macOS, fetch: platform.fetchReleaseResource),
            platform: platform,
            preferences: preferences,
            allowsAutomaticChecks: true
        )

        await controller.checkIfDue()
        XCTAssertTrue(controller.automaticInstallScheduled)
        let cancellationsBeforeToggle = platform.cancelCount

        controller.automaticallyChecksForUpdates = false

        XCTAssertFalse(controller.automaticInstallScheduled)
        XCTAssertNil(controller.automaticInstallUnavailableReason)
        XCTAssertNil(preferences.pendingUpdateVersion)
        XCTAssertGreaterThan(platform.cancelCount, cancellationsBeforeToggle)
    }

    func testResetCancelsScheduledQuietInstallAndClearsPendingVersion() async throws {
        let payload = Data("reset-zip".utf8)
        let manifest = try UpdateFixture.manifestData(version: "1.1.0", platform: .macOS, assetData: payload)
        let platform = FakeUpdatePlatform(platform: .macOS) { url in
            if url.lastPathComponent == "release-manifest.json" {
                return (manifest, 200)
            }
            return (payload, 200)
        }
        let preferences = isolatedPreferences()
        let controller = KshiftUpdateController(
            service: service(platform: .macOS, fetch: platform.fetchReleaseResource),
            platform: platform,
            preferences: preferences,
            allowsAutomaticChecks: true
        )

        await controller.checkIfDue()
        XCTAssertTrue(controller.automaticInstallScheduled)
        let cancellationsBeforeReset = platform.cancelCount

        controller.reset()

        XCTAssertEqual(controller.state, .idle)
        XCTAssertFalse(controller.automaticInstallScheduled)
        XCTAssertNil(preferences.pendingUpdateVersion)
        XCTAssertGreaterThan(platform.cancelCount, cancellationsBeforeReset)
    }

    func testPendingVersionForcesRestartCheckButReadyUpdateDoesNotRecheck() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let payload = Data("restart-zip".utf8)
        let manifest = try UpdateFixture.manifestData(version: "1.1.0", platform: .macOS, assetData: payload)
        let recorder = UpdateFetchRecorder(manifest: manifest, asset: payload)
        let platform = FakeUpdatePlatform(platform: .macOS) { url in
            await recorder.fetch(url)
        }
        let preferences = isolatedPreferences()
        preferences.lastCheckedAt = now
        preferences.pendingUpdateVersion = "1.1.0"
        let controller = KshiftUpdateController(
            service: service(platform: .macOS, fetch: platform.fetchReleaseResource),
            platform: platform,
            preferences: preferences,
            allowsAutomaticChecks: true,
            checkInterval: 3_000,
            now: { now }
        )

        await controller.checkIfDue()
        guard case .ready = controller.state else {
            return XCTFail("Expected pending update to be re-verified after restart, got \(controller.state)")
        }
        let recoveredRequestCount = await recorder.requestCount
        XCTAssertEqual(recoveredRequestCount, 2)
        XCTAssertTrue(controller.automaticInstallScheduled)

        await controller.checkIfDue()
        let throttledRequestCount = await recorder.requestCount
        XCTAssertEqual(throttledRequestCount, 2, "A verified ready update must not recheck on every foreground")
    }

    func testUnsupportedQuietInstallKeepsReadyUpdateAndExplainsFallback() async throws {
        let payload = Data("unsupported-zip".utf8)
        let manifest = try UpdateFixture.manifestData(version: "1.1.0", platform: .macOS, assetData: payload)
        let platform = FakeUpdatePlatform(platform: .macOS) { url in
            if url.lastPathComponent == "release-manifest.json" {
                return (manifest, 200)
            }
            return (payload, 200)
        }
        platform.prepareResult = .unsupported("当前构建位于只读位置，请手动更新。")
        let preferences = isolatedPreferences()
        let controller = KshiftUpdateController(
            service: service(platform: .macOS, fetch: platform.fetchReleaseResource),
            platform: platform,
            preferences: preferences,
            allowsAutomaticChecks: true
        )

        await controller.checkIfDue()

        guard case .ready = controller.state else {
            return XCTFail("Expected verified ready update, got \(controller.state)")
        }
        XCTAssertFalse(controller.automaticInstallScheduled)
        XCTAssertEqual(controller.automaticInstallUnavailableReason, "当前构建位于只读位置，请手动更新。")
        XCTAssertNil(preferences.pendingUpdateVersion)
    }

    func testDisablingAutomaticChecksStopsDueChecks() async throws {
        let manifest = try UpdateFixture.manifestData(version: "1.0.0", platform: .macOS)
        let recorder = UpdateFetchRecorder(manifest: manifest, asset: Data("same".utf8))
        let platform = FakeUpdatePlatform(platform: .macOS) { url in
            await recorder.fetch(url)
        }
        let preferences = isolatedPreferences()
        let controller = KshiftUpdateController(
            service: service(platform: .macOS, fetch: platform.fetchReleaseResource),
            platform: platform,
            preferences: preferences,
            allowsAutomaticChecks: true
        )

        controller.automaticallyChecksForUpdates = false
        await controller.checkIfDue()
        let disabledRequestCount = await recorder.requestCount
        XCTAssertEqual(disabledRequestCount, 0)
        XCTAssertFalse(preferences.automaticallyChecksForUpdates)
    }

    func testEnablingAutomaticUpdatesChecksImmediatelyDespiteThrottle() async throws {
        let manifest = try UpdateFixture.manifestData(version: "1.0.0", platform: .macOS)
        let recorder = UpdateFetchRecorder(manifest: manifest, asset: Data("same".utf8))
        let platform = FakeUpdatePlatform(platform: .macOS) { url in
            await recorder.fetch(url)
        }
        let controller = KshiftUpdateController(
            service: service(platform: .macOS, fetch: platform.fetchReleaseResource),
            platform: platform,
            preferences: isolatedPreferences(),
            allowsAutomaticChecks: true,
            checkInterval: 3_000
        )
        await controller.checkForUpdates()
        let initialRequestCount = await recorder.requestCount
        XCTAssertEqual(initialRequestCount, 1)

        controller.automaticallyChecksForUpdates = false
        controller.automaticallyChecksForUpdates = true
        defer { controller.automaticallyChecksForUpdates = false }

        for _ in 0..<100 {
            let count = await recorder.requestCount
            if count >= 2 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let requestCount = await recorder.requestCount
        XCTAssertEqual(requestCount, 2, "Turning automatic updates on must check immediately")
    }

    func testPreferencesPersistAutoCheckAndLastCheckedTime() {
        let suiteName = "KshiftUpdateControllerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = KshiftUpdatePreferences(defaults: defaults)
        let checkedAt = Date(timeIntervalSince1970: 1_800_000_000)
        preferences.automaticallyChecksForUpdates = false
        preferences.lastCheckedAt = checkedAt
        preferences.pendingUpdateVersion = "1.1.0"

        let reloaded = KshiftUpdatePreferences(defaults: defaults)
        XCTAssertFalse(reloaded.automaticallyChecksForUpdates)
        XCTAssertEqual(reloaded.lastCheckedAt, checkedAt)
        XCTAssertEqual(reloaded.pendingUpdateVersion, "1.1.0")
    }

    func testIOSInstallHandsOffWithoutDownloadingApplicationBinary() async throws {
        let manifest = try UpdateFixture.manifestData(
            version: "1.1.0",
            platform: .iOS,
            assetName: "Kshift.ipa",
            signingStatus: "testflight",
            manifestSigningStatus: "testflight"
        )
        let recorder = UpdateFetchRecorder(manifest: manifest, asset: Data("ios-binary".utf8))
        let platform = FakeUpdatePlatform(platform: .iOS) { url in
            await recorder.fetch(url)
        }
        platform.installResult = .opened
        let controller = KshiftUpdateController(
            service: service(platform: .iOS, fetch: platform.fetchReleaseResource),
            platform: platform,
            preferences: isolatedPreferences(),
            allowsAutomaticChecks: false
        )

        await controller.checkForUpdates()
        guard case .available = controller.state else {
            return XCTFail("Expected available iOS update, got \(controller.state)")
        }
        await controller.installAvailableUpdate()
        XCTAssertEqual(controller.state, .opened)
        let iosRequestCount = await recorder.requestCount
        XCTAssertEqual(iosRequestCount, 1, "iOS must not download the application binary")
        XCTAssertEqual(platform.installCalls.count, 1)
        XCTAssertEqual(platform.installCalls.first?.1, Data())
    }

    func testWorkspaceAndProjectModelsShareApplicationUpdateController() {
        let manifest = try? UpdateFixture.manifestData(version: "1.0.0", platform: .macOS)
        let platform = FakeUpdatePlatform(platform: .macOS) { _ in
            (manifest ?? Data(), 200)
        }
        let controller = KshiftUpdateController(
            service: service(platform: .macOS, fetch: platform.fetchReleaseResource),
            platform: platform,
            preferences: isolatedPreferences(),
            allowsAutomaticChecks: false
        )
        let client = Fixture.client()
        let model = AppModel(
            client: client,
            platform: platform,
            updateController: controller
        )
        let workspace = WorkspaceModel(
            client: client,
            platform: platform,
            tabModelFactory: { _ in
                AppModel(client: client, platform: platform, updateController: controller)
            },
            updateController: controller
        )

        XCTAssertTrue(model.updateController === controller)
        XCTAssertTrue(workspace.updateController === controller)
    }

    func testUpdateSurfaceUsesNativeGroupedControlsAndCentralLifecycle() throws {
        let settings = try source("Sources/KshiftUI/Settings/KshiftAppSettingsView.swift")
        for marker in [
            "Form {",
            ".formStyle(.grouped)",
            "Toggle(automaticUpdateToggleTitle, isOn: $updateController.automaticallyChecksForUpdates)",
            ".toggleStyle(.switch)",
            "auto-check-updates",
            "check-for-updates",
            "install-update",
            "retry-update-check",
            "update-idle",
            "update-checking",
            "update-available",
            "update-downloading",
            "update-ready",
            "update-ready-description",
            "update-failed",
            "update-installing",
            "update-no-update",
            "update-incompatible",
            "update-opened",
            "update-installed",
            "view-release-notes",
            "已打开安装程序或更新页面",
            "下载更新",
            "安装并重新启动",
            "立即重启安装",
            "退出 Kshift 后将自动安装",
            "正在后台下载并验证",
            "继续更新",
            "前往 App Store / TestFlight",
            "updateController.platform.platform == .iOS",
            "NavigationSplitView",
            "NavigationStack",
            "List(selection:",
            ".navigationSplitViewStyle(.balanced)",
            ".listStyle(.sidebar)",
            "KshiftSettingsCategory",
            "settings-category-",
            "settings-pane-",
            "KshiftSettingsOverviewSections",
            "settings-destination-",
            "KshiftAppearanceSettingsContent",
            "settings-language",
            "settings-theme-mode",
            "settings-accent-color",
            "settings-back-to-more",
            "Circle()",
            "LabeledContent",
            "settings-people-column-width",
            "settings-date-column-width",
            "settings-schedule-density",
            "open-accessibility-settings",
            "close-settings",
        ] {
            XCTAssertTrue(settings.contains(marker), "Missing native update settings marker: \(marker)")
        }

        for forbidden in [
            "LinearGradient",
            "ultraThinMaterial",
            "Capsule()",
            "RoundedRectangle(cornerRadius",
        ] {
            XCTAssertFalse(settings.contains(forbidden), "Settings must not reintroduce custom chrome: \(forbidden)")
        }
        XCTAssertEqual(
            settings.components(separatedBy: ".controlSize(.large)").count - 1,
            1,
            "Only the native slider may use large control size to meet the 20pt pointer target"
        )

        let appearance = try source("Sources/KshiftUI/Settings/KshiftAppearancePreferences.swift")
        for marker in [
            "kshift.appearance.language",
            "kshift.appearance.themeMode",
            "kshift.appearance.accentColor",
            "case system",
            "case light",
            "case dark",
            "case blue",
            "case purple",
        ] {
            XCTAssertTrue(appearance.contains(marker), "Missing appearance preference marker: \(marker)")
        }

        let rootAppearance = try source("Sources/KshiftUI/KshiftRootView.swift")
        for marker in [
            "KshiftAppearancePreferences.themeModeKey",
            "KshiftAppearancePreferences.accentColorKey",
            "KshiftAppearancePreferences.languageKey",
            ".preferredColorScheme(KshiftThemeMode(",
            ".tint(KshiftAccentColor(",
            ".environment(\\.locale, KshiftAppLanguage(",
        ] {
            XCTAssertTrue(rootAppearance.contains(marker), "Missing root appearance marker: \(marker)")
        }

        let controller = try source("Sources/KshiftUI/Updates/KshiftUpdateController.swift")
        for marker in [
            "defaultCheckInterval: TimeInterval = 50 * 60",
            "defaultAutomaticDownloadRetryDelays",
            "func activateAutomaticChecks(checkImmediately: Bool = false)",
            "func checkIfDue() async",
            "func checkForUpdates() async",
            "func prepareDownload() async",
            "func installAvailableUpdate() async",
            "preferences.lastCheckedAt = date",
            "state = .downloading(candidate)",
            "state = .ready(candidate)",
            "platform.prepareAutomaticInstall(candidate, data: data)",
            "automaticInstallScheduled = true",
            "preferences.pendingUpdateVersion = candidate.version.description",
            "platform.cancelAutomaticInstall()",
            "platform.installUpdate(candidate, data: data)",
        ] {
            XCTAssertTrue(controller.contains(marker), "Missing app-level update lifecycle marker: \(marker)")
        }

        let root = try source("Sources/KshiftUI/KshiftRootView.swift")
        XCTAssertTrue(root.contains("workspace.updateController.activateAutomaticChecks()"))
        XCTAssertTrue(root.contains("workspace.updateController.checkIfDue()"))

        let gear = try source("Sources/KshiftUI/Settings/SettingsGearButton.swift")
        XCTAssertTrue(gear.contains("updateController.state.hasUpdateNotice"))
        XCTAssertTrue(gear.contains("设置，有可用更新"))
        XCTAssertTrue(gear.contains("设置，更新将在退出后安装"))

        let appKit = try source("Sources/KshiftAppKitAdapter/AppKitPlatformCapabilities.swift")
        for marker in [
            "func extractApplication(",
            "func canSelfInstall(candidate:",
            "func prepareAutomaticInstall(",
            "func cancelAutomaticInstall()",
            "willTerminateNotification",
            "applyQuietInstallOnTermination",
            "launchInstallHelper",
            "scheduleSelfInstall(",
            "selfInstallScript()",
            "terminateApplication()",
            "return .installed",
            "candidate.manifest.version > currentVersion",
            "!currentApplicationURL.path.contains(\"/DerivedData/\")",
        ] {
            XCTAssertTrue(appKit.contains(marker), "Missing AppKit update safety marker: \(marker)")
        }
    }

    private func service(
        platform: KshiftUpdatePlatform,
        fetch: @escaping KshiftUpdateService.Fetch
    ) -> KshiftUpdateService {
        KshiftUpdateService(
            configuration: KshiftUpdateConfiguration(
                manifestURL: URL(string: "https://example.test/release-manifest.json")!,
                releaseBaseURL: URL(string: "https://example.test/releases")!,
                platform: platform,
                architecture: "arm64",
                operatingSystemVersion: try! KshiftVersion("26.0"),
                installed: KshiftInstalledAppInfo(
                    version: try! KshiftVersion("1.0.0"),
                    build: "100"
                )
            ),
            fetch: fetch
        )
    }

    private func source(_ relativePath: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func isolatedPreferences() -> KshiftUpdatePreferences {
        let suiteName = "KshiftUpdateControllerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return KshiftUpdatePreferences(defaults: defaults)
    }
}

@MainActor
private final class FakeUpdatePlatform: KshiftPlatformCapabilities {
    let platform: KshiftPlatform
    let fetchReleaseResource: KshiftUpdateService.Fetch
    var installResult: KshiftUpdateInstallationResult = .installed
    var prepareResult: KshiftUpdateInstallationResult = .scheduled
    var installCalls: [(KshiftUpdateCandidate, Data)] = []
    var prepareCalls: [(KshiftUpdateCandidate, Data)] = []
    var cancelCount = 0

    init(
        platform: KshiftPlatform,
        fetch: @escaping KshiftUpdateService.Fetch
    ) {
        self.platform = platform
        self.fetchReleaseResource = fetch
    }

    func openExternalURL(_ url: URL) async -> Bool {
        _ = url
        return true
    }

    func perform(_ feedback: KshiftPlatformFeedback) {
        _ = feedback
    }

    func installUpdate(_ candidate: KshiftUpdateCandidate, data: Data) async -> KshiftUpdateInstallationResult {
        installCalls.append((candidate, data))
        return installResult
    }

    func prepareAutomaticInstall(
        _ candidate: KshiftUpdateCandidate,
        data: Data
    ) async -> KshiftUpdateInstallationResult {
        prepareCalls.append((candidate, data))
        return prepareResult
    }

    func cancelAutomaticInstall() {
        cancelCount += 1
    }
}

private actor UpdateFetchRecorder {
    private let manifest: Data
    private let asset: Data
    private var requests: [URL] = []
    private var failNextAssetDownload = false

    init(manifest: Data, asset: Data) {
        self.manifest = manifest
        self.asset = asset
    }

    func setFailNextAssetDownload(_ value: Bool) {
        failNextAssetDownload = value
    }

    var requestCount: Int {
        requests.count
    }

    func fetch(_ url: URL) -> (Data, Int) {
        requests.append(url)
        if url.lastPathComponent == "release-manifest.json" {
            return (manifest, 200)
        }
        if failNextAssetDownload {
            failNextAssetDownload = false
            return (Data("corrupt".utf8), 200)
        }
        return (asset, 200)
    }
}

enum UpdateFixture {
    static func manifestData(
        version: String,
        platform: KshiftUpdatePlatform,
        assetName: String? = nil,
        assetData: Data = Data("fixture-payload".utf8),
        signingStatus: String = "signed",
        manifestSigningStatus: String = "signed"
    ) throws -> Data {
        let payload = assetData
        let digest = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let resolvedName = assetName ?? (platform == .macOS ? "Kshift.zip" : "Kshift.ipa")
        let platformValue = platform.rawValue
        let manifest: [String: Any] = [
            "schema_version": "1",
            "product": "Kshift",
            "version": version,
            "channel": "stable",
            "tag": "v\(version)",
            "source_commit": String(repeating: "b", count: 40),
            "generated_at": "2026-11-18T00:00:00Z",
            "minimum_os": ["macos": "26.0", "ios": "26.0"],
            "database": [
                "engine": "postgresql",
                "major": 18,
                "exact_version": "18.0",
                "schema_version": "0001",
                "migration_digest": String(repeating: "c", count: 64)
            ],
            "assets": [
                [
                    "name": resolvedName,
                    "platform": platformValue,
                    "architecture": "arm64",
                    "role": "application",
                    "size_bytes": payload.count,
                    "sha256": digest,
                    "signing_status": signingStatus
                ],
                [
                    "name": "release-notes.md",
                    "platform": "source",
                    "architecture": "all",
                    "role": "notes",
                    "size_bytes": 9,
                    "sha256": String(repeating: "d", count: 64),
                    "signing_status": "not-applicable"
                ]
            ],
            "signing": [
                "status": manifestSigningStatus,
                "identity": manifestSigningStatus == "signed" ? "Developer ID Application" : NSNull(),
                "notarization": manifestSigningStatus == "signed" ? "passed" : "not-requested"
            ],
            "sbom": ["format": "spdx-json", "file": "sbom.json", "sha256": String(repeating: "e", count: 64)],
            "provenance": ["workflow": "release.yml", "run_id": "100", "run_attempt": 1, "artifact_id": "artifact"],
            "gates": [["name": "macos:signature", "status": "passed", "evidence": "fixture"]],
            "limitations": [],
            "rollback": ["strategy": "new-patch-release", "notes": "publish a patch"],
            "release_status": "promoted",
            "promotion": ["approved_by": "fixture", "approved_at": "2026-11-18T00:00:00Z", "run_id": "100"],
            "release_notes": "Fixture update"
        ]
        return try JSONSerialization.data(withJSONObject: manifest)
    }
}
