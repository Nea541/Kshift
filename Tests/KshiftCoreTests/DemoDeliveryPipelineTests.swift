import Foundation
import KshiftPresentation
import XCTest
@testable import KshiftCore

final class DemoDeliveryPipelineTests: XCTestCase {
    func testDemoClientProvidesStatusWorkflowForDiscussionIssueAndPR() async throws {
        let client = DemoKshiftClient()
        let expectations: [(anchor: String, node: String, stage: String, status: WorkItemStatus)] = [
            ("projection-discussion-211", "requirements_review", "requirements_review", .review),
            ("projection-issue-224", "issue_ticket", "issue_work", .inProgress),
            ("projection-pull-239", "merge", "merge", .done),
        ]

        for expectation in expectations {
            let snapshot = try await client.deliveryPipeline(
                projectID: "project-focus",
                anchorObjectID: expectation.anchor,
                rulesetVersion: nil
            )

            XCTAssertEqual(snapshot.projectID, "project-focus")
            XCTAssertEqual(snapshot.anchorObjectID, expectation.anchor)
            XCTAssertEqual(snapshot.graph.anchorObjectID, expectation.anchor)
            XCTAssertEqual(snapshot.effectiveNodeID, expectation.node)
            XCTAssertEqual(snapshot.effectiveStageID, expectation.stage)
            XCTAssertEqual(snapshot.stages.count, 11)
            XCTAssertEqual(snapshot.nodes.count, 15)
            XCTAssertNotNil(snapshot.template?.pin)
            XCTAssertNotNil(snapshot.ruleset)
            XCTAssertFalse(snapshot.factsSources.isEmpty)
            XCTAssertGreaterThan(snapshot.allRules.count, 20)
            XCTAssertFalse(snapshot.resultVersion.isEmpty)
            XCTAssertNotNil(snapshot.node(id: "requirements_intake"))
            XCTAssertNotNil(snapshot.node(id: "issue_ticket"))
            XCTAssertNotNil(snapshot.node(id: "pr_review"))

            if expectation.status == .review {
                XCTAssertEqual(snapshot.compliance, .blocked)
                XCTAssertEqual(snapshot.node(id: expectation.node)?.state, .blocked)
                XCTAssertFalse(snapshot.blockers.isEmpty)
                XCTAssertFalse(snapshot.nextConditions.isEmpty)
            }
            if expectation.status == .done {
                XCTAssertEqual(snapshot.compliance, .compliant)
                XCTAssertTrue(snapshot.blockers.isEmpty)
                XCTAssertTrue(snapshot.nextConditions.isEmpty)
            }

            let encoded = try JSONEncoder().encode(snapshot)
            let decoded = try JSONDecoder().decode(DeliveryPipelineSnapshot.self, from: encoded)
            XCTAssertEqual(decoded, snapshot)
        }
    }

    func testDemoProviderAcceptsLockedRulesetAndRejectsUnknownRuleset() async throws {
        let client = DemoKshiftClient()
        let first = try await client.deliveryPipeline(
            projectID: "project-focus",
            anchorObjectID: "projection-discussion-211",
            rulesetVersion: nil
        )
        let refreshed = try await client.deliveryPipeline(
            projectID: "project-focus",
            anchorObjectID: "projection-discussion-211",
            rulesetVersion: "1"
        )
        XCTAssertEqual(refreshed, first)

        do {
            _ = try await client.deliveryPipeline(
                projectID: "project-focus",
                anchorObjectID: "projection-discussion-211",
                rulesetVersion: "2"
            )
            XCTFail("Expected unsupported ruleset error")
        } catch let error as DeliveryPipelineError {
            guard case .unsupportedRuleset = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testDemoProviderRejectsUnknownAnchorAndNonWorkflowKind() async {
        let client = DemoKshiftClient()
        for anchor in ["projection-missing", "projection-commit-dd121bf"] {
            do {
                _ = try await client.deliveryPipeline(
                    projectID: "project-focus",
                    anchorObjectID: anchor,
                    rulesetVersion: nil
                )
                XCTFail("Expected invalid anchor for \(anchor)")
            } catch let error as DeliveryPipelineError {
                guard case .invalidAnchor = error else {
                    return XCTFail("Unexpected error for \(anchor): \(error)")
                }
            } catch {
                XCTFail("Unexpected error for \(anchor): \(error)")
            }
        }
    }
}
