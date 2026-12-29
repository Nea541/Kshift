import KshiftCore
import SwiftUI

struct MobileBoardView: View {
    @ObservedObject var model: AppModel
    @State private var selectedStatus: TaskStatus = .todo
    @Environment(\.colorScheme) private var colorScheme

    private var tasks: [TaskItem] {
        model.filteredTasks.filter { $0.status == selectedStatus }
    }

    var body: some View {
        VStack(spacing: 0) {
            statusToolbar

            ScrollView {
                if tasks.isEmpty {
                    emptyState
                } else {
                    LazyVStack(spacing: 12) {
                        MobileInsetSection {
                            VStack(spacing: 0) {
                                ForEach(Array(tasks.enumerated()), id: \.element.id) { index, task in
                                    if index > 0 {
                                        MobileInsetDivider(leadingInset: 54)
                                    }
                                    MobileTaskRow(
                                        model: model,
                                        task: task,
                                        metadataStyle: .board,
                                        showsTrailingMenu: true
                                    )
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 96)
                }
            }
            .scrollIndicators(.visible)
            .accessibilityIdentifier("mobile-board-task-list")
        }
        .background(MobileGroupedPageBackground())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mobile-board-view")
        .accessibilityLabel("看板，\(selectedStatus.title)")
    }

    private var statusToolbar: some View {
        MobileGlassToolbar(identifier: "mobile-board-status-picker") {
            HStack(spacing: 2) {
                ForEach(TaskStatus.allCases) { status in
                    let isSelected = status == selectedStatus
                    Button {
                        selectedStatus = status
                    } label: {
                        Text(status.title)
                            .font(.footnote.weight(isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background {
                                if isSelected {
                                    Capsule(style: .continuous)
                                        .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.13))
                                        .overlay {
                                            Capsule(style: .continuous)
                                                .strokeBorder(
                                                    Color.accentColor.opacity(0.16),
                                                    lineWidth: 0.5
                                                )
                                        }
                                }
                            }
                            .contentShape(Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(status.title)
                    .accessibilityValue(isSelected ? "已选择" : "未选择")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityIdentifier("mobile-board-status-\(status.rawValue)")
                }
            }
        }
        .accessibilityLabel("任务状态")
        .accessibilityValue(selectedStatus.title)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "rectangle.3.group")
                .font(.title)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("该状态暂无任务")
                .font(.headline)
            Text("点击右下角 + 新建任务")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 72)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("mobile-board-empty")
    }
}
