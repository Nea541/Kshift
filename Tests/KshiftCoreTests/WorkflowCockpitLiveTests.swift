import Foundation
import KshiftCore
import KshiftPresentation
import XCTest

final class WorkflowCockpitLiveTests: XCTestCase {
    private struct Fixture: Decodable {
        let endpoint: String
        let projectID: String
        let workflowID: UUID
        let emptyProjectID: String
    }

    func testPreviewExecuteConflictAndProviderReadOverTLS() async throws {
        guard let path = ProcessInfo.processInfo.environment["KSHIFT_WORKFLOW_FIXTURE_PATH"] else {
            throw XCTSkip("Requires the dedicated local PostgreSQL/TLS WorkflowService fixture")
        }
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let ca = try Data(contentsOf: root.appending(path: "fixtures/tls/ca.pem"))
        func connect(_ token: String) -> any WorkflowCockpitLiveBoundary {
            RustClient(endpoint: fixture.endpoint, caPEM: ca, token: token, deadlineMilliseconds: 8_000,
                       environment: ["KSHIFT_TLS_DOMAIN": "localhost"])
                .workflowCockpit(projectID: fixture.projectID, workflowID: fixture.workflowID)
        }
        let executing = connect("workflow-owner")
        let racing = connect("workflow-owner")
        let denied = connect("workflow-unassigned")
        let readOnly = KshiftClientFactory.makeDefault(environment: [
            "KSHIFT_ENDPOINT": fixture.endpoint, "KSHIFT_CA_PEM": String(decoding: ca, as: UTF8.self),
            "KSHIFT_TLS_DOMAIN": "localhost", "KSHIFT_TOKEN": "workflow-owner",
        ]) as? any WorkflowCockpitReadProviding
        let reader = try XCTUnwrap(readOnly)
        let read = reader.readOnlyWorkflowCockpit(projectID: fixture.projectID, workflowID: fixture.workflowID)
        XCTAssertFalse(read is any WorkflowCockpitLiveBoundary)
        let initial = try await read.load()
        XCTAssertTrue(initial.nodes.allSatisfy { if case .none = $0.action { return true }; return false })
        let wrongProject = reader.readOnlyWorkflowCockpit(projectID: fixture.emptyProjectID, workflowID: fixture.workflowID)
        do {
            _ = try await wrongProject.load()
            XCTFail("A Workflow ID from another project must never load or fall back to demo")
        } catch let error as WorkflowCockpitError {
            guard case let .unavailable(message) = error else { return XCTFail("Expected a visible load error, got \(error)") }
            XCTAssertFalse(message.isEmpty)
        }
        _ = try await executing.load()
        XCTAssertEqual(initial.revision, 5)
        XCTAssertEqual(initial.activeStage, .review)
        XCTAssertEqual(initial.targetPlatforms, ["ios", "macos"])
        XCTAssertEqual(initial.node(for: .solution)?.railState, .locked)
        let review = try XCTUnwrap(initial.node(for: .review))
        XCTAssertEqual(review.items.count, 7)
        XCTAssertEqual(Set(review.gateExplanations), Set([
            "现状与基线", "效率与收益", "市场与竞品", "体验目标", "Demo 原型", "预期效果 Baseline", "净收益与取舍",
        ].map { "\($0)：通过 · passed" }))
        XCTAssertEqual(initial.baselineSummary, "Baseline：草稿")
        XCTAssertEqual(initial.events.filter { $0.kind == .lifecycle }.count, 5)
        XCTAssertEqual(initial.latestWriteback?.title, "尚无交付回执")
        XCTAssertTrue(initial.latestWriteback?.detail.contains("不会重发写回") == true)
        let reference = try XCTUnwrap(review.sourceReferences.first)
        let provider = await read.readSource(reference)
        let document = try XCTUnwrap(provider.state.document, "Expected real GitHub projection fixture, got \(provider.state)")
        XCTAssertTrue(provider.metadata.contains("观察版本：source-v1"))
        XCTAssertEqual(document.body.author, "fixture-author")
        XCTAssertEqual(document.comments.map(\.text), ["Provider comment in stored order."])

        let action = WorkflowActionRequest(actionID: "3:0", expectedRevision: initial.revision)
        _ = try await denied.load()
        let unauthorized = try await denied.preview(action, reason: nil)
        XCTAssertFalse(unauthorized.allowed)
        XCTAssertTrue(unauthorized.reasons.contains { $0.contains("当前角色") })
        do {
            try await denied.execute(unauthorized)
            XCTFail("Denied Preview must not yield an executable command")
        } catch WorkflowCockpitError.denied { }
        do {
            _ = try await executing.preview(.init(actionID: "1:0", expectedRevision: initial.revision), reason: nil)
            XCTFail("A start edge cannot be selected from the pending-verification state")
        } catch WorkflowCockpitError.denied { }

        let preview = try await executing.preview(action, reason: nil)
        let unchanged = try await racing.load()
        XCTAssertEqual(unchanged.revision, initial.revision, "Preview cannot advance the workflow")
        XCTAssertTrue(preview.allowed)
        XCTAssertTrue(preview.impacts.contains { $0.contains("解锁：方案确认") })
        XCTAssertTrue(preview.impacts.contains { $0.contains("Baseline") })
        let stale = try await racing.preview(action, reason: nil)
        XCTAssertTrue(stale.allowed)
        try await executing.execute(preview)
        do {
            try await racing.execute(stale)
            XCTFail("A stale confirmation must be rejected")
        } catch WorkflowCockpitError.conflict(let revision) {
            XCTAssertEqual(revision, 6)
        }
        let reloaded = try await racing.load()
        XCTAssertEqual(reloaded.revision, 6)
        XCTAssertEqual(reloaded.activeStage, .solution)
        XCTAssertEqual(reloaded.node(for: .review)?.railState, .completed)
        XCTAssertEqual(reloaded.node(for: .solution)?.items.count, 7)
        XCTAssertTrue(reloaded.baselineSummary?.contains("已锁定") == true)
        XCTAssertTrue(reloaded.baselineSummary?.contains("v1") == true)
        XCTAssertEqual(reloaded.events.filter { $0.kind == .lifecycle }.count, 6)
        XCTAssertEqual(reloaded.latestWriteback?.stage, .review)
        print("PASS Swift → C ABI → TLS → PostgreSQL: preview r5; confirmed r6; competing Execute rejected; reopened history and original source verified")
    }
}
