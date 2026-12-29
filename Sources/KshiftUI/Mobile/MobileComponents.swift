import KshiftCore
import SwiftUI

enum MobileTaskMetadataStyle {
    case schedule
    case list
    case board
}

struct MobileGroupedPageBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    @ViewBuilder
    var body: some View {
        if colorScheme == .dark {
            Color.clear.background(.background)
        } else {
            Color.primary.opacity(0.045).background(.background)
        }
    }
}

struct MobileInsetSection<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .background {
                surface
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        .separator.opacity(colorScheme == .dark ? 0.18 : 0.24),
                        lineWidth: 0.5
                    )
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private var surface: some View {
        if colorScheme == .dark {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.background)
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                }
        } else {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white)
        }
    }
}

struct MobileInsetDivider: View {
    var leadingInset: CGFloat = 14

    var body: some View {
        Rectangle()
            .fill(.separator.opacity(0.45))
            .frame(height: 0.5)
            .padding(.leading, leadingInset)
            .accessibilityHidden(true)
    }
}

struct MobileTaskRow: View {
    @ObservedObject var model: AppModel
    let task: TaskItem
    var metadataStyle: MobileTaskMetadataStyle = .board
    var showsPriorityStripe: Bool = true
    var showsTrailingMenu: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private var isDone: Bool { task.status == .done }

    var body: some View {
        HStack(spacing: 4) {
            if showsPriorityStripe {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(task.priority.tint.opacity(task.priority == .low ? 0.55 : 0.95))
                    .frame(width: 3, height: 30)
                    .accessibilityHidden(true)
            }

            statusControl

            Button {
                model.presentDetails(task)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(task.title)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(isDone ? .secondary : .primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 5) {
                        Text(metadataLine)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if hasNotes {
                            Image(systemName: "note.text")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityHint("打开任务详情")
            .accessibilityIdentifier("mobile-task-row-\(task.id)")

            if showsTrailingMenu {
                taskMenu
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, showsTrailingMenu ? 2 : 12)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .contextMenu {
            Button("打开详情") {
                model.presentDetails(task)
            }
            if !model.isReadOnlyAggregate {
                Button(isDone ? "标记为待处理" : "标记为已完成") {
                    Swift.Task { await model.toggleDone(task) }
                }
                Divider()
                Button("删除", role: .destructive) {
                    model.requestDelete(task)
                }
            }
        }
    }

    @ViewBuilder
    private var statusControl: some View {
        if model.isReadOnlyAggregate {
            Image(systemName: task.status.symbol)
                .font(.body)
                .foregroundStyle(task.status.tint)
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
        } else {
            Button {
                Swift.Task { await model.toggleDone(task) }
            } label: {
                Image(systemName: task.status.symbol)
                    .font(.body)
                    .foregroundStyle(task.status.tint)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isDone ? "标记为待处理" : "标记为已完成")
            .accessibilityLabel(isDone ? "标记为待处理" : "标记为已完成")
            .accessibilityValue(task.status.title)
            .accessibilityIdentifier("mobile-task-status-\(task.id)")
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: task.status)
        }
    }

    private var taskMenu: some View {
        Menu {
            Button("打开详情") {
                model.presentDetails(task)
            }
            if !model.isReadOnlyAggregate {
                ForEach(TaskStatus.allCases) { status in
                    Button {
                        Swift.Task { await model.setStatus(task, to: status) }
                    } label: {
                        Label(
                            "\(status.title)\(task.status == status ? " ✓" : "")",
                            systemImage: status.symbol
                        )
                    }
                    .disabled(task.status == status)
                }
                Divider()
                Button("删除", role: .destructive) {
                    model.requestDelete(task)
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("更多操作")
        .accessibilityIdentifier("mobile-task-more-\(task.id)")
    }

    private var hasNotes: Bool {
        !task.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var metadataLine: String {
        var parts: [String] = []
        let dateLabel = scheduleDateLabel
        if !dateLabel.isEmpty {
            switch metadataStyle {
            case .schedule, .board:
                parts.append(dateLabel)
            case .list:
                if let timeLabel {
                    parts.append(timeLabel)
                } else {
                    parts.append(dateLabel)
                }
            }
        }

        if metadataStyle == .board, !task.assigneeIDs.isEmpty {
            let names = task.assigneeIDs.map { model.actorName(for: $0) }
            if names.count <= 2 {
                parts.append(names.joined(separator: "、"))
            } else {
                parts.append("\(names[0]) 等 \(names.count) 人")
            }
        }

        if metadataStyle == .list, !task.assigneeIDs.isEmpty {
            let names = task.assigneeIDs.map { model.actorName(for: $0) }
            if names.count == 1 {
                parts.append(names[0])
            }
        }

        return parts.isEmpty ? task.status.title : parts.joined(separator: " · ")
    }

    private var scheduleDateLabel: String {
        let calendar = model.projectCalendar
        let style = Date.FormatStyle(timeZone: model.projectTimeZone).month(.abbreviated).day()
        guard let start = KshiftDate.date(from: task.scheduleStartDate, calendar: calendar) else {
            return task.scheduleStartDate
        }
        guard let end = KshiftDate.date(from: task.scheduleEndDate, calendar: calendar),
              !calendar.isDate(start, inSameDayAs: end)
        else {
            return start.formatted(style)
        }
        if calendar.component(.month, from: start) == calendar.component(.month, from: end) {
            let day = calendar.component(.day, from: end)
            return "\(start.formatted(style))–\(day)"
        }
        return "\(start.formatted(style))–\(end.formatted(style))"
    }

    private var timeLabel: String? {
        guard let block = task.timeBlock else { return nil }
        let start = block.startMinute
        let end = min(start + block.durationMinutes, 24 * 60)
        return "\(PlannerCalendarTimeLayout.clockLabel(start))–\(PlannerCalendarTimeLayout.clockLabel(end))"
    }

    private var accessibilityLabel: String {
        "\(task.title)，\(task.status.title)，\(task.priority.code)，\(metadataLine)"
    }
}

struct MobileFloatingAddButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(Color.accentColor, in: Circle())
                .contentShape(Circle())
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .help("新建任务")
        .accessibilityLabel("新建任务")
        .accessibilityIdentifier("mobile-add-task")
    }
}

struct MobileRangeDatePickerButton: View {
    let title: String
    @Binding var selection: Date
    let calendar: Calendar
    let identifier: String
    @Environment(\.locale) private var locale
    @State private var isPresentingCalendar = false

    private var spokenDate: Text {
        Text(verbatim: ProjectDatePickerPresentation.dateLabel(
            selection,
            calendar: calendar,
            locale: locale
        ))
    }

    var body: some View {
        Button {
            isPresentingCalendar = true
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("选择日期")
        .accessibilityValue(spokenDate)
        .accessibilityHint("打开日历")
        .accessibilityIdentifier(identifier)
        .popover(isPresented: $isPresentingCalendar, arrowEdge: .bottom) {
            DatePicker(title, selection: $selection, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .modifier(ProjectDatePickerPresentation(
                    date: selection,
                    calendar: calendar,
                    usesMacProjectCalendar: true,
                    isPlaceholder: false
                ))
                .environment(\.calendar, calendar)
                .environment(\.timeZone, calendar.timeZone)
                .padding(12)
                .accessibilityIdentifier("\(identifier)-calendar")
                .presentationCompactAdaptation(.popover)
        }
        .onChange(of: selection) { _, _ in
            isPresentingCalendar = false
        }
    }
}
