import Foundation
import KshiftPresentation

extension DemoKshiftClient: DeliveryPipelineProviding {
    public func deliveryPipeline(
        projectID: String,
        anchorObjectID: String,
        rulesetVersion: String?
    ) async throws -> DeliveryPipelineSnapshot {
        if let rulesetVersion,
           rulesetVersion != String(DeliveryPipelineDemoFixture.rulesetVersion) {
            throw DeliveryPipelineError.unsupportedRuleset(
                "Demo 流水线只提供规则集 v\(DeliveryPipelineDemoFixture.rulesetVersion)。"
            )
        }
        let projection = try await workItemProjection(projectID: projectID)
        guard let item = projection.items.first(where: {
            $0.source.objectID == anchorObjectID || $0.id.objectID == anchorObjectID
        }) else {
            throw DeliveryPipelineError.invalidAnchor("Demo 项目中找不到锚点 \(anchorObjectID)。")
        }
        guard let snapshot = DeliveryPipelineDemoFixture.snapshot(
            projectID: projectID,
            anchorObjectID: item.source.objectID ?? item.id.objectID,
            anchorKind: item.kind,
            anchorStatus: item.status,
            anchorTitle: item.title,
            externalObjectID: item.source.externalObjectID ?? item.id.objectID,
            webURL: item.source.webURL,
            sourceVersion: item.source.sourceVersion ?? "demo-source-v1",
            bindingID: item.source.bindingID ?? "demo-github-binding"
        ) else {
            throw DeliveryPipelineError.invalidAnchor(
                "Demo 工单类型 \(item.kind.title) 不支持交付流水线。"
            )
        }
        return snapshot
    }
}
