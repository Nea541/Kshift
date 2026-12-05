import KshiftPresentation
import SwiftUI

struct WorkflowSourcePanel: View {
    let source: WorkflowProviderSource

    var body: some View {
        WorkflowContextCard(title: "提供方原文", symbol: "doc.text") {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(source.label).font(.callout.weight(.semibold))
                Spacer()
                Label(source.state.label, systemImage: source.state.symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(source.state.tint)
                    .accessibilityIdentifier("workflow-source-status")
            }
            if let explanation = source.state.explanation {
                Text(explanation).font(.callout).foregroundStyle(.secondary)
            }
            ForEach(Array(source.metadata.enumerated()), id: \.offset) { _, detail in
                Text(detail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if let document = source.state.document {
                Divider()
                sourceEntry(document.body, role: "正文")
                ForEach(document.comments) { comment in
                    Divider()
                    sourceEntry(comment, role: "评论")
                }
            }
        }
    }

    private func sourceEntry(_ entry: WorkflowSourceEntry, role: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("\(role) · \(entry.author) · \(entry.time)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(entry.text)
                .font(.callout)
                .textSelection(.enabled)
            if !entry.deepLink.isEmpty {
                Text(entry.deepLink)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .accessibilityLabel("来源深链（可复制）：\(entry.deepLink)")
            }
        }
    }
}

struct WorkflowTimelineView: View {
    let events: [WorkflowEvent]
    let latestWriteback: WorkflowEvent?

    var body: some View {
        WorkflowContextCard(title: "生命周期时间线", symbol: "clock.arrow.circlepath") {
            if let latestWriteback {
                VStack(alignment: .leading, spacing: 5) {
                    Label("最新 Discussion 写回 · \(latestWriteback.time)", systemImage: "arrow.trianglehead.clockwise.rotate.90")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(latestWriteback.title).font(.callout.weight(.semibold))
                    Text(latestWriteback.detail).font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color.accentColor.opacity(0.09), in: .rect(cornerRadius: 7))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("workflow-latest-writeback")
            }
            if events.isEmpty {
                Text("暂无生命周期事件。").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(events) { event in
                HStack(alignment: .top, spacing: 8) {
                    Text(event.time).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(event.title).font(.callout.weight(.medium))
                        Text(event.detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct WorkflowContextCard<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder let content: Content
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.045), in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator, lineWidth: contrast == .increased ? 2 : 1) }
    }
}

private extension WorkflowSourceState {
    var label: String {
        switch self {
        case .fresh: "最新"
        case .stale: "缓存已过期"
        case .loading: "加载中"
        case .missing: "无原文"
        case .unknown: "状态未知"
        case .error: "读取失败"
        case .permissionDenied: "权限不足"
        case .unauthorized: "提供方未授权"
        }
    }

    var symbol: String {
        switch self {
        case .fresh: "checkmark.circle.fill"
        case .stale: "clock.badge.exclamationmark"
        case .loading: "hourglass"
        case .missing: "doc.badge.ellipsis"
        case .unknown: "questionmark.circle"
        case .error: "exclamationmark.triangle.fill"
        case .permissionDenied: "lock.shield"
        case .unauthorized: "person.crop.circle.badge.exclamationmark"
        }
    }

    var tint: Color {
        switch self {
        case .fresh: .green
        case .stale: .orange
        case .error, .unauthorized, .permissionDenied: .red
        case .loading, .missing, .unknown: .secondary
        }
    }

    var explanation: String? {
        switch self {
        case .fresh: nil
        case let .stale(_, explanation), let .error(explanation), let .unknown(explanation): explanation
        case .loading: "等待提供方返回内容。"
        case .missing: "此节点没有提供方原文。"
        case .permissionDenied: "当前角色不能读取该来源。"
        case .unauthorized: "提供方未授权；没有可展示的原文。"
        }
    }
}
