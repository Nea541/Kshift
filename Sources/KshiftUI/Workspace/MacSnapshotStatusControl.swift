import KshiftCore
import SwiftUI

struct MacSnapshotStatusControl: View {
    @ObservedObject var model: AppModel
    let compact: Bool
    @State private var isShowingSnapshot = false

    private var revision: UInt64 {
        model.snapshot?.project.revision ?? 0
    }

    private var completedCount: Int {
        model.completedToday
    }

    private var totalCount: Int {
        model.selectedDateTasks.count
    }

    var body: some View {
        Button {
            isShowingSnapshot.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "clock.arrow.circlepath")
                    .accessibilityHidden(true)

                if !compact {
                    Text("R\(revision)")
                        .monospacedDigit()
                    Text("\(completedCount)/\(totalCount)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .frame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("当前快照")
        .accessibilityLabel("当前快照")
        .accessibilityValue("Revision \(revision)，今日完成 \(completedCount)/\(totalCount)")
        .accessibilityIdentifier("workspace-snapshot-status")
        .popover(isPresented: $isShowingSnapshot, arrowEdge: .leading) {
            TimelineSummary(model: model)
                .padding(16)
                .frame(width: 260)
        }
    }
}
