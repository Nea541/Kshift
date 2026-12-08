import Foundation
import KshiftPresentation
import SwiftUI
import XCTest
@testable import KshiftCore
@testable import KshiftUI

#if os(macOS)
import AppKit
#endif

@MainActor
final class DeliveryPipelineLiveTests: XCTestCase {
    private enum LiveError: Error { case coordinatorTimeout }

    func testSwiftToFFIToLSToPostgreSQLInitialReadThenRevocationClearsHost() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let projectID = environment["KSHIFT_PIPELINE_LIVE_PROJECT_ID"],
              let anchorObjectID = environment["KSHIFT_PIPELINE_LIVE_ANCHOR_ID"],
              let endpoint = environment["KSHIFT_ENDPOINT"],
              let token = environment["KSHIFT_TOKEN"],
              let caPath = environment["KSHIFT_CA_PATH"],
              let readyPath = environment["KSHIFT_PIPELINE_LIVE_READY_FILE"],
              let revokePath = environment["KSHIFT_PIPELINE_LIVE_REVOKE_FILE"],
              let donePath = environment["KSHIFT_PIPELINE_LIVE_DONE_FILE"],
              let errorScreenshot = environment["KSHIFT_PIPELINE_LIVE_ERROR_PNG"],
              let snapshotPath = environment["KSHIFT_PIPELINE_LIVE_SNAPSHOT_JSON"],
              !projectID.isEmpty,
              !anchorObjectID.isEmpty
        else {
            throw XCTSkip("Set pipeline live coordinator paths and the standard TLS fixture environment.")
        }
        let caPEM = try Data(contentsOf: URL(fileURLWithPath: caPath))
        let client = RustClient(
            actorID: environment["KSHIFT_ACTOR_ID"] ?? "pipeline-live-viewer",
            endpoint: endpoint,
            caPEM: caPEM,
            token: token,
            deadlineMilliseconds: 15_000,
            environment: environment
        )
        let model = DeliveryPipelineViewModel(
            projectID: projectID,
            anchorObjectID: anchorObjectID,
            anchorTitle: "Live pipeline permission revoke",
            provider: client
        )

        await model.load()
        let first = try XCTUnwrap(model.snapshot)
        XCTAssertEqual(first.projectID, projectID)
        XCTAssertEqual(first.anchorObjectID, anchorObjectID)
        XCTAssertEqual(first.stages.count, 11)
        XCTAssertEqual(first.nodes.count, 15)
        XCTAssertEqual(first.allRules.count, 43)
        XCTAssertFalse(first.factsSources.isEmpty)
        XCTAssertTrue(first.factsSources.allSatisfy { $0.projectionRevision > 0 })
        XCTAssertEqual(first.graph.anchorObjectID, anchorObjectID)
        XCTAssertTrue(first.resultVersion.hasPrefix("sha256:"))
        XCTAssertEqual(first.resultSHA256.data.count, 32)
        XCTAssertTrue(model.canRefresh)

        var snapshotDocument = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(DeliveryPipelineResponse(snapshot: first)))
                as? [String: Any]
        )
        var normalizedSnapshot = try XCTUnwrap(snapshotDocument["snapshot"] as? [String: Any])
        normalizedSnapshot.removeValue(forKey: "evaluated_at")
        snapshotDocument["snapshot"] = normalizedSnapshot
        let snapshotData = try JSONSerialization.data(
            withJSONObject: snapshotDocument,
            options: [.prettyPrinted, .sortedKeys]
        )
        try snapshotData.write(to: URL(fileURLWithPath: snapshotPath), options: .atomic)
        try Data("ready\n".utf8).write(to: URL(fileURLWithPath: readyPath), options: .atomic)
        defer { try? Data("done\n".utf8).write(to: URL(fileURLWithPath: donePath), options: .atomic) }
        try await waitForFile(at: revokePath, timeout: .seconds(60))

        await model.load()

        guard case let .failed(error) = model.phase else {
            return XCTFail("Expected typed permission failure after project membership revocation")
        }
        XCTAssertTrue(error.isPermissionDenied)
        XCTAssertFalse(model.canRetry)
        XCTAssertFalse(model.canRefresh)
        XCTAssertNil(model.snapshot)

        #if os(macOS)
        let screenshot = try await captureHostError(
            DeliveryPipelineHostView(model: model, loadOnAppear: false)
        )
        try screenshot.write(to: URL(fileURLWithPath: errorScreenshot), options: .atomic)
        XCTAssertGreaterThan(screenshot.count, 2_000)
        #endif
    }

    private func waitForFile(at path: String, timeout: Duration) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            if FileManager.default.fileExists(atPath: path) {
                return
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw LiveError.coordinatorTimeout
    }

    #if os(macOS)
    private func captureHostError<V: View>(_ view: V) async throws -> Data {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view.preferredColorScheme(.light))
        let window = NSWindow(
            contentRect: NSRect(x: -2_000, y: 0, width: 1_180, height: 760),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        window.setContentSize(host.fittingSize)
        window.orderBack(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(250))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    }
    #endif
}
