import Foundation

public protocol KshiftClientProtocol: Sendable {
    var actorID: String { get }
    func projects() async throws -> [ProjectSummary]
    func createProject(name: String, timeZone: String) async throws -> ProjectSummary
    func snapshot(projectID: String) async throws -> ProjectSnapshot
    func execute(projectID: String, envelope: CommandEnvelope) async throws -> CommandResponse

    func listWorkspaces() async throws -> [Workspace]
    func listWorkspaceProjects(workspaceID: String) async throws -> [ProjectSummary]
    func getWorkspaceSnapshot(workspaceID: String) async throws -> WorkspaceSnapshot
    func searchWorkspaceMemberCandidates(
        workspaceID: String,
        query: String,
        limit: UInt32?
    ) async throws -> [WorkspaceMemberCandidate]
    func executeWorkspaceCommand(
        _ request: WorkspaceCommandRequest
    ) async throws -> WorkspaceCommandResult
    func createWorkspaceInviteLink(
        _ request: WorkspaceInviteCreateRequest
    ) async throws -> WorkspaceInviteCreateResult
    func listWorkspaceInviteLinks(workspaceID: String) async throws -> [WorkspaceInviteLink]
    func revokeWorkspaceInviteLink(
        _ request: WorkspaceInviteRevokeRequest
    ) async throws -> WorkspaceInviteRevokeResult
    func acceptWorkspaceInviteLink(
        _ request: WorkspaceInviteAcceptRequest
    ) async throws -> WorkspaceInviteAcceptResult
    func signInWithApple(_ request: AppleSignInRequest) async throws -> AppleSignInResponse
    func createProject(
        name: String,
        timeZone: String,
        workspaceID: String
    ) async throws -> ProjectSummary
}

public extension KshiftClientProtocol {
    func createProject(name: String, timeZone: String) async throws -> ProjectSummary {
        _ = name
        _ = timeZone
        throw KshiftClientError.ffiUnavailable("Project creation is unavailable for this client.")
    }

    /// Compatibility projection for clients which predate the Workspace API.
    /// The returned Workspace is explicitly marked as a legacy shell so the UI
    /// never treats the locally supplied role as server authority.
    func listWorkspaces() async throws -> [Workspace] {
        [Workspace.legacyPersonal(actorID: actorID)]
    }

    /// Legacy fallback keeps the old project list available instead of
    /// silently clearing it when the server does not implement Workspace RPCs.
    func listWorkspaceProjects(workspaceID: String) async throws -> [ProjectSummary] {
        let legacy = try await projects()
        return legacy.filter { project in
            guard let projectWorkspaceID = project.workspaceID, !projectWorkspaceID.isEmpty else {
                return true
            }
            return projectWorkspaceID == workspaceID
        }
    }

    func getWorkspaceSnapshot(workspaceID: String) async throws -> WorkspaceSnapshot {
        _ = workspaceID
        throw KshiftClientError.ffiUnavailable("当前服务端不支持工作区详情。")
    }

    func searchWorkspaceMemberCandidates(
        workspaceID: String,
        query: String,
        limit: UInt32?
    ) async throws -> [WorkspaceMemberCandidate] {
        _ = workspaceID
        _ = query
        _ = limit
        throw KshiftClientError.ffiUnavailable("当前服务端不支持搜索工作区成员。")
    }

    func executeWorkspaceCommand(
        _ request: WorkspaceCommandRequest
    ) async throws -> WorkspaceCommandResult {
        _ = request
        throw KshiftClientError.ffiUnavailable("当前服务端不支持工作区管理操作。")
    }

    func createWorkspaceInviteLink(
        _ request: WorkspaceInviteCreateRequest
    ) async throws -> WorkspaceInviteCreateResult {
        _ = request
        throw KshiftClientError.ffiUnavailable("当前服务端不支持工作区邀请链接。")
    }

    func listWorkspaceInviteLinks(workspaceID: String) async throws -> [WorkspaceInviteLink] {
        _ = workspaceID
        throw KshiftClientError.ffiUnavailable("当前服务端不支持读取工作区邀请链接。")
    }

    func revokeWorkspaceInviteLink(
        _ request: WorkspaceInviteRevokeRequest
    ) async throws -> WorkspaceInviteRevokeResult {
        _ = request
        throw KshiftClientError.ffiUnavailable("当前服务端不支持撤销工作区邀请链接。")
    }

    func acceptWorkspaceInviteLink(
        _ request: WorkspaceInviteAcceptRequest
    ) async throws -> WorkspaceInviteAcceptResult {
        _ = request
        throw KshiftClientError.ffiUnavailable("当前服务端不支持接受工作区邀请。")
    }

    func signInWithApple(_ request: AppleSignInRequest) async throws -> AppleSignInResponse {
        _ = request
        throw KshiftClientError.ffiUnavailable("当前服务端不支持通过 Apple 登录。")
    }

    func createProject(
        name: String,
        timeZone: String,
        workspaceID: String
    ) async throws -> ProjectSummary {
        _ = name
        _ = timeZone
        _ = workspaceID
        throw KshiftClientError.ffiUnavailable("当前服务端不支持在指定工作区创建项目。")
    }
}

public struct KshiftRemoteError: Error, LocalizedError, Equatable, Sendable {
    public let code: String
    public let message: String
    public let retryable: Bool
    public let currentRevision: UInt64?
    public let entityID: String?
    public let entityVersion: UInt64?
    public let workspaceID: String?
    public let currentWorkspaceVersion: UInt64?
    public let workspaceInviteError: String?

    public init(
        code: String,
        message: String,
        retryable: Bool = false,
        currentRevision: UInt64? = nil,
        entityID: String? = nil,
        entityVersion: UInt64? = nil,
        workspaceID: String? = nil,
        currentWorkspaceVersion: UInt64? = nil,
        workspaceInviteError: String? = nil
    ) {
        self.code = code
        self.message = message
        self.retryable = retryable
        self.currentRevision = currentRevision
        self.entityID = entityID
        self.entityVersion = entityVersion
        self.workspaceID = workspaceID
        self.currentWorkspaceVersion = currentWorkspaceVersion
        self.workspaceInviteError = workspaceInviteError
    }

    public var isUnauthenticated: Bool {
        code == "unauthenticated" || code == "auth_required"
    }

    public var isPermissionDenied: Bool {
        code == "permission_denied" || code == "forbidden"
    }

    public var isWorkspaceConflict: Bool {
        if workspaceID != nil || currentWorkspaceVersion != nil { return true }
        return code == "workspace_conflict" || code == "conflict" || code == "aborted"
    }

    public var isFailedPrecondition: Bool {
        code == "failed_precondition" || code == "invalid_state"
    }

    public var isInvalidArgument: Bool {
        code == "invalid_argument" || code == "invalid_input"
    }

    public var errorDescription: String? {
        switch code {
        case "unauthenticated", "auth_required":
            return "登录已失效，请重新认证后重试。\(message.isEmpty ? "" : "（\(message)）")"
        case "permission_denied", "forbidden":
            return "权限不足：\(message.isEmpty ? "服务端拒绝了此操作。" : message)"
        case "workspace_invite":
            switch workspaceInviteError {
            case "expired": return "邀请链接已过期。"
            case "revoked": return "邀请链接已撤销。"
            case "already_accepted": return "邀请链接已被接受。"
            case "role_forbidden": return "当前角色不能生成或管理该邀请链接。"
            case "workspace_not_found", "not_found": return "邀请链接无效或不存在。"
            default: return "邀请链接操作失败：\(message.isEmpty ? "请稍后重试。" : message)"
            }
        case "workspace_conflict", "conflict", "aborted":
            if let currentWorkspaceVersion {
                return "工作区版本冲突（服务端当前版本 \(currentWorkspaceVersion)）：\(message.isEmpty ? "请刷新后重试。" : message)"
            }
            return "服务端状态冲突：\(message.isEmpty ? "请刷新后重试。" : message)"
        case "failed_precondition", "invalid_state":
            return "操作无法完成：\(message.isEmpty ? "服务端前置条件未满足。" : message)"
        case "invalid_argument", "invalid_input":
            return "输入无效：\(message.isEmpty ? "请检查填写内容。" : message)"
        case "unavailable", "deadline_exceeded", "resource_exhausted":
            return "服务暂时不可用：\(message.isEmpty ? "请稍后重试。" : message)"
        default:
            return message.isEmpty ? "服务端操作失败。" : message
        }
    }
}

public enum KshiftClientError: LocalizedError, Sendable {
    case ffiUnavailable(String)
    case invalidResponse(String)
    case transport(String)
    case remote(KshiftRemoteError)

    public var errorDescription: String? {
        switch self {
        case let .ffiUnavailable(message):
            "Rust FFI 不可用：\(message)"
        case let .invalidResponse(message):
            "Rust 返回了无效响应：\(message)"
        case let .transport(message):
            "Rust client 调用失败：\(message)"
        case let .remote(error):
            error.localizedDescription
        }
    }

    public var remoteError: KshiftRemoteError? {
        guard case let .remote(error) = self else { return nil }
        return error
    }

    public var isWorkspaceAPIUnavailable: Bool {
        switch self {
        case .ffiUnavailable:
            return true
        case let .remote(error):
            return error.code == "unimplemented" || error.code == "not_supported"
        case let .invalidResponse(message), let .transport(message):
            let lowered = message.lowercased()
            return lowered.contains("unimplemented")
                || lowered.contains("unknown method")
                || lowered.contains("not supported")
        }
    }
}
