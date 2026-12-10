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
    @Published private(set) var identityNotice: String?

    let projectID: String
    let anchorObjectID: String
    let anchorTitle: String

    private let provider: any DeliveryPipelineProviding
    private let initialRulesetVersion: String?
    private var lockedRulesetVersion: String?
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
        self.initialRulesetVersion = rulesetVersion
        self.lockedRulesetVersion = rulesetVersion
        self.provider = provider
    }

    var hasSnapshot: Bool { snapshot != nil }

    var canRetry: Bool {
        guard case let .failed(error) = phase else { return phase == .empty }
        return !error.isPermissionDenied
    }

    var canRefresh: Bool {
        guard case let .failed(error) = phase else { return phase != .loading }
        return !error.isPermissionDenied
    }

    func load() async {
        guard phase != .loading else { return }
        requestGeneration += 1
        let generation = requestGeneration
        phase = .loading
        do {
            let requestedRulesetVersion = lockedRulesetVersion ?? initialRulesetVersion
            let next = try await provider.deliveryPipeline(
                projectID: projectID,
                anchorObjectID: anchorObjectID,
                rulesetVersion: requestedRulesetVersion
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
                  let nextRuleset = next.ruleset,
                  !next.factsSources.isEmpty,
                  !next.resultVersion.isEmpty,
                  next.graph.anchorObjectID == next.anchorObjectID
            else {
                throw DeliveryPipelineError.invalidResponse("冻结模板、规则集、事实来源或结果 identity 不完整。")
            }
            let nextRulesetVersion = String(nextRuleset.version)
            if let lockedRulesetVersion, nextRulesetVersion != lockedRulesetVersion {
                throw DeliveryPipelineError.rulesetChanged(
                    "请求锁定 v\(lockedRulesetVersion)，Core 返回 v\(nextRulesetVersion)；未切换规则。"
                )
            }
            if let previous = snapshot {
                identityNotice = previous.resultVersion == next.resultVersion
                    ? nil
                    : "Core 在锁定规则 v\(nextRulesetVersion) 下返回了新的 result identity；已显示新裁决，未切换规则。"
            } else {
                identityNotice = nil
            }
            lockedRulesetVersion = nextRulesetVersion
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
        identityNotice = nil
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
