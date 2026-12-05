import Foundation

public protocol WorkflowRepositoryBindingProviding: Sendable {
    var workflowBindingServerScope: String? { get }
    func workflowBindingSources(project: String, page: String?, session: String) async throws -> WorkflowBindingPage
    func previewWorkflowBinding(_ command: WorkflowBindingCommand, session: String) async throws -> WorkflowBindingPreview
    func commitWorkflowBinding(_ preview: WorkflowBindingPreview, session: String, reconcileExpired: Bool) async throws -> WorkflowBindingCommitOutcome
}

public struct WorkflowBindingRepository: Codable, Equatable, Sendable {
    public let binding_id: String
    public let repository_uuid: String
    public let repository_name: String
    public let binding_version: UInt64
}

public struct WorkflowBindingDiscussion: Codable, Equatable, Identifiable, Sendable {
    public let object_id: String
    public let external_object_id: String
    public let title: String
    public let source_version: String
    public let freshness: Int
    public let observed_at_unix_seconds: Int64
    public let source_url: String
    public var id: String { object_id }
    public var isFresh: Bool { freshness == 2 && !source_version.isEmpty }
    public var label: String { title.isEmpty ? external_object_id : title }
}

public struct WorkflowBindingPage: Decodable, Sendable {
    public let repository: WorkflowBindingRepository
    public let discussions: [WorkflowBindingDiscussion]
    public let next_page_token: String?
}

public struct WorkflowBindingCommand: Codable, Equatable, Sendable {
    public let project_id: String
    public let binding_id: String
    public let object_id: String
    public let expected_source_version: String
    public let command_id: String

    public init(project: String, repository: WorkflowBindingRepository, discussion: WorkflowBindingDiscussion) {
        project_id = project
        binding_id = repository.binding_id
        object_id = discussion.object_id
        expected_source_version = discussion.source_version
        command_id = UUID().uuidString.lowercased()
    }
}

public struct WorkflowBindingPreview: Codable, Equatable, Sendable {
    public let command: WorkflowBindingCommand
    public let repository: WorkflowBindingRepository
    public let discussion: WorkflowBindingDiscussion
    public let repository_access: Int
    public let actor_id: String
    public let gui_session_id: String
    public let workflow_id: String
    public let expires_at_unix_seconds: Int64
    public let signature: String
    public let impact: String

    public func matches(_ request: WorkflowBindingCommand) -> Bool {
        command == request && repository.binding_id == request.binding_id &&
            discussion.object_id == request.object_id && discussion.source_version == request.expected_source_version &&
            discussion.isFresh && (2...4).contains(repository_access) &&
            UUID(uuidString: workflow_id) != nil && UUID(uuidString: actor_id) != nil &&
            UUID(uuidString: gui_session_id) != nil && UUID(uuidString: command.command_id) != nil &&
            !signature.isEmpty && ["register_workflow_requirements_intake_only", "bind_existing_workflow_preserve_state"].contains(impact)
    }

    public var bindsExistingWorkflow: Bool { impact == "bind_existing_workflow_preserve_state" }

    public var repositoryAccessLabel: String {
        switch repository_access {
        case 2: "读取"
        case 3: "读写"
        case 4: "管理员"
        default: "未知"
        }
    }
}

public struct WorkflowBindingReceipt: Decodable, Sendable {
    public let receipt_id: String
    public let project_id: String
    public let workflow_id: String
    public let command_id: String
    public let actor_id: String
    public let gui_session_id: String
    public let repository: WorkflowBindingRepository
    public let discussion: WorkflowBindingDiscussion
    public let bound_at_unix_seconds: Int64

    public func matches(_ preview: WorkflowBindingPreview) -> Bool {
        UUID(uuidString: receipt_id) != nil && workflow_id == preview.workflow_id &&
            actor_id == preview.actor_id && gui_session_id == preview.gui_session_id &&
            command_id == preview.command.command_id &&
            project_id == preview.command.project_id && repository == preview.repository &&
            discussion.object_id == preview.discussion.object_id &&
            discussion.external_object_id == preview.discussion.external_object_id &&
            discussion.source_version == preview.discussion.source_version && bound_at_unix_seconds > 0
    }
}

public struct WorkflowBindingClosedUncommitted: Decodable, Sendable {
    public let terminal_id: String
    public let project_id: String
    public let workflow_id: String
    public let command_id: String
    public let actor_id: String
    public let gui_session_id: String
    public let closed_at_unix_seconds: Int64

    public func matches(_ preview: WorkflowBindingPreview) -> Bool {
        UUID(uuidString: terminal_id) != nil && project_id == preview.command.project_id &&
            workflow_id == preview.workflow_id && command_id == preview.command.command_id &&
            actor_id == preview.actor_id && gui_session_id == preview.gui_session_id &&
            closed_at_unix_seconds >= preview.expires_at_unix_seconds
    }
}

public enum WorkflowBindingCommitOutcome: Sendable {
    case committed(WorkflowBindingReceipt)
    case closedUncommitted(WorkflowBindingClosedUncommitted)
}

public enum WorkflowBindingFailure: LocalizedError, Sendable {
    case rejected(String)
    case recoveryPending
    case unresolved

    public var errorDescription: String? {
        switch self {
        case let .rejected(message): message
        case .recoveryPending: "目前尚无回执，原命令仍有效。请等待预览过期后重新核对。"
        case .unresolved: "提交结果未知。请使用原操作者和原绑定会话恢复同一命令；不要重新创建绑定。"
        }
    }
}
