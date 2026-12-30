import KshiftCore
import SwiftUI

struct MobileBoardView: View {
    @ObservedObject var model: AppModel
    private var selectedStatus: TaskStatus { model.mobileBoardStatus }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let matches = model.filteredTasks
        let tasks = matches.filter { $0.status == selectedStatus }
        VStack(spacing: 0) {
            statusToolbar
                .padding(.horizontal, 16)
                .accessibilityIdentifier("mobile-board-status-picker")

            List(tasks) { task in
                MobileTaskRow(model: model, task: task, metadataStyle: .board, showsTrailingMenu: true)
            }
            .refreshable { await model.refresh() }
            .scrollDismissesKeyboard(.interactively)
            .accessibilityIdentifier("mobile-board-task-list")
            .overlay {
                if tasks.isEmpty, let other = matches.first,
                   !model.searchText.isEmpty || model.filter.isActive {
                    ContentUnavailableView {
                        Label("“\(selectedStatus.title)”中没有匹配项", systemImage: "rectangle.3.group")
                    } description: {
                        Text("其他状态中有 \(matches.count) 项匹配。")
                    } actions: {
                        Button { model.mobileBoardStatus = other.status } label: {
                            Text("查看\(other.status.title)").frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("mobile-board-show-matches")
                    }
                } else if tasks.isEmpty {
                    MobileEmptyState(model: model, title: "暂无\(selectedStatus.title)任务", symbol: "rectangle.3.group")
                        .accessibilityIdentifier("mobile-board-empty")
                }
            }
        }
        .background(MobileGroupedPageBackground())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mobile-board-view")
        .accessibilityLabel("看板，\(selectedStatus.title)")
    }

    @ViewBuilder
    private var statusToolbar: some View {
        let picker = Picker("任务状态", selection: $model.mobileBoardStatus) {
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
