import Foundation
import KshiftPresentation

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

extension WorkflowS3HandoffTests {
    func testLostAcknowledgmentKeepsExactEnvelopeAcrossAdapterRestart() async throws {
        let storage = RecoveryFixture()
        let transport = RecoveryTransport(commitsOnFirstSend: true)
        let journal = try sampleJournal()
        let first = RustWorkflowS3Handoff(client: RustClient(environment: [:]), key: storage, sendCommit: transport.send)
        do {
            _ = try await first.submit(journal)
            XCTFail("A lost ACK cannot look like commit success")
        } catch WorkflowS3Error.awaitingReceipt {}
        let saved = try await storage.loadRecovery()
        XCTAssertNotNil(saved)
        let restarted = RustWorkflowS3Handoff(client: RustClient(environment: [:]), key: storage, sendCommit: transport.send)
        let receipt = try await restarted.recoverReceipt()
        XCTAssertTrue(receipt.contains("转换已提交"))
        let remaining = try await storage.loadRecovery()
        XCTAssertNil(remaining)
        let calls = await transport.calls
        XCTAssertEqual(calls.map(\.recover_only), [false, true])
        try assertSameEnvelope(calls)
    }

    func testNeverDeliveredStaysPendingUntilExactExpiredNoncommit() async throws {
        let storage = RecoveryFixture()
        let transport = RecoveryTransport(commitsOnFirstSend: false)
        let journal = try sampleJournal()
        let first = RustWorkflowS3Handoff(client: RustClient(environment: [:]), key: storage, sendCommit: transport.send)
        do {
            _ = try await first.submit(journal)
            XCTFail("An undelivered submit cannot look like success")
        } catch WorkflowS3Error.awaitingReceipt {}
        let restarted = RustWorkflowS3Handoff(client: RustClient(environment: [:]), key: storage, sendCommit: transport.send)
        do {
            _ = try await restarted.recoverReceipt()
            XCTFail("A missing receipt must stay pending")
        } catch WorkflowS3Error.missingReceipt {}
        let stillPending = try await storage.loadRecovery()
        XCTAssertNotNil(stillPending)
        do {
            _ = try await restarted.submit(journal)
            XCTFail("A pending item must not be overwritten or sent again")
        } catch WorkflowS3Error.awaitingReceipt {}
        await transport.expire()
        let terminal = try await restarted.recoverReceipt()
        XCTAssertTrue(terminal.contains("不要更换 command ID"))
        let stored = try await storage.loadRecovery()
        XCTAssertNil(stored)
        let calls = await transport.calls
        XCTAssertEqual(calls.map(\.recover_only), [false, true, true])
        try assertSameEnvelope(calls)
    }

    private func sampleJournal() throws -> RustWorkflowS3Handoff.Journal {
        let cmd = try RustWorkflowS3Handoff.decodeDraft("""
        {"schema_version":1,"selector":{"project_id":"11111111-1111-4111-8111-111111111111","workflow_id":"22222222-2222-4222-8222-222222222222"},"transition":{"client_id":"33333333-3333-4333-8333-333333333333","command_id":"44444444-4444-4444-8444-444444444444","expected_revision":"0","source":{"stage":1,"attempt":"1"},"action":1}}
        """)
        return .init(actor: "test-actor", submission: .init(
            preview: .init(selector: cmd.selector, transition: cmd.transition,
                           session: .init(credential_id: "test-credential", session_id: "original-session")),
            challenge_id: "test-challenge", signature_der: [7], confirmation_ticket: [8], impact_sha256: [9], recover_only: false))
    }

    private func assertSameEnvelope(_ calls: [RustWorkflowS3Handoff.Commit]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let original = try encoder.encode(XCTUnwrap(calls.first))
        for var call in calls.dropFirst() {
            call.recover_only = false
            XCTAssertEqual(try encoder.encode(call), original)
        }
    }
}

// Test doubles cannot sign or register. Only protected-storage lifecycle and
// receipt mapping are simulated; the production key is never exercised here.
private actor RecoveryFixture: WorkflowS3Key {
    private var stored: Data?
    func loadRecovery() async throws -> Data? { stored }
    func saveRecovery(_ envelope: Data) async throws {
        guard stored == nil else { throw WorkflowS3Error.awaitingReceipt }
        stored = envelope
    }
    func removeRecovery(_ envelope: Data) async throws { if stored == envelope { stored = nil } }
    func publicEnrollment(project: String, createIfMissing: Bool) async throws -> WorkflowS3Enrollment { throw WorkflowS3Error.keyUnavailable }
    func sign(project: String, message: Data) async throws -> Data { throw WorkflowS3Error.keyUnavailable }
}

private actor RecoveryTransport {
    let commitsOnFirstSend: Bool
    var calls: [RustWorkflowS3Handoff.Commit] = []
    private var expired = false
    init(commitsOnFirstSend: Bool) { self.commitsOnFirstSend = commitsOnFirstSend }
    func expire() { expired = true }
    func send(_ request: RustWorkflowS3Handoff.Commit) async throws -> WorkflowWire.ExecuteReply {
        calls.append(request)
        guard request.recover_only else { throw WorkflowS3Error.awaitingReceipt }
        guard commitsOnFirstSend || expired else { throw WorkflowS3Error.missingReceipt }
        let record = commitsOnFirstSend ? """
        ,"record":{"event_id":"77777777-7777-4777-8777-777777777777","revision":1}
        """ : ""
        let reason = commitsOnFirstSend ? "[]" : "[\"s3_not_committed_expired\"]"
        return try JSONDecoder().decode(WorkflowWire.ExecuteReply.self, from: Data("""
        {"decision":{"allowed":\(commitsOnFirstSend),"current_revision":0,"reasons":\(reason),"gates":[]}\(record)}
        """.utf8))
    }
}
