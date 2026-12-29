import Foundation
import KshiftPresentation
import XCTest

#if canImport(AppKit)
  import AppKit
  @testable import KshiftAppKitAdapter

  private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
  }
#endif

#if canImport(UIKit)
  import KshiftUIKitAdapter
#endif

final class KshiftAdapterBoundaryTests: XCTestCase {
  #if canImport(AppKit)
    @MainActor
    func testScrollWheelRoutesVerticalAndShiftHorizontal() {
      _ = NSApplication.shared
      for iteration in 1...10 {
        let fixture = makeScrollFixture()
        defer {
          fixture.window.orderOut(nil)
          fixture.window.close()
        }

        let point = NSPoint(x: 150, y: 100)
        let router = AppKitScrollWheelRouter.shared
        XCTAssertTrue(
          router.routeScroll(
            deltaX: 0,
            deltaY: -80,
            hasPreciseDeltas: true,
            shift: false,
            in: fixture.outerScroll,
            at: point
          ),
          "vertical route was not consumed on iteration \(iteration)"
        )
        XCTAssertGreaterThan(
          fixture.outerScroll.contentView.bounds.origin.y,
          0,
          "vertical route did not move the outer clip view on iteration \(iteration): "
            + "\(fixture.outerScroll.contentView.bounds)"
        )
        XCTAssertEqual(fixture.innerScroll.contentView.bounds.origin.x, 0)

        XCTAssertTrue(
          router.routeScroll(
            deltaX: 0,
            deltaY: -80,
            hasPreciseDeltas: true,
            shift: true,
            in: fixture.outerScroll,
            at: point
          ),
          "horizontal route was not consumed on iteration \(iteration)"
        )
        XCTAssertGreaterThan(
          fixture.innerScroll.contentView.bounds.origin.x,
          0,
          "horizontal route did not move the inner clip view on iteration \(iteration): "
            + "\(fixture.innerScroll.contentView.bounds)"
        )
      }
    }

    @MainActor
    private func makeScrollFixture() -> (
      window: NSWindow,
      outerScroll: NSScrollView,
      innerScroll: NSScrollView
    ) {
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
        styleMask: .borderless,
        backing: .buffered,
        defer: false
      )
      window.isReleasedWhenClosed = false

      let outerScroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
      outerScroll.hasVerticalScroller = true
      let outerDocument = FlippedDocumentView(frame: NSRect(x: 0, y: 0, width: 300, height: 1_000))
      outerScroll.documentView = outerDocument

      let innerScroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
      innerScroll.hasHorizontalScroller = true
      let innerDocument = FlippedDocumentView(frame: NSRect(x: 0, y: 0, width: 2_000, height: 200))
      innerScroll.documentView = innerDocument
      outerDocument.addSubview(innerScroll)

      window.contentView = outerScroll
      window.makeKeyAndOrderFront(nil)
      window.layoutIfNeeded()
      outerScroll.layoutSubtreeIfNeeded()
      innerScroll.layoutSubtreeIfNeeded()
      outerScroll.contentView.scroll(to: .zero)
      innerScroll.contentView.scroll(to: .zero)
      outerScroll.reflectScrolledClipView(outerScroll.contentView)
      innerScroll.reflectScrolledClipView(innerScroll.contentView)
      return (window, outerScroll, innerScroll)
    }

    @MainActor
    func testAppKitVerifiesAdHocCodeSignatureAndRejectsTamper() throws {
      let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("KshiftAdHocSignature-\(UUID().uuidString)", isDirectory: true)
      defer { try? FileManager.default.removeItem(at: root) }
      let app = root.appendingPathComponent("Kshift.app", isDirectory: true)
      let executableDirectory = app.appendingPathComponent("Contents/MacOS", isDirectory: true)
      try FileManager.default.createDirectory(at: executableDirectory, withIntermediateDirectories: true)
      try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: executableDirectory.appendingPathComponent("Kshift"))
      let info: [String: Any] = [
        "CFBundleExecutable": "Kshift",
        "CFBundleIdentifier": "com.wyz541.kshift.signature-fixture",
        "CFBundlePackageType": "APPL",
      ]
      let infoData = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
      try infoData.write(to: app.appendingPathComponent("Contents/Info.plist"))

      let codesign = Process()
      codesign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
      codesign.arguments = ["--force", "--deep", "--sign", "-", app.path]
      try codesign.run()
      codesign.waitUntilExit()
      XCTAssertEqual(codesign.terminationStatus, 0)

      let adapter = AppKitPlatformCapabilities()
      XCTAssertTrue(adapter.verifyInstallerSignature(at: app))
      let handle = try FileHandle(forWritingTo: app.appendingPathComponent("Contents/Info.plist"))
      try handle.seekToEnd()
      try handle.write(contentsOf: Data("\n".utf8))
      try handle.close()
      XCTAssertFalse(adapter.verifyInstallerSignature(at: app))
    }

    @MainActor
    func testAppKitAdapterUsesInjectedSystemBoundary() async {
      let url = URL(string: "https://example.com/appkit")!
      var openedURL: URL?
      var feedbackCount = 0
      let adapter = AppKitPlatformCapabilities(
        openURLHandler: { candidate in
          openedURL = candidate
          return true
        },
        feedbackHandler: { _ in
          feedbackCount += 1
        }
      )

      let accepted = await adapter.openExternalURL(url)
      adapter.perform(.success)

      XCTAssertTrue(accepted)
      XCTAssertEqual(openedURL, url)
      XCTAssertEqual(feedbackCount, 1)
      XCTAssertEqual(adapter.platform, .macOS)
    }
    @MainActor
    func testAppKitExtractsAndVerifiesReleaseApplicationBundle() throws {
      let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("KshiftUpdateExtract-\(UUID().uuidString)", isDirectory: true)
      defer { try? FileManager.default.removeItem(at: root) }
      let sourceApp = root.appendingPathComponent("Source/Kshift.app", isDirectory: true)
      try makeSignedApp(
        at: sourceApp,
        bundleIdentifier: "com.wyz541.kshift.install-fixture",
        version: "1.1.0",
        displayName: "Kshift"
      )
      let zip = root.appendingPathComponent("Kshift.zip")
      try makeZip(of: sourceApp, at: zip)
      let updateRoot = root.appendingPathComponent("Update", isDirectory: true)
      try FileManager.default.createDirectory(at: updateRoot, withIntermediateDirectories: true)
      try FileManager.default.copyItem(at: zip, to: updateRoot.appendingPathComponent("Kshift.zip"))

      let candidate = try makeUpdateCandidate(version: "1.1.0", assetName: "Kshift.zip")
      let adapter = AppKitPlatformCapabilities(
        currentApplicationURL: sourceApp,
        currentBundleIdentifier: "com.wyz541.kshift.install-fixture",
        launchApplication: { _ in true },
        terminateApplication: {}
      )

      let extracted = try adapter.extractApplication(from: updateRoot, candidate: candidate)
      XCTAssertTrue(adapter.verifyInstallerSignature(at: extracted))
      XCTAssertEqual(Bundle(url: extracted)?.bundleIdentifier, "com.wyz541.kshift.install-fixture")
      XCTAssertEqual(
        Bundle(url: extracted)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
        "1.1.0"
      )

      let mismatched = try makeUpdateCandidate(version: "1.2.0", assetName: "Kshift.zip")
      XCTAssertThrowsError(try adapter.extractApplication(from: updateRoot, candidate: mismatched))
    }

    @MainActor
    func testAppKitSelfInstallPolicyRequiresWritableInstalledReleaseVersion() throws {
      let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("KshiftUpdatePolicy-\(UUID().uuidString)", isDirectory: true)
      defer { try? FileManager.default.removeItem(at: root) }
      let current = root.appendingPathComponent("Applications/Kshift.app", isDirectory: true)
      try makeSignedApp(
        at: current,
        bundleIdentifier: "com.wyz541.kshift.policy-fixture",
        version: "1.0.0",
        displayName: "Kshift"
      )
      let candidate = try makeUpdateCandidate(version: "1.1.0", assetName: "Kshift.zip")
      let writable = AppKitPlatformCapabilities(
        currentApplicationURL: current,
        currentBundleIdentifier: "com.wyz541.kshift.policy-fixture",
        launchApplication: { _ in true },
        terminateApplication: {}
      )
      XCTAssertTrue(writable.canSelfInstall(candidate: candidate))

      let derived = root.appendingPathComponent(
        "DerivedData/Build/Products/Debug/Kshift.app",
        isDirectory: true
      )
      try makeSignedApp(
        at: derived,
        bundleIdentifier: "com.wyz541.kshift.policy-fixture",
        version: "1.0.0",
        displayName: "Kshift"
      )
      let derivedAdapter = AppKitPlatformCapabilities(
        currentApplicationURL: derived,
        currentBundleIdentifier: "com.wyz541.kshift.policy-fixture",
        launchApplication: { _ in true },
        terminateApplication: {}
      )
      XCTAssertFalse(derivedAdapter.canSelfInstall(candidate: candidate))

      let dev = root.appendingPathComponent("Applications/Kshift Dev.app", isDirectory: true)
      try makeSignedApp(
        at: dev,
        bundleIdentifier: "com.wyz541.kshift.policy-fixture",
        version: "1.0.0",
        displayName: "Kshift Dev"
      )
      let devAdapter = AppKitPlatformCapabilities(
        currentApplicationURL: dev,
        currentBundleIdentifier: "com.wyz541.kshift.policy-fixture",
        launchApplication: { _ in true },
        terminateApplication: {}
      )
      XCTAssertFalse(devAdapter.canSelfInstall(candidate: candidate))
    }

    @MainActor
    func testAppKitInstallFallsBackWithoutReplacingDerivedDataApplication() async throws {
      let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("KshiftUpdateFallback-\(UUID().uuidString)", isDirectory: true)
      defer { try? FileManager.default.removeItem(at: root) }
      let current = root.appendingPathComponent(
        "DerivedData/Build/Products/Debug/Kshift.app",
        isDirectory: true
      )
      try makeSignedApp(
        at: current,
        bundleIdentifier: "com.wyz541.kshift.install-fixture",
        version: "1.0.0",
        displayName: "Kshift"
      )
      let updated = root.appendingPathComponent("Source/Kshift.app", isDirectory: true)
      try makeSignedApp(
        at: updated,
        bundleIdentifier: "com.wyz541.kshift.install-fixture",
        version: "1.1.0",
        displayName: "Kshift"
      )
      let zip = root.appendingPathComponent("Kshift.zip")
      try makeZip(of: updated, at: zip)
      let zipData = try Data(contentsOf: zip)
      var openedURL: URL?
      let adapter = AppKitPlatformCapabilities(
        currentApplicationURL: current,
        currentBundleIdentifier: "com.wyz541.kshift.install-fixture",
        launchApplication: { url in
          openedURL = url
          return true
        },
        terminateApplication: {}
      )
      let candidate = try makeUpdateCandidate(version: "1.1.0", assetName: "Kshift.zip")

      let result = await adapter.installUpdate(candidate, data: zipData)
      XCTAssertEqual(result, .opened)
      XCTAssertEqual(openedURL, candidate.distributionURL)
      XCTAssertEqual(
        Bundle(url: current)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
        "1.0.0",
        "A DerivedData copy must never be replaced by an in-app update"
      )
    }

    @MainActor
    func testAppKitQuietInstallPreparesStagingAndLaunchesOnceOnTermination() async throws {
      _ = NSApplication.shared
      let fixture = try makeQuietInstallFixture()
      defer { try? FileManager.default.removeItem(at: fixture.root) }
      var helperCalls: [(current: URL, staged: URL, root: URL, restart: Bool)] = []
      var terminationCount = 0
      let adapter = AppKitPlatformCapabilities(
        currentApplicationURL: fixture.current,
        currentBundleIdentifier: "com.wyz541.kshift.quiet-fixture",
        launchApplication: { _ in true },
        terminateApplication: { terminationCount += 1 },
        launchInstallHelper: { current, staged, root, restart in
          helperCalls.append((current, staged, root, restart))
        },
        temporaryDirectory: fixture.temporaryDirectory
      )
      defer { adapter.cancelAutomaticInstall() }

      let result = await adapter.prepareAutomaticInstall(fixture.candidate, data: fixture.zipData)

      XCTAssertEqual(result, .scheduled)
      XCTAssertTrue(helperCalls.isEmpty, "Preparing must not replace a running application")
      let stagedRoots = try FileManager.default.contentsOfDirectory(
        at: fixture.temporaryDirectory,
        includingPropertiesForKeys: nil
      )
      XCTAssertEqual(stagedRoots.count, 1)
      XCTAssertTrue(FileManager.default.fileExists(atPath: stagedRoots[0].path))

      NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)
      NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)

      XCTAssertEqual(helperCalls.count, 1)
      XCTAssertEqual(helperCalls.first?.current, fixture.current)
      XCTAssertEqual(helperCalls.first?.restart, false, "Natural quit installs without relaunching a window")
      XCTAssertEqual(helperCalls.first?.staged.lastPathComponent, "Kshift.app")
      XCTAssertEqual(
        helperCalls.first?.root.resolvingSymlinksInPath(),
        stagedRoots[0].resolvingSymlinksInPath()
      )
      XCTAssertEqual(terminationCount, 0, "Natural termination must not call terminate recursively")
    }

    @MainActor
    func testAppKitCancelQuietInstallRemovesStagingWithoutLaunchingHelper() async throws {
      _ = NSApplication.shared
      let fixture = try makeQuietInstallFixture()
      defer { try? FileManager.default.removeItem(at: fixture.root) }
      var helperCalls = 0
      let adapter = AppKitPlatformCapabilities(
        currentApplicationURL: fixture.current,
        currentBundleIdentifier: "com.wyz541.kshift.quiet-fixture",
        launchApplication: { _ in true },
        terminateApplication: {},
        launchInstallHelper: { _, _, _, _ in helperCalls += 1 },
        temporaryDirectory: fixture.temporaryDirectory
      )
      let result = await adapter.prepareAutomaticInstall(fixture.candidate, data: fixture.zipData)
      XCTAssertEqual(result, .scheduled)

      adapter.cancelAutomaticInstall()
      NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)

      let remaining = try FileManager.default.contentsOfDirectory(
        at: fixture.temporaryDirectory,
        includingPropertiesForKeys: nil
      )
      XCTAssertTrue(remaining.isEmpty)
      XCTAssertEqual(helperCalls, 0)
    }

    @MainActor
    func testAppKitImmediateInstallReusesPreparedPlanWithoutDuplicateHelper() async throws {
      _ = NSApplication.shared
      let fixture = try makeQuietInstallFixture()
      defer { try? FileManager.default.removeItem(at: fixture.root) }
      var helperCalls = 0
      var helperRestarts: [Bool] = []
      var terminationCount = 0
      let adapter = AppKitPlatformCapabilities(
        currentApplicationURL: fixture.current,
        currentBundleIdentifier: "com.wyz541.kshift.quiet-fixture",
        launchApplication: { _ in true },
        terminateApplication: { terminationCount += 1 },
        launchInstallHelper: { _, _, _, restart in
          helperCalls += 1
          helperRestarts.append(restart)
        },
        temporaryDirectory: fixture.temporaryDirectory
      )
      let prepared = await adapter.prepareAutomaticInstall(fixture.candidate, data: fixture.zipData)
      XCTAssertEqual(prepared, .scheduled)

      let installed = await adapter.installUpdate(fixture.candidate, data: fixture.zipData)
      NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)

      XCTAssertEqual(installed, .installed)
      XCTAssertEqual(helperCalls, 1)
      XCTAssertEqual(helperRestarts, [true], "Immediate restart must relaunch the new version")
      XCTAssertEqual(terminationCount, 1)
    }

    @MainActor
    func testAppKitImmediateInstallReportsHelperLaunchFailureWithoutTerminating() async throws {
      _ = NSApplication.shared
      let fixture = try makeQuietInstallFixture()
      defer { try? FileManager.default.removeItem(at: fixture.root) }
      var terminationCount = 0
      let adapter = AppKitPlatformCapabilities(
        currentApplicationURL: fixture.current,
        currentBundleIdentifier: "com.wyz541.kshift.quiet-fixture",
        launchApplication: { _ in true },
        terminateApplication: { terminationCount += 1 },
        launchInstallHelper: { _, _, _, _ in
          throw KshiftUpdateError.installationFailed("helper unavailable")
        },
        temporaryDirectory: fixture.temporaryDirectory
      )
      let prepared = await adapter.prepareAutomaticInstall(fixture.candidate, data: fixture.zipData)
      XCTAssertEqual(prepared, .scheduled)

      let installed = await adapter.installUpdate(fixture.candidate, data: fixture.zipData)

      guard case .rejected = installed else {
        return XCTFail("Expected helper launch failure to be surfaced, got \(installed)")
      }
      XCTAssertEqual(terminationCount, 0)
    }

    @MainActor
    func testAppKitQuietInstallRejectsNonZipAndDerivedDataApplications() async throws {
      let fixture = try makeQuietInstallFixture()
      defer { try? FileManager.default.removeItem(at: fixture.root) }
      let adapter = AppKitPlatformCapabilities(
        currentApplicationURL: fixture.current,
        currentBundleIdentifier: "com.wyz541.kshift.quiet-fixture",
        launchApplication: { _ in true },
        terminateApplication: {},
        launchInstallHelper: { _, _, _, _ in XCTFail("Unsupported update must not launch a helper") },
        temporaryDirectory: fixture.temporaryDirectory
      )

      for assetName in ["Kshift.dmg", "Kshift.pkg"] {
        let candidate = try makeUpdateCandidate(version: "1.1.0", assetName: assetName)
        let result = await adapter.prepareAutomaticInstall(candidate, data: Data())
        guard case .unsupported = result else {
          return XCTFail("Expected \(assetName) to stay manual, got \(result)")
        }
      }

      let derived = fixture.root.appendingPathComponent(
        "DerivedData/Build/Products/Release/Kshift.app",
        isDirectory: true
      )
      try makeSignedApp(
        at: derived,
        bundleIdentifier: "com.wyz541.kshift.quiet-fixture",
        version: "1.0.0",
        displayName: "Kshift"
      )
      let derivedAdapter = AppKitPlatformCapabilities(
        currentApplicationURL: derived,
        currentBundleIdentifier: "com.wyz541.kshift.quiet-fixture",
        launchApplication: { _ in true },
        terminateApplication: {},
        launchInstallHelper: { _, _, _, _ in XCTFail("DerivedData must never self-install") },
        temporaryDirectory: fixture.temporaryDirectory
      )
      let derivedResult = await derivedAdapter.prepareAutomaticInstall(
        fixture.candidate,
        data: fixture.zipData
      )
      guard case .unsupported = derivedResult else {
        return XCTFail("Expected DerivedData to remain manual, got \(derivedResult)")
      }
    }

    @MainActor
    func testAppKitSelfInstallScriptSwapsAndCleansUp() throws {
      let fixture = try makeSelfInstallFixture()
      defer { try? FileManager.default.removeItem(at: fixture.root) }
      let status = try runSelfInstallScript(fixture, launcher: "/usr/bin/true", restart: true)
      XCTAssertEqual(status, 0)
      XCTAssertEqual(try String(contentsOf: fixture.current.appendingPathComponent("Version.txt"), encoding: .utf8), "new")
      XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.cleanup.path))
    }

    @MainActor
    func testAppKitSelfInstallScriptRestoresBackupWhenRelaunchFails() throws {
      let fixture = try makeSelfInstallFixture()
      defer { try? FileManager.default.removeItem(at: fixture.root) }
      let status = try runSelfInstallScript(fixture, launcher: "/usr/bin/false", restart: true)
      XCTAssertNotEqual(status, 0)
      XCTAssertEqual(try String(contentsOf: fixture.current.appendingPathComponent("Version.txt"), encoding: .utf8), "old")
      XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.current.path))
    }

    @MainActor
    func testAppKitSelfInstallScriptInstallsWithoutRelaunchWhenRestartDisabled() throws {
      let fixture = try makeSelfInstallFixture()
      defer { try? FileManager.default.removeItem(at: fixture.root) }
      let status = try runSelfInstallScript(fixture, launcher: "/usr/bin/false", restart: false)
      XCTAssertEqual(status, 0, "Natural quit install must succeed without a relaunch")
      XCTAssertEqual(try String(contentsOf: fixture.current.appendingPathComponent("Version.txt"), encoding: .utf8), "new")
      XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.cleanup.path))
    }

    @MainActor
    func testAppKitArmedUpdateInstallsAfterQuietWindowIdleDelay() async throws {
      _ = NSApplication.shared
      let fixture = try makeQuietInstallFixture()
      defer { try? FileManager.default.removeItem(at: fixture.root) }
      var helperRestarts: [Bool] = []
      var terminationCount = 0
      var visibleWindows = 0
      let adapter = AppKitPlatformCapabilities(
        currentApplicationURL: fixture.current,
        currentBundleIdentifier: "com.wyz541.kshift.quiet-fixture",
        launchApplication: { _ in true },
        terminateApplication: { terminationCount += 1 },
        launchInstallHelper: { _, _, _, restart in helperRestarts.append(restart) },
        temporaryDirectory: fixture.temporaryDirectory,
        automaticInstallIdleDelay: 0.05,
        visibleWindowCount: { visibleWindows }
      )
      defer { adapter.cancelAutomaticInstall() }

      let prepared = await adapter.prepareAutomaticInstall(fixture.candidate, data: fixture.zipData)
      XCTAssertEqual(prepared, .scheduled)
      adapter.armAutomaticInstall()
      try await Task.sleep(for: .milliseconds(220))

      XCTAssertEqual(helperRestarts, [false], "Idle install must not relaunch a window")
      XCTAssertEqual(terminationCount, 1, "Idle install must terminate the old process")
    }

    @MainActor
    func testAppKitOpenWindowCancelsIdleInstallAndQuietCloseReschedules() async throws {
      _ = NSApplication.shared
      let fixture = try makeQuietInstallFixture()
      defer { try? FileManager.default.removeItem(at: fixture.root) }
      var helperCalls = 0
      var terminationCount = 0
      var visibleWindows = 0
      let adapter = AppKitPlatformCapabilities(
        currentApplicationURL: fixture.current,
        currentBundleIdentifier: "com.wyz541.kshift.quiet-fixture",
        launchApplication: { _ in true },
        terminateApplication: { terminationCount += 1 },
        launchInstallHelper: { _, _, _, _ in helperCalls += 1 },
        temporaryDirectory: fixture.temporaryDirectory,
        automaticInstallIdleDelay: 0.05,
        visibleWindowCount: { visibleWindows }
      )
      defer { adapter.cancelAutomaticInstall() }

      let prepared = await adapter.prepareAutomaticInstall(fixture.candidate, data: fixture.zipData)
      XCTAssertEqual(prepared, .scheduled)
      adapter.armAutomaticInstall()

      visibleWindows = 1
      NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: nil)
      try await Task.sleep(for: .milliseconds(180))
      XCTAssertEqual(helperCalls, 0, "Reopening a window must cancel the idle install")

      visibleWindows = 0
      NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: nil)
      try await Task.sleep(for: .milliseconds(350))
      XCTAssertEqual(helperCalls, 1)
      XCTAssertEqual(terminationCount, 1)
    }

    @MainActor
    func testAppKitOpenWindowPreventsAutomaticInstall() async throws {
      _ = NSApplication.shared
      let fixture = try makeQuietInstallFixture()
      defer { try? FileManager.default.removeItem(at: fixture.root) }
      var helperCalls = 0
      let adapter = AppKitPlatformCapabilities(
        currentApplicationURL: fixture.current,
        currentBundleIdentifier: "com.wyz541.kshift.quiet-fixture",
        launchApplication: { _ in true },
        terminateApplication: {},
        launchInstallHelper: { _, _, _, _ in helperCalls += 1 },
        temporaryDirectory: fixture.temporaryDirectory,
        automaticInstallIdleDelay: 0.02,
        visibleWindowCount: { 1 }
      )
      defer { adapter.cancelAutomaticInstall() }

      _ = await adapter.prepareAutomaticInstall(fixture.candidate, data: fixture.zipData)
      adapter.armAutomaticInstall()
      try await Task.sleep(for: .milliseconds(140))

      XCTAssertEqual(helperCalls, 0, "An open window must never be force-quit for an update")
    }

    @MainActor
    private func makeUpdateCandidate(version: String, assetName: String) throws -> KshiftUpdateCandidate {
      let asset = KshiftReleaseAsset(
        name: assetName,
        platform: .macOS,
        architecture: "arm64",
        role: "application",
        sizeBytes: 1,
        sha256: String(repeating: "a", count: 64),
        signingStatus: "ad-hoc"
      )
      let minimumOS = try KshiftVersion("26.0")
      let manifest = KshiftReleaseManifest(
        version: try KshiftVersion(version),
        channel: "stable",
        tag: "v\(version)",
        sourceCommit: String(repeating: "b", count: 40),
        minimumOS: [.macOS: minimumOS, .iOS: minimumOS],
        assets: [asset],
        signingStatus: "ad-hoc",
        releaseStatus: "promoted"
      )
      return KshiftUpdateCandidate(
        manifest: manifest,
        asset: asset,
        assetURL: URL(string: "https://example.test/releases/download/v\(version)/\(assetName)")!,
        releaseNotesURL: nil,
        distributionURL: URL(string: "https://example.test/releases/tag/v\(version)")!,
        releaseNotes: nil
      )
    }

    @MainActor
    private func makeSignedApp(
      at app: URL,
      bundleIdentifier: String,
      version: String,
      displayName: String
    ) throws {
      let executableDirectory = app.appendingPathComponent("Contents/MacOS", isDirectory: true)
      try FileManager.default.createDirectory(at: executableDirectory, withIntermediateDirectories: true)
      let executable = executableDirectory.appendingPathComponent("Kshift")
      if !FileManager.default.fileExists(atPath: executable.path) {
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: executable)
      }
      let info: [String: Any] = [
        "CFBundleExecutable": "Kshift",
        "CFBundleIdentifier": bundleIdentifier,
        "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": version,
        "CFBundleVersion": version,
        "CFBundleDisplayName": displayName,
      ]
      let infoData = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
      try infoData.write(to: app.appendingPathComponent("Contents/Info.plist"))
      let codesign = Process()
      codesign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
      codesign.arguments = ["--force", "--deep", "--sign", "-", app.path]
      try codesign.run()
      codesign.waitUntilExit()
      XCTAssertEqual(codesign.terminationStatus, 0)
    }

    @MainActor
    private func makeZip(of app: URL, at zip: URL) throws {
      try FileManager.default.createDirectory(
        at: zip.deletingLastPathComponent(),
        withIntermediateDirectories: true
      )
      let ditto = Process()
      ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
      ditto.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", app.path, zip.path]
      try ditto.run()
      ditto.waitUntilExit()
      XCTAssertEqual(ditto.terminationStatus, 0)
    }

    private struct SelfInstallFixture {
      let root: URL
      let current: URL
      let staged: URL
      let backup: URL
      let cleanup: URL
    }

    private struct QuietInstallFixture {
      let root: URL
      let current: URL
      let temporaryDirectory: URL
      let candidate: KshiftUpdateCandidate
      let zipData: Data
    }

    @MainActor
    private func makeQuietInstallFixture() throws -> QuietInstallFixture {
      let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("KshiftQuietInstall-\(UUID().uuidString)", isDirectory: true)
      let current = root.appendingPathComponent("Applications/Kshift.app", isDirectory: true)
      let updated = root.appendingPathComponent("Source/Kshift.app", isDirectory: true)
      let zip = root.appendingPathComponent("Kshift.zip")
      let temporaryDirectory = root.appendingPathComponent("UpdateTmp", isDirectory: true)
      try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
      try makeSignedApp(
        at: current,
        bundleIdentifier: "com.wyz541.kshift.quiet-fixture",
        version: "1.0.0",
        displayName: "Kshift"
      )
      try makeSignedApp(
        at: updated,
        bundleIdentifier: "com.wyz541.kshift.quiet-fixture",
        version: "1.1.0",
        displayName: "Kshift"
      )
      try makeZip(of: updated, at: zip)
      return QuietInstallFixture(
        root: root,
        current: current,
        temporaryDirectory: temporaryDirectory,
        candidate: try makeUpdateCandidate(version: "1.1.0", assetName: "Kshift.zip"),
        zipData: try Data(contentsOf: zip)
      )
    }

    private func makeSelfInstallFixture() throws -> SelfInstallFixture {
      let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("KshiftSelfInstall-\(UUID().uuidString)", isDirectory: true)
      let current = root.appendingPathComponent("Applications/Kshift.app", isDirectory: true)
      let cleanup = root.appendingPathComponent("Update", isDirectory: true)
      let staged = cleanup.appendingPathComponent("Extracted/Kshift.app", isDirectory: true)
      let backup = cleanup.appendingPathComponent("Previous.app", isDirectory: true)
      for (app, version) in [(current, "old"), (staged, "new")] {
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try Data(version.utf8).write(to: app.appendingPathComponent("Version.txt"))
      }
      return SelfInstallFixture(root: root, current: current, staged: staged, backup: backup, cleanup: cleanup)
    }

    @MainActor
    private func runSelfInstallScript(_ fixture: SelfInstallFixture, launcher: String, restart: Bool) throws -> Int32 {
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/bin/sh")
      process.arguments = [
        "-c",
        AppKitPlatformCapabilities.selfInstallScript(),
        "kshift-update",
        "9999999",
        fixture.current.path,
        fixture.staged.path,
        fixture.backup.path,
        fixture.cleanup.path,
        launcher,
        restart ? "1" : "0",
      ]
      try process.run()
      process.waitUntilExit()
      return process.terminationStatus
    }

    @MainActor
    func testResponsiveWindowCoordinatorLocksMobileViewportAndRestoresDesktopSize() async throws {
      _ = NSApplication.shared
      let desktopSize = NSSize(width: 1_180, height: 800)
      let window = NSWindow(
        contentRect: NSRect(origin: NSPoint(x: 80, y: 80), size: desktopSize),
        styleMask: [.titled, .closable, .resizable],
        backing: .buffered,
        defer: false
      )
      window.isReleasedWhenClosed = false
      window.contentView = NSView(frame: NSRect(origin: .zero, size: desktopSize))
      defer {
        window.orderOut(nil)
        window.close()
      }

      let coordinator = AppKitResponsiveWindowCoordinator()
      coordinator.attach(to: window)
      coordinator.update(layoutMode: .desktop)
      XCTAssertEqual(window.contentLayoutRect.width, desktopSize.width, accuracy: 2)

      coordinator.update(layoutMode: .mobile)
      try await Task.sleep(for: .milliseconds(450))

      let mobileSize = window.contentLayoutRect.size
      XCTAssertEqual(
        mobileSize.width,
        CGFloat(KshiftAdaptiveViewportMetrics.standardMobileViewport.width),
        accuracy: 2
      )
      XCTAssertGreaterThanOrEqual(
        mobileSize.height,
        CGFloat(KshiftAdaptiveViewportMetrics.minimumWindowHeight) - 2
      )
      XCTAssertLessThanOrEqual(
        mobileSize.height,
        CGFloat(KshiftAdaptiveViewportMetrics.standardMobileViewport.height) + 2
      )
      XCTAssertEqual(
        window.contentMinSize.width,
        CGFloat(KshiftAdaptiveViewportMetrics.mobileMinimumWidth),
        accuracy: 0.5
      )

      coordinator.update(layoutMode: .desktop)
      try await Task.sleep(for: .milliseconds(550))

      // Desktop restore is bounded by the host screen. GitHub's macOS runner
      // exposes a 1024pt-wide display, while local desktops may restore the
      // full 1180pt preference. Assert the same clamp the coordinator applies.
      let visibleFrame = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
      let expectedRestoredWidth: CGFloat = if let visibleFrame {
        min(
          desktopSize.width,
          max(
            CGFloat(KshiftAdaptiveViewportMetrics.exitMobileMinimumWidth),
            window.contentRect(forFrameRect: visibleFrame).width
          )
        )
      } else {
        desktopSize.width
      }
      XCTAssertEqual(window.contentLayoutRect.width, expectedRestoredWidth, accuracy: 2)
      XCTAssertEqual(
        window.contentMinSize.width,
        CGFloat(KshiftAdaptiveViewportMetrics.minimumWindowWidth),
        accuracy: 0.5
      )
    }

  #endif

  #if canImport(UIKit)
    @MainActor
    func testUIKitAdapterUsesInjectedSystemBoundary() async {
      let url = URL(string: "https://example.com/uikit")!
      var openedURL: URL?
      var feedbackCount = 0
      let adapter = UIKitPlatformCapabilities(
        openURLHandler: { candidate in
          openedURL = candidate
          return true
        },
        feedbackHandler: { _ in
          feedbackCount += 1
        }
      )

      let accepted = await adapter.openExternalURL(url)
      adapter.perform(.success)

      XCTAssertTrue(accepted)
      XCTAssertEqual(openedURL, url)
      XCTAssertEqual(feedbackCount, 1)
      XCTAssertEqual(adapter.platform, .iOS)
    }
#endif
}
