import Foundation
import KshiftPresentation
import XCTest
@testable import KshiftCore

final class DeliveryPipelineLiveTests: XCTestCase {
    func testSwiftToFFIToLSToPostgreSQLReturnsSharedPipelineSnapshot() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let projectID = environment["KSHIFT_PIPELINE_LIVE_PROJECT_ID"],
              let anchorObjectID = environment["KSHIFT_PIPELINE_LIVE_ANCHOR_ID"],
              let endpoint = environment["KSHIFT_ENDPOINT"],
              let token = environment["KSHIFT_TOKEN"],
              let caPath = environment["KSHIFT_CA_PATH"],
              !projectID.isEmpty,
              !anchorObjectID.isEmpty
        else {
            throw XCTSkip("Set KSHIFT_PIPELINE_LIVE_PROJECT_ID and the standard TLS fixture environment.")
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

        let snapshot = try await client.deliveryPipeline(
            projectID: projectID,
            anchorObjectID: anchorObjectID,
            rulesetVersion: environment["KSHIFT_PIPELINE_RULESET_VERSION"] ?? "1"
        )

        XCTAssertEqual(snapshot.projectID, projectID)
        XCTAssertEqual(snapshot.anchorObjectID, anchorObjectID)
        XCTAssertEqual(snapshot.stages.count, 11)
        XCTAssertEqual(snapshot.nodes.count, 15)
        XCTAssertEqual(snapshot.allRules.count, 43)
        XCTAssertFalse(snapshot.factsSources.isEmpty)
        XCTAssertTrue(snapshot.factsSources.allSatisfy { $0.projectionRevision > 0 })
        XCTAssertEqual(snapshot.graph.anchorObjectID, anchorObjectID)
        XCTAssertTrue(snapshot.resultVersion.hasPrefix("sha256:"))
        XCTAssertEqual(snapshot.resultSHA256.data.count, 32)
    }
}
