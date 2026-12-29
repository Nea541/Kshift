import KshiftCore
import SwiftUI

struct MobileBoardView: View {
    @ObservedObject var model: AppModel
    @State private var selectedStatus: TaskStatus = .todo

    private var tasks: [TaskItem] {
        model.filteredTasks.filter { $0.status == selectedStatus }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("状态", selection: $selectedStatus) {
                ForEach(TaskStatus.allCases) { status in
                    Text(status.title).tag(status)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .accessibilityLabel("任务状态")
            .accessibilityValue(selectedStatus.title)
            .accessibilityIdentifier("mobile-board-status-picker")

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
