import Foundation

public struct WorkflowS3Review: Sendable {
    public let allowed: Bool
    public let lines: [String]
    public init(allowed: Bool, lines: [String]) { self.allowed = allowed; self.lines = lines }
}

public struct WorkflowS3Enrollment: Sendable {
    public let credentialID: String
    public let publicKeyHex: String
    public init(credentialID: String, publicKeyHex: String) {
        self.credentialID = credentialID; self.publicKeyHex = publicKeyHex
    }
}

public protocol WorkflowS3Key: Sendable {
    func publicEnrollment(project: String, createIfMissing: Bool) async throws -> WorkflowS3Enrollment
    func sign(project: String, message: Data) async throws -> Data
    func loadRecovery() async throws -> Data?
    func saveRecovery(_ envelope: Data) async throws
    func removeRecovery(_ envelope: Data) async throws
}

public protocol WorkflowS3Boundary: Sendable {
    func enrollment(project: String) async throws -> WorkflowS3Enrollment
    func review(draft: String) async throws -> WorkflowS3Review
    func confirm() async throws -> String
    func recoverReceipt() async throws -> String
    func delivery() async throws -> String
}

public enum WorkflowS3Error: LocalizedError, Sendable {
    case draft, noPreview, noReceipt, awaitingReceipt, keyUnavailable, canceled, missingReceipt, recoveryStorage
    public var errorDescription: String? {
        switch self {
        case .draft: "命令草稿不符合合同。"
        case .noPreview: "没有可确认的 Core 预览，请重新预检。"
        case .noReceipt: "尚无可查询的转换回执。"
        case .awaitingReceipt: "提交结果未知。只可查询原命令回执；不要提交新命令。"
        case .keyUnavailable: "本机受保护凭据不可用。请使用支持生物识别的受信任 macOS 构建并联系部署管理员。"
        case .canceled: "未完成本机身份验证，没有提交。"
        case .recoveryStorage: "无法安全读写本机恢复记录。未自动发送或释放命令。"
        case .missingReceipt: "尚未查到回执；结果仍未知。此操作不会重发命令。"
        }
    }
}
