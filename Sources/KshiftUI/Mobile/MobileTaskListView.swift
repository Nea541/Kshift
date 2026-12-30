import KshiftCore
import SwiftUI

enum MobileTaskBucket: Int, CaseIterable, Identifiable, Hashable {
    case overdue
    case today
    case tomorrow
    case thisWeek
    case later
    case completed

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .overdue: "逾期"
        case .today: "今天"
        case .tomorrow: "明天"
        case .thisWeek: "本周"
        case .later: "以后"
        case .completed: "已完成"
        }
    }

    var headerColor: Color {
        switch self {
        case .overdue: .red.mix(with: .primary, by: 0.26)
        case .today: .accentColor.mix(with: .primary, by: 0.26)
        case .tomorrow, .thisWeek, .later, .completed: .primary
        }
    }

    // Project dates use the same normalized YYYY-MM-DD representation as the task index.
    struct Boundaries {
        let today: String
        let tomorrow: String
        let nextWeek: String

        init(now: Date, calendar: Calendar) {
            let start = calendar.startOfDay(for: now)
            let followingDay = KshiftDate.addingDays(1, to: start, calendar: calendar)
            let end = calendar.dateInterval(of: .weekOfYear, for: start)?.end
                ?? KshiftDate.addingDays(7, to: start, calendar: calendar)
            today = KshiftDate.isoString(from: start, calendar: calendar)
            tomorrow = KshiftDate.isoString(from: followingDay, calendar: calendar)
            nextWeek = KshiftDate.isoString(from: end, calendar: calendar)
        }

        func bucket(start: String, due: String, status: TaskStatus) -> MobileTaskBucket {
            if status == .done { return .completed }
            guard !due.isEmpty else { return .later }
            if due < today { return .overdue }
            let day = start.isEmpty ? due : start
            if day <= today { return .today }
            if day == tomorrow { return .tomorrow }
            return day < nextWeek ? .thisWeek : .later
        }
    }
}

struct MobileTaskListView: View {
    @ObservedObject var model: AppModel
    @State private var collapsed: Set<MobileTaskBucket> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var groupedTasks: [(bucket: MobileTaskBucket, tasks: [TaskItem])] {
        let boundaries = MobileTaskBucket.Boundaries(now: model.projectToday, calendar: model.scheduleCalendar)
        let groups = Dictionary(grouping: model.filteredTasks) { task in
            boundaries.bucket(start: task.scheduleStartDate, due: task.scheduleEndDate, status: task.status)
        }
        return MobileTaskBucket.allCases.compactMap { bucket in
            groups[bucket].map { (bucket, $0) }
        }
    }

    var body: some View {
        let sections = groupedTasks
        List {
            ForEach(sections, id: \.bucket) { section in
                Section {
                    if !collapsed.contains(section.bucket) {
                        ForEach(section.tasks) { task in
                            MobileTaskRow(model: model, task: task, metadataStyle: .list)
                        }
                    }
                } header: {
                    sectionButton(section.bucket, count: section.tasks.count)
                }
            }
        }
        .accessibilityIdentifier("mobile-task-list-view")
        .accessibilityLabel("待办任务列表")
        .overlay {
            if sections.isEmpty {
                MobileEmptyState(model: model, title: "没有待办", symbol: "checkmark.circle")
            }
        }
        .onChange(of: model.searchText) { _, _ in collapsed.removeAll() }
        .onChange(of: model.filter) { _, _ in collapsed.removeAll() }
        .refreshable { await model.refresh() }
        .scrollDismissesKeyboard(.interactively)
    }

    private func sectionButton(_ bucket: MobileTaskBucket, count: Int) -> some View {
        let hidden = collapsed.contains(bucket)
        return Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                if hidden { collapsed.remove(bucket) } else { collapsed.insert(bucket) }
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(bucket.title)
                    .font(.headline)
                    .foregroundStyle(bucket.headerColor)
                Text("\(count)")
                    .font(.subheadline.monospacedDigit())
                Spacer(minLength: 4)
                Image(systemName: hidden ? "chevron.forward" : "chevron.down")
                    .font(.footnote.weight(.semibold))
            }
            .foregroundStyle(Color.primary.opacity(0.68))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(bucket.title)，\(count) 项")
        .accessibilityValue(hidden ? "已折叠" : "已展开")
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("mobile-task-section-\(bucket.rawValue)")
    }
}
