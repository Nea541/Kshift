#if os(macOS)
import AppKit
import Vision
#endif
import Foundation
import KshiftPresentation
import SwiftUI
import XCTest
@testable import KshiftUI

@MainActor
final class DeliveryPipelineTests: XCTestCase {
    private enum FixtureError: Error { case missing }

    private func fixtureData() throws -> Data {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return try Data(contentsOf: root.appendingPathComponent(
            "docs/evidence/issue-332-pipeline-ui/fixture.json"
        ))
    }

    private func fixture() throws -> DeliveryPipelineSnapshot {
        try JSONDecoder().decode(DeliveryPipelineResponse.self, from: fixtureData()).snapshot
    }

    func testDecodesFrozenPipelineProjection() throws {
        let snapshot = try fixture()

        XCTAssertEqual(snapshot.stages.count, 11)
        XCTAssertEqual(snapshot.nodes.count, 15)
        XCTAssertEqual(snapshot.allRules.count, 43)
        XCTAssertEqual(snapshot.compliance, .blocked)
        XCTAssertEqual(snapshot.effectiveNodeID, "fix_review")
        XCTAssertEqual(snapshot.inferredNodeID, "pr_review")
        XCTAssertEqual(snapshot.effectiveStageID, "issue_work")
        XCTAssertEqual(snapshot.blockedTransitionID, "transition-fix_review-pr_review")
        XCTAssertEqual(snapshot.factsRevision, 184)
        XCTAssertTrue(snapshot.resultVersion.hasPrefix("sha256:"))
        XCTAssertEqual(snapshot.resultSHA256.data.count, 32)
        XCTAssertEqual(snapshot.factsSources.map(\.freshness), [.fresh, .stale])
        XCTAssertEqual(snapshot.factsSources.last?.truncated, true)
        XCTAssertEqual(snapshot.graph.anchorObjectID, snapshot.anchorObjectID)
        XCTAssertEqual(snapshot.graph.quarantined.first?.reasonKind, .orphan)
        XCTAssertEqual(snapshot.blockers.count, 1)
        XCTAssertEqual(snapshot.warnings.count, 1)
        XCTAssertEqual(snapshot.nextConditions.count, 2)
        XCTAssertEqual(snapshot.rule(nodeID: "fix_review", ruleCode: snapshot.blockers[0].ruleCode)?.result, .fail)
        XCTAssertEqual(snapshot.allRules.first?.evidence.first?.sourceAuthority, .githubFact)
        XCTAssertEqual(
            snapshot.template?.transitions.first { $0.transitionID == snapshot.blockedTransitionID }?.fromNodeID,
            "fix_review"
        )
    }

    func testNextConditionDisplayMergesBlockerDuplicatesWithoutMutatingSnapshot() throws {
        let snapshot = try fixture()
        let displayed = DeliveryPipelineView.nextConditionsExcludingBlockers(in: snapshot)

        XCTAssertEqual(snapshot.nextConditions.count, 2)
        XCTAssertEqual(displayed.map(\.ruleCode), ["GRAPH-0803"])
        let blocker = try XCTUnwrap(snapshot.allRules.first { $0.ruleCode == "FRESH-0802" })
        XCTAssertEqual(
            DeliveryPipelineView.nextCondition(for: blocker, in: snapshot)?.conditionID,
            "fix_review:FRESH-0802"
        )
    }

    func testFocusedNodeConditionDisplayFiltersBySelectedNode() throws {
        let snapshot = try fixture()

        XCTAssertEqual(
            DeliveryPipelineView.nextConditionsExcludingBlockers(in: snapshot, nodeID: "fix_review")
                .map(\.ruleCode),
            ["GRAPH-0803"]
        )
        XCTAssertTrue(
            DeliveryPipelineView.nextConditionsExcludingBlockers(
                in: snapshot,
                nodeID: "requirements_intake"
            ).isEmpty
        )
        XCTAssertTrue(
            DeliveryPipelineView.nextConditionsExcludingBlockers(in: snapshot, nodeID: nil).isEmpty
        )
    }

    func testWireEnumsDecodeNumericAndProtoNames() throws {
        let numeric = Data(#"2"#.utf8)
        let named = Data(#""PIPELINE_RULE_RESULT_STALE""#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(DeliveryPipelineCompliance.self, from: numeric), .blocked)
        XCTAssertEqual(try JSONDecoder().decode(DeliveryPipelineRuleResult.self, from: named), .stale)
    }

    func testViewModelRetainsCoreVerdictWithoutRecomputingRuleResults() async throws {
        let original = try fixture()
        let provider = PipelineStub(outputs: [.success(try snapshotWithEveryRuleMarkedPass(original))])
        let model = DeliveryPipelineViewModel(
            projectID: original.projectID,
            anchorObjectID: original.anchorObjectID,
            anchorTitle: "Fixture",
            provider: provider
        )

        await model.load()

        let snapshot = try XCTUnwrap(model.snapshot)
        XCTAssertEqual(model.phase, .loaded)
        XCTAssertEqual(snapshot.compliance, .blocked)
        XCTAssertEqual(snapshot.effectiveNodeID, "fix_review")
        XCTAssertEqual(snapshot.blockedTransitionID, "transition-fix_review-pr_review")
        XCTAssertTrue(snapshot.allRules.allSatisfy { $0.result == .pass })
        XCTAssertEqual(snapshot.allRules.first?.evidence.first?.freshness, .stale)
        XCTAssertEqual(snapshot.allRules.first?.evidence.first?.sourceAuthority, .kshiftFact)
    }

    func testViewModelSurfacesPermissionDeniedWithoutRetry() async throws {
        let original = try fixture()
        let provider = PipelineStub(outputs: [.failure(.permissionDenied("project_viewer required"))])
        let model = DeliveryPipelineViewModel(
            projectID: original.projectID,
            anchorObjectID: original.anchorObjectID,
            anchorTitle: "Fixture",
            provider: provider
        )

        await model.load()

        guard case let .failed(error) = model.phase else {
            return XCTFail("Expected failed phase")
        }
        XCTAssertTrue(error.isPermissionDenied)
        XCTAssertFalse(model.canRetry)
        XCTAssertFalse(model.canRefresh)
        XCTAssertNil(model.snapshot)
    }

    func testRefreshFailureKeepsTransientCacheButRevokesRestrictedSnapshot() async throws {
        let original = try fixture()
        let provider = PipelineStub(outputs: [
            .success(original),
            .failure(.unavailable("temporary outage")),
            .failure(.permissionDenied("access revoked")),
        ])
        let model = DeliveryPipelineViewModel(
            projectID: original.projectID,
            anchorObjectID: original.anchorObjectID,
            anchorTitle: "Fixture",
            provider: provider
        )

        await model.load()
        XCTAssertEqual(model.snapshot?.resultVersion, original.resultVersion)

        await model.load()
        XCTAssertEqual(model.snapshot?.resultVersion, original.resultVersion)
        XCTAssertEqual(model.phase, .failed(.unavailable("temporary outage")))
        XCTAssertTrue(model.canRetry)

        await model.load()
        XCTAssertNil(model.snapshot)
        guard case let .failed(error) = model.phase else {
            return XCTFail("Expected permission failure")
        }
        XCTAssertTrue(error.isPermissionDenied)
        XCTAssertFalse(model.canRetry)
    }

    func testViewModelRejectsCrossProjectOrAnchorResponse() async throws {
        let original = try fixture()
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: fixtureData()) as? [String: Any]
        )
        var snapshot = try XCTUnwrap(object["snapshot"] as? [String: Any])
        snapshot["project_id"] = "00000000-0000-4000-8000-00000000ffff"
        object["snapshot"] = snapshot
        let data = try JSONSerialization.data(withJSONObject: object)
        let mismatched = try JSONDecoder().decode(DeliveryPipelineResponse.self, from: data).snapshot
        let provider = PipelineStub(outputs: [.success(mismatched)])
        let model = DeliveryPipelineViewModel(
            projectID: original.projectID,
            anchorObjectID: original.anchorObjectID,
            anchorTitle: "Fixture",
            provider: provider
        )

        await model.load()

        guard case let .failed(error) = model.phase else {
            return XCTFail("Expected invalid response")
        }
        XCTAssertEqual(error, .invalidResponse("返回的 project_id 或 anchor_object_id 与请求不一致。"))
    }

    func testViewModelShowsEmptyWithoutInventingNodes() async throws {
        let original = try fixture()
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: fixtureData()) as? [String: Any]
        )
        var snapshot = try XCTUnwrap(object["snapshot"] as? [String: Any])
        snapshot["nodes"] = []
        snapshot["stages"] = []
        object["snapshot"] = snapshot
        let data = try JSONSerialization.data(withJSONObject: object)
        let empty = try JSONDecoder().decode(DeliveryPipelineResponse.self, from: data).snapshot
        let provider = PipelineStub(outputs: [.success(empty)])
        let model = DeliveryPipelineViewModel(
            projectID: original.projectID,
            anchorObjectID: original.anchorObjectID,
            anchorTitle: "Fixture",
            provider: provider
        )

        await model.load()

        XCTAssertEqual(model.phase, .empty)
        XCTAssertNil(model.snapshot)
    }

    func testRefreshLocksTheRulesetVersionReturnedByFirstSuccess() async throws {
        let original = try fixture()
        let provider = PipelineStub(outputs: [.success(original), .success(original)])
        let model = DeliveryPipelineViewModel(
            projectID: original.projectID,
            anchorObjectID: original.anchorObjectID,
            anchorTitle: "Fixture",
            provider: provider
        )

        await model.load()
        await model.load()

        let calls = await provider.callCount
        let requestedVersions = await provider.requestedRulesetVersions
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(requestedVersions, [nil, "1"])
        XCTAssertEqual(model.snapshot?.resultVersion, original.resultVersion)
        XCTAssertTrue(model.canRefresh)
    }

    func testResultIdentityChangeIsExplicitWithoutChangingRuleset() async throws {
        let original = try fixture()
        let changed = try snapshot(original, resultVersion: "sha256:" + String(repeating: "a", count: 64))
        let provider = PipelineStub(outputs: [.success(original), .success(changed)])
        let model = DeliveryPipelineViewModel(
            projectID: original.projectID,
            anchorObjectID: original.anchorObjectID,
            anchorTitle: "Fixture",
            provider: provider
        )

        await model.load()
        await model.load()

        XCTAssertEqual(model.phase, .loaded)
        XCTAssertEqual(model.snapshot?.ruleset?.version, 1)
        XCTAssertEqual(model.snapshot?.resultVersion, changed.resultVersion)
        XCTAssertNotNil(model.identityNotice)
        let requestedVersions = await provider.requestedRulesetVersions
        XCTAssertEqual(requestedVersions, [nil, "1"])
    }

    func testRulesetUpgradeFailsClosedAndKeepsLockedSnapshot() async throws {
        let original = try fixture()
        let upgraded = try snapshot(original, rulesetVersion: 2)
        let provider = PipelineStub(outputs: [.success(original), .success(upgraded)])
        let model = DeliveryPipelineViewModel(
            projectID: original.projectID,
            anchorObjectID: original.anchorObjectID,
            anchorTitle: "Fixture",
            provider: provider
        )

        await model.load()
        await model.load()

        guard case let .failed(error) = model.phase else {
            return XCTFail("Expected explicit ruleset change failure")
        }
        XCTAssertEqual(error, .rulesetChanged("请求锁定 v1，Core 返回 v2；未切换规则。"))
        XCTAssertEqual(model.snapshot?.ruleset?.version, 1)
        XCTAssertEqual(model.snapshot?.resultVersion, original.resultVersion)
        let requestedVersions = await provider.requestedRulesetVersions
        XCTAssertEqual(requestedVersions, [nil, "1"])
    }

    func testDiscussionIssueAndPullRequestDestinationsUseTheSameHostAnchorPath() async throws {
        let projectID = "00000000-0000-4000-8000-000000000001"
        let cases: [(WorkItemKind, String, String)] = [
            (.discussion, "anchor-discussion", "requirements_intake"),
            (.issue, "anchor-issue", "issue_ticket"),
            (.pullRequest, "anchor-pr", "pr_review"),
        ]
        for (kind, anchorID, expectedInitialNodeID) in cases {
            let item = workItem(kind: kind, projectID: projectID, sourceObjectID: anchorID)
            let destination = try XCTUnwrap(WorkItemPipelineDestination(item: item))
            XCTAssertEqual(destination.projectID, projectID)
            XCTAssertEqual(destination.anchorObjectID, anchorID)
            XCTAssertEqual(destination.anchorTitle, item.title)
            XCTAssertEqual(destination.initialNodeID, expectedInitialNodeID)

            let projected = try snapshot(
                try fixture(),
                projectID: projectID,
                anchorObjectID: anchorID
            )
            let provider = PipelineStub(outputs: [.success(projected)])
            #if os(macOS)
            if ProcessInfo.processInfo.environment["KSHIFT_PIPELINE_VISUAL_DIR"] != nil {
                let selectedNode = try XCTUnwrap(projected.node(id: expectedInitialNodeID))
                let selectedStage = try XCTUnwrap(
                    projected.stages.first { $0.stageID == selectedNode.stageID }
                )
                let rendered = try await capture(
                    DeliveryPipelineHostView(
                        projectID: destination.projectID,
                        anchorObjectID: destination.anchorObjectID,
                        anchorTitle: destination.anchorTitle,
                        initialNodeID: destination.initialNodeID,
                        provider: provider
                    ),
                    size: CGSize(width: 1_180, height: 760),
                    name: "pipeline-entry-\(kind.rawValue)",
                    expectedVisibleText: [selectedNode.title, visibleStageTitle(selectedStage)]
                )
                XCTAssertGreaterThan(rendered.count, 10_000)
            } else {
                let model = DeliveryPipelineViewModel(
                    projectID: destination.projectID,
                    anchorObjectID: destination.anchorObjectID,
                    anchorTitle: destination.anchorTitle,
                    provider: provider
                )
                await model.load()
                XCTAssertEqual(model.phase, .loaded)
            }
            #else
            let model = DeliveryPipelineViewModel(
                projectID: destination.projectID,
                anchorObjectID: destination.anchorObjectID,
                anchorTitle: destination.anchorTitle,
                provider: provider
            )
            await model.load()
            XCTAssertEqual(model.phase, .loaded)
            #endif
            let pipelineView = DeliveryPipelineView(
                snapshot: projected,
                initialNodeID: destination.initialNodeID
            )
            XCTAssertEqual(pipelineView.selectedNodeID, expectedInitialNodeID)
            XCTAssertEqual(
                pipelineView.selectedStageID,
                projected.node(id: expectedInitialNodeID)?.stageID
            )
            let versions = await provider.requestedRulesetVersions
            let projects = await provider.requestedProjectIDs
            let anchors = await provider.requestedAnchorObjectIDs
            XCTAssertEqual(versions, [nil])
            XCTAssertEqual(projects, [projectID])
            XCTAssertEqual(anchors, [anchorID])
        }
    }

    func testCrossProjectDestinationFailsClosedInSharedHost() async throws {
        let snapshot = try fixture()
        let item = workItem(
            kind: .issue,
            projectID: "00000000-0000-4000-8000-00000000ffff",
            sourceObjectID: snapshot.anchorObjectID
        )
        let destination = try XCTUnwrap(WorkItemPipelineDestination(item: item))
        let provider = PipelineStub(outputs: [.success(snapshot)])
        let model = DeliveryPipelineViewModel(
            projectID: destination.projectID,
            anchorObjectID: destination.anchorObjectID,
            anchorTitle: destination.anchorTitle,
            provider: provider
        )

        await model.load()

        guard case let .failed(error) = model.phase else {
            return XCTFail("Expected cross-project failure")
        }
        XCTAssertEqual(error, .invalidResponse("返回的 project_id 或 anchor_object_id 与请求不一致。"))
        XCTAssertNil(model.snapshot)
    }

    #if os(macOS)
    func testPipelineSourcePreservesAccessibilityAndReadOnlyContract() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent(
            "Sources/KshiftUI/Pipeline/DeliveryPipelineView.swift"
        ), encoding: .utf8)
        for marker in [
            "List {",
            "Section {",
            "Picker(",
            ".pickerStyle(.menu)",
            #"accessibilityIdentifier("delivery-pipeline-view")"#,
            #"accessibilityIdentifier("delivery-pipeline-summary")"#,
            #"accessibilityIdentifier("delivery-pipeline-focused-node")"#,
            #"accessibilityIdentifier("delivery-pipeline-path")"#,
            #"accessibilityIdentifier("delivery-pipeline-main")"#,
            #"accessibilityIdentifier("delivery-pipeline-status-sidebar")"#,
            #"accessibilityIdentifier("delivery-pipeline-narrow-list")"#,
            #"accessibilityIdentifier("delivery-stage-rail")"#,
            #"accessibilityIdentifier("delivery-node-rail")"#,
            #"accessibilityIdentifier("delivery-pipeline-node-filter")"#,
            #"accessibilityIdentifier("delivery-pipeline-result-filter")"#,
            #"accessibilityIdentifier("delivery-pipeline-matrix")"#,
            #"accessibilityIdentifier("delivery-pipeline-current-blockers")"#,
            #"accessibilityIdentifier("delivery-pipeline-identity")"#,
            #"accessibilityIdentifier("delivery-pipeline-acceptance-identity")"#,
            #"accessibilityIdentifier("delivery-graph-details")"#,
            #"accessibilityIdentifier("delivery-stage-\(stage.stageID)")"#,
            #"accessibilityIdentifier("delivery-node-\(node.nodeID)")"#,
            #"accessibilityIdentifier("delivery-rule-\(rule.ruleCode)")"#,
            #"accessibilityIdentifier("delivery-condition-\(condition.conditionID)")"#,
            #"accessibilityIdentifier("delivery-blocker-\(blocker.ruleCode)")"#,
            #"accessibilityIdentifier("delivery-compliance-\(compliance.title.lowercased())")"#,
            #".accessibilityLabel("阶段 \(stage.ordinal)，\(title)，\(stage.state.title)")"#,
            #".accessibilityLabel("节点 \(node.ordinal)，\(node.title)，\(node.state.title)")"#,
            ".accessibilityAddTraits(.isHeader)",
            ".accessibilityAddTraits(isSelected ? .isSelected : [])",
            ".frame(minHeight: 44)",
            ".disabled(!model.canRefresh)",
            "focusedNodeList",
            "flowSidebar",
            "focusedNodeSection",
            "node.description",
            "selectedNodeBlockerRules",
            "selectedNodePendingConditionCount",
            "focusedNodeRules",
            "nodePathRoleTitle",
        ] {
            XCTAssertTrue(source.contains(marker), "Missing accessibility/layout marker: \(marker)")
        }

        let focusedDetail = try sourceBlock(named: "focusedNodeList", in: source)
        for marker in [
            "focusedNodeSection",
            "currentBlockersSection",
            "nextConditionsSection",
            "matrixSection",
            "factsSection",
            "graphSection",
        ] {
            XCTAssertTrue(focusedDetail.contains(marker), "Focused detail column is missing: \(marker)")
        }
        XCTAssertFalse(focusedDetail.contains("stageSection"))
        XCTAssertFalse(focusedDetail.contains("nodeSection"))

        let flowSidebar = try sourceBlock(named: "flowSidebar", in: source)
        for marker in ["summarySection", "progressSections", "identityRow"] {
            XCTAssertTrue(flowSidebar.contains(marker), "Flow sidebar is missing: \(marker)")
        }
        XCTAssertFalse(flowSidebar.contains("matrixSection"))

        let focusedIndex = try XCTUnwrap(source.range(of: "focusedNodeList")).lowerBound
        let flowIndex = try XCTUnwrap(source.range(of: "flowSidebar")).lowerBound
        XCTAssertLessThan(focusedIndex, flowIndex, "Wide layout must place focused details left of the flow chain")
        XCTAssertTrue(source.contains(".frame(width: 300)"))
        for forbidden in [
            "GitHubWrite", "Execute", "S3", "transition workItem", "advanceNode",
            "regularMaterial", "thinMaterial", "ultraThinMaterial", "GlassEffectContainer",
            "RoundedRectangle", "Capsule(", "LazyHStack", "ScrollView(.horizontal)",
            "StageTile", "NodeTile", "PipelineSection(",
        ] {
            XCTAssertFalse(source.contains(forbidden), "Pipeline view violates HIG/read-only contract: \(forbidden)")
        }
        let peekSource = try String(contentsOf: root.appendingPathComponent(
            "Sources/KshiftUI/WorkList/WorkItemPeek.swift"
        ), encoding: .utf8)
        XCTAssertTrue(peekSource.contains(".background(.background)"))
        XCTAssertEqual(
            peekSource.components(separatedBy: ".background(.bar)").count - 1,
            2,
            "Peek materials must stay limited to the header and mode toolbar."
        )
    }

    func testAcceptanceIdentityAccessibilityIsOptInOnly() throws {
        XCTAssertFalse(
            DeliveryPipelineIdentityAccessibility.acceptanceMode(for: [:])
        )
        XCTAssertFalse(
            DeliveryPipelineIdentityAccessibility.acceptanceMode(
                for: ["KSHIFT_ACCEPTANCE_MODE": "0"]
            )
        )
        XCTAssertTrue(
            DeliveryPipelineIdentityAccessibility.acceptanceMode(
                for: ["KSHIFT_ACCEPTANCE_MODE": "1"]
            )
        )
        let source = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Sources/KshiftUI/Pipeline/DeliveryPipelineView.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(source.contains("delivery-pipeline-acceptance-identity"))
        XCTAssertTrue(source.contains("KSHIFT_ACCEPTANCE_MODE"))
        XCTAssertTrue(source.contains("delivery-pipeline-identity"))
    }

    func testWorkListPeekAddsOneReadOnlyPipelineEntry() async throws {
        let snapshot = try snapshot(try fixture(), projectID: Fixture.focus.id)
        let client = Fixture.client()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "k332-\(UUID().uuidString)"))
        let model = AppModel(
            client: client,
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            preferencesStore: PlannerViewPreferencesStore(defaults: defaults, keyPrefix: "k332-planner")
        )
        await model.bootstrap()
        let item = WorkItem(
            id: WorkItemID(
                projectID: Fixture.focus.id,
                provider: .github,
                kind: .issue,
                objectID: snapshot.anchorObjectID
            ),
            kind: .issue,
            title: "统一交付工单流水线事实裁决",
            summary: "只读展示 Core 裁决。",
            status: .review,
            source: WorkItemSource(
                provider: .github,
                displayName: "wyz541/Kshift",
                bindingID: snapshot.factsSources[0].bindingID,
                objectID: snapshot.anchorObjectID,
                externalObjectID: "I_329",
                webURL: "https://github.com/wyz541/Kshift/issues/329",
                sourceVersion: "fixture:v4",
                freshness: .fresh,
                metadata: WorkItemSourceMetadata(number: 329, authorLogin: "wyz541", rawState: "OPEN")
            )
        )
        model.externalWorkItems = [item]
        let session = WorkListSession(
            model: model,
            tabID: UUID(),
            preferencesStore: WorkListPreferencesStore(defaults: defaults, keyPrefix: "k332-work-list")
        )
        session.synchronizeWithProject()
        session.select(item.id)
        let peek = WorkItemPeek(model: model, session: session, item: item, onClose: {})
        let destination = try XCTUnwrap(WorkItemPipelineDestination(item: item))
        XCTAssertEqual(destination.anchorObjectID, snapshot.anchorObjectID)
        if ProcessInfo.processInfo.environment["KSHIFT_PIPELINE_VISUAL_DIR"] != nil {
            let before = try await capture(
                peek.preferredColorScheme(.light),
                size: CGSize(width: 540, height: 760),
                name: "pipeline-before-work-item-peek"
            )
            let after = try await capture(
                peek
                    .environment(\.kshiftDeliveryPipelineProvider, StaticPipelineProvider(snapshot: snapshot))
                    .preferredColorScheme(.light),
                size: CGSize(width: 540, height: 760),
                name: "pipeline-after-work-item-peek",
                expectedVisibleText: ["当前节点"]
            )
            let afterDark = try await capture(
                peek
                    .environment(\.kshiftDeliveryPipelineProvider, StaticPipelineProvider(snapshot: snapshot))
                    .preferredColorScheme(.dark),
                size: CGSize(width: 540, height: 760),
                name: "pipeline-after-work-item-peek-dark",
                expectedVisibleText: ["当前节点"],
                appearance: .darkAqua
            )
            XCTAssertNotEqual(before, after)
            XCTAssertNotEqual(after, afterDark)
        }
    }

    func testNativeRegularAndNarrowFixtureRendersWithoutClipping() async throws {
        guard ProcessInfo.processInfo.environment["KSHIFT_PIPELINE_VISUAL_DIR"] != nil else {
            throw XCTSkip("Set KSHIFT_PIPELINE_VISUAL_DIR for native pipeline visual evidence.")
        }
        let snapshot = try fixture()
        let regular = try await capture(
            DeliveryPipelineView(snapshot: snapshot)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_180, height: 1_420),
            name: "pipeline-after-regular"
        )
        let narrow = try await capture(
            DeliveryPipelineView(snapshot: snapshot)
                .preferredColorScheme(.light),
            size: CGSize(width: 760, height: 1_260),
            name: "pipeline-after-narrow"
        )
        let dark = try await capture(
            DeliveryPipelineView(snapshot: snapshot)
                .preferredColorScheme(.dark),
            size: CGSize(width: 1_180, height: 1_420),
            name: "pipeline-after-dark",
            appearance: .darkAqua
        )
        let accessibility = try await capture(
            DeliveryPipelineView(snapshot: snapshot)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: CGSize(width: 760, height: 1_260),
            name: "pipeline-after-accessibility3"
        )
        let regularFull = try await capture(
            DeliveryPipelineView(snapshot: snapshot, initialNodeID: "fix_review")
                .preferredColorScheme(.light),
            size: CGSize(width: 1_180, height: 2_300),
            name: "pipeline-after-regular-full"
        )
        let sheetModel = DeliveryPipelineViewModel(
            projectID: snapshot.projectID,
            anchorObjectID: snapshot.anchorObjectID,
            anchorTitle: "Production sheet",
            provider: StaticPipelineProvider(snapshot: snapshot)
        )
        await sheetModel.load()
        let productionSheet = try await capture(
            DeliveryPipelineHostView(
                model: sheetModel,
                initialNodeID: "issue_ticket",
                loadOnAppear: false
            )
            .preferredColorScheme(.light),
            size: CGSize(width: 860, height: 580),
            name: "pipeline-production-sheet-860x580"
        )
        let truncated = try await capture(
            DeliveryPipelineView(snapshot: try snapshotWithTruncatedGraph(snapshot))
                .preferredColorScheme(.light),
            size: CGSize(width: 1_180, height: 1_420),
            name: "pipeline-truncated-unknown"
        )
        let loading = try await capture(
            DeliveryPipelineHostView(
                projectID: snapshot.projectID,
                anchorObjectID: snapshot.anchorObjectID,
                anchorTitle: "Loading fixture",
                provider: SuspendingPipelineProvider()
            )
            .preferredColorScheme(.light),
            size: CGSize(width: 860, height: 580),
            name: "pipeline-loading",
            expectedVisibleText: ["正在从 Core 读取统一裁决"]
        )
        let refreshModel = DeliveryPipelineViewModel(
            projectID: snapshot.projectID,
            anchorObjectID: snapshot.anchorObjectID,
            anchorTitle: "Refresh failure fixture",
            provider: PipelineStub(outputs: [
                .success(snapshot),
                .failure(.unavailable("temporary outage")),
            ])
        )
        await refreshModel.load()
        await refreshModel.load()
        let refreshFailure = try await capture(
            DeliveryPipelineHostView(
                model: refreshModel,
                initialNodeID: "fix_review",
                loadOnAppear: false
            )
            .preferredColorScheme(.light),
            size: CGSize(width: 1_180, height: 760),
            name: "pipeline-refresh-failure",
            expectedVisibleText: ["刷新失败，仍显示上次 Core 裁决"]
        )
        let permission = try await capture(
            DeliveryPipelineStaticStateView(
                title: "无权读取流水线",
                message: "当前角色没有 project_viewer 权限。",
                symbol: "lock.shield"
            ),
            size: CGSize(width: 860, height: 580),
            name: "pipeline-permission-denied"
        )
        XCTAssertGreaterThan(regular.count, 10_000)
        XCTAssertGreaterThan(narrow.count, 10_000)
        XCTAssertGreaterThan(dark.count, 10_000)
        XCTAssertGreaterThan(accessibility.count, 10_000)
        XCTAssertGreaterThan(regularFull.count, 10_000)
        XCTAssertGreaterThan(truncated.count, 10_000)
        XCTAssertGreaterThan(loading.count, 5_000)
        XCTAssertGreaterThan(refreshFailure.count, 10_000)
        XCTAssertGreaterThan(productionSheet.count, 10_000)
        XCTAssertGreaterThan(permission.count, 2_000)
        XCTAssertNotEqual(regular, narrow)
        XCTAssertNotEqual(regular, dark)
    }
    #endif

    private func visibleStageTitle(_ stage: DeliveryPipelineStageSnapshot) -> String {
        switch stage.stageID {
        case "requirements_intake": return "需求补充"
        case "development_plan": return "方案确认"
        case "issue_work": return "Issue 执行"
        default: return stage.title
        }
    }

    private func workItem(
        kind: WorkItemKind,
        projectID: String,
        sourceObjectID: String?
    ) -> WorkItem {
        WorkItem(
            id: WorkItemID(
                projectID: projectID,
                provider: .github,
                kind: kind,
                objectID: "fallback-\(kind.rawValue)"
            ),
            kind: kind,
            title: "\(kind.title) pipeline anchor",
            status: .review,
            source: WorkItemSource(
                provider: .github,
                displayName: "wyz541/Kshift",
                bindingID: "00000000-0000-4000-8000-000000000201",
                objectID: sourceObjectID,
                externalObjectID: "external-\(kind.rawValue)",
                sourceVersion: "fixture:v1",
                freshness: .fresh
            )
        )
    }

    private func snapshot(
        _ snapshot: DeliveryPipelineSnapshot,
        projectID: String? = nil,
        anchorObjectID: String? = nil,
        rulesetVersion: UInt32? = nil,
        resultVersion: String? = nil
    ) throws -> DeliveryPipelineSnapshot {
        var root = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot)) as? [String: Any]
        )
        if let projectID {
            root["project_id"] = projectID
        }
        if let anchorObjectID {
            root["anchor_object_id"] = anchorObjectID
            var graph = try XCTUnwrap(root["graph"] as? [String: Any])
            graph["anchor_object_id"] = anchorObjectID
            root["graph"] = graph
        }
        if let rulesetVersion {
            var ruleset = try XCTUnwrap(root["ruleset"] as? [String: Any])
            ruleset["version"] = rulesetVersion
            root["ruleset"] = ruleset
        }
        if let resultVersion {
            root["result_version"] = resultVersion
        }
        let data = try JSONSerialization.data(withJSONObject: root)
        return try JSONDecoder().decode(DeliveryPipelineSnapshot.self, from: data)
    }

    private func snapshotWithTruncatedGraph(_ snapshot: DeliveryPipelineSnapshot) throws -> DeliveryPipelineSnapshot {
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot)) as? [String: Any]
        )
        var graph = try XCTUnwrap(object["graph"] as? [String: Any])
        graph["truncated"] = true
        object["graph"] = graph
        object["compliance"] = 3
        var nodes = try XCTUnwrap(object["nodes"] as? [[String: Any]])
        for nodeIndex in nodes.indices {
            var rules = try XCTUnwrap(nodes[nodeIndex]["rules"] as? [[String: Any]])
            for ruleIndex in rules.indices where rules[ruleIndex]["kind"] as? Int == 6 {
                rules[ruleIndex]["result"] = 3
            }
            nodes[nodeIndex]["rules"] = rules
        }
        object["nodes"] = nodes
        let data = try JSONSerialization.data(withJSONObject: object)
        return try JSONDecoder().decode(DeliveryPipelineSnapshot.self, from: data)
    }

    private func snapshotWithEveryRuleMarkedPass(_ snapshot: DeliveryPipelineSnapshot) throws -> DeliveryPipelineSnapshot {
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot)) as? [String: Any]
        )
        var nodes = try XCTUnwrap(object["nodes"] as? [[String: Any]])
        for nodeIndex in nodes.indices {
            var rules = try XCTUnwrap(nodes[nodeIndex]["rules"] as? [[String: Any]])
            for ruleIndex in rules.indices {
                rules[ruleIndex]["result"] = 1
            }
            nodes[nodeIndex]["rules"] = rules
        }
        var firstRules = try XCTUnwrap(nodes[0]["rules"] as? [[String: Any]])
        var firstEvidence = try XCTUnwrap(firstRules[0]["evidence"] as? [[String: Any]])
        firstEvidence[0]["freshness"] = 3
        firstEvidence[0]["source_authority"] = 2
        firstRules[0]["evidence"] = firstEvidence
        nodes[0]["rules"] = firstRules
        object["nodes"] = nodes
        let data = try JSONSerialization.data(withJSONObject: object)
        return try JSONDecoder().decode(DeliveryPipelineSnapshot.self, from: data)
    }

    private func sourceBlock(named name: String, in source: String) throws -> String {
        let marker = "private var \(name): some View {"
        let start = try XCTUnwrap(source.range(of: marker))
        let tail = source[start.upperBound...]
        let end = try XCTUnwrap(tail.range(of: "\n    }\n"))
        return String(tail[..<end.lowerBound])
    }

    #if os(macOS)
    private func capture<V: View>(
        _ view: V,
        size: CGSize,
        name: String,
        expectedVisibleText: [String] = [],
        appearance: NSAppearance.Name = .aqua
    ) async throws -> Data {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view)
        let window = NSWindow(
            contentRect: NSRect(origin: CGPoint(x: -2_000, y: 0), size: size),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        window.setContentSize(size)
        window.orderBack(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(180))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        if !expectedVisibleText.isEmpty {
            try assertVisibleText(expectedVisibleText, in: png)
        }
        if let output = ProcessInfo.processInfo.environment["KSHIFT_PIPELINE_VISUAL_DIR"] {
            let directory = URL(fileURLWithPath: output, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try png.write(to: directory.appendingPathComponent("\(name).png"))
        }
        return png
    }

    private func assertVisibleText(_ expected: [String], in png: Data) throws {
        let image = try XCTUnwrap(NSImage(data: png))
        let cgImage = try XCTUnwrap(
            image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        )
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: cgImage).perform([request])
        let observed = (request.results ?? [])
            .compactMap { $0.topCandidates(1).first?.string }
            .joined()
            .filter { !$0.isWhitespace }
        for text in expected {
            let target = text.filter { !$0.isWhitespace }
            XCTAssertTrue(
                observed.contains(target),
                "Expected rendered pipeline to visibly contain \(text); observed \(observed)"
            )
        }
    }
    #endif
}

private struct SuspendingPipelineProvider: DeliveryPipelineProviding {
    func deliveryPipeline(
        projectID: String,
        anchorObjectID: String,
        rulesetVersion: String?
    ) async throws -> DeliveryPipelineSnapshot {
        _ = (projectID, anchorObjectID, rulesetVersion)
        try await Task.sleep(for: .seconds(30))
        throw DeliveryPipelineError.unavailable("timed out")
    }
}

private struct StaticPipelineProvider: DeliveryPipelineProviding {
    let snapshot: DeliveryPipelineSnapshot

    func deliveryPipeline(
        projectID: String,
        anchorObjectID: String,
        rulesetVersion: String?
    ) async throws -> DeliveryPipelineSnapshot {
        _ = rulesetVersion
        guard projectID == snapshot.projectID, anchorObjectID == snapshot.anchorObjectID else {
            throw DeliveryPipelineError.invalidAnchor("fixture mismatch")
        }
        return snapshot
    }
}

private actor PipelineStub: DeliveryPipelineProviding {
    private var outputs: [Result<DeliveryPipelineSnapshot, DeliveryPipelineError>]
    private(set) var callCount = 0
    private(set) var requestedRulesetVersions: [String?] = []
    private(set) var requestedProjectIDs: [String] = []
    private(set) var requestedAnchorObjectIDs: [String] = []

    init(outputs: [Result<DeliveryPipelineSnapshot, DeliveryPipelineError>]) {
        self.outputs = outputs
    }

    func deliveryPipeline(
        projectID: String,
        anchorObjectID: String,
        rulesetVersion: String?
    ) async throws -> DeliveryPipelineSnapshot {
        requestedProjectIDs.append(projectID)
        requestedAnchorObjectIDs.append(anchorObjectID)
        requestedRulesetVersions.append(rulesetVersion)
        callCount += 1
        guard !outputs.isEmpty else { throw PipelineStubError.missingOutput }
        switch outputs.removeFirst() {
        case let .success(snapshot): return snapshot
        case let .failure(error): throw error
        }
    }
}

private enum PipelineStubError: Error { case missingOutput }

#if os(macOS)
private struct DeliveryPipelineStaticStateView: View {
    let title: String
    let message: String
    let symbol: String

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(message)
        } actions: {
            Button("重新检测") {}
                .buttonStyle(.glassProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }
}
#endif
