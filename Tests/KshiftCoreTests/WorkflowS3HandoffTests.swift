import Foundation
import XCTest
@testable import KshiftCore

final class WorkflowS3HandoffTests: XCTestCase {
    func testDraftParsingRejectsDuplicateAndConfirmationKeys() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("schemas/examples/workflow-transition-draft.v1.example.json")
        let valid = try String(contentsOf: fixture, encoding: .utf8)
        XCTAssertEqual(try RustWorkflowS3Handoff.decodeDraft(valid).transition.source.stage, 1)
        for mutation in [
            valid.replacingOccurrences(of: "\"schema_version\": 1", with: "\"schema_version\": 1, \"schema_versio\\u006e\": 1"),
            valid.replacingOccurrences(of: "\"schema_version\": 1", with: "\"schema_version\": 1, \"confirmed\": true"),
            valid.replacingOccurrences(of: "\"expected_revision\": \"0\"", with: "\"expected_revision\": \"01\""),
            valid.replacingOccurrences(of: "\"action\": 1", with: "\"action\": 2"),
            valid.replacingOccurrences(of: "\"stage\": 1", with: "\"stage\": 6"),
        ] {
            XCTAssertThrowsError(try RustWorkflowS3Handoff.decodeDraft(mutation))
        }
    }
}
