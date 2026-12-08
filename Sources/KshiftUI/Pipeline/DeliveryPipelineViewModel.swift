import Combine
import Foundation
import KshiftPresentation

@MainActor
final class DeliveryPipelineViewModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case loading
        case loaded
        case empty
        case failed(DeliveryPipelineError)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var snapshot: DeliveryPipelineSnapshot?
    @Published private(set) var lastLoadedAt: Date?

    let projectID: String
    let anchorObjectID: String
    let anchorTitle: String

    private let provider: any DeliveryPipelineProviding
    private let rulesetVersion: String?
    private var requestGeneration = 0

    init(
        projectID: String,
        anchorObjectID: String,
        anchorTitle: String,
        rulesetVersion: String? = nil,
        provider: any DeliveryPipelineProviding
    ) {
        self.projectID = projectID
        self.anchorObjectID = anchorObjectID
        self.anchorTitle = anchorTitle
        self.rulesetVersion = rulesetVersion
        self.provider = provider
    }

    var hasSnapshot: Bool { snapshot != nil }

    var canRetry: Bool {
        guard case let .failed(error) = phase else { return phase == .empty }
        return !error.isPermissionDenied
    }

    func load() async {
        guard phase != .loading else { return }
        requestGeneration += 1
        let generation = requestGeneration
        phase = .loading
        do {
            let next = try await provider.deliveryPipeline(
                projectID: projectID,
                anchorObjectID: anchorObjectID,
                rulesetVersion: rulesetVersion
            )
            guard generation == requestGeneration else { return }
            guard next.projectID == projectID, next.anchorObjectID == anchorObjectID else {
                throw DeliveryPipelineError.invalidResponse(
                    "返回的 project_id 或 anchor_object_id 与请求不一致。"
                )
            }
            guard !next.nodes.isEmpty, !next.stages.isEmpty else {
                snapshot = nil
                lastLoadedAt = nil
                phase = .empty
                return
            }
            guard next.template?.pin != nil,
                  next.ruleset != nil,
                  !next.factsSources.isEmpty,
                  !next.resultVersion.isEmpty,
                  next.graph.anchorObjectID == next.anchorObjectID
            else {
                throw DeliveryPipelineError.invalidResponse("冻结模板、规则集、事实来源或结果 identity 不完整。")
            }
            snapshot = next
            lastLoadedAt = Date()
            phase = .loaded
        } catch is CancellationError {
            guard generation == requestGeneration else { return }
            phase = snapshot == nil ? .idle : .loaded
        } catch {
            guard generation == requestGeneration else { return }
            let normalized = Self.normalize(error)
            if normalized == .cancelled {
                phase = snapshot == nil ? .idle : .loaded
                return
            }
            if normalized.invalidatesSnapshot {
                snapshot = nil
                lastLoadedAt = nil
            }
            phase = .failed(normalized)
        }
    }

    func cancel() {
        requestGeneration += 1
        if snapshot == nil {
            phase = .idle
        } else {
            phase = .loaded
        }
    }

    private static func normalize(_ error: Error) -> DeliveryPipelineError {
        if let value = error as? DeliveryPipelineError { return value }
        let message = error.localizedDescription
        let lowered = message.lowercased()
        if lowered.contains("permission_denied") || lowered.contains("permission denied") || lowered.contains("forbidden") {
            return .permissionDenied(message)
        }
        if lowered.contains("unauthenticated") || lowered.contains("unauthorized") || lowered.contains("401") {
            return .unauthenticated(message)
        }
        if lowered.contains("not_found") || lowered.contains("anchor") {
            return .invalidAnchor(message)
        }
        if lowered.contains("failed_precondition") || lowered.contains("ruleset") {
            return .unsupportedRuleset(message)
        }
        if lowered.contains("unavailable") || lowered.contains("deadline") || lowered.contains("timeout") {
            return .unavailable(message)
        }
        return .invalidResponse(message)
    }
}
