import Foundation
import KshiftFFI
import KshiftPresentation

private struct DeliveryPipelineWireRequest: Encodable {
    let projectID: String
    let anchorObjectID: String
    let rulesetVersion: String?

    private enum CodingKeys: String, CodingKey {
        case projectID = "project_id"
        case anchorObjectID = "anchor_object_id"
        case rulesetVersion = "ruleset_version"
    }
}

extension RustClient: DeliveryPipelineProviding {
    public func deliveryPipeline(
        projectID: String,
        anchorObjectID: String,
        rulesetVersion: String?
    ) async throws -> DeliveryPipelineSnapshot {
        let client = try requireClient()
        let input = try JSONEncoder().encode(DeliveryPipelineWireRequest(
            projectID: projectID,
            anchorObjectID: anchorObjectID,
            rulesetVersion: rulesetVersion
        ))
        let token = try KshiftCancelToken()
        do {
            return try await withTaskCancellationHandler {
                try await Task.detached { [deadlineMilliseconds] in
                    let data = try client.getDeliveryPipeline(
                        requestJSON: input,
                        deadlineMilliseconds: deadlineMilliseconds,
                        cancel: token
                    )
                    return try JSONDecoder().decode(DeliveryPipelineResponse.self, from: data).snapshot
                }.value
            } onCancel: {
                token.cancel()
            }
        } catch is CancellationError {
            throw DeliveryPipelineError.cancelled
        } catch {
            throw Self.mapDeliveryPipelineError(error)
        }
    }

    private static func mapDeliveryPipelineError(_ error: Error) -> DeliveryPipelineError {
        guard let error = error as? KshiftCFFIError else {
            return .invalidResponse(error.localizedDescription)
        }
        switch error.status {
        case KshiftFFIStatus.cancelled:
            return .cancelled
        case KshiftFFIStatus.unauthenticated:
            return .unauthenticated(error.message)
        case KshiftFFIStatus.permissionDenied:
            return .permissionDenied(error.message)
        case KshiftFFIStatus.notFound:
            return .invalidAnchor(error.message)
        case KshiftFFIStatus.invalidArgument:
            return .invalidResponse(error.message)
        case KshiftFFIStatus.invalidState, KshiftFFIStatus.conflict:
            return .unsupportedRuleset(error.message)
        case KshiftFFIStatus.deadlineExceeded, KshiftFFIStatus.unavailable:
            return .unavailable(error.message)
        default:
            if error.code == "failed_precondition" {
                return .unsupportedRuleset(error.message)
            }
            return .invalidResponse(error.message)
        }
    }
}
