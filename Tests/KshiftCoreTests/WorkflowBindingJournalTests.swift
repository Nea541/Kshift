import Foundation
import KshiftPresentation
import Testing

struct WorkflowBindingJournalTests {
    private struct Commit: Decodable { let preview: WorkflowBindingPreview }

    @Test func confirmedEnvelopeSurvivesReopenWithoutReplacingPendingCommand() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("capabilities/fixtures/workflow.binding.commit.ffi.input.json")
        let preview = try JSONDecoder().decode(Commit.self, from: Data(contentsOf: file)).preview
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let project = preview.command.project_id
        let journal = try #require(WorkflowBindingJournal(scope: "fixture-tls", project: project, directory: tmp))
        #expect(try journal.load() == nil)
        #expect(preview.matches(preview.command))
        try journal.save(preview)
        #expect(throws: (any Error).self) { try journal.save(preview) }
        let reopened = try #require(WorkflowBindingJournal(scope: "fixture-tls", project: project, directory: tmp))
        #expect(try reopened.load() == preview)
        let otherServer = try #require(WorkflowBindingJournal(scope: "other-tls", project: project, directory: tmp))
        #expect(try otherServer.load() == nil)
        try reopened.clear()
        #expect(try journal.load() == nil)
    }
}
