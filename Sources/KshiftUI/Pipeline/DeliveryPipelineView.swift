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
            Label("统一交付工单流水线", systemImage: "point.3.connected.trianglepath.dotted")
                .font(.headline)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.anchorTitle)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                Text("只读事实裁决 · \(shortID(model.anchorObjectID))")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 8)
            Button {
                Task { await model.load() }
            } label: {
                Label("重新检测", systemImage: "arrow.clockwise")
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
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
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("关闭流水线")
            .accessibilityIdentifier("delivery-pipeline-close")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
    }

    @ViewBuilder
    private var content: some View {
        if let snapshot = model.snapshot {
            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    if case let .failed(error) = model.phase {
                        refreshFailureBanner(error)
                    }
                    if let notice = model.identityNotice {
                        identityChangeBanner(notice)
                    }
                    DeliveryPipelineView(snapshot: snapshot, initialNodeID: initialNodeID)
                }
                if model.phase == .loading {
                    ProgressView("正在重新读取同一裁决口径…")
                        .controlSize(.small)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.top, 8)
                        .accessibilityIdentifier("delivery-pipeline-refreshing")
                }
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
                    .buttonStyle(.glass)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("delivery-pipeline-refresh-retry")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.08))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("delivery-pipeline-refresh-failure")
    }

    private func identityChangeBanner(_ notice: String) -> some View {
        Label(notice, systemImage: "arrow.triangle.2.circlepath")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.blue)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.blue.opacity(0.07))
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
                .buttonStyle(.glassProminent)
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
                    .buttonStyle(.glassProminent)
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
    @State private var showsNodeFilter = false
    @State private var showsResultFilter = false
    @State private var showsTechnicalDetails = false
    @State private var showsGraphDetails = false
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .callout) private var stageWidth = 138.0
    @ScaledMetric(relativeTo: .callout) private var nodeWidth = 164.0

    init(snapshot: DeliveryPipelineSnapshot, initialNodeID: String? = nil) {
        self.snapshot = snapshot
        self.initialNodeID = initialNodeID
        let selection = Self.resolveInitialSelection(snapshot: snapshot, preferredNodeID: initialNodeID)
        _selectedStageID = State(initialValue: selection.stageID)
        _selectedNodeID = State(initialValue: selection.nodeID)
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    summary
                    pipelinePath
                    if proxy.size.width >= 860 {
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 12) {
                                currentBlockers
                                filters
                                fieldMatrix
                            }
                            .frame(maxWidth: .infinity, alignment: .topLeading)

                            VStack(alignment: .leading, spacing: 12) {
                                nextConditions
                                factsAndGraph
                                identityFooter
                            }
                            .frame(width: 286, alignment: .topLeading)
                        }
                    } else {
                        currentBlockers
                        filters
                        fieldMatrix
                        nextConditions
                        factsAndGraph
                        identityFooter
                    }
                }
                .padding(14)
            }
        }
        .onChange(of: snapshot.resultVersion, initial: true) { _, _ in
            ensureSelection()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("delivery-pipeline-view")
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 11) {
                ComplianceBadge(compliance: snapshot.compliance)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title(forNode: snapshot.effectiveNodeID))
                        .font(.title3.weight(.bold))
                    Text(snapshot.compliance.explanation)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Label("只读裁决", systemImage: "lock.shield")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .labelStyle(.titleAndIcon)
            }

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(minimum: 110), spacing: 0), count: 3),
                alignment: .leading,
                spacing: 0
            ) {
                SummaryValue(title: "交付阶段", value: title(forStage: snapshot.effectiveStageID), symbol: "flag.checkered")
                SummaryValue(title: "流转状态", value: transitionStatusTitle, symbol: "arrow.triangle.branch")
                SummaryValue(title: "下一步", value: nextActionSummary, symbol: "arrow.forward.circle")
            }
            .padding(.vertical, 10)
            .background(Color.secondary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))

            HStack(spacing: 8) {
                CountPill(title: "阻断", value: snapshot.blockers.count, symbol: "octagon.fill", tint: .red)
                CountPill(title: "风险", value: snapshot.warnings.count, symbol: "exclamationmark.triangle.fill", tint: .orange)
                CountPill(title: "待满足", value: snapshot.nextConditions.count, symbol: "checkmark.circle", tint: .blue)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .contain)

            DisclosureGroup("技术信息", isExpanded: $showsTechnicalDetails) {
                VStack(alignment: .leading, spacing: 6) {
                    infoLine("事实版本", value: "r\(snapshot.factsRevision)")
                    infoLine("模板", value: templateIdentity)
                    infoLine("规则集", value: rulesetIdentity)
                    infoLine("结构", value: "\(snapshot.stages.count) 个阶段 · \(snapshot.nodes.count) 个步骤 · \(snapshot.allRules.count) 项条件")
                }
                .padding(.top, 6)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(.separator, lineWidth: contrast == .increased ? 2 : 1)
        }
        .accessibilityIdentifier("delivery-pipeline-summary")
    }

    private var pipelinePath: some View {
        PipelineSection(
            title: "交付链路",
            subtitle: pipelineProgressSummary,
            symbol: "point.3.connected.trianglepath.dotted"
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    PipelineLegendItem(title: "已完成", tint: .green)
                    PipelineLegendItem(title: "当前", tint: .accentColor)
                    PipelineLegendItem(title: "阻塞", tint: .red)
                    PipelineLegendItem(title: "等待", tint: .secondary)
                    Spacer(minLength: 8)
                    Text("横向滚动")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                stageRailContent

                Divider()

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("核验步骤")
                        .font(.subheadline.weight(.semibold))
                    Text("\(snapshot.nodes.count) 项 · 按交付顺序")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let selectedNodeID {
                        Text(title(forNode: selectedNodeID))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                }

                nodeRailContent
            }
        }
        .accessibilityIdentifier("delivery-pipeline-path")
    }

    private var stageRailContent: some View {
        let stages = snapshot.stages.sorted(by: ordinalOrder)
        return ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 0) {
                ForEach(Array(stages.enumerated()), id: \.element.id) { index, stage in
                    Button {
                        selectedStageID = stage.stageID
                        if !stage.nodeIDs.contains(selectedNodeID ?? ""), let first = stage.nodeIDs.first {
                            selectedNodeID = first
                        }
                    } label: {
                        StageTile(
                            stage: stage,
                            title: title(forStage: stage.stageID),
                            isSelected: selectedStageID == stage.stageID,
                            isEffective: snapshot.effectiveStageID == stage.stageID,
                            showsConnector: index < stages.count - 1,
                            width: stageWidth
                        )
                        .frame(width: stageWidth + (index < stages.count - 1 ? 14 : 0))
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: 70)
                    .accessibilityLabel("阶段 \(stage.ordinal)，\(title(forStage: stage.stageID))，\(stage.state.title)")
                    .accessibilityAddTraits(selectedStageID == stage.stageID ? .isSelected : [])
                    .accessibilityIdentifier("delivery-stage-\(stage.stageID)")
                }
            }
            .padding(.vertical, 2)
        }
        .defaultScrollAnchor(.leading)
        .accessibilityIdentifier("delivery-stage-rail")
    }

    private var nodeRailContent: some View {
        let nodes = snapshot.nodes.sorted(by: ordinalOrder)
        return Group {
            if nodes.isEmpty {
                Text("当前没有可展示的核验步骤。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 0) {
                        ForEach(Array(nodes.enumerated()), id: \.element.id) { index, node in
                            Button {
                                selectedNodeID = node.nodeID
                            } label: {
                                NodeTile(
                                    node: node,
                                    isSelected: selectedNodeID == node.nodeID,
                                    isEffective: snapshot.effectiveNodeID == node.nodeID,
                                    isInferred: snapshot.inferredNodeID == node.nodeID,
                                    showsConnector: index < nodes.count - 1,
                                    width: nodeWidth
                                )
                                .frame(width: nodeWidth + (index < nodes.count - 1 ? 14 : 0))
                            }
                            .buttonStyle(.plain)
                            .frame(minHeight: 70)
                            .accessibilityLabel("节点 \(node.ordinal)，\(node.title)，\(node.state.title)")
                            .accessibilityValue(
                                snapshot.effectiveNodeID == node.nodeID
                                    ? "有效节点"
                                    : snapshot.inferredNodeID == node.nodeID ? "推断节点" : ""
                            )
                            .accessibilityAddTraits(selectedNodeID == node.nodeID ? .isSelected : [])
                            .accessibilityIdentifier("delivery-node-\(node.nodeID)")
                        }
                    }
                    .padding(.vertical, 2)
                }
                .defaultScrollAnchor(.leading)
                .accessibilityIdentifier("delivery-node-rail")
            }
        }
    }

    @ViewBuilder
    private var currentBlockers: some View {
        if !snapshot.blockers.isEmpty {
            PipelineSection(
                title: "需要先解决",
                subtitle: "当前阻断会阻止需求单进入下一阶段",
                symbol: "exclamationmark.octagon.fill"
            ) {
                VStack(spacing: 8) {
                    ForEach(blockerRules.prefix(4), id: \.id) { blocker in
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 7) {
                                Label("阻断", systemImage: "octagon.fill")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.red)
                                    .padding(.horizontal, 7)
                                    .frame(minHeight: 22)
                                    .background(Color.red.opacity(0.10), in: Capsule())
                                Text(title(forNode: blocker.nodeID))
                                    .font(.caption.weight(.semibold))
                                Spacer(minLength: 8)
                                Text(blocker.ruleCode)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.tertiary)
                            }
                            Text(blocker.requirement)
                                .font(.callout.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            if !blocker.nextAction.isEmpty {
                                Label(blocker.nextAction, systemImage: "arrow.right.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.red.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
                        .overlay {
                            RoundedRectangle(cornerRadius: 9)
                                .strokeBorder(Color.red.opacity(0.12), lineWidth: 1)
                        }
                    }
                    if blockerRules.count > 4 {
                        Text("另有 \(blockerRules.count - 4) 项阻断，可通过下方核验明细继续查看。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .accessibilityIdentifier("delivery-pipeline-current-blockers")
        }
    }

    private var filters: some View {
        HStack(spacing: 8) {
            Button {
                showsNodeFilter.toggle()
            } label: {
                filterButtonLabel(selectedNodeTitle, symbol: "line.3.horizontal.decrease")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("节点筛选：\(selectedNodeTitle)")
            .accessibilityIdentifier("delivery-pipeline-node-filter")
            .popover(isPresented: $showsNodeFilter, arrowEdge: .bottom) {
                filterPopover(title: "筛选节点") {
                    filterOption("全部节点", selected: selectedNodeID == nil) {
                        selectedNodeID = nil
                    }
                    Divider()
                    ForEach(snapshot.nodes.sorted(by: ordinalOrder), id: \.id) { node in
                        filterOption(
                            "\(node.ordinal.formatted()). \(node.title)",
                            selected: selectedNodeID == node.nodeID
                        ) {
                            selectedNodeID = node.nodeID
                        }
                    }
                }
            }

            Button {
                showsResultFilter.toggle()
            } label: {
                filterButtonLabel(selectedResultTitle, symbol: "checklist")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("结果筛选：\(selectedResultTitle)")
            .accessibilityIdentifier("delivery-pipeline-result-filter")
            .popover(isPresented: $showsResultFilter, arrowEdge: .bottom) {
                filterPopover(title: "筛选结果") {
                    filterOption("全部结果", selected: resultFilter == nil) {
                        resultFilter = nil
                    }
                    Divider()
                    ForEach(DeliveryPipelineRuleResult.allCases.filter { $0 != .unspecified }, id: \.rawValue) { result in
                        filterOption(resultDisplayTitle(result), selected: resultFilter == result) {
                            resultFilter = result
                        }
                    }
                }
            }

            Text("\(filteredRules.count)/\(snapshot.allRules.count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 46)
                .accessibilityLabel("当前显示 \(filteredRules.count) 项，共 \(snapshot.allRules.count) 项")
                .accessibilityIdentifier("delivery-pipeline-filter-count")
        }
        .padding(.horizontal, 2)
    }

    private func filterButtonLabel(_ title: String, symbol: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
            Text(title)
                .lineLimit(1)
            Spacer(minLength: 4)
            Image(systemName: "chevron.down")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .frame(minHeight: 40)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.secondary.opacity(0.14), lineWidth: 1)
        }
        .contentShape(.rect)
    }

    private func filterPopover<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    content()
                }
            }
            .frame(maxHeight: 420)
        }
        .padding(12)
        .frame(minWidth: 240, alignment: .leading)
    }

    private func filterOption(
        _ title: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                Spacer(minLength: 8)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.semibold))
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(selected ? "已选择" : "")
    }

    private var fieldMatrix: some View {
        PipelineSection(
            title: "核验明细",
            subtitle: "逐项查看字段来源、观测值、证据与下一步",
            symbol: "tablecells"
        ) {
            if filteredRules.isEmpty {
                ContentUnavailableView {
                    Label("当前筛选没有规则", systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text("清除节点或结果筛选。不会在客户端生成 PASS。")
                }
                .frame(minHeight: 150)
                .accessibilityIdentifier("delivery-pipeline-matrix-empty")
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(filteredRules, id: \.id) { rule in
                        DeliveryPipelineRuleRow(
                            rule: rule,
                            nodeTitle: title(forNode: rule.nodeID),
                            blocker: snapshot.blockers.contains { $0.id == rule.id },
                            warning: snapshot.warnings.contains { $0.id == rule.id }
                        )
                    }
                }
                .accessibilityIdentifier("delivery-pipeline-matrix")
            }
        }
    }

    @ViewBuilder
    private var nextConditions: some View {
        PipelineSection(
            title: "下一步条件",
            subtitle: "满足后进入下一交付阶段",
            symbol: "arrow.forward.circle"
        ) {
            if snapshot.nextConditions.isEmpty {
                Text("当前没有未满足的下一条件。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(snapshot.nextConditions.sorted(by: { $0.conditionID < $1.conditionID })) { condition in
                    HStack(alignment: .top, spacing: 9) {
                        Image(systemName: "arrow.right.circle.fill")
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
                                    .foregroundStyle(.tertiary)
                            }
                            Text(condition.description)
                                .font(.callout)
                                .textSelection(.enabled)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(9)
                    .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("delivery-condition-\(condition.conditionID)")
                }
            }
        }
    }

    private var factsAndGraph: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: 12)], alignment: .leading, spacing: 12) {
            PipelineSection(title: "事实来源", subtitle: "binding · projection · freshness · truncation", symbol: "externaldrive.badge.checkmark") {
                ForEach(snapshot.factsSources) { source in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(shortID(source.bindingID))
                                .font(.caption.monospaced().weight(.semibold))
                                .textSelection(.enabled)
                            Spacer()
                            FreshnessBadge(freshness: source.freshness, truncated: source.truncated)
                        }
                        Text("projection r\(source.projectionRevision)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let lastSuccess = source.lastSuccessAt {
                            Text("last success \(lastSuccess.date.formatted(date: .abbreviated, time: .standard))")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(9)
                    .background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: 8))
                }
            }

            PipelineSection(title: "主锚点图谱", subtitle: "\(snapshot.graph.objects.count) objects · \(snapshot.graph.edges.count) edges", symbol: "point.3.filled.connected.trianglepath.dotted") {
                VStack(alignment: .leading, spacing: 8) {
                    if snapshot.graph.truncated {
                        Label("图谱已截断；不能把截断图当作完整证据。", systemImage: "scissors")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                    ForEach(snapshot.graph.objects.filter { $0.objectID == snapshot.graph.anchorObjectID }) { object in
                        GraphObjectRow(object: object, isAnchor: true)
                    }
                    ForEach(snapshot.graph.quarantined) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Label("隔离 · \(item.reasonKind.title)", systemImage: "archivebox.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.red)
                            Text(item.externalObjectID)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                            Text(item.reason)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.red.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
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
                    .controlSize(.large)
                    .frame(minHeight: 44, alignment: .leading)
                    .accessibilityIdentifier("delivery-graph-details")
                }
            }
        }
    }

    private var identityFooter: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("同一裁决 · 界面与 MCP 读取同一份交付快照")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            if let evaluatedAt = snapshot.evaluatedAt {
                Text("裁决时间 \(evaluatedAt.date.formatted(date: .abbreviated, time: .standard))")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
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

    private var selectedNodeTitle: String {
        selectedNodeID.map { title(forNode: $0) } ?? "全部节点"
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

    private var filteredRules: [DeliveryPipelineRuleResultRecord] {
        snapshot.allRules.filter { rule in
            (selectedNodeID == nil || selectedNodeID == rule.nodeID)
                && (resultFilter == nil || resultFilter == rule.result)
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

    private func infoLine(_ title: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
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

private struct PipelineSection<Content: View>: View {
    let title: String
    let subtitle: String
    let symbol: String
    @ViewBuilder let content: Content
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Label(title, systemImage: symbol)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(.separator, lineWidth: contrast == .increased ? 2 : 1)
        }
    }
}

private struct SummaryValue: View {
    let title: String
    let value: String
    let symbol: String

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Text(value)
                    .font(.caption.weight(.medium))
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 48, alignment: .top)
        .accessibilityElement(children: .combine)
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

private struct CountPill: View {
    let title: String
    let value: Int
    let symbol: String
    var tint: Color = .secondary

    var body: some View {
        Label("\(value) \(title)", systemImage: symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .frame(minHeight: 26)
            .background(tint.opacity(0.08), in: Capsule())
            .accessibilityLabel("\(title)：\(value)")
    }
}

private struct ComplianceBadge: View {
    let compliance: DeliveryPipelineCompliance

    var body: some View {
        Label(displayTitle, systemImage: symbol)
            .font(.callout.weight(.bold))
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .frame(minHeight: 30)
            .background(tint.opacity(0.12), in: Capsule())
            .overlay { Capsule().strokeBorder(tint.opacity(0.35), lineWidth: 1) }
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
        case .unknown: "questionmark.diamond.fill"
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

private struct PipelineLegendItem: View {
    let title: String
    let tint: Color

    var body: some View {
        Label {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        } icon: {
            Circle()
                .fill(tint)
                .frame(width: 7, height: 7)
        }
        .labelStyle(.titleAndIcon)
    }
}

private struct StageTile: View {
    let stage: DeliveryPipelineStageSnapshot
    let title: String
    let isSelected: Bool
    let isEffective: Bool
    let showsConnector: Bool
    let width: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(stateTint.opacity(0.15))
                        Text(stage.ordinal.formatted(.number.precision(.integerLength(2))))
                            .font(.caption2.monospacedDigit().weight(.bold))
                            .foregroundStyle(stateTint)
                    }
                    .frame(width: 24, height: 24)

                    Text(stage.state.title)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(stateTint)

                    Spacer(minLength: 0)

                    if isEffective {
                        Image(systemName: "location.fill")
                            .font(.caption2)
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                    }
                }

                Text(title)
                    .font(.caption.weight(isSelected ? .bold : .semibold))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(9)
            .frame(width: width)
            .frame(minHeight: 68, alignment: .topLeading)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(.thinMaterial)
                if isSelected {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.accentColor.opacity(0.10))
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.accentColor.opacity(0.75) : Color.secondary.opacity(0.14),
                        lineWidth: isSelected ? 1.5 : 1
                    )
            }

            if showsConnector {
                HStack(spacing: 0) {
                    Rectangle()
                        .fill(stateTint.opacity(0.45))
                        .frame(height: 2)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(stateTint.opacity(0.75))
                }
                .frame(width: 14, height: 24)
                .padding(.leading, 2)
                .padding(.trailing, 2)
                .accessibilityHidden(true)
            }
        }
        .contentShape(.rect)
    }

    private var stateTint: Color {
        switch stage.state {
        case .completed: .green
        case .current: .accentColor
        case .blocked: .red
        case .waiting, .unspecified: .secondary
        }
    }
}

private struct NodeTile: View {
    let node: DeliveryPipelineNodeSnapshot
    let isSelected: Bool
    let isEffective: Bool
    let isInferred: Bool
    let showsConnector: Bool
    let width: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(stateTint.opacity(0.15))
                        Text("#\(node.ordinal.formatted())")
                            .font(.system(size: 8, weight: .bold, design: .rounded))
                            .foregroundStyle(stateTint)
                    }
                    .frame(width: 24, height: 24)

                    Text(node.state.title)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(stateTint)

                    Spacer(minLength: 0)

                    if isEffective {
                        Image(systemName: "location.fill")
                            .font(.caption2)
                            .foregroundStyle(Color.accentColor)
                    }
                    if isInferred {
                        Image(systemName: "sparkle")
                            .font(.caption2)
                            .foregroundStyle(.purple)
                    }
                }
                Text(node.title)
                    .font(.caption.weight(isSelected ? .bold : .semibold))
                    .lineLimit(2)
                Text("\(node.rules.count) 项条件")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(9)
            .frame(width: width)
            .frame(minHeight: 72, alignment: .topLeading)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(.thinMaterial)
                if isSelected {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.accentColor.opacity(0.10))
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.accentColor.opacity(0.75) : Color.secondary.opacity(0.14),
                        lineWidth: isSelected ? 1.5 : 1
                    )
            }

            if showsConnector {
                HStack(spacing: 0) {
                    Rectangle()
                        .fill(stateTint.opacity(0.45))
                        .frame(height: 2)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(stateTint.opacity(0.75))
                }
                .frame(width: 14, height: 24)
                .padding(.leading, 2)
                .padding(.trailing, 2)
                .accessibilityHidden(true)
            }
        }
        .contentShape(.rect)
    }

    private var stateTint: Color {
        switch node.state {
        case .completed: .green
        case .current: .accentColor
        case .blocked: .red
        case .waiting, .unspecified: .secondary
        }
    }
}

private struct DeliveryPipelineRuleRow: View {
    let rule: DeliveryPipelineRuleResultRecord
    let nodeTitle: String
    let blocker: Bool
    let warning: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 7) {
                Text(rule.ruleCode)
                    .font(.caption.monospaced().weight(.bold))
                Text(rule.kind.title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(severityTitle)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(rule.severity == .blocker ? .red : .orange)
                ResultBadge(result: rule.result)
            }
            Text("\(nodeTitle) · \(rule.requirement)")
                .font(.callout.weight(.semibold))
                .lineLimit(3)
                .textSelection(.enabled)

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 6) {
                MatrixField(label: "来源", value: "\(rule.source) · \(sourceAuthorityTitle)")
                MatrixField(label: "观测值", value: rule.observedValue)
                MatrixField(label: "证据", value: evidenceSummary)
                MatrixField(label: "豁免", value: waiverSummary)
                MatrixField(label: "下一步", value: rule.nextAction)
            }

            if rule.evidence.isEmpty {
                Text("没有可引用的来源证据；结果保持服务端返回值。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            } else {
                ForEach(rule.evidence) { evidence in
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: "link")
                            .font(.caption2)
                            .accessibilityHidden(true)
                        Text("\(evidence.kind.title) \(evidence.externalObjectID) · \(evidence.sourceVersion) · \(evidence.freshness.title) · \(evidence.visibility.title) · \(evidence.sourceAuthority.title)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
        }
        .padding(10)
        .background(background, in: RoundedRectangle(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(border, lineWidth: contrast == .increased ? 2 : 1)
        }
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

    private var background: Color {
        if blocker { return Color.red.opacity(0.07) }
        if warning { return Color.orange.opacity(0.07) }
        switch rule.result {
        case .pass: return Color.green.opacity(0.045)
        case .stale, .unknown, .fail: return Color.orange.opacity(0.045)
        case .waiting, .unspecified: return Color.secondary.opacity(0.035)
        }
    }

    private var border: Color {
        if blocker { return Color.red.opacity(0.4) }
        if warning { return Color.orange.opacity(0.4) }
        return Color.secondary.opacity(0.2)
    }
}

private struct MatrixField: View {
    let label: String
    let value: String

    var body: some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(label)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .trailing)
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
        Text(displayTitle)
            .font(.caption2.weight(.bold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .frame(minHeight: 22)
            .background(tint.opacity(0.12), in: Capsule())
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

    private var tint: Color {
        switch result {
        case .pass: .green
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
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .frame(minHeight: 22)
            .background(tint.opacity(0.10), in: Capsule())
    }

    private var symbol: String {
        if truncated { return "scissors" }
        switch freshness {
        case .fresh: return "checkmark.circle.fill"
        case .backfilling: return "arrow.triangle.2.circlepath"
        case .stale: return "clock.badge.exclamationmark"
        case .unauthorized, .error: return "exclamationmark.triangle.fill"
        case .disabled, .unspecified: return "questionmark.circle"
        }
    }

    private var tint: Color {
        if truncated || freshness == .stale { return .orange }
        switch freshness {
        case .fresh: return .green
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
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                    if isAnchor {
                        Text("ANCHOR")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color.accentColor)
                    }
                }
                Text(object.title)
                    .font(.caption.weight(.medium))
                    .lineLimit(2)
                Text("\(object.externalObjectID) · \(object.sourceVersion) · \(object.freshness.title) · \(object.visibility.title)\(object.isTruncated ? " · 截断" : "")")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(isAnchor ? Color.accentColor.opacity(0.07) : Color.secondary.opacity(0.03), in: RoundedRectangle(cornerRadius: 7))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("delivery-graph-object-\(object.objectID)")
    }
}
