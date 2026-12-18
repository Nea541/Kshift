import KshiftPresentation
import Foundation
import SwiftUI

public extension EnvironmentValues {
    @Entry var kshiftDeliveryPipelineProvider: (any DeliveryPipelineProviding)? = nil
}

@MainActor
public struct DeliveryPipelineHostView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: DeliveryPipelineViewModel
    private let initialNodeID: String?
    private let loadOnAppear: Bool
    private let showsHeader: Bool
    private let onClose: (() -> Void)?

    public init(
        projectID: String,
        anchorObjectID: String,
        anchorTitle: String,
        rulesetVersion: String? = nil,
        initialNodeID: String? = nil,
        provider: any DeliveryPipelineProviding,
        showsHeader: Bool = true,
        onClose: (() -> Void)? = nil
    ) {
        _model = StateObject(wrappedValue: DeliveryPipelineViewModel(
            projectID: projectID,
            anchorObjectID: anchorObjectID,
            anchorTitle: anchorTitle,
            rulesetVersion: rulesetVersion,
            provider: provider
        ))
        self.initialNodeID = initialNodeID
        loadOnAppear = true
        self.showsHeader = showsHeader
        self.onClose = onClose
    }

    init(
        model: DeliveryPipelineViewModel,
        initialNodeID: String? = nil,
        loadOnAppear: Bool = false,
        showsHeader: Bool = true,
        onClose: (() -> Void)? = nil
    ) {
        _model = StateObject(wrappedValue: model)
        self.initialNodeID = initialNodeID
        self.loadOnAppear = loadOnAppear
        self.showsHeader = showsHeader
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: 0) {
            if showsHeader {
                header
                Divider()
            }
            content
        }
        .background(.background)
        .task {
            if loadOnAppear { await model.load() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("delivery-pipeline-view")
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("统一交付工单流水线")
                    .font(.headline)
                HStack(spacing: 6) {
                    Text(model.anchorTitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text(shortID(model.anchorObjectID))
                        .font(.caption.monospaced())
                        .foregroundStyle(.tertiary)
                        .textSelection(.enabled)
                }
            }
            Spacer(minLength: 8)
            Button {
                Task { await model.load() }
            } label: {
                Label("重新检测", systemImage: "arrow.clockwise")
                    .frame(minHeight: 28)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .frame(minHeight: 44)
            .disabled(!model.canRefresh)
            .accessibilityIdentifier("delivery-pipeline-refresh")
            Button {
                if let onClose {
                    onClose()
                } else {
                    dismiss()
                }
            } label: {
                Image(systemName: "xmark")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("关闭流水线")
            .accessibilityIdentifier("delivery-pipeline-close")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }

    @ViewBuilder
    private var content: some View {
        if let snapshot = model.snapshot {
            VStack(spacing: 0) {
                if case let .failed(error) = model.phase {
                    refreshFailureBanner(error)
                }
                if let notice = model.identityNotice {
                    identityChangeBanner(notice)
                }
                if model.phase == .loading {
                    ProgressView("正在重新读取同一裁决口径…")
                        .controlSize(.small)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity)
                        .overlay(alignment: .bottom) { Divider() }
                        .accessibilityIdentifier("delivery-pipeline-refreshing")
                }
                DeliveryPipelineView(snapshot: snapshot, initialNodeID: initialNodeID)
            }
        } else {
            switch model.phase {
            case .idle, .loading:
                loadingView
            case .empty:
                emptyView
            case let .failed(error):
                errorView(error)
            case .loaded:
                emptyView
            }
        }
    }

    private func refreshFailureBanner(_ error: DeliveryPipelineError) -> some View {
        HStack(spacing: 10) {
            Label("刷新失败，仍显示上次 Core 裁决", systemImage: "exclamationmark.triangle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
            Text(error.localizedDescription)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 8)
            if model.canRetry {
                Button("重新检测") { Task { await model.load() } }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("delivery-pipeline-refresh-retry")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("delivery-pipeline-refresh-failure")
    }

    private func identityChangeBanner(_ notice: String) -> some View {
        Label(notice, systemImage: "arrow.triangle.2.circlepath")
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) { Divider() }
            .accessibilityIdentifier("delivery-pipeline-result-changed")
    }

    private var loadingView: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("正在从 Core 读取统一裁决…")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("delivery-pipeline-loading")
    }

    private var emptyView: some View {
        ContentUnavailableView {
            Label("没有可显示的流水线裁决", systemImage: "tray")
        } description: {
            Text("Core 未返回冻结的 Stage/Node 模板。客户端不会自行补造状态。")
        } actions: {
            Button("重新检测") { Task { await model.load() } }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("delivery-pipeline-empty-refresh")
        }
        .accessibilityIdentifier("delivery-pipeline-empty")
    }

    private func errorView(_ error: DeliveryPipelineError) -> some View {
        ContentUnavailableView {
            Label(
                error.isPermissionDenied ? "无权读取流水线" : "流水线读取失败",
                systemImage: error.isPermissionDenied ? "lock.shield" : "exclamationmark.triangle"
            )
        } description: {
            Text(error.localizedDescription)
        } actions: {
            if model.canRetry {
                Button("重新检测") { Task { await model.load() } }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("delivery-pipeline-retry")
            }
        }
        .accessibilityIdentifier("delivery-pipeline-error")
    }

    private func shortID(_ value: String) -> String {
        value.count > 18 ? "\(value.prefix(10))…\(value.suffix(5))" : value
    }
}

@MainActor
struct DeliveryPipelineView: View {
    let snapshot: DeliveryPipelineSnapshot
    let initialNodeID: String?

    @State var selectedStageID: String?
    @State var selectedNodeID: String?
    @State private var resultFilter: DeliveryPipelineRuleResult?
    @State private var showsTechnicalDetails = false
    @State private var showsGraphDetails = false

    init(snapshot: DeliveryPipelineSnapshot, initialNodeID: String? = nil) {
        self.snapshot = snapshot
        self.initialNodeID = initialNodeID
        let selection = Self.resolveInitialSelection(snapshot: snapshot, preferredNodeID: initialNodeID)
        _selectedStageID = State(initialValue: selection.stageID)
        _selectedNodeID = State(initialValue: selection.nodeID)
    }

    var body: some View {
        GeometryReader { proxy in
            Group {
                if proxy.size.width >= 860 {
                    HStack(spacing: 0) {
                        focusedNodeList
                        Divider()
                        flowSidebar
                            .frame(width: 300)
                    }
                } else {
                    List {
                        focusedNodeSection
                        currentBlockersSection
                        nextConditionsSection
                        matrixSection
                        factsSection
                        graphSection
                        summarySection
                        progressSections
                        identityRow
                    }
                    .listStyle(.inset)
                    .accessibilityIdentifier("delivery-pipeline-narrow-list")
                }
            }
            .background(.background)
        }
        .onChange(of: snapshot.resultVersion, initial: true) { _, _ in
            ensureSelection()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("delivery-pipeline-view")
    }

    private var focusedNodeList: some View {
        List {
            focusedNodeSection
            currentBlockersSection
            nextConditionsSection
            matrixSection
            factsSection
            graphSection
        }
        .listStyle(.inset)
        .accessibilityIdentifier("delivery-pipeline-main")
    }

    private var flowSidebar: some View {
        List {
            summarySection
            progressSections
            identityRow
        }
        .listStyle(.inset)
        .accessibilityIdentifier("delivery-pipeline-status-sidebar")
    }

    private var summarySection: some View {
        Section {
            statusOverviewRow
            summaryMetricsRow
            countsRow
            technicalDisclosureRow
        } header: {
            PipelineSectionHeader(title: "总体状态", subtitle: nil)
        }
        .accessibilityIdentifier("delivery-pipeline-summary")
    }

    private var statusOverviewRow: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                ComplianceBadge(compliance: snapshot.compliance)
                Spacer(minLength: 8)
                Text("只读裁决")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(title(forNode: snapshot.effectiveNodeID))
                .font(.callout.weight(.semibold))
            Text(snapshot.compliance.explanation)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("当前查看：\(title(forStage: selectedStageID ?? snapshot.effectiveStageID)) · \(selectedNodeTitle)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("delivery-pipeline-selection")
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    private var summaryMetricsRow: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
            summaryValue("交付阶段", title(forStage: snapshot.effectiveStageID))
            summaryValue("流转状态", transitionStatusTitle)
            summaryValue("下一步", nextActionSummary)
        }
        .padding(.vertical, 2)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
    }

    private func summaryValue(_ title: String, _ value: String) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
            Text(value)
                .font(.callout.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .gridColumnAlignment(.leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var countsRow: some View {
        HStack(spacing: 16) {
            PipelineCountLabel(
                title: "阻断",
                value: snapshot.blockers.count,
                symbol: "octagon.fill",
                tint: .red
            )
            PipelineCountLabel(
                title: "风险",
                value: snapshot.warnings.count,
                symbol: "exclamationmark.triangle.fill",
                tint: .orange
            )
            PipelineCountLabel(
                title: "待满足",
                value: snapshot.nextConditions.count,
                symbol: "checkmark.circle",
                tint: .secondary
            )
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
    }

    private var focusedNodeSection: some View {
        Section {
            if let node = selectedNode {
                focusedNodeOverviewRow(node)
                focusedNodeMetricsRow(node)
                focusedNodeCountsRow
            } else {
                Text("当前没有可展示的核验节点。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } header: {
            PipelineSectionHeader(
                title: "当前节点",
                subtitle: selectedNode.map { "\(title(forStage: $0.stageID)) · 节点 \($0.ordinal)" }
            )
        }
        .accessibilityIdentifier("delivery-pipeline-focused-node")
    }

    private func focusedNodeOverviewRow(_ node: DeliveryPipelineNodeSnapshot) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: nodeStateSymbol(node.state))
                .font(.title3)
                .foregroundStyle(nodeStateTint(node.state))
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(node.title)
                    .font(.title3.weight(.semibold))
                Text(node.description)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Text(node.state.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(nodeStateTint(node.state))
                    if snapshot.effectiveNodeID == node.nodeID {
                        Label("有效节点", systemImage: "location.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                    }
                    if snapshot.inferredNodeID == node.nodeID {
                        Label("推断节点", systemImage: "sparkles")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer(minLength: 8)

            Text("只读裁决")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    private func focusedNodeMetricsRow(_ node: DeliveryPipelineNodeSnapshot) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
            summaryValue("所属阶段", title(forStage: node.stageID))
            summaryValue("节点序号", "第 \(node.ordinal) 步")
            summaryValue("路径定位", nodePathRoleTitle(node))
            summaryValue("核验条件", "\(node.rules.count) 项")
        }
        .padding(.vertical, 2)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
    }

    private var focusedNodeCountsRow: some View {
        HStack(spacing: 16) {
            PipelineCountLabel(
                title: "阻断",
                value: selectedNodeBlockerRules.count,
                symbol: "octagon.fill",
                tint: .red
            )
            PipelineCountLabel(
                title: "风险",
                value: selectedNodeWarningCount,
                symbol: "exclamationmark.triangle.fill",
                tint: .orange
            )
            PipelineCountLabel(
                title: "待满足",
                value: selectedNodePendingConditionCount,
                symbol: "checkmark.circle",
                tint: .secondary
            )
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
    }

    private var technicalDisclosureRow: some View {
        DisclosureGroup("技术信息", isExpanded: $showsTechnicalDetails) {
            VStack(alignment: .leading, spacing: 6) {
                LabeledContent("事实版本", value: "r\(snapshot.factsRevision)")
                LabeledContent("模板", value: templateIdentity)
                LabeledContent("规则集", value: rulesetIdentity)
                LabeledContent("结构", value: "\(snapshot.stages.count) 个阶段 · \(snapshot.nodes.count) 个步骤 · \(snapshot.allRules.count) 项条件")
            }
            .padding(.top, 6)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(minHeight: 44, alignment: .leading)
    }

    private var progressSections: some View {
        Group {
            stageSection
            nodeSection
        }
        .accessibilityIdentifier("delivery-pipeline-path")
    }

    private var stageSection: some View {
        let stages = snapshot.stages.sorted(by: ordinalOrder)
        return Section {
            ForEach(stages, id: \.id) { stage in
                StageRow(
                    stage: stage,
                    title: title(forStage: stage.stageID),
                    isSelected: selectedStageID == stage.stageID,
                    isEffective: snapshot.effectiveStageID == stage.stageID
                ) {
                    selectedStageID = stage.stageID
                    if !stage.nodeIDs.contains(selectedNodeID ?? ""), let first = stage.nodeIDs.first {
                        selectedNodeID = first
                    }
                }
                .listRowBackground(
                    selectedStageID == stage.stageID
                        ? Color.accentColor.opacity(0.12)
                        : Color.clear
                )
            }
        } header: {
            PipelineSectionHeader(title: "交付链路", subtitle: pipelineProgressSummary)
        }
        .accessibilityIdentifier("delivery-stage-rail")
    }

    private var nodeSection: some View {
        let nodes = snapshot.nodes.sorted(by: ordinalOrder)
        return Section {
            if nodes.isEmpty {
                Text("当前没有可展示的核验步骤。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 8) {
                    Text("聚焦节点")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    nodeFilterPicker
                }
                .frame(minHeight: 44)
                .accessibilityElement(children: .contain)

                ForEach(nodes, id: \.id) { node in
                    NodeRow(
                        node: node,
                        isSelected: selectedNodeID == node.nodeID,
                        isEffective: snapshot.effectiveNodeID == node.nodeID,
                        isInferred: snapshot.inferredNodeID == node.nodeID
                    ) {
                        selectedNodeID = node.nodeID
                        selectedStageID = node.stageID
                    }
                    .listRowBackground(
                        selectedNodeID == node.nodeID
                            ? Color.accentColor.opacity(0.12)
                            : Color.clear
                    )
                }
            }
        } header: {
            PipelineSectionHeader(title: "核验步骤", subtitle: "\(nodes.count) 项 · 按交付顺序")
        }
        .accessibilityIdentifier("delivery-node-rail")
    }

    private var matrixSection: some View {
        Section {
            matrixFilterRow
            if filteredRules.isEmpty {
                ContentUnavailableView {
                    Label("当前节点没有匹配规则", systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text("清除结果筛选。不会在客户端生成 PASS。")
                }
                .frame(maxWidth: .infinity, minHeight: 120)
                .accessibilityIdentifier("delivery-pipeline-matrix-empty")
            } else {
                ForEach(filteredRules, id: \.id) { rule in
                    DeliveryPipelineRuleRow(
                        rule: rule,
                        nodeTitle: title(forNode: rule.nodeID),
                        blocker: snapshot.blockers.contains { $0.id == rule.id },
                        warning: snapshot.warnings.contains { $0.id == rule.id }
                    )
                }
            }
        } header: {
            PipelineSectionHeader(
                title: "核验明细",
                subtitle: "\(filteredRules.count) / \(focusedNodeRules.count) 项"
            )
        }
        .accessibilityIdentifier("delivery-pipeline-matrix")
    }

    private var matrixFilterRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                resultFilterPicker
                Spacer(minLength: 0)
                filterCountLabel
            }
            VStack(alignment: .leading, spacing: 8) {
                resultFilterPicker
                filterCountLabel
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var nodeFilterPicker: some View {
        if let firstNode = orderedNodes.first {
            Picker("聚焦节点", selection: focusedNodeSelectionBinding) {
                ForEach(orderedNodes, id: \.id) { node in
                    Text("\(node.ordinal). \(node.title)").tag(node.nodeID)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .accessibilityLabel("聚焦节点：\(selectedNodeTitle)")
            .accessibilityIdentifier("delivery-pipeline-node-filter")
            .onAppear {
                if selectedNodeID == nil {
                    selectedNodeID = firstNode.nodeID
                    selectedStageID = firstNode.stageID
                }
            }
        }
    }

    private var resultFilterPicker: some View {
        Picker("结果", selection: resultFilterBinding) {
            Text("全部结果").tag(Optional<DeliveryPipelineRuleResult>.none)
            ForEach(DeliveryPipelineRuleResult.allCases.filter { $0 != .unspecified }, id: \.rawValue) { result in
                Text(resultDisplayTitle(result)).tag(Optional(result))
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .accessibilityLabel("结果筛选：\(selectedResultTitle)")
        .accessibilityIdentifier("delivery-pipeline-result-filter")
    }

    private var filterCountLabel: some View {
        Text("\(filteredRules.count)/\(focusedNodeRules.count)")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityLabel("当前显示 \(filteredRules.count) 项，共 \(focusedNodeRules.count) 项")
            .accessibilityIdentifier("delivery-pipeline-filter-count")
    }

    private var focusedNodeSelectionBinding: Binding<String> {
        Binding(
            get: { selectedNodeID ?? orderedNodes.first?.nodeID ?? "" },
            set: { value in
                selectedNodeID = value
                if let node = snapshot.node(id: value) {
                    selectedStageID = node.stageID
                }
            }
        )
    }

    private var resultFilterBinding: Binding<DeliveryPipelineRuleResult?> {
        Binding(get: { resultFilter }, set: { resultFilter = $0 })
    }

    @ViewBuilder
    private var currentBlockersSection: some View {
        if !selectedNodeBlockerRules.isEmpty {
            Section {
                ForEach(selectedNodeBlockerRules.prefix(4), id: \.id) { blocker in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Label("阻断", systemImage: "octagon.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.red)
                            Text(title(forNode: blocker.nodeID))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 8)
                            Text(blocker.ruleCode)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Text(blocker.requirement)
                            .font(.callout.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        if let condition = nextCondition(for: blocker) {
                            if !blocker.nextAction.isEmpty, blocker.nextAction != condition.description {
                                Label(blocker.nextAction, systemImage: "arrow.right")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Label(condition.description, systemImage: "arrow.right")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("delivery-condition-\(condition.conditionID)")
                        } else if !blocker.nextAction.isEmpty {
                            Label(blocker.nextAction, systemImage: "arrow.right")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("delivery-blocker-\(blocker.ruleCode)")
                }
                if selectedNodeBlockerRules.count > 4 {
                    Text("另有 \(selectedNodeBlockerRules.count - 4) 项阻断，可通过下方核验明细继续查看。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                PipelineSectionHeader(title: "需要先解决", subtitle: "当前节点 · 阻止进入下一交付阶段")
            }
            .accessibilityIdentifier("delivery-pipeline-current-blockers")
        }
    }

    private var nextConditionsSection: some View {
        let conditions = nextConditionsExcludingBlockers
        return Section {
            if conditions.isEmpty {
                Text(selectedNodePendingConditionCount == 0
                    ? "当前节点没有待满足的下一步条件。"
                    : "未满足条件均为上方阻断项，已合并显示。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(
                    conditions.sorted { $0.conditionID < $1.conditionID },
                    id: \.conditionID
                ) { condition in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "arrow.right.circle")
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(condition.kind.title)
                                    .font(.caption.weight(.semibold))
                                Text(title(forNode: condition.nodeID))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(condition.ruleCode)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Text(condition.description)
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("delivery-condition-\(condition.conditionID)")
                }
            }
        } header: {
            PipelineSectionHeader(title: "下一步条件", subtitle: "当前节点 · 满足后进入下一交付阶段")
        }
    }

    private var factsSection: some View {
        Section {
            ForEach(snapshot.factsSources, id: \.id) { source in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(shortID(source.bindingID))
                            .font(.caption.monospaced().weight(.semibold))
                            .textSelection(.enabled)
                        Spacer(minLength: 8)
                        FreshnessBadge(freshness: source.freshness, truncated: source.truncated)
                    }
                    Text("projection r\(source.projectionRevision)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let lastSuccess = source.lastSuccessAt {
                        Text("最近成功 \(lastSuccess.date.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
            }
        } header: {
            PipelineSectionHeader(title: "事实来源", subtitle: nil)
        }
    }

    private var graphSection: some View {
        Section {
            if snapshot.graph.truncated {
                Label("图谱已截断；不能把截断图当作完整证据。", systemImage: "scissors")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                    .padding(.vertical, 2)
            }
            ForEach(snapshot.graph.objects.filter { $0.objectID == snapshot.graph.anchorObjectID }) { object in
                GraphObjectRow(object: object, isAnchor: true)
            }
            ForEach(snapshot.graph.quarantined) { item in
                VStack(alignment: .leading, spacing: 3) {
                    Label("隔离 · \(item.reasonKind.title)", systemImage: "archivebox")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                    Text(item.externalObjectID)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                    Text(item.reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
            }
            DisclosureGroup("查看完整对象与关系", isExpanded: $showsGraphDetails) {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(snapshot.graph.objects.filter { $0.objectID != snapshot.graph.anchorObjectID }) { object in
                        GraphObjectRow(object: object, isAnchor: false)
                    }
                    if !snapshot.graph.edges.isEmpty {
                        Divider()
                        ForEach(snapshot.graph.edges) { edge in
                            Text("\(shortID(edge.sourceObjectID)) → \(shortID(edge.targetObjectID)) · \(edge.relationKind) · \(edge.authority)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(.top, 4)
            }
            .frame(minHeight: 44, alignment: .leading)
            .accessibilityIdentifier("delivery-graph-details")
        } header: {
            PipelineSectionHeader(
                title: "主锚点图谱",
                subtitle: "\(snapshot.graph.objects.count) 个对象 · \(snapshot.graph.edges.count) 条关系"
            )
        }
    }

    private var identityRow: some View {
        identityFooter
            .padding(.vertical, 4)
            .listRowSeparator(.hidden)
    }

    private var identityFooter: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("同一裁决 · 界面与 MCP 读取同一份交付快照")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            if let evaluatedAt = snapshot.evaluatedAt {
                Text("裁决时间 \(evaluatedAt.date.formatted(date: .abbreviated, time: .standard))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .modifier(
            DeliveryPipelineIdentityAccessibility(
                acceptanceMode: DeliveryPipelineIdentityAccessibility.acceptanceMode(
                    for: ProcessInfo.processInfo.environment
                ),
                acceptanceLabel: "project_id=\(snapshot.projectID) " +
                    "anchor_object_id=\(snapshot.anchorObjectID) " +
                    "facts_revision=\(snapshot.factsRevision) result=\(snapshot.resultVersion) " +
                    "ruleset=\(rulesetIdentity) template=\(templateIdentity)"
            )
        )
    }

    private func ensureSelection() {
        if let selectedNodeID,
           let node = snapshot.node(id: selectedNodeID) {
            selectedStageID = node.stageID
            return
        }
        let selection = Self.resolveInitialSelection(snapshot: snapshot, preferredNodeID: initialNodeID)
        selectedStageID = selection.stageID
        selectedNodeID = selection.nodeID
    }

    private static func resolveInitialSelection(
        snapshot: DeliveryPipelineSnapshot,
        preferredNodeID: String?
    ) -> (stageID: String?, nodeID: String?) {
        let candidateID = preferredNodeID.flatMap { snapshot.node(id: $0)?.nodeID }
            ?? snapshot.node(id: snapshot.effectiveNodeID)?.nodeID
            ?? snapshot.nodes.sorted { $0.ordinal < $1.ordinal }.first?.nodeID
        let node = candidateID.flatMap { snapshot.node(id: $0) }
        return (node?.stageID ?? snapshot.effectiveStageID, candidateID)
    }

    private var selectedNode: DeliveryPipelineNodeSnapshot? {
        selectedNodeID.flatMap { snapshot.node(id: $0) }
    }

    private var orderedNodes: [DeliveryPipelineNodeSnapshot] {
        snapshot.nodes.sorted(by: ordinalOrder)
    }

    private var selectedNodeTitle: String {
        selectedNodeID.map { title(forNode: $0) } ?? "未选择节点"
    }

    private func nodePathRoleTitle(_ node: DeliveryPipelineNodeSnapshot) -> String {
        if snapshot.effectiveNodeID == node.nodeID { return "当前有效节点" }
        if snapshot.inferredNodeID == node.nodeID { return "推断节点" }
        return "非当前有效路径"
    }

    private func nodeStateSymbol(_ state: DeliveryPipelineNodeState) -> String {
        switch state {
        case .completed: "checkmark.circle.fill"
        case .current: "location.fill"
        case .waiting: "clock"
        case .blocked: "octagon.fill"
        case .unspecified: "circle.dashed"
        }
    }

    private func nodeStateTint(_ state: DeliveryPipelineNodeState) -> Color {
        switch state {
        case .blocked: .red
        case .current: .accentColor
        case .completed, .waiting, .unspecified: .secondary
        }
    }

    private var selectedResultTitle: String {
        resultFilter.map(resultDisplayTitle) ?? "全部结果"
    }

    private var pipelineProgressSummary: String {
        let stages = snapshot.stages.sorted(by: ordinalOrder)
        let completed = stages.filter { $0.state == .completed }.count
        let effectiveOrdinal = stages.first(where: { $0.stageID == snapshot.effectiveStageID })?.ordinal ?? 0
        return "\(completed)/\(stages.count) 已完成 · 当前第 \(effectiveOrdinal.formatted()) 阶段"
    }

    private var transitionStatusTitle: String {
        if !snapshot.blockedTransitionID.isEmpty {
            return blockedTransitionTitle
        }
        if !snapshot.blockers.isEmpty {
            return "\(snapshot.blockers.count) 项阻断待处理"
        }
        if !snapshot.warnings.isEmpty {
            return "\(snapshot.warnings.count) 项风险需关注"
        }
        switch snapshot.compliance {
        case .compliant: return "可以进入下一阶段"
        case .blocked: return "存在硬性阻塞"
        case .unknown: return "缺少可证明事实"
        case .stale: return "等待事实刷新"
        case .unspecified: return "尚未形成裁决"
        }
    }

    private var nextActionSummary: String {
        guard let condition = snapshot.nextConditions.first else {
            return "等待下一次事实裁决"
        }
        if !condition.description.isEmpty {
            return condition.description
        }
        return "\(title(forNode: condition.nodeID)) · \(condition.kind.title)"
    }

    private var focusedNodeRules: [DeliveryPipelineRuleResultRecord] {
        guard let selectedNodeID else { return [] }
        return snapshot.allRules.filter { $0.nodeID == selectedNodeID }
    }

    private var filteredRules: [DeliveryPipelineRuleResultRecord] {
        focusedNodeRules.filter { rule in
            resultFilter == nil || resultFilter == rule.result
        }
    }

    private var blockedTransitionTitle: String {
        guard !snapshot.blockedTransitionID.isEmpty else { return "无" }
        guard let transition = snapshot.template?.transitions.first(where: { $0.transitionID == snapshot.blockedTransitionID }) else {
            return snapshot.blockedTransitionID
        }
        return "\(title(forNode: transition.fromNodeID)) → \(title(forNode: transition.toNodeID)) · \(transition.kind.title)"
    }

    private var blockerRules: [DeliveryPipelineRuleResultRecord] {
        snapshot.blockers.compactMap { reference in
            snapshot.allRules.first(where: { $0.id == reference.id })
        }
    }

    private var selectedNodeBlockerRules: [DeliveryPipelineRuleResultRecord] {
        guard let selectedNodeID else { return [] }
        return blockerRules.filter { $0.nodeID == selectedNodeID }
    }

    private var selectedNodeWarningCount: Int {
        guard let selectedNodeID else { return 0 }
        return snapshot.warnings.filter { $0.nodeID == selectedNodeID }.count
    }

    private var selectedNodePendingConditionCount: Int {
        guard let selectedNodeID else { return 0 }
        return snapshot.nextConditions.filter { $0.nodeID == selectedNodeID }.count
    }

    private var nextConditionsExcludingBlockers: [DeliveryPipelineNextCondition] {
        Self.nextConditionsExcludingBlockers(in: snapshot, nodeID: selectedNodeID)
    }

    private func nextCondition(for blocker: DeliveryPipelineRuleResultRecord) -> DeliveryPipelineNextCondition? {
        Self.nextCondition(for: blocker, in: snapshot)
    }

    static func nextConditionsExcludingBlockers(
        in snapshot: DeliveryPipelineSnapshot
    ) -> [DeliveryPipelineNextCondition] {
        let blockedKeys = Set(snapshot.blockers.map { "\($0.nodeID)\u{1F}\($0.ruleCode)" })
        return snapshot.nextConditions.filter {
            !blockedKeys.contains("\($0.nodeID)\u{1F}\($0.ruleCode)")
        }
    }

    static func nextConditionsExcludingBlockers(
        in snapshot: DeliveryPipelineSnapshot,
        nodeID: String?
    ) -> [DeliveryPipelineNextCondition] {
        guard let nodeID else { return [] }
        return nextConditionsExcludingBlockers(in: snapshot).filter { $0.nodeID == nodeID }
    }

    static func nextCondition(
        for blocker: DeliveryPipelineRuleResultRecord,
        in snapshot: DeliveryPipelineSnapshot
    ) -> DeliveryPipelineNextCondition? {
        snapshot.nextConditions.first {
            $0.nodeID == blocker.nodeID && $0.ruleCode == blocker.ruleCode
        }
    }

    private var templateIdentity: String {
        guard let pin = snapshot.template?.pin else { return "未返回" }
        return "\(pin.key) v\(pin.version) · \(pin.contentSHA256.shortHex)"
    }

    private var rulesetIdentity: String {
        guard let pin = snapshot.ruleset else { return "未返回" }
        return "\(pin.key) v\(pin.version) · \(pin.contentSHA256.shortHex)"
    }

    private func title(forStage id: String) -> String {
        switch id {
        case "requirements_intake": return "需求补充"
        case "requirements_review": return "需求评审"
        case "development_plan": return "方案确认"
        case "issue_work": return "Issue 执行"
        case "pr_acceptance": return "PR 验收"
        case "merge": return "合并"
        case "build": return "构建"
        case "build_acceptance": return "构建验收"
        case "delivery": return "交付"
        case "consistency_review": return "一致性复核"
        case "archive": return "归档"
        default:
            return snapshot.stages.first(where: { $0.stageID == id })?.title ?? id
        }
    }

    private func resultDisplayTitle(_ result: DeliveryPipelineRuleResult) -> String {
        switch result {
        case .unspecified: return "未定义"
        case .pass: return "通过"
        case .fail: return "未通过"
        case .unknown: return "待确认"
        case .stale: return "已过期"
        case .waiting: return "等待"
        }
    }

    private func title(forNode id: String) -> String {
        snapshot.nodes.first(where: { $0.nodeID == id })?.title ?? id
    }

    private func ordinalOrder<T: DeliveryPipelineOrdinalOrdered>(_ lhs: T, _ rhs: T) -> Bool {
        lhs.ordinal < rhs.ordinal
    }

    private func shortID(_ value: String) -> String {
        value.count > 20 ? "\(value.prefix(12))…\(value.suffix(6))" : value
    }
}

private protocol DeliveryPipelineOrdinalOrdered {
    var ordinal: UInt32 { get }
}

extension DeliveryPipelineStageSnapshot: DeliveryPipelineOrdinalOrdered {}
extension DeliveryPipelineNodeSnapshot: DeliveryPipelineOrdinalOrdered {}

private struct PipelineSectionHeader: View {
    let title: String
    let subtitle: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.headline)
                .textCase(nil)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

private struct PipelineCountLabel: View {
    let title: String
    let value: Int
    let symbol: String
    let tint: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.caption2.weight(.semibold))
            Text("\(title) \(value)")
                .font(.caption.weight(.medium))
        }
        .foregroundStyle(value > 0 ? tint : Color.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title)：\(value)")
    }
}

private struct ComplianceBadge: View {
    let compliance: DeliveryPipelineCompliance

    var body: some View {
        Label(displayTitle, systemImage: symbol)
            .font(.callout.weight(.semibold))
            .foregroundStyle(tint)
            .accessibilityLabel("裁决：\(displayTitle)。\(compliance.explanation)")
            .accessibilityIdentifier("delivery-compliance-\(compliance.title.lowercased())")
    }

    private var displayTitle: String {
        switch compliance {
        case .unspecified: return "未裁决"
        case .compliant: return "已通过"
        case .blocked: return "已阻断"
        case .unknown: return "待确认"
        case .stale: return "已过期"
        }
    }

    private var symbol: String {
        switch compliance {
        case .compliant: "checkmark.seal.fill"
        case .blocked: "octagon.fill"
        case .unknown: "questionmark.diamond"
        case .stale: "clock.badge.exclamationmark"
        case .unspecified: "circle.dashed"
        }
    }

    private var tint: Color {
        switch compliance {
        case .compliant: .green
        case .blocked: .red
        case .unknown, .stale: .orange
        case .unspecified: .secondary
        }
    }
}

private struct StageRow: View {
    let stage: DeliveryPipelineStageSnapshot
    let title: String
    let isSelected: Bool
    let isEffective: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(stage.ordinal.formatted(.number.precision(.integerLength(2))))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 24, alignment: .trailing)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.callout.weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(.primary)
                    Text(stage.state.title)
                        .font(.caption)
                        .foregroundStyle(stateColor)
                }

                Spacer(minLength: 8)

                if isEffective {
                    Label("当前", systemImage: "location.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("阶段 \(stage.ordinal)，\(title)，\(stage.state.title)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("delivery-stage-\(stage.stageID)")
    }

    private var stateColor: Color {
        switch stage.state {
        case .blocked: .red
        case .current: .accentColor
        case .completed, .waiting, .unspecified: .secondary
        }
    }
}

private struct NodeRow: View {
    let node: DeliveryPipelineNodeSnapshot
    let isSelected: Bool
    let isEffective: Bool
    let isInferred: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text("#\(node.ordinal.formatted())")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 24, alignment: .trailing)

                VStack(alignment: .leading, spacing: 2) {
                    Text(node.title)
                        .font(.callout.weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(.primary)
                    Text("\(node.state.title) · \(node.rules.count) 项条件")
                        .font(.caption)
                        .foregroundStyle(stateColor)
                }

                Spacer(minLength: 8)

                if isEffective {
                    Label("有效", systemImage: "location.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                }
                if isInferred {
                    Label("推断", systemImage: "sparkles")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("节点 \(node.ordinal)，\(node.title)，\(node.state.title)")
        .accessibilityValue(
            isEffective ? "有效节点" : isInferred ? "推断节点" : ""
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("delivery-node-\(node.nodeID)")
    }

    private var stateColor: Color {
        switch node.state {
        case .blocked: .red
        case .current: .accentColor
        case .completed, .waiting, .unspecified: .secondary
        }
    }
}

private struct DeliveryPipelineRuleRow: View {
    let rule: DeliveryPipelineRuleResultRecord
    let nodeTitle: String
    let blocker: Bool
    let warning: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(rule.ruleCode)
                    .font(.caption.monospaced().weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(rule.kind.title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if rule.severity != .unspecified {
                    Text(severityTitle)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(severityTint)
                }
                ResultBadge(result: rule.result)
            }

            Text("\(nodeTitle) · \(rule.requirement)")
                .font(.callout.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 5) {
                MatrixField(label: "来源", value: "\(rule.source) · \(sourceAuthorityTitle)")
                MatrixField(label: "观测值", value: rule.observedValue)
                MatrixField(label: "证据", value: evidenceSummary)
                MatrixField(label: "豁免", value: waiverSummary)
                MatrixField(label: "下一步", value: rule.nextAction)
            }

            if rule.evidence.isEmpty {
                Text("没有可引用的来源证据；结果保持服务端返回值。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(rule.evidence) { evidence in
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: "link")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Text("\(evidence.kind.title) \(evidence.externalObjectID) · \(evidence.sourceVersion) · \(evidence.freshness.title) · \(evidence.visibility.title) · \(evidence.sourceAuthority.title)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(rule.ruleCode)，\(rule.requirement)，结果 \(resultTitle)，\(severityTitle)")
        .accessibilityIdentifier("delivery-rule-\(rule.ruleCode)")
    }

    private var evidenceSummary: String {
        rule.evidence.isEmpty
            ? "无来源证据"
            : "\(rule.evidence.count) 个来源 · \(rule.evidence.map(\.sourceVersion).joined(separator: ", "))"
    }

    private var severityTitle: String {
        switch rule.severity {
        case .blocker: return "阻断"
        case .warning: return "风险"
        case .unspecified: return "未定义"
        }
    }

    private var severityTint: Color {
        switch rule.severity {
        case .blocker: .red
        case .warning: .orange
        case .unspecified: .secondary
        }
    }

    private var resultTitle: String {
        switch rule.result {
        case .pass: return "通过"
        case .fail: return "未通过"
        case .unknown: return "待确认"
        case .stale: return "已过期"
        case .waiting: return "等待"
        case .unspecified: return "未定义"
        }
    }

    private var sourceAuthorityTitle: String {
        switch rule.sourceAuthority {
        case .githubFact: return "GitHub 事实"
        case .kshiftFact: return "Kshift 事实"
        case .externalCapabilityGap: return "外部能力缺口"
        case .unspecified: return "未定义"
        }
    }

    private var waiverSummary: String {
        guard let waiver = rule.waiver else { return "无" }
        return "\(waiver.approver) · \(waiver.reason) · 至 \(waiver.expiresAt.date.formatted(date: .abbreviated, time: .omitted))"
    }
}

private struct MatrixField: View {
    let label: String
    let value: String

    var body: some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .trailing)
            Text(value)
                .font(.caption)
                .textSelection(.enabled)
                .gridColumnAlignment(.leading)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ResultBadge: View {
    let result: DeliveryPipelineRuleResult

    var body: some View {
        Label(displayTitle, systemImage: symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .accessibilityLabel("结果 \(displayTitle)")
    }

    private var displayTitle: String {
        switch result {
        case .unspecified: return "未定义"
        case .pass: return "通过"
        case .fail: return "未通过"
        case .unknown: return "待确认"
        case .stale: return "已过期"
        case .waiting: return "等待"
        }
    }

    private var symbol: String {
        switch result {
        case .pass: "checkmark.circle"
        case .fail: "xmark.octagon"
        case .unknown: "questionmark.circle"
        case .stale: "clock"
        case .waiting: "hourglass"
        case .unspecified: "circle.dashed"
        }
    }

    private var tint: Color {
        switch result {
        case .pass: .secondary
        case .fail: .red
        case .unknown, .stale: .orange
        case .waiting, .unspecified: .secondary
        }
    }
}

private struct FreshnessBadge: View {
    let freshness: DeliveryGitHubFreshness
    let truncated: Bool

    var body: some View {
        Label(truncated ? "\(freshness.title) · 截断" : freshness.title, systemImage: symbol)
            .font(.caption2.weight(.medium))
            .foregroundStyle(tint)
            .accessibilityLabel(truncated ? "\(freshness.title)，已截断" : freshness.title)
    }

    private var symbol: String {
        if truncated { return "scissors" }
        switch freshness {
        case .fresh: return "checkmark.circle"
        case .backfilling: return "arrow.triangle.2.circlepath"
        case .stale: return "clock"
        case .unauthorized, .error: return "exclamationmark.triangle"
        case .disabled, .unspecified: return "questionmark.circle"
        }
    }

    private var tint: Color {
        if truncated || freshness == .stale { return .orange }
        switch freshness {
        case .fresh: return .secondary
        case .stale: return .orange
        case .unauthorized, .error: return .red
        case .backfilling, .disabled, .unspecified: return .secondary
        }
    }
}

private struct GraphObjectRow: View {
    let object: DeliveryPipelineGraphObject
    let isAnchor: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: isAnchor ? "scope" : "circle.fill")
                .font(isAnchor ? .callout : .caption2)
                .foregroundStyle(isAnchor ? Color.accentColor : Color.secondary)
                .frame(width: 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(object.kind.title)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if isAnchor {
                        Text("ANCHOR")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                }
                Text(object.title)
                    .font(.caption.weight(.medium))
                    .lineLimit(2)
                Text("\(object.externalObjectID) · \(object.sourceVersion) · \(object.freshness.title) · \(object.visibility.title)\(object.isTruncated ? " · 截断" : "")")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("delivery-graph-object-\(object.objectID)")
    }
}

struct DeliveryPipelineIdentityAccessibility: ViewModifier {
    let acceptanceMode: Bool
    let acceptanceLabel: String

    static func acceptanceMode(for environment: [String: String]) -> Bool {
        environment["KSHIFT_ACCEPTANCE_MODE"] == "1"
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if acceptanceMode {
            content
                .accessibilityLabel(acceptanceLabel)
                .accessibilityIdentifier("delivery-pipeline-acceptance-identity")
        } else {
            content.accessibilityIdentifier("delivery-pipeline-identity")
        }
    }
}
