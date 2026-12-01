import KshiftCore
import SwiftUI

struct ProjectAuditView: View {
    @ObservedObject var model: AppModel
    let usesCompactLayout: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var entries: [ProjectAuditEntry] {
        Array((model.snapshot?.audit ?? []).reversed())
    }

    var body: some View {
        NavigationStack {
            Group {
                if entries.isEmpty {
                    ContentUnavailableView(
                        "暂无项目审计",
                        systemImage: "clock.arrow.circlepath",
                        description: Text("成功写入后，服务端会返回有界审计记录。")
                    )
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(entries) { entry in
                                auditRow(entry)
                            }
                        }
                        .padding(20)
                    }
                    .accessibilityIdentifier("project-audit-scroll")
                }
            }
            .navigationTitle("项目审计")
            .toolbarTitleDisplayMode(usesCompactLayout ? .inline : .automatic)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    if usesCompactLayout {
                        Button { dismiss() } label: {
                            Image(systemName: "xmark")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.primary)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("关闭")
                        .accessibilityIdentifier("project-audit-close")
                    } else {
                        Button("关闭") { dismiss() }
                            .buttonStyle(.glass)
                    }
                }
            }
        }
        .frame(
            minWidth: usesCompactLayout ? nil : 520,
            idealWidth: usesCompactLayout ? nil : 660,
            minHeight: usesCompactLayout ? nil : 480,
            idealHeight: usesCompactLayout ? nil : 680
        )
        .accessibilityIdentifier("project-audit-sheet")
    }

    private func auditRow(_ entry: ProjectAuditEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            auditRowHeading(entry)

            Text(detail(entry))
                .font(.caption)
                .foregroundStyle(usesCompactLayout ? .primary : .secondary)

            Text(entry.occurredAt)
                .font(usesCompactLayout ? .footnote : .caption2.monospacedDigit())
                .foregroundStyle(usesCompactLayout ? .primary : .tertiary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kshiftContentBoard()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("project-audit-entry-\(entry.id)")
    }

    private func auditRowHeading(_ entry: ProjectAuditEntry) -> some View {
        let reflows = usesCompactLayout && dynamicTypeSize.isAccessibilitySize
        let layout = reflows
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        return layout {
            Text(entry.summary)
                .font(.headline)
            if !reflows { Spacer() }
            if entry.revision > 0 {
                Text("r\(entry.revision)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(usesCompactLayout ? .primary : .secondary)
            }
        }
    }

    private func detail(_ entry: ProjectAuditEntry) -> String {
        var parts = [model.actorName(for: entry.actorID), entry.action]
        if let taskID = entry.taskID, let task = model.task(withID: taskID) {
            parts.append(task.title)
        }
        return parts.joined(separator: " · ")
    }
}
