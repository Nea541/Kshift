import Foundation
import KshiftFFI
import KshiftPresentation

extension RustClient {
    public func workflowS3Handoff(key: any WorkflowS3Key) -> any WorkflowS3Boundary {
        RustWorkflowS3Handoff(client: self, key: key)
    }
}

actor RustWorkflowS3Handoff: WorkflowS3Boundary {
    struct Session: Codable, Sendable { let credential_id: String; let session_id: String }
    struct Preview: Codable, Sendable {
        let selector: WorkflowWire.Selector
        let transition: WorkflowWire.Command.Transition
        let session: Session
    }
    private struct Impact: Decodable, Sendable {
        let decision: WorkflowWire.Decision
        let actor_id: String
        let role: Int
        let project_role: String
        let discussion: WorkflowWire.Discussion?
        let discussion_source_version: String
        let binding_version: UInt64
        let baseline_version: UInt32
        let baseline_status: Int
    }
    private struct PreviewReply: Decodable, Sendable {
        let impact: Impact; let impact_sha256: [UInt8]; let confirmation_ticket: [UInt8]; let signing_message: [UInt8]
    }
    private struct Reviewed: Sendable {
        let preview: Preview; let impact: [UInt8]; let ticket: [UInt8]; let message: [UInt8]; let actor: String
    }
    private struct ChallengeQuery: Encodable, Sendable {
        let preview: Preview; let impact_sha256: [UInt8]; let confirmation_ticket: [UInt8]; let signature_der: [UInt8]
    }
    private struct Challenge: Decodable, Sendable { let challenge_id: String; let signing_message: [UInt8] }
    struct Commit: Codable, Sendable {
        let preview: Preview; let challenge_id: String; let signature_der: [UInt8]
        let confirmation_ticket: [UInt8]; let impact_sha256: [UInt8]; var recover_only: Bool
    }
    struct Journal: Codable, Sendable { let actor: String; let submission: Commit }
    typealias SendCommit = @Sendable (Commit) async throws -> WorkflowWire.ExecuteReply
    private struct DeliveryQuery: Encodable, Sendable { let selector: WorkflowWire.Selector; let writeback_event_id: String }
    private let client: RustClient
    private let key: any WorkflowS3Key
    private let sessionID = UUID().uuidString.lowercased()
    private var shown: Reviewed?
    private let sendCommit: SendCommit
    private var latest: (WorkflowWire.Selector, WorkflowWire.Receipt)?
    private var busy = false

    init(client: RustClient, key: any WorkflowS3Key, sendCommit: SendCommit? = nil) {
        self.client = client
        self.key = key
        self.sendCommit = sendCommit ?? { request in try await client.workflowRPC(.s3Commit, request) }
    }

    func enrollment(project: String) async throws -> WorkflowS3Enrollment {
        guard Self.uuid(project) else { throw WorkflowS3Error.draft }
        return try await key.publicEnrollment(project: project, createIfMissing: true)
    }

    func review(draft: String) async throws -> WorkflowS3Review {
        guard !busy else { throw WorkflowS3Error.awaitingReceipt }
        busy = true; shown = nil
        defer { busy = false }
        guard try await key.loadRecovery() == nil else { throw WorkflowS3Error.awaitingReceipt }
        let command = try Self.decodeDraft(draft)
        let enrollment = try await key.publicEnrollment(project: command.selector.project_id, createIfMissing: false)
        let preview = Preview(selector: command.selector, transition: command.transition,
                              session: .init(credential_id: enrollment.credentialID, session_id: sessionID))
        let reply: PreviewReply = try await client.workflowRPC(.s3Preview, preview)
        let impact = reply.impact
        guard impact.decision.allowed else { return .init(allowed: false, lines: impact.decision.reasons) }
        // Fail closed on impact shapes this first-release UI cannot faithfully render.
        guard let discussion = impact.discussion, let edge = impact.decision.edge,
              command.transition.source.stage == 1, edge.from == 1, edge.to == 2, edge.action == 1,
              edge.guards.isEmpty, edge.side_effects == [1], impact.decision.gates.isEmpty,
              impact.decision.destination == command.transition.source,
              impact.decision.unlock_successor == nil, impact.decision.rollback == nil,
              impact.decision.current_revision == command.transition.expected_revision,
              reply.impact_sha256.count == 32, reply.confirmation_ticket.count == 64,
              reply.signing_message.count == 32 else { throw WorkflowS3Error.noPreview }
        shown = Reviewed(preview: preview, impact: reply.impact_sha256, ticket: reply.confirmation_ticket, message: reply.signing_message, actor: impact.actor_id)
        return .init(allowed: true, lines: [
            "项目：\(preview.selector.project_id)", "工作流：\(preview.selector.workflow_id)",
            "命令：\(preview.transition.command_id) · r\(impact.decision.current_revision) · 尝试 \(preview.transition.source.attempt)",
            "操作者：\(impact.actor_id) · 项目权限 \(impact.project_role) · 工作流角色 \(impact.role)",
            "需求补充：未开始 → 进行中。无须通过额外门禁；不解锁下游。",
            "Baseline 不变（状态 \(impact.baseline_status)，版本 \(impact.baseline_version)）。",
            "将排队写回 Discussion \(discussion.external_object_id)（来源 \(impact.discussion_source_version)，绑定 \(discussion.binding_id) v\(impact.binding_version)）。",
            "执行说明：\(preview.transition.reason ?? "无")",
        ])
    }

    func confirm() async throws -> String {
        guard !busy, let shown else { throw WorkflowS3Error.noPreview }
        self.shown = nil; busy = true
        defer { busy = false }
        guard try await key.loadRecovery() == nil else { throw WorkflowS3Error.awaitingReceipt }
        let signature = try await key.sign(project: shown.preview.selector.project_id, message: Data(shown.message))
        try Task.checkCancellation()
        let challenge: Challenge = try await client.workflowRPC(.s3Challenge,
            ChallengeQuery(preview: shown.preview, impact_sha256: shown.impact,
                           confirmation_ticket: shown.ticket, signature_der: Array(signature)))
        guard challenge.signing_message == shown.message else { throw WorkflowS3Error.noPreview }
        try Task.checkCancellation()
        let submission = Commit(preview: shown.preview, challenge_id: challenge.challenge_id,
                                signature_der: Array(signature), confirmation_ticket: shown.ticket,
                                impact_sha256: shown.impact, recover_only: false)
        return try await submit(Journal(actor: shown.actor, submission: submission))
    }

    // Save before transport. A cancellation, crash, definitive-looking transport
    // error or lost response must not release the exact command on this device.
    func submit(_ journal: Journal) async throws -> String {
        let bytes = try JSONEncoder().encode(journal)
        try await key.saveRecovery(bytes)
        do {
            let response = try await sendCommit(journal.submission)
            return try await record(response, journal: journal, envelope: bytes)
        } catch {
            throw WorkflowS3Error.awaitingReceipt
        }
    }

    func recoverReceipt() async throws -> String {
        guard !busy else { throw WorkflowS3Error.awaitingReceipt }
        busy = true
        defer { busy = false }
        guard let bytes = try await key.loadRecovery() else { throw WorkflowS3Error.noReceipt }
        let journal = try JSONDecoder().decode(Journal.self, from: bytes)
        var submission = journal.submission
        submission.recover_only = true
        let reply: WorkflowWire.ExecuteReply
        do {
            reply = try await sendCommit(submission)
        } catch {
            throw WorkflowS3Error.missingReceipt
        }
        if !reply.decision.allowed && reply.record == nil && reply.decision.reasons == ["s3_not_committed_expired"] {
            try await key.removeRecovery(bytes)
            return "Core 已确认原命令未提交，且确认已过期。若仍需执行，请重新预检原命令；不要更换 command ID。"
        }
        return try await record(reply, journal: journal, envelope: bytes)
    }

    private func record(_ response: WorkflowWire.ExecuteReply, journal: Journal, envelope: Data) async throws -> String {
        guard response.decision.allowed, let receipt = response.record, Self.uuid(receipt.event_id),
              receipt.revision > 0, receipt.revision - 1 == journal.submission.preview.transition.expected_revision else {
            throw WorkflowS3Error.awaitingReceipt
        }
        try await key.removeRecovery(envelope)
        latest = (journal.submission.preview.selector, receipt)
        return "转换已提交：r\(receipt.revision) · \(receipt.event_id)。Discussion 写回独立处理。"
    }

    func delivery() async throws -> String {
        guard let (selector, receipt) = latest else { throw WorkflowS3Error.noReceipt }
        let response: WorkflowWire.Instance = try await client.workflowRPC(.instance, DeliveryQuery(selector: selector, writeback_event_id: receipt.event_id))
        guard let delivery = response.writeback_delivery, delivery.event_id == receipt.event_id else { throw WorkflowS3Error.noReceipt }
        return WorkflowLiveProjection.deliveryTitle(delivery.operation_state) + " · " + WorkflowLiveProjection.deliveryDetail(delivery)
    }

    private static func uuid(_ string: String) -> Bool {
        guard let value = UUID(uuidString: string) else { return false }
        return value.uuidString.lowercased() == string && string != "00000000-0000-0000-0000-000000000000"
    }

    static func decodeDraft(_ text: String) throws -> WorkflowWire.Command {
        let data = Data(text.utf8)
        guard data.count <= 8192 else { throw WorkflowS3Error.draft }
        var scanner = DraftKeys(bytes: Array(data))
        try scanner.check()
        guard let outer = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(outer.keys) == ["schema_version", "selector", "transition"],
              let version = outer["schema_version"] as? NSNumber, String(cString: version.objCType) != "c", version == 1,
              let selector = outer["selector"] as? [String: String], Set(selector.keys) == ["project_id", "workflow_id"],
              let project = selector["project_id"], let workflow = selector["workflow_id"], uuid(project), uuid(workflow),
              let t = outer["transition"] as? [String: Any],
              Set(t.keys).isSubset(of: ["client_id","command_id","expected_revision","source","action","reason"]),
              let client = t["client_id"] as? String, let command = t["command_id"] as? String, uuid(client), uuid(command),
              let revisionText = t["expected_revision"] as? String, let revision = Int(revisionText), revision >= 0, String(revision) == revisionText,
              let source = t["source"] as? [String: Any], Set(source.keys) == ["stage", "attempt"],
              let stage = source["stage"] as? NSNumber, String(cString: stage.objCType) != "c", stage == 1,
              let attemptText = source["attempt"] as? String, let attempt = UInt64(attemptText), attempt > 0, String(attempt) == attemptText,
              let action = t["action"] as? NSNumber, String(cString: action.objCType) != "c", action == 1 else { throw WorkflowS3Error.draft }
        let reason = t["reason"] as? String
        if t["reason"] != nil && !(reason.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.utf8.count <= 2048 && !$0.utf8.contains(0) } ?? false) {
            throw WorkflowS3Error.draft
        }
        return .init(selector: .init(project_id: project, workflow_id: workflow), transition: .init(client_id: client,
                     command_id: command, expected_revision: revision, source: .init(stage: 1, attempt: attempt), action: 1,
                     rollback_target: nil, reason: reason))
    }

    // JSONSerialization does not reject duplicate keys. Check decoded names first,
    // including escaped aliases; arrays are not a supported draft shape.
    private struct DraftKeys {
        let bytes: [UInt8]
        var offset = 0
        mutating func check() throws { try object(depth: 0); spaces(); guard offset == bytes.count else { throw WorkflowS3Error.draft } }
        var next: UInt8 { offset < bytes.count ? bytes[offset] : 0 }
        mutating func spaces() { while [9,10,13,32].contains(next) { offset += 1 } }
        mutating func take(_ byte: UInt8) throws { spaces(); guard next == byte else { throw WorkflowS3Error.draft }; offset += 1 }
        mutating func string() throws -> String {
            spaces(); let start = offset; try take(34)
            while offset < bytes.count {
                let c = next; offset += 1
                if c == 34 { return try JSONDecoder().decode(String.self, from: Data(bytes[start..<offset])) }
                if c == 92 { offset += 1 }
            }
            throw WorkflowS3Error.draft
        }
        mutating func object(depth: Int) throws {
            guard depth < 4 else { throw WorkflowS3Error.draft }
            try take(123); spaces()
            var names = Set<String>()
            while next != 125 {
                guard names.insert(try string()).inserted else { throw WorkflowS3Error.draft }
                try take(58); spaces()
                if next == 123 { try object(depth: depth + 1) }
                else if next == 34 { _ = try string() }
                else {
                    let start = offset
                    while (48...57).contains(next) { offset += 1 }
                    guard offset > start else { throw WorkflowS3Error.draft }
                }
                spaces()
                if next == 125 { break }
                try take(44)
            }
            try take(125)
        }
    }
}
