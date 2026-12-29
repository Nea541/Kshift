import KshiftCore
import SwiftUI

enum MobileTaskMetadataStyle {
    case schedule
    case list
    case board
}

struct MobileGroupedPageBackground: View {
    var body: some View {
        Rectangle().fill(.background.secondary)
    }
}

struct MobileEmptyState: View {
    @ObservedObject var model: AppModel
    let title: String
    let symbol: String

    var body: some View {
        if !model.searchText.isEmpty {
            ContentUnavailableView("没有匹配的任务", systemImage: "magnifyingglass", description: Text("换个关键词试试"))
        } else if model.filter.isActive {
            ContentUnavailableView {
                Label("没有符合筛选条件的任务", systemImage: "line.3.horizontal.decrease")
            } actions: {
                Button("清除筛选") { model.filter.reset() }
            }
        } else {
            ContentUnavailableView {
                Label(title, systemImage: symbol)
            } description: {
                if !model.isReadOnlyAggregate {
                    Text("轻点右上角的加号新建任务")
                }
            }
        }
    }
}

struct MobileTaskRow: View {
    @ObservedObject var model: AppModel
    let task: TaskItem
    var metadataStyle: MobileTaskMetadataStyle = .board
    var showsTrailingMenu: Bool = false
    var sectionID: String?

    // A single task may occur on multiple days or under multiple assignees.
    private var rowID: String {
        sectionID.map { "\(task.id)-\($0)" } ?? task.id
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isDone: Bool { task.status == .done }

    var body: some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(task.priority.tint)
                .frame(width: 3, height: 30)
                .accessibilityHidden(true)

            statusControl

            Button {
                model.presentDetails(task)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(task.title)
                        .font(.body)
                        .foregroundStyle(Color.primary.opacity(isDone ? 0.68 : 1))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    if !metadataLine.isEmpty || hasNotes {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(metadataLine)
                                .fixedSize(horizontal: false, vertical: true)
                            if hasNotes {
                                Image(systemName: "note.text")
                                    .accessibilityHidden(true)
                            }
                        }
                        .font(.footnote)
                        .foregroundStyle(Color.primary.opacity(0.68))
                        .multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityHint("打开任务详情")
            .accessibilityIdentifier("mobile-task-row-\(rowID)")

            if showsTrailingMenu {
                taskMenu
            }
        }
        .padding(.vertical, 6)
        .padding(.leading, 10)
        .padding(.trailing, showsTrailingMenu ? 2 : 12)
        .frame(minHeight: 56)
        .listRowInsets(EdgeInsets())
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
            .accessibilityValue("\(task.title)，\(task.status.title)")
            .accessibilityIdentifier("mobile-task-status-\(rowID)")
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
        .accessibilityIdentifier("mobile-task-more-\(rowID)")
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

        return parts.joined(separator: " · ")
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
        [task.title, task.status.title, "\(task.priority.title)优先级", metadataLine, hasNotes ? "有备注" : ""]
            .filter { !$0.isEmpty }
            .joined(separator: "，")
    }
}

/// Keep the date legible when the controls and the full range no longer fit on one line.
struct MobileDateNavigation<MenuContent: View>: View {
    let title: String
    let range: [Date]
    @Binding var selection: Date
    let calendar: Calendar
    let identifier: String
    let onStep: (Int) -> Void
    let onToday: () -> Void
    @ViewBuilder let presentationMenu: MenuContent

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                dateButton.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 4)
                controls
            }
            VStack(alignment: .leading, spacing: 4) {
                dateButton
                controls
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(identifier)-toolbar")
    }

    private var compactTitle: String {
        guard (2...14).contains(range.count), let first = range.first, let last = range.last else { return title }
        let style = Date.FormatStyle(timeZone: calendar.timeZone).month(.abbreviated).day()
        return "\(first.formatted(style)) – \(last.formatted(style))"
    }

    private var dateButton: some View {
        MobileRangeDatePickerButton(
            title: compactTitle, selection: $selection, calendar: calendar, identifier: "\(identifier)-date-picker"
        )
    }

    private var controls: some View {
        HStack(spacing: 4) {
            stepButton(-1)
            Button(action: onToday) {
                Text("今天")
                    .font(.body.weight(.medium))
                    .fixedSize()
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("\(identifier)-today")
            stepButton(1)
            presentationMenu
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
    }

    private func stepButton(_ offset: Int) -> some View {
        Button { onStep(offset) } label: {
            Image(systemName: offset < 0 ? "chevron.backward" : "chevron.forward")
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(offset < 0 ? "上一周期" : "下一周期")
        .accessibilityIdentifier("\(identifier)-\(offset < 0 ? "previous" : "next")")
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
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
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

/// Four context actions. The page switch and keyboard button never move.
struct MobileInputToolbar<Primary: View, Secondary: View>: View {
    let onDismiss: () -> Void
    var closesEditor = false
    @ViewBuilder var primary: Primary
    @ViewBuilder var secondary: Secondary
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 1) {
            if expanded {
                secondary
            } else {
                primary
            }

            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
                    expanded.toggle()
                }
            } label: {
                Image(systemName: expanded ? "chevron.backward" : "ellipsis")
                    .font(.title3)
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .foregroundStyle(expanded ? Color.accentColor : Color.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(expanded ? "返回常用工具" : "更多工具")
            .accessibilityIdentifier(expanded ? "mobile-keyboard-back" : "mobile-keyboard-more-menu")

            Spacer(minLength: 0)
            if closesEditor {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("取消编辑")
                .accessibilityIdentifier("close-quick-composer")
            } else {
                MobileKeyboardDismissButton(action: onDismiss)
            }
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .padding(.leading, 5)
        .frame(height: 52)
        .accessibilityElement(children: .contain)
    }
}

struct MobileKeyboardDismissButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "keyboard.chevron.compact.down")
                .foregroundStyle(.secondary)
                .font(.body)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("收起键盘")
        .accessibilityIdentifier("mobile-input-dismiss-keyboard")
    }
}
