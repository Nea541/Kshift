import CryptoKit
import Foundation

/// Durable identity for an explicitly confirmed command. A preview signature
/// cannot submit on its own. Never persist the separate operator credential.
public struct WorkflowBindingJournal: Sendable {
    private let project: String
    private let root: URL
    private let entry: URL

    public init?(scope: String, project: String, directory: URL? = nil) {
        guard let directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Kshift/WorkflowBindingRecovery", isDirectory: true) else { return nil }
        self.project = project
        root = directory
        let key = SHA256.hash(data: Data("\(scope)|\(project)".utf8))
        entry = root.appendingPathComponent(key.map { String(format: "%02x", $0) }.joined())
    }

    public func load() throws -> WorkflowBindingPreview? {
        do {
            let data = try Data(contentsOf: entry)
            let saved = try JSONDecoder().decode(WorkflowBindingPreview.self, from: data)
            guard saved.command.project_id == project, saved.matches(saved.command) else { throw CocoaError(.fileReadCorruptFile) }
            return saved
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    public func save(_ preview: WorkflowBindingPreview) throws {
        guard preview.command.project_id == project, preview.matches(preview.command) else { throw CocoaError(.fileWriteInvalidFileName) }
        let fs = FileManager.default
        try fs.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let staged = root.appendingPathComponent(UUID().uuidString)
        defer { try? fs.removeItem(at: staged) }
        try JSONEncoder().encode(preview).write(to: staged, options: .withoutOverwriting)
        try fs.setAttributes([.posixPermissions: 0o600], ofItemAtPath: staged.path)
        // Publish a complete record without replacing another process's pending command.
        try fs.linkItem(at: staged, to: entry)
    }

    public func clear() throws { try FileManager.default.removeItem(at: entry) }
}
