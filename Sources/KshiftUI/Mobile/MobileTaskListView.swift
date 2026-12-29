import KshiftCore
import SwiftUI

private enum MobileTaskBucket: Int, CaseIterable, Identifiable, Hashable {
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
}

struct MobileTaskListView: View {
    @ObservedObject var model: AppModel

    private var groupedTasks: [(bucket: MobileTaskBucket, tasks: [TaskItem])] {
        let calendar = model.projectCalendar
        let today = calendar.startOfDay(for: model.projectToday)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        let weekEnd = calendar.date(byAdding: .day, value: 7, to: today) ?? today
        var buckets: [MobileTaskBucket: [TaskItem]] = [:]

        for task in model.filteredTasks {
            let bucket: MobileTaskBucket
            if task.status == .done {
                bucket = .completed
            } else if let date = KshiftDate.date(from: task.scheduleStartDate, calendar: calendar) {
                let day = calendar.startOfDay(for: date)
                if day < today {
                    bucket = .overdue
                } else if calendar.isDate(day, inSameDayAs: today) {
                    bucket = .today
                } else if calendar.isDate(day, inSameDayAs: tomorrow) {
                    bucket = .tomorrow
                } else if day < weekEnd {
                    bucket = .thisWeek
                } else {
                    bucket = .later
                }
            } else {
                bucket = .later
            }
            buckets[bucket, default: []].append(task)
        }

        return MobileTaskBucket.allCases.compactMap { bucket in
            guard let tasks = buckets[bucket], !tasks.isEmpty else { return nil }
            return (bucket, tasks)
        }
    }

    var body: some View {
        let sections = groupedTasks
        List {
            ForEach(sections, id: \.bucket) { section in
                Section {
                    ForEach(section.tasks) { task in
                        MobileTaskRow(model: model, task: task, metadataStyle: .list)
                    }
                } header: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(section.bucket.title)
                            .font(.headline)
                            .foregroundStyle(section.bucket.headerColor)
                        Text("\(section.tasks.count)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(Color.primary.opacity(0.68))
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("mobile-task-section-\(section.bucket.rawValue)")
                }
            }
        }
        .overlay {
            if sections.isEmpty {
                MobileEmptyState(model: model, title: "没有待办", symbol: "checkmark.circle")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("mobile-task-list-view")
        .accessibilityLabel("待办任务列表")
    }
}
