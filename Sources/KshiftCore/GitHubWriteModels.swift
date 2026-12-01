import Foundation

/// Typed GitHub mutations exposed by the server/client contract.
///
/// The UI may prepare these values and render their summaries, but only the
/// client boundary submits them. No shell performs GitHub HTTP directly.
public struct GitHubWriteMutation: Encodable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
        case createIssue = "create_issue"
        case createDiscussion = "create_discussion"
        case addComment = "add_comment"
        case setLabels = "set_labels"
        case setAssignees = "set_assignees"
        case setMilestone = "set_milestone"
        case setState = "set_state"
        case createPullRequest = "create_pull_request"

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .createIssue: "创建 Issue"
            case .createDiscussion: "创建 Discussion"
            case .addComment: "发表评论"
            case .setLabels: "设置 Label"
            case .setAssignees: "设置 Assignee"
            case .setMilestone: "设置 Milestone"
            case .setState: "关闭或重开 Issue"
            case .createPullRequest: "从已有分支创建 PR"
            }
        }
    }

    public enum IssueState: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
        case open
        case closed

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .open: "重开"
            case .closed: "关闭"
            }
        }
    }

    public var kind: Kind
    public var title: String?
    public var bodyMarkdown: String?
    public var labels: [String]?
    public var assigneeLogins: [String]?
    public var milestoneNumber: Int64?
    public var categoryID: String?
    public var targetObjectID: String?
    public var expectedSourceVersion: String?
    public var state: IssueState?
    public var headRef: String?
    public var baseRef: String?
    public var draft: Bool?

    private init(kind: Kind) {
        self.kind = kind
    }

    public static func createIssue(
        title: String,
        bodyMarkdown: String,
        labels: [String] = [],
        assigneeLogins: [String] = [],
        milestoneNumber: Int64? = nil
    ) -> Self {
        var value = Self(kind: .createIssue)
        value.title = title
        value.bodyMarkdown = bodyMarkdown
        value.labels = labels
        value.assigneeLogins = assigneeLogins
        value.milestoneNumber = milestoneNumber
        return value
    }

    public static func createDiscussion(
        categoryID: String,
        title: String,
        bodyMarkdown: String
    ) -> Self {
        var value = Self(kind: .createDiscussion)
        value.categoryID = categoryID
        value.title = title
        value.bodyMarkdown = bodyMarkdown
        return value
    }

    public static func addComment(
        targetObjectID: String,
        expectedSourceVersion: String,
        bodyMarkdown: String
    ) -> Self {
        var value = Self(kind: .addComment)
        value.targetObjectID = targetObjectID
        value.expectedSourceVersion = expectedSourceVersion
        value.bodyMarkdown = bodyMarkdown
        return value
    }

    public static func setLabels(
        targetObjectID: String,
        expectedSourceVersion: String,
        labels: [String]
    ) -> Self {
        var value = Self(kind: .setLabels)
        value.targetObjectID = targetObjectID
        value.expectedSourceVersion = expectedSourceVersion
        value.labels = labels
        return value
    }

    public static func setAssignees(
        targetObjectID: String,
        expectedSourceVersion: String,
        assigneeLogins: [String]
    ) -> Self {
        var value = Self(kind: .setAssignees)
        value.targetObjectID = targetObjectID
        value.expectedSourceVersion = expectedSourceVersion
        value.assigneeLogins = assigneeLogins
        return value
    }

    public static func setMilestone(
        targetObjectID: String,
        expectedSourceVersion: String,
        milestoneNumber: Int64?
    ) -> Self {
        var value = Self(kind: .setMilestone)
        value.targetObjectID = targetObjectID
        value.expectedSourceVersion = expectedSourceVersion
        value.milestoneNumber = milestoneNumber
        return value
    }

    public static func setState(
        targetObjectID: String,
        expectedSourceVersion: String,
        state: IssueState
    ) -> Self {
        var value = Self(kind: .setState)
        value.targetObjectID = targetObjectID
        value.expectedSourceVersion = expectedSourceVersion
        value.state = state
        return value
    }

    public static func createPullRequest(
        title: String,
        bodyMarkdown: String,
        headRef: String,
        baseRef: String,
        draft: Bool
    ) -> Self {
        var value = Self(kind: .createPullRequest)
        value.title = title
        value.bodyMarkdown = bodyMarkdown
        value.headRef = headRef
        value.baseRef = baseRef
        value.draft = draft
        return value
    }

    public var summary: String {
        switch kind {
        case .createIssue, .createDiscussion:
            title ?? kind.title
        case .addComment:
            bodyMarkdown?.isEmpty == false ? "评论：\(bodyMarkdown!)" : "评论"
        case .setLabels:
            labels?.isEmpty == false ? "Label → \(labels!.joined(separator: ", "))" : "清空 Label"
        case .setAssignees:
            assigneeLogins?.isEmpty == false
                ? "Assignee → \(assigneeLogins!.joined(separator: ", "))"
                : "取消 Assignee"
        case .setMilestone:
            milestoneNumber.map { "Milestone #\($0)" } ?? "清除 Milestone"
        case .setState:
            state?.title ?? kind.title
        case .createPullRequest:
            "\(headRef ?? "?") → \(baseRef ?? "?")"
        }
    }

    public var validationMessage: String? {
        switch kind {
        case .createIssue, .createDiscussion:
            guard title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
                return "标题不能为空。"
            }
            if kind == .createDiscussion,
               categoryID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
                return "Discussion 需要 category ID。"
            }
        case .addComment:
            guard bodyMarkdown?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
                return "评论正文不能为空。"
            }
        case .setLabels:
            if labels?.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) == true {
                return "Label 不能为空。"
            }
        case .setAssignees:
            if assigneeLogins?.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) == true {
                return "Assignee login 不能为空。"
            }
        case .setMilestone, .setState:
            break
        case .createPullRequest:
            guard title?.isEmpty == false, headRef?.isEmpty == false, baseRef?.isEmpty == false else {
                return "PR 需要标题和已有的 head/base branch。"
            }
        }

        if kind != .createIssue,
           kind != .createDiscussion,
           kind != .createPullRequest,
           targetObjectID == nil || expectedSourceVersion == nil {
            return "缺少目标对象或来源版本。"
        }
        return nil
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case title
        case bodyMarkdown = "body_markdown"
        case labels
        case assigneeLogins = "assignee_logins"
        case milestoneNumber = "milestone_number"
        case categoryID = "category_id"
        case targetObjectID = "target_object_id"
        case expectedSourceVersion = "expected_source_version"
        case state
        case headRef = "head_ref"
        case baseRef = "base_ref"
        case draft
    }
}

public struct GitHubWriteSubmission: Hashable, Sendable {
    public var projectID: String
    public var bindingID: String
    public var commandID: String
    public var expectedProjectionRevision: UInt64?
    public var mutation: GitHubWriteMutation

    public init(
        projectID: String,
        bindingID: String,
        commandID: String = UUID().uuidString,
        expectedProjectionRevision: UInt64? = nil,
        mutation: GitHubWriteMutation
    ) {
        self.projectID = projectID
        self.bindingID = bindingID
        self.commandID = commandID
        self.expectedProjectionRevision = expectedProjectionRevision
        self.mutation = mutation
    }
}

public struct GitHubWriteConfirmation: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var submission: GitHubWriteSubmission
    public var targetTitle: String
    public var targetKind: String
    public var repository: String
    public var projectRole: String
    public var githubAccess: String
    public var sourceVersion: String?
    public var targetWebURL: URL?
    public var targetObjectID: String?

    public init(
        id: UUID = UUID(),
        submission: GitHubWriteSubmission,
        targetTitle: String,
        targetKind: String,
        repository: String,
        projectRole: String,
        githubAccess: String,
        sourceVersion: String?,
        targetWebURL: URL?,
        targetObjectID: String?
    ) {
        self.id = id
        self.submission = submission
        self.targetTitle = targetTitle
        self.targetKind = targetKind
        self.repository = repository
        self.projectRole = projectRole
        self.githubAccess = githubAccess
        self.sourceVersion = sourceVersion
        self.targetWebURL = targetWebURL
        self.targetObjectID = targetObjectID
    }
}

public enum GitHubWriteOperationState: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case pending
    case confirmed
    case failed
    case unknown

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .pending: "等待 GitHub 确认"
        case .confirmed: "GitHub 已确认"
        case .failed: "写入失败"
        case .unknown: "结果未知，需要核对"
        }
    }
}

public enum GitHubWriteErrorClass: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case permissionDenied = "permission_denied"
    case authorizationRequired = "authorization_required"
    case rateLimited = "rate_limited"
    case transient
    case validation
    case conflict
    case ambiguous
    case invalidResponse = "invalid_response"
    case unknown
    case abandoned

    public var id: String { rawValue }
}

public struct GitHubWriteOperationResult: Codable, Hashable, Sendable {
    public var externalObjectID: String
    public var externalNumber: UInt64?
    public var sourceURL: String
    public var sourceVersion: String
    public var summary: GitHubJSONValue
    public var responseSHA256: String

    public init(
        externalObjectID: String,
        externalNumber: UInt64?,
        sourceURL: String,
        sourceVersion: String,
        summary: GitHubJSONValue,
        responseSHA256: String
    ) {
        self.externalObjectID = externalObjectID
        self.externalNumber = externalNumber
        self.sourceURL = sourceURL
        self.sourceVersion = sourceVersion
        self.summary = summary
        self.responseSHA256 = responseSHA256
    }

    enum CodingKeys: String, CodingKey {
        case externalObjectID = "external_object_id"
        case externalNumber = "external_number"
        case sourceURL = "source_url"
        case sourceVersion = "source_version"
        case summary
        case responseSHA256 = "response_sha256"
    }
}

public struct GitHubWriteOperation: Codable, Identifiable, Hashable, Sendable {
    public var operationID: String
    public var commandID: String
    public var projectID: String
    public var bindingID: String
    public var kind: GitHubWriteMutation.Kind
    public var state: GitHubWriteOperationState
    public var targetObjectID: String?
    public var expectedProjectionRevision: UInt64?
    public var expectedSourceVersion: String?
    public var requestSummary: GitHubJSONValue
    public var attemptCount: UInt32
    public var retryable: Bool
    public var requiresReconciliation: Bool
    public var errorClass: GitHubWriteErrorClass?
    public var errorMessage: String?
    public var result: GitHubWriteOperationResult?
    public var createdAt: String?
    public var updatedAt: String?
    public var completedAt: String?
    public var githubActorID: Int64?
    public var githubActorLogin: String?

    public var id: String { operationID }

    public init(
        operationID: String,
        commandID: String,
        projectID: String,
        bindingID: String,
        kind: GitHubWriteMutation.Kind,
        state: GitHubWriteOperationState,
        targetObjectID: String?,
        expectedProjectionRevision: UInt64?,
        expectedSourceVersion: String?,
        requestSummary: GitHubJSONValue,
        attemptCount: UInt32,
        retryable: Bool,
        requiresReconciliation: Bool,
        errorClass: GitHubWriteErrorClass?,
        errorMessage: String?,
        result: GitHubWriteOperationResult?,
        createdAt: String?,
        updatedAt: String?,
        completedAt: String?,
        githubActorID: Int64?,
        githubActorLogin: String?
    ) {
        self.operationID = operationID
        self.commandID = commandID
        self.projectID = projectID
        self.bindingID = bindingID
        self.kind = kind
        self.state = state
        self.targetObjectID = targetObjectID
        self.expectedProjectionRevision = expectedProjectionRevision
        self.expectedSourceVersion = expectedSourceVersion
        self.requestSummary = requestSummary
        self.attemptCount = attemptCount
        self.retryable = retryable
        self.requiresReconciliation = requiresReconciliation
        self.errorClass = errorClass
        self.errorMessage = errorMessage
        self.result = result
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.completedAt = completedAt
        self.githubActorID = githubActorID
        self.githubActorLogin = githubActorLogin
    }

    enum CodingKeys: String, CodingKey {
        case operationID = "operation_id"
        case commandID = "command_id"
        case projectID = "project_id"
        case bindingID = "binding_id"
        case kind
        case state
        case targetObjectID = "target_object_id"
        case expectedProjectionRevision = "expected_projection_revision"
        case expectedSourceVersion = "expected_source_version"
        case requestSummary = "request_summary"
        case attemptCount = "attempt_count"
        case retryable
        case requiresReconciliation = "requires_reconciliation"
        case errorClass = "error_class"
        case errorMessage = "error_message"
        case result
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case completedAt = "completed_at"
        case githubActorID = "github_actor_id"
        case githubActorLogin = "github_actor_login"
    }
}

public struct GitHubWriteOperationPage: Codable, Hashable, Sendable {
    public var operations: [GitHubWriteOperation]
    public var nextPageToken: String?

    public init(operations: [GitHubWriteOperation], nextPageToken: String?) {
        self.operations = operations
        self.nextPageToken = nextPageToken
    }

    enum CodingKeys: String, CodingKey {
        case operations
        case nextPageToken = "next_page_token"
    }
}

public enum GitHubJSONValue: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([GitHubJSONValue])
    case object([String: GitHubJSONValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([GitHubJSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: GitHubJSONValue].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case let .bool(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .string(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        }
    }

    public subscript(key: String) -> GitHubJSONValue? {
        guard case let .object(value) = self else { return nil }
        return value[key]
    }

    public var stringValue: String? {
        guard case let .string(value) = self else { return nil }
        return value
    }
}

public enum GitHubWriteBoundaryError: Error, LocalizedError, Sendable {
    case authorizationRequired(String)
    case permissionDenied(String)
    case notFound(String)
    case conflict(String)
    case rateLimited(String)
    case unavailable(String)
    case invalidArgument(String)
    case transport(String)

    public var errorDescription: String? {
        switch self {
        case let .authorizationRequired(message),
             let .permissionDenied(message),
             let .notFound(message),
             let .conflict(message),
             let .rateLimited(message),
             let .unavailable(message),
             let .invalidArgument(message),
             let .transport(message):
            message
        }
    }

    public var recoverySuggestion: String {
        switch self {
        case .authorizationRequired:
            "请重新完成 GitHub 用户授权。"
        case .permissionDenied:
            "请在 GitHub 仓库权限或 Kshift 项目角色中补齐写权限。"
        case .notFound:
            "目标已不可见或删除；请刷新来源。"
        case .conflict:
            "来源版本已变化，请刷新 Work List 后基于最新版本重新确认。"
        case .rateLimited:
            "GitHub 正在限流；请等待界面显示的恢复时间，不要重复提交。"
        case .unavailable:
            "服务暂不可用；保留当前 operation 并稍后刷新。"
        case .invalidArgument:
            "检查表单和当前仓库 binding 后重试。"
        case .transport:
            "保留当前页面，稍后使用 operation API 刷新，不能假定成功。"
        }
    }
}

public protocol KshiftGitHubWriteBoundary: Sendable {
    func submitGitHubMutation(_ submission: GitHubWriteSubmission) async throws -> GitHubWriteOperation
    func getGitHubOperation(projectID: String, operationID: String) async throws -> GitHubWriteOperation
    func listGitHubOperations(
        projectID: String,
        bindingID: String?,
        pageSize: UInt32,
        pageToken: String?
    ) async throws -> GitHubWriteOperationPage
    func reconcileGitHubOperation(projectID: String, operationID: String) async throws -> GitHubWriteOperation
    func retryGitHubOperation(projectID: String, operationID: String) async throws -> GitHubWriteOperation
    func abandonGitHubOperation(
        projectID: String,
        operationID: String,
        reason: String
    ) async throws -> GitHubWriteOperation
}
