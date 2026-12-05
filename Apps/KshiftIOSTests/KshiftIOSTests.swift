import Foundation
import KshiftCore
import KshiftPresentation
import KshiftUI
import XCTest
@testable import Kshift

@MainActor
final class KshiftIOSTests: XCTestCase {
    func testAppBundleUsesKshiftIdentifier() {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.wyz541.kshift.ios")
    }

    func testWorkflowHostModesFollowSelectedClient() throws {
        let demoEnvironment = ["KSHIFT_DEMO_MODE": "1"]
        let demo = KshiftClientFactory.makeDefault(environment: demoEnvironment)
        XCTAssertNil(KshiftRuntimeEnvironment.makeReadOnlyWorkflowProvider(client: demo))
        XCTAssertFalse(KshiftRuntimeEnvironment.isWorkflowCockpitDemo(client: demo, environment: demoEnvironment))
        #if DEBUG
        XCTAssertTrue(KshiftRuntimeEnvironment.isWorkflowCockpitDemo(
            client: demo, environment: ["KSHIFT_WORKFLOW_COCKPIT_DEMO": "1"]
        ))
        #endif

        let liveEnvironment = ["KSHIFT_DEMO_MODE": "1", "KSHIFT_USE_FFI": "1", "KSHIFT_WORKFLOW_COCKPIT_DEMO": "1"]
        let live = KshiftClientFactory.makeDefault(environment: liveEnvironment)
        XCTAssertFalse(KshiftRuntimeEnvironment.isWorkflowCockpitDemo(client: live, environment: liveEnvironment))
        let provider = try XCTUnwrap(KshiftRuntimeEnvironment.makeReadOnlyWorkflowProvider(client: live))
        let boundary = provider.readOnlyWorkflowCockpit(projectID: UUID().uuidString, workflowID: UUID())
        XCTAssertFalse(boundary is any WorkflowCockpitLiveBoundary)
    }

    func testIOSLiveP0Scenario() async throws {
        guard KshiftIOSLiveP0Harness.isConfigured else {
            throw XCTSkip("Set live P0 E2E environment to run the iOS scenario.")
        }

        let report = try await KshiftIOSLiveP0Harness.run()
        XCTAssertEqual(report.platform, "iOS")
        XCTAssertEqual(report.primaryDate, "2026-11-15")
        XCTAssertEqual(report.secondaryDate, "2026-11-14")
        XCTAssertGreaterThan(report.stepCount, 20)
    }
}
