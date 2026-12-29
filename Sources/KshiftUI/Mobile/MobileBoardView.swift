import KshiftCore
import SwiftUI

struct MobileBoardView: View {
    @ObservedObject var model: AppModel
    @State private var selectedStatus: TaskStatus = .todo
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let tasks = model.filteredTasks.filter { $0.status == selectedStatus }
        VStack(spacing: 0) {
            statusToolbar
                .padding(.horizontal, 16)
                .accessibilityIdentifier("mobile-board-status-picker")

            List(tasks) { task in
                MobileTaskRow(model: model, task: task, metadataStyle: .board, showsTrailingMenu: true)
            }
            .overlay {
                if tasks.isEmpty {
                    MobileEmptyState(model: model, title: "暂无\(selectedStatus.title)任务", symbol: "rectangle.3.group")
                        .accessibilityIdentifier("mobile-board-empty")
                }
            }
            .accessibilityIdentifier("mobile-board-task-list")
        }
        .background(MobileGroupedPageBackground())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mobile-board-view")
        .accessibilityLabel("看板，\(selectedStatus.title)")
    }

    @ViewBuilder
    private var statusToolbar: some View {
        let picker = Picker("任务状态", selection: $selectedStatus) {
            ForEach(TaskStatus.allCases) { status in
                Text(status.title)
                    .tag(status)
                    .accessibilityIdentifier("mobile-board-status-\(status.rawValue)")
            }
        }
        if dynamicTypeSize.isAccessibilitySize {
            picker.pickerStyle(.menu)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        } else {
            picker.pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.large)
                .frame(minHeight: 44)
        }
    }
}
