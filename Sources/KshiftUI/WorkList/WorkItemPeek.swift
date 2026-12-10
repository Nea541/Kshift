import KshiftCore
import KshiftPresentation
import SwiftUI

private enum WorkItemPeekMode: String, CaseIterable, Identifiable {
    case pipeline
    case details

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pipeline: "交付链路"
        case .details: "事项详情"
        }
    }
}

struct WorkItemPeek: View {
    @ObservedObject var model: AppModel
    @ObservedObject var session: WorkListSession
    let item: WorkItem
    var onClose: () -> Void

    @Environment(\.kshiftOpenSourceAction) private var openSource
    @Environment(\.kshiftDeliveryPipelineProvider) private var pipelineProvider
    @State private var mode: WorkItemPeekMode = .pipeline

    private var projection: WorkItemProjection { session.projection }

    private var pipelineDestination: WorkItemPipelineDestination? {
        WorkItemPipelineDestination(item: item)
    }

    private var aggregate: WorkItemAggregate {
        projection.aggregate(for: item.id, today: model.workItemToday)
    }

    private var hasPipeline: Bool {
        pipelineProvider != nil && pipelineDestination != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            peekHeader
            Divider()
            if hasPipeline {
                peekModeControl
                Divider()
                if mode == .pipeline, let pipelineProvider, let pipelineDestination {
                    DeliveryPipelineHostView(
                        projectID: pipelineDestination.projectID,
                        anchorObjectID: pipelineDestination.anchorObjectID,
                        anchorTitle: pipelineDestination.anchorTitle,
                        initialNodeID: pipelineDestination.initialNodeID,
                        provider: pipelineProvider,
                        showsHeader: false,
                        onClose: onClose
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    detailsContent
                }
            } else {
                detailsContent
            }
        }
        .background(.bar)
        .onChange(of: item.id) { _, _ in
            mode = .pipeline
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("work-item-peek")
    }

    private var detailsContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                titleSection
                summarySection
                hierarchySection
                relationSection
                sourceSection
                actionSection
            }
            .padding(18)
        }
    }

    private var peekModeControl: some View {
        HStack(spacing: 10) {
            Label("流程视图", systemImage: "point.3.connected.trianglepath.dotted")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Picker("详情模式", selection: $mode) {
                ForEach(WorkItemPeekMode.allCases) { value in
                    Text(value.title).tag(value)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 190)
            .accessibilityLabel("详情模式")
            .accessibilityIdentifier("work-item-peek-mode")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var peekHeader: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(item.kind.tint.opacity(0.13))
                Image(systemName: item.kind.symbol)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(item.kind.tint)
            }
            .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(item.kind == .discussion ? "需求单" : item.kind.title)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(item.kind.tint)
                    if let number = item.source.metadata.number {
                        Text("#\(number)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    WorkItemFreshnessBadge(source: item.source)
                }
                Text(item.title)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                onClose()
            } label: {
                Image(systemName: "xmark")
                    .frame(width: 32, height: 32)
                    .background(Color.secondary.opacity(0.08), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭 Peek")
            .accessibilityIdentifier("work-item-peek-close")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var titleSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: item.kind.symbol)
                    .foregroundStyle(item.kind.tint)
                Text(item.title)
                    .font(.title3.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 7) {
                WorkItemStatusBadge(status: item.status)
                WorkItemPriorityBadge(priority: item.priority)
                WorkItemSourceBadge(item: item)
            }
            if let number = item.source.metadata.number {
                Text("\(item.kind.title) #\(number)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 7) {
            sectionTitle("Kshift 项目摘要", symbol: "text.alignleft")
            Text(item.summary.isEmpty ? "暂无 Kshift 摘要。原文不在 Peek 中加载。" : item.summary)
                .font(.callout)
                .foregroundStyle(item.summary.isEmpty ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var hierarchySection: some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionTitle("父子关系", symbol: "point.3.filled.connected.trianglepath.dotted")
            ForEach(projection.allHierarchyLinks(for: item.id), id: \.self) { link in
                relationRow(
                    title: link.kind.title,
                    symbol: link.kind == .nativeSubIssue ? "link" : "person.2",
                    items: projection.item(link.parent).map { [$0] } ?? []
                )
            }
            if projection.allHierarchyLinks(for: item.id).isEmpty {
                Text("无直接父事项")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !projection.childIDs(of: item.id).isEmpty {
                HStack {
                    Label("\(aggregate.done)/\(aggregate.total) 完成", systemImage: "checklist")
                    Spacer()
                    ProgressView(value: aggregate.progress)
                        .frame(width: 92)
                        .tint(item.status.tint)
                }
                .font(.caption.weight(.medium))
                WorkItemAggregateChips(aggregate: aggregate, showsWhenEmpty: true)
            }
        }
    }

    private var relationSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionTitle("依赖与其他关联", symbol: "arrow.triangle.branch")
            relationRow(title: "被阻塞", symbol: "exclamationmark.octagon", items: projection.blockedByItems(for: item.id))
            relationRow(title: "阻塞", symbol: "hand.raised", items: projection.blockingItems(for: item.id))
            relationRow(title: "相关", symbol: "link", items: projection.relatedItems(for: item.id))
            if projection.blockedByItems(for: item.id).isEmpty,
               projection.blockingItems(for: item.id).isEmpty,
               projection.relatedItems(for: item.id).isEmpty {
                Text("无依赖或普通关联")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionTitle("来源与新鲜度", symbol: "arrow.up.right.square")
            infoLine("来源", value: "\(item.source.provider.title) · \(item.source.displayName)")
            if let rawState = item.source.metadata.rawState {
                infoLine("来源状态", value: rawState)
            }
            infoLine("新鲜度", value: item.source.freshness.title)
            infoLine("Review", value: item.source.metadata.reviewState.title)
            infoLine("Checks", value: item.source.metadata.checkState.title)
            if let updated = item.source.externalUpdatedAt {
                infoLine("来源更新", value: updated.formatted(date: .abbreviated, time: .shortened))
            }
            if let synced = item.source.lastSyncedAt {
                infoLine("最近同步", value: synced.formatted(date: .abbreviated, time: .shortened))
            }
            if item.source.isTruncated {
                Label("投影已截断，需在 Source Reader 查看原文", systemImage: "text.line.last.and.arrowtriangle.forward")
                    .font(.caption)
                    .foregroundStyle(Color(hex: "#FF9F0A"))
            }
        }
    }

    private var actionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let taskID = model.localTaskID(for: item.id), let task = model.task(withID: taskID) {
                Button {
                    model.presentDetails(task)
                } label: {
                    Label("打开任务详情", systemImage: "rectangle.expand.vertical")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
            }

            if item.source.hasOpenableSource {
                Button {
                    requestSource()
                } label: {
                    Label("打开 GitHub 原文", systemImage: "arrow.up.right.square")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .disabled(openSource == nil)
                .help(openSource == nil ? "Source Reader 由 #229 接入" : "在新窗口打开 provider 原文")
                .accessibilityIdentifier("work-item-open-source")
            }

            GitHubWritePeekSection(model: model, item: item)

            Text("Peek 只显示 Kshift 加工后的事实。原始正文、评论和编辑历史不在此处渲染。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    private func sectionTitle(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.caption.weight(.bold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
    }

    @ViewBuilder
    private func relationRow(title: String, symbol: String, items: [WorkItem]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Label(title, systemImage: symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(items.prefix(5)) { related in
                    HStack(spacing: 7) {
                        Image(systemName: related.kind.symbol)
                            .foregroundStyle(related.kind.tint)
                        Text(related.title)
                            .font(.caption)
                            .lineLimit(1)
                        Spacer()
                        WorkItemStatusBadge(status: related.status, compact: true)
                    }
                    .padding(8)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    private func infoLine(_ title: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .multilineTextAlignment(.trailing)
        }
        .font(.caption)
    }

    private func requestSource() {
        guard let objectID = item.source.objectID else { return }
        openSource?(
            KshiftOpenSourceRequest(
                itemID: item.id,
                projectID: item.id.projectID,
                bindingID: item.source.bindingID,
                objectID: objectID,
                webURL: item.source.webURL,
                sourceVersion: item.source.sourceVersion,
                freshness: item.source.freshness
            )
        )
    }
}
