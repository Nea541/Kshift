import Foundation
import KshiftCore
import SwiftUI

@MainActor
public final class GitHubWriteController: ObservableObject {
    @Published public private(set) var confirmation: GitHubWriteConfirmation?
    @Published public private(set) var operation: GitHubWriteOperation?
    @Published public private(set) var isSubmitting = false
    @Published public private(set) var isRefreshing = false
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var recoverySuggestion: String?
    @Published public private(set) var cancelledConfirmationCount = 0
    @Published public private(set) var operationWebURL: URL?

    public let projectID: String
    private let boundary: (any KshiftGitHubWriteBoundary)?
    private var pollTask: Task<Void, Never>?

    public init(
        projectID: String,
        boundary: (any KshiftGitHubWriteBoundary)?
    ) {
        self.projectID = projectID
        self.boundary = boundary
    }

    deinit {
        pollTask?.cancel()
    }

    public var isAvailable: Bool {
        boundary != nil
    }

    public var canRetry: Bool {
        operation?.state == .failed && operation?.retryable == true
    }

    public var canReconcile: Bool {
        operation?.state == .unknown
    }

    public var actionWebURL: URL? {
        if let value = operation?.result?.sourceURL, let url = URL(string: value) {
            return url
        }
        return operationWebURL ?? confirmation?.targetWebURL
    }

    public func prepare(_ value: GitHubWriteConfirmation) {
        guard boundary != nil else {
            errorMessage = "当前客户端没有 GitHub 写入 boundary。"
            recoverySuggestion = "请使用连接 server 的 Rust client，或在 Demo 模式验证。"
            return
        }
        confirmation = value
        operationWebURL = value.targetWebURL
        errorMessage = nil
        recoverySuggestion = nil
    }

    public func cancelConfirmation() {
        guard confirmation != nil else { return }
        confirmation = nil
        cancelledConfirmationCount += 1
        errorMessage = nil
        recoverySuggestion = nil
    }

    public func submitConfirmed() async {
        guard let boundary, let confirmation, !isSubmitting else { return }
        isSubmitting = true
        errorMessage = nil
        recoverySuggestion = nil
        defer { isSubmitting = false }
        do {
            let submitted = try await boundary.submitGitHubMutation(confirmation.submission)
            operation = submitted
            self.confirmation = nil
            if submitted.state == .pending {
                beginPolling()
            }
        } catch {
            apply(error)
        }
    }

    public func refreshOperation() async {
        guard let boundary, let operation, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            self.operation = try await boundary.getGitHubOperation(
                projectID: projectID,
                operationID: operation.operationID
            )
        } catch {
            apply(error)
        }
    }

    public func reconcile() async {
        guard let boundary, let operation else { return }
        isRefreshing = true
        errorMessage = nil
        recoverySuggestion = nil
        defer { isRefreshing = false }
        do {
            self.operation = try await boundary.reconcileGitHubOperation(
                projectID: projectID,
                operationID: operation.operationID
            )
            beginPolling()
        } catch {
            apply(error)
        }
    }

    public func retry() async {
        guard let boundary, let operation else { return }
        isRefreshing = true
        errorMessage = nil
        recoverySuggestion = nil
        defer { isRefreshing = false }
        do {
            self.operation = try await boundary.retryGitHubOperation(
                projectID: projectID,
                operationID: operation.operationID
            )
            beginPolling()
        } catch {
            apply(error)
        }
    }

    public func abandon(reason: String) async {
        guard let boundary, let operation else { return }
        isRefreshing = true
        errorMessage = nil
        recoverySuggestion = nil
        defer { isRefreshing = false }
        do {
            self.operation = try await boundary.abandonGitHubOperation(
                projectID: projectID,
                operationID: operation.operationID,
                reason: reason
            )
            pollTask?.cancel()
        } catch {
            apply(error)
        }
    }

    public func loadEvidence(confirmation: GitHubWriteConfirmation, state: GitHubWriteOperationState) {
        self.confirmation = nil
        operationWebURL = confirmation.targetWebURL
        let evidenceErrorClass: GitHubWriteErrorClass? = switch state {
        case .failed: .permissionDenied
        case .unknown: .ambiguous
        case .pending, .confirmed: nil
        }
        let evidenceErrorMessage: String? = switch state {
        case .pending: "operation 已持久化，正在等待 GitHub 确认。"
        case .confirmed: nil
        case .failed: "GitHub 拒绝写入；请检查权限或来源版本。"
        case .unknown: "请求可能已到达 GitHub，需要只读核对。"
        }
        operation = GitHubWriteOperation(
            operationID: "demo-operation-\(state.rawValue)",
            commandID: confirmation.submission.commandID,
            projectID: confirmation.submission.projectID,
            bindingID: confirmation.submission.bindingID,
            kind: confirmation.submission.mutation.kind,
            state: state,
            targetObjectID: confirmation.submission.mutation.targetObjectID,
            expectedProjectionRevision: nil,
            expectedSourceVersion: confirmation.submission.mutation.expectedSourceVersion,
            requestSummary: .object([
                "kind": .string(confirmation.submission.mutation.kind.rawValue),
                "summary": .string(confirmation.submission.mutation.summary),
                "title": .string(confirmation.targetTitle),
            ]),
            attemptCount: state == .pending ? 0 : 1,
            retryable: state == .failed,
            requiresReconciliation: state == .unknown,
            errorClass: evidenceErrorClass,
            errorMessage: evidenceErrorMessage,
            result: state == .confirmed ? GitHubWriteOperationResult(
                externalObjectID: "I_demo_230",
                externalNumber: 230,
                sourceURL: confirmation.targetWebURL?.absoluteString
                    ?? "https://github.com/wyz541/Kshift/issues/230",
                sourceVersion: "demo-write-v1",
                summary: .object(["title": .string(confirmation.targetTitle)]),
                responseSHA256: String(repeating: "a", count: 64)
            ) : nil,
            createdAt: ISO8601DateFormatter().string(from: Date()),
            updatedAt: ISO8601DateFormatter().string(from: Date()),
            completedAt: state == .confirmed ? ISO8601DateFormatter().string(from: Date()) : nil,
            githubActorID: 9001,
            githubActorLogin: "octocat"
        )
    }

    public func loadEvidenceConfirmation(_ value: GitHubWriteConfirmation) {
        confirmation = value
        operationWebURL = value.targetWebURL
        operation = nil
    }

    private func beginPolling() {
        pollTask?.cancel()
        guard let operation, operation.state == .pending else { return }
        let operationID = operation.operationID
        pollTask = Task { [weak self] in
            for _ in 0..<120 {
                guard !Task.isCancelled else { return }
                try? await Task.sleep(for: .seconds(2))
                guard let self else { return }
                guard let current = self.operation,
                      current.operationID == operationID,
                      current.state == .pending else { return }
                await self.refreshOperation()
                guard let current = self.operation,
                      current.operationID == operationID else { return }
                if current.state != .pending {
                    return
                }
            }
        }
    }

    private func apply(_ error: Error) {
        if let error = error as? GitHubWriteBoundaryError {
            errorMessage = error.localizedDescription
            recoverySuggestion = error.recoverySuggestion
        } else {
            errorMessage = error.localizedDescription
            recoverySuggestion = "保留当前页面并刷新 operation；不要假定写入成功。"
        }
    }
}
