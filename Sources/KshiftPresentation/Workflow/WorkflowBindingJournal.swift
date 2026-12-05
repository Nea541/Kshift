import CryptoKit
import Darwin
import Foundation

/// Durable identity for an explicitly confirmed command. The server/project
/// path is a single pending slot, not the authority to reconcile its contents.
/// The signed preview identifies its actor, GUI session, workflow and command;
/// the separate operator credential is never persisted here.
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

    private struct Record: Codable {
        let preview: WorkflowBindingPreview
        let sessionFingerprint: Data
    }

    public func hasPending() throws -> Bool { try read() != nil }

    /// A new operator cannot open another session's envelope in the app. Core
    /// separately checks the authenticated actor and non-secret session ID.
    public func load(session: String) throws -> WorkflowBindingPreview? {
        guard let saved = try read(), saved.sessionFingerprint == fingerprint(session) else { return nil }
        return saved.preview
    }

    public func save(_ preview: WorkflowBindingPreview, session: String) throws {
        guard preview.command.project_id == project, preview.matches(preview.command) else { throw CocoaError(.fileWriteInvalidFileName) }
        let record = Record(preview: preview, sessionFingerprint: fingerprint(session))
        try withSlotLock {
            let fs = FileManager.default
            let staged = root.appendingPathComponent(UUID().uuidString)
            defer { try? fs.removeItem(at: staged) }
            try JSONEncoder().encode(record).write(to: staged, options: .withoutOverwriting)
            try fs.setAttributes([.posixPermissions: 0o600], ofItemAtPath: staged.path)
            try fs.linkItem(at: staged, to: entry)
        }
    }

    private func read() throws -> Record? {
        do {
            let data = try Data(contentsOf: entry)
            let saved = try JSONDecoder().decode(Record.self, from: data)
            let preview = saved.preview
            guard preview.command.project_id == project, preview.matches(preview.command),
                  saved.sessionFingerprint.count == 32 else { throw CocoaError(.fileReadCorruptFile) }
            return saved
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    private func fingerprint(_ session: String) -> Data {
        // Domain-separated local comparison value, not the server's token digest.
        Data(SHA256.hash(data: Data(("kshift.workflow-binding.journal.v1\0" + session).utf8)))
    }

    /// Once an ACK is uncertain, only a matching committed or terminal receipt can resolve the slot.
    /// A later rejection proves nothing about an earlier dispatch.
    public func resolve(
        _ outcome: Result<WorkflowBindingCommitOutcome, WorkflowBindingFailure>,
        for expected: WorkflowBindingPreview,
        session: String,
        recovering: Bool
    ) throws -> Bool {
        switch outcome {
        case let .success(.committed(receipt)):
            guard receipt.matches(expected) else { return false }
        case let .success(.closedUncommitted(closed)):
            guard recovering, closed.matches(expected) else { return false }
        case .failure(.rejected) where !recovering:
            break
        case .failure:
            return false
        }
        return try withSlotLock {
            // An older window may finish after a newer command acquired the
            // same slot. Compare and remove under the same interprocess lock.
            guard let saved = try read() else { return true }
            guard saved.preview == expected, saved.sessionFingerprint == fingerprint(session) else { return false }
            try FileManager.default.removeItem(at: entry)
            return true
        }
    }

    private func withSlotLock<T>(_ operation: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let lockPath = entry.appendingPathExtension("lock").path
        var fd: Int32
        repeat {
            // O_EXLOCK takes a BSD advisory lock as part of opening the file.
            fd = Darwin.open(lockPath, O_CREAT | O_RDWR | O_NOFOLLOW | O_EXLOCK, S_IRUSR | S_IWUSR)
        } while fd < 0 && errno == EINTR
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { _ = Darwin.close(fd) }
        return try operation()
    }
}
