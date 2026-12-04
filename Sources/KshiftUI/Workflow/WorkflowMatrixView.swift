import KshiftPresentation
import SwiftUI

struct WorkflowMatrixView: View {
    let items: [WorkflowMatrixItem]
    let targetPlatforms: [String]
    let availableWidth: CGFloat
    @ScaledMetric(relativeTo: .callout) private var columnScale = 1.0
    @ScaledMetric(relativeTo: .callout) private var estimatedRowHeight = 49.0
    @ScaledMetric(relativeTo: .callout) private var maximumRowsHeight = 365.0
    @Environment(\.colorSchemeContrast) private var contrast

    private let columns: [(title: String, width: CGFloat)] = [
        ("事项", 138), ("平台", 132), ("内容", 268), ("状态", 90), ("DRI", 102), ("门禁 / 证据", 180)
    ]

    private var minimumWidth: CGFloat { columns.reduce(0) { $0 + $1.width } * columnScale }
    private var extraWidth: CGFloat { max(0, availableWidth - minimumWidth) }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("能力矩阵").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(items.count) 项")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if items.isEmpty {
                Text("此节点没有可展示的能力项。").foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal) {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 0) {
                            ForEach(columns.indices, id: \.self) { index in
                                cell(index) { Text(columns[index].title).font(.caption.weight(.semibold)) }
                            }
                        }
                        .background(Color.secondary.opacity(0.10))
                        .accessibilityHidden(true)
                        Divider()
                        ScrollView(.vertical) {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                    row(item)
                                        .background(index.isMultiple(of: 2) ? Color.clear : Color.secondary.opacity(0.045))
                                    if index < items.count - 1 { Divider() }
                                }
                            }
                        }
                        .frame(height: min(CGFloat(items.count) * (estimatedRowHeight + 1), maximumRowsHeight))
                    }
                    .frame(width: minimumWidth + extraWidth)
                }
                .background(.background)
                .clipShape(.rect(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.separator, lineWidth: contrast == .increased ? 2 : 1) }
                .accessibilityIdentifier("workflow-matrix")
            }
        }
    }

    private func row(_ item: WorkflowMatrixItem) -> some View {
        let platforms = item.platformScope.labels(targetPlatforms: targetPlatforms)
        let platformLabel = platforms.isEmpty ? "未指定" : platforms.joined(separator: " · ")
        return HStack(alignment: .top, spacing: 0) {
            cell(0) { Text(item.title).fontWeight(.semibold) }
            cell(1) { Text(platformLabel).foregroundStyle(.secondary) }
            cell(2) { Text(item.content) }
            cell(3) {
                Label(item.status.rawValue, systemImage: item.status.symbol)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(item.status == .notStarted ? Color.secondary : .primary)
            }
            cell(4) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.dri)
                    if let support = item.support {
                        Text("协同：\(support)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            cell(5) { Text(item.evidence).foregroundStyle(.secondary) }
        }
        .font(.callout)
        .frame(minHeight: estimatedRowHeight, alignment: .center)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.title)，平台：\(platformLabel)，内容：\(item.content)，状态：\(item.status.rawValue)，DRI：\(item.dri)\(item.support.map { "，协同：\($0)" } ?? "")，门禁或证据：\(item.evidence)")
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier("workflow-item-\(item.id)")
    }

    private func cell<Content: View>(_ index: Int, @ViewBuilder content: () -> Content) -> some View {
        let extra = index == 2 ? extraWidth * 0.65 : index == 5 ? extraWidth * 0.35 : 0
        return content()
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(width: columns[index].width * columnScale + extra, alignment: .leading)
    }
}

private extension WorkflowItemStatus {
    var symbol: String {
        switch self {
        case .notStarted: "circle"
        case .draft: "pencil"
        case .pendingConfirmation: "clock"
        case .locked: "lock.fill"
        case .unknown: "questionmark.circle"
        }
    }
}
