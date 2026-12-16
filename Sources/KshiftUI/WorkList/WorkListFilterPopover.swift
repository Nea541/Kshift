import KshiftCore
import KshiftPresentation
import SwiftUI

struct WorkListFilterPopover: View {
    @ObservedObject var model: AppModel
    @ObservedObject var session: WorkListSession
    @Environment(\.dismiss) private var dismiss
    @State private var draft: WorkItemFilter

    init(model: AppModel, session: WorkListSession) {
        self.model = model
        self.session = session
        _draft = State(initialValue: session.query.filter)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("筛选 Work Items")
                        .font(.headline)
                    Text("\(draft.activeConditionCount) 个条件")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("重置") {
                    draft.reset()
                }
                .disabled(!draft.isActive)
            }
            .padding(16)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    filterSection("来源") {
                        chips(WorkItemKind.allCases, selected: draft.sourceKinds) { kind in
                            toggle(kind, in: &draft.sourceKinds)
                        } label: { kind in
                            Label(kind.title, systemImage: kind.symbol)
                        }
                    }

                    filterSection("状态") {
                        chips(WorkItemStatus.allCases, selected: draft.statuses) { status in
                            toggle(status, in: &draft.statuses)
                        } label: { status in
                            Label(status.title, systemImage: status.symbol)
                        }
                    }

                    filterSection("优先级") {
                        chips(WorkItemPriority.allCases, selected: draft.priorities) { priority in
                            toggle(priority, in: &draft.priorities)
                        } label: { priority in
                            Text(priority.title)
                        }
                    }

                    filterSection("负责人") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 6)], spacing: 6) {
                            ForEach(model.people) { person in
                                chip(
                                    title: person.name,
                                    selected: draft.assigneeIDs.contains(person.id)
                                ) {
                                    toggle(person.id, in: &draft.assigneeIDs)
                                }
                            }
                            chip(
                                title: "未分配",
                                selected: draft.assigneeIDs.contains("unassigned")
                            ) {
                                toggle("unassigned", in: &draft.assigneeIDs)
                            }
                        }
                    }

                    filterSection("关注条件") {
                        VStack(spacing: 8) {
                            Toggle("仅逾期", isOn: $draft.onlyOverdue)
                            Toggle("仅 stale / truncated", isOn: $draft.onlyStale)
                            Toggle("仅等待 Review 或需修改", isOn: $draft.onlyNeedsReview)
                        }
                        .toggleStyle(.switch)
                        .font(.callout)
                    }
                }
                .padding(16)
            }

            Divider()
            HStack {
                Text("\(session.previewPresentation(for: previewQuery).flatRows.count) 项")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("取消") { dismiss() }
                Button("应用") {
                    session.applyFilter(draft)
                    dismiss()
                }
                .buttonStyle(.glassProminent)
                .accessibilityIdentifier("work-list-filter-apply")
            }
            .padding(14)
        }
        .frame(width: 360, height: 620)
        .accessibilityIdentifier("work-list-filter-popover")
    }

    private var previewQuery: WorkItemQueryState {
        WorkItemQueryState(
            filter: draft,
            groupingMode: session.query.groupingMode,
            groupField: session.query.groupField,
            sort: session.query.sort,
            layout: session.query.layout,
            visibleColumns: session.query.visibleColumns
        )
    }

    private func filterSection<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            content()
        }
    }

    private func chips<Value: Hashable & Identifiable, Label: View>(
        _ values: [Value],
        selected: Set<Value>,
        action: @escaping (Value) -> Void,
        @ViewBuilder label: @escaping (Value) -> Label
    ) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 6)], spacing: 6) {
            ForEach(values) { value in
                chip(title: nil, selected: selected.contains(value), action: { action(value) }) {
                    label(value)
                }
            }
        }
    }

    private func chip(
        title: String?,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        chip(title: title, selected: selected, action: action) {
            Text(title ?? "")
        }
    }

    private func chip<Content: View>(
        title: String?,
        selected: Bool,
        action: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                content()
                    .lineLimit(1)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.caption2.weight(.bold))
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(selected ? Color.primary : Color.secondary)
            .frame(maxWidth: .infinity, minHeight: 32)
            .padding(.horizontal, 7)
            .background(
                selected ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.08),
                in: RoundedRectangle(cornerRadius: 7)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    .stroke(selected ? Color.accentColor.opacity(0.45) : .clear, lineWidth: 0.75)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(selected ? "已选择" : "")
    }

    private func toggle<Value: Hashable>(_ value: Value, in set: inout Set<Value>) {
        if set.contains(value) {
            set.remove(value)
        } else {
            set.insert(value)
        }
    }
}
