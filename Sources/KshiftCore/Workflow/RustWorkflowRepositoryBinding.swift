import Foundation
import KshiftFFI
import KshiftPresentation

extension RustClient: WorkflowRepositoryBindingProviding {
    private struct SourcesRequest: Encodable { let project_id: String; let page_token: String? }
    private struct PreviewRequest: Encodable { let command: WorkflowBindingCommand }
    private struct PreviewResponse: Decodable, Sendable { let preview: WorkflowBindingPreview }
    private struct CommitRequest: Encodable { let preview: WorkflowBindingPreview; let confirmed = true }
    private struct CommitResponse: Decodable, Sendable { let receipt: WorkflowBindingReceipt }

    public func workflowBindingSources(project: String, page: String?, session: String) async throws -> WorkflowBindingPage {
        do { return try await bindingRPC(.sources, SourcesRequest(project_id: project, page_token: page), session) }
        catch { throw WorkflowBindingFailure.rejected(bindingMessage(error)) }
    }

    public func previewWorkflowBinding(_ command: WorkflowBindingCommand, session: String) async throws -> WorkflowBindingPreview {
        do {
            let result: PreviewResponse = try await bindingRPC(.preview, PreviewRequest(command: command), session)
            guard result.preview.matches(command) else {
                throw WorkflowBindingFailure.rejected("Core 返回的预览与所选来源不一致。")
            }
            return result.preview
        } catch { throw WorkflowBindingFailure.rejected(bindingMessage(error)) }
    }

    public func commitWorkflowBinding(_ preview: WorkflowBindingPreview, session: String) async throws -> WorkflowBindingReceipt {
        do {
            let result: CommitResponse = try await bindingRPC(.commit, CommitRequest(preview: preview), session)
            guard result.receipt.matches(preview) else { throw WorkflowBindingFailure.unresolved }
            return result.receipt
        } catch let error as KshiftCFFIError {
            if ["binding_preview_expired", "invalid_binding_preview", "binding_preview_changed",
                "discussion_source_version_changed", "discussion_not_fresh", "discussion_already_registered"].contains(error.message) {
                throw WorkflowBindingFailure.notCommitted(bindingMessage(error))
            }
            if [KshiftFFIStatus.unauthenticated, KshiftFFIStatus.permissionDenied, KshiftFFIStatus.invalidArgument,
                KshiftFFIStatus.invalidState, KshiftFFIStatus.conflict, KshiftFFIStatus.notFound].contains(error.status) {
                throw WorkflowBindingFailure.rejected(bindingMessage(error))
            }
            throw WorkflowBindingFailure.unresolved
        } catch { throw WorkflowBindingFailure.unresolved }
    }

    private func bindingRPC<Response: Decodable & Sendable>(
        _ operation: KshiftClient.WorkflowBindingOperation, _ request: some Encodable, _ session: String
    ) async throws -> Response {
        let client = try requireClient()
        let input = try JSONEncoder().encode(request)
        let cancel = try KshiftCancelToken()
        return try await withTaskCancellationHandler {
            try await Task.detached { [deadlineMilliseconds] in
                let data = try client.workflowBinding(operation, input: input, session: session,
                                                      deadlineMilliseconds: deadlineMilliseconds, cancel: cancel)
                return try JSONDecoder().decode(Response.self, from: data)
            }.value
        } onCancel: { cancel.cancel() }
    }

    private func bindingMessage(_ error: Error) -> String {
        guard let error = error as? KshiftCFFIError else { return error.localizedDescription }
        switch error.message {
        case "imported_repository_not_available": return "当前项目没有可用的已导入仓库。"
        case "discussion_not_available": return "Discussion 不再可见，或不属于所选仓库。"
        case "discussion_not_fresh": return "Discussion 来源过期或状态未知。请等待来源同步后再试。"
        case "binding_preview_expired", "invalid_binding_preview", "binding_preview_changed", "discussion_source_version_changed":
            return "预览或来源已变化。请刷新并重新确认。"
        case "discussion_already_registered": return "此 Discussion 已注册工作流。"
        case "permission_unverified": return "暂时无法验证 GitHub 权限。"
        default:
            if [KshiftFFIStatus.unauthenticated, KshiftFFIStatus.permissionDenied].contains(error.status) {
                return "授权不足。请检查绑定会话、项目、Workflow Owner 和 GitHub 读取权限。"
            }
            return error.message
        }
    }
}
