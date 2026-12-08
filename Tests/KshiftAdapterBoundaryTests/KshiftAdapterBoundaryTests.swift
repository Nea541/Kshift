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
