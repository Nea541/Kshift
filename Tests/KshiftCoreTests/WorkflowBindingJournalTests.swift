import Foundation
import KshiftPresentation
import Testing

struct WorkflowBindingJournalTests {
    private struct Commit: Decodable { let preview: WorkflowBindingPreview }
    private struct Reply: Decodable { let receipt: WorkflowBindingReceipt }
    private let original = String(repeating: "a", count: 64)
    private let nextOperator = String(repeating: "b", count: 64)

    private func fixture(_ file: String) throws -> Data {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { root.deleteLastPathComponent() }
        return try Data(contentsOf: root.appendingPathComponent("capabilities/fixtures/\(file).json"))
    }

    @Test func confirmedEnvelopeSurvivesOwnerChangeAndOnlyExactReceiptResolvesIt() throws {
        let preview = try JSONDecoder().decode(Commit.self, from: fixture("workflow.binding.commit.ffi.input")).preview
        let receiptBytes = try fixture("workflow.binding.commit.ffi.output")
        let receipt = try JSONDecoder().decode(Reply.self, from: receiptBytes).receipt
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let project = preview.command.project_id
        let journal = try #require(WorkflowBindingJournal(scope: "fixture-tls", project: project, directory: tmp))
        #expect(try !journal.hasPending())
        try journal.save(preview, session: original)
        let reopened = try #require(WorkflowBindingJournal(scope: "fixture-tls", project: project, directory: tmp))
        #expect(try reopened.hasPending())
        #expect(try reopened.load(session: nextOperator) == nil)
        #expect(throws: (any Error).self) { try reopened.save(preview, session: nextOperator) }
        #expect(try !reopened.resolve(.success(receipt), for: preview, session: nextOperator, recovering: true))
        for denial in ["permission_denied", "binding_preview_expired", "invalid_binding_preview", "receipt_not_found"] {
            #expect(try !reopened.resolve(.failure(.rejected(denial)), for: preview, session: original, recovering: true))
            #expect(try reopened.load(session: original) == preview)
        }
        for field in [preview.actor_id, preview.gui_session_id, preview.workflow_id, preview.command.command_id] {
            let mismatched = String(decoding: receiptBytes, as: UTF8.self)
                .replacingOccurrences(of: field, with: UUID().uuidString.lowercased())
            let wrong = try JSONDecoder().decode(Reply.self, from: Data(mismatched.utf8)).receipt
            #expect(try !reopened.resolve(.success(wrong), for: preview, session: original, recovering: true))
            #expect(try reopened.load(session: original) == preview)
        }
        let otherServer = try #require(WorkflowBindingJournal(scope: "other-tls", project: project, directory: tmp))
        #expect(try !otherServer.hasPending())
        #expect(try reopened.resolve(.success(receipt), for: preview, session: original, recovering: true))
        #expect(try !journal.hasPending())
    }
}
