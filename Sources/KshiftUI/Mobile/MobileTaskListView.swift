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
        case .overdue: .red
        case .today: .accentColor
        case .tomorrow, .thisWeek, .later, .completed: .secondary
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
        ScrollView {
            if sections.isEmpty {
                emptyState
            } else {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(sections, id: \.bucket) { section in
                        taskSection(section.bucket, tasks: section.tasks)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 96)
            }
        }
        .scrollIndicators(.visible)
        .background(MobileGroupedPageBackground())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mobile-task-list-view")
        .accessibilityLabel("待办任务列表")
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle")
                .font(.title)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("没有待办")
                .font(.headline)
            Text("点击右下角 + 新建任务")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 80)
    }

    private func taskSection(_ bucket: MobileTaskBucket, tasks: [TaskItem]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(bucket.title)
                    .font(.headline)
                    .foregroundStyle(bucket.headerColor)
                Spacer(minLength: 8)
                Text("\(tasks.count)")
                    .font(.footnote.weight(.medium).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)

            MobileInsetSection {
                VStack(spacing: 0) {
                    ForEach(Array(tasks.enumerated()), id: \.element.id) { index, task in
                        if index > 0 {
                            MobileInsetDivider(leadingInset: 54)
                        }
                        MobileTaskRow(
                            model: model,
                            task: task,
                            metadataStyle: .list,
                            showsTrailingMenu: false
                        )
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mobile-task-section-\(bucket.rawValue)")
    }
}
