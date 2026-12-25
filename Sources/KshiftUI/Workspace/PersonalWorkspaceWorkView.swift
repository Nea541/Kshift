import Foundation
import KshiftCore
import SwiftUI

struct PersonalWorkspaceWorkView: View {
    @ObservedObject var workspace: WorkspaceModel
    let mode: PlannerViewMode

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.55)

            if let message = workspace.personalWorkLoadMessage,
               !workspace.personalWorkSnapshots.isEmpty {
                partialErrorBanner(message)
                Divider().opacity(0.45)
            }

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("personal-work-view-\(mode.rawValue)")
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: mode.symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 36, height: 36)
                .background(
                    Color.accentColor.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(mode.title)
                    .font(.title2.weight(.semibold))
                    .lineLimit(1)
                    .accessibilityIdentifier("personal-work-view-title")
                Text(summaryText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityIdentifier("personal-work-view-summary")
            }

            Spacer(minLength: 8)

            if workspace.isLoadingPersonalWork {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("正在刷新个人空间详情")
                    .accessibilityIdentifier("personal-work-view-loading-indicator")
            } else {
                Button {
                    Swift.Task { await workspace.loadPersonalWorkSnapshots(force: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("刷新个人空间详情")
                .accessibilityLabel("刷新个人空间详情")
                .accessibilityIdentifier("personal-work-view-refresh")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.background)
    }

    private var summaryText: String {
        let workspaceName = workspace.currentWorkspace?.name ?? "个人空间"
        if workspace.isLoadingPersonalWork && snapshots.isEmpty {
            return "\(workspaceName) · 正在加载"
        }
        if workspace.personalWorkLoadMessage != nil && snapshots.isEmpty {
            return "\(workspaceName) · 加载失败"
        }
        if workspace.personalAccessibleProjects.isEmpty {
            return "\(workspaceName) · 暂无项目"
        }
        return "\(workspaceName) · \(workspace.personalAccessibleProjects.count) 个项目 · \(tasks.count) 项任务"
    }

    @ViewBuilder
    private var content: some View {
        if workspace.isLoadingPersonalWork && snapshots.isEmpty {
            ProgressView("正在加载个人空间详情…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("personal-work-view-loading")
        } else if let message = workspace.personalWorkLoadMessage, snapshots.isEmpty {
            errorView(message)
        } else if workspace.personalAccessibleProjects.isEmpty {
            ContentUnavailableView {
                Label("还没有可用项目", systemImage: "folder.badge.plus")
            } description: {
                Text("从顶部「项目」切换器创建或导入项目后，个人空间会在这里汇总显示详情。")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("personal-work-view-empty")
        } else if tasks.isEmpty {
            ContentUnavailableView {
                Label("\(mode.title)暂无任务", systemImage: mode.symbol)
            } description: {
                Text("在个人项目中创建任务后，这里会显示汇总详情。")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("personal-work-view-empty")
        } else {
            detailContent
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch mode {
        case .peopleSchedule:
            peopleScheduleDetail
        case .workList:
            workListDetail
        case .board:
            boardDetail
        case .calendar:
            calendarDetail
        }
    }

    private func errorView(_ message: String) -> some View {
        ContentUnavailableView {
            Label("无法加载个人空间详情", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button("重试") {
                Swift.Task { await workspace.loadPersonalWorkSnapshots(force: true) }
            }
            .accessibilityIdentifier("personal-work-view-retry")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("personal-work-view-error")
    }

    private func partialErrorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .lineLimit(2)
            Spacer(minLength: 8)
            Button("重试") {
                Swift.Task { await workspace.loadPersonalWorkSnapshots(force: true) }
            }
            .buttonStyle(.plain)
            .font(.caption)
            .foregroundStyle(Color.accentColor)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.08))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("personal-work-view-partial-error")
    }

    private var peopleScheduleDetail: some View {
        List {
            ForEach(peopleGroups) { group in
                Section {
                    if group.tasks.isEmpty {
                        Text("暂无任务")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 4)
                    } else {
                        ForEach(group.tasks, id: \.id) { task in
                            PersonalWorkTaskRow(
                                task: task,
                                projectName: projectName(for: task),
                                assigneeNames: assigneeNames(for: task),
                                showsAssignees: false
                            )
                        }
                    }
                } header: {
                    HStack(spacing: 8) {
                        if let person = group.person {
                            PersonAvatar(person: person, size: 22)
                        }
                        Text(group.name)
                            .font(.callout.weight(.semibold))
                        Spacer()
                        Text("\(group.tasks.count) 项")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .listStyle(.inset)
        .accessibilityIdentifier("personal-work-view-people-content")
    }

    private var workListDetail: some View {
        List {
            ForEach(projectGroups) { group in
                Section {
                    if group.tasks.isEmpty {
                        Text("暂无任务")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 4)
                    } else {
                        ForEach(group.tasks, id: \.id) { task in
                            PersonalWorkTaskRow(
                                task: task,
                                projectName: nil,
                                assigneeNames: assigneeNames(for: task),
                                showsAssignees: true
                            )
                        }
                    }
                } header: {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Color(hex: group.project.colorHex))
                            .frame(width: 9, height: 9)
                        Text(group.project.name)
                            .font(.callout.weight(.semibold))
                        Spacer()
                        Text("\(group.tasks.count) 项")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .listStyle(.inset)
        .accessibilityIdentifier("personal-work-view-worklist-content")
    }

    private var boardDetail: some View {
        GeometryReader { geometry in
            let availableWidth = max(0, geometry.size.width - 68)
            let columnWidth = max(210, floor(availableWidth / 4))
            ScrollView([.horizontal, .vertical]) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(TaskStatus.allCases) { status in
                        boardColumn(status, width: columnWidth)
                    }
                }
                .padding(16)
            }
        }
        .accessibilityIdentifier("personal-work-view-board-content")
    }

    private func boardColumn(_ status: TaskStatus, width: CGFloat) -> some View {
        let columnTasks = sortedTasks(tasks.filter { $0.status == status })
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: status.symbol)
                    .foregroundStyle(statusColor(status))
                Text(status.title)
                    .font(.callout.weight(.semibold))
                Spacer()
                Text("\(columnTasks.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.bottom, 2)

            if columnTasks.isEmpty {
                Text("暂无任务")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ForEach(columnTasks, id: \.id) { task in
                    PersonalWorkTaskRow(
                        task: task,
                        projectName: projectName(for: task),
                        assigneeNames: assigneeNames(for: task),
                        showsAssignees: true,
                        verticalMetadata: true
                    )
                    .padding(9)
                    .background(
                        Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                }
            }
        }
        .padding(12)
        .frame(width: width, alignment: .leading)
        .background(
            Color.primary.opacity(0.035),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("personal-work-board-column-\(status.rawValue)")
    }

    private var calendarDetail: some View {
        List {
            ForEach(dateGroups) { group in
                Section {
                    ForEach(group.tasks, id: \.id) { task in
                        PersonalWorkTaskRow(
                            task: task,
                            projectName: projectName(for: task),
                            assigneeNames: assigneeNames(for: task),
                            showsAssignees: true,
                            showsTime: true
                        )
                    }
                } header: {
                    HStack {
                        Text(formattedDate(group.date))
                            .font(.callout.weight(.semibold))
                        Spacer()
                        Text("\(group.tasks.count) 项")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .listStyle(.inset)
        .accessibilityIdentifier("personal-work-view-calendar-content")
    }

    private var snapshots: [ProjectSnapshot] {
        workspace.personalWorkSnapshots
    }

    private var tasks: [TaskItem] {
        snapshots.flatMap(\.tasks)
    }

    private var peopleByID: [String: Person] {
        var result: [String: Person] = [:]
        for snapshot in snapshots {
            for person in snapshot.people where result[person.id] == nil {
                result[person.id] = person
            }
        }
        return result
    }

    private var projectsByID: [String: ProjectSummary] {
        Dictionary(uniqueKeysWithValues: workspace.personalAccessibleProjects.map { ($0.id, $0) })
    }

    private var peopleGroups: [PersonalSchedulePersonGroup] {
        let allPeople = peopleByID.values.sorted {
            let order = $0.name.localizedCaseInsensitiveCompare($1.name)
            if order != .orderedSame { return order == .orderedAscending }
            return $0.id < $1.id
        }
        var groups = allPeople.map { person in
            PersonalSchedulePersonGroup(
                id: person.id,
                person: person,
                name: person.name,
                tasks: sortedTasks(tasks.filter { $0.assigneeIDs.contains(person.id) })
            )
        }
        let unassigned = sortedTasks(tasks.filter { $0.assigneeIDs.isEmpty })
        if !unassigned.isEmpty {
            groups.append(
                PersonalSchedulePersonGroup(
                    id: "unassigned",
                    person: nil,
                    name: "未分配",
                    tasks: unassigned
                )
            )
        }
        return groups
    }

    private var projectGroups: [PersonalProjectWorkGroup] {
        workspace.personalAccessibleProjects.map { project in
            PersonalProjectWorkGroup(
                project: project,
                tasks: sortedTasks(tasks.filter { $0.projectID == project.id })
            )
        }
    }

    private var dateGroups: [PersonalDateWorkGroup] {
        let grouped = Dictionary(grouping: tasks, by: \.timeBlockDate)
        return grouped.keys.sorted().map { date in
            PersonalDateWorkGroup(
                date: date,
                tasks: sortedTasks(grouped[date] ?? [])
            )
        }
    }

    private func sortedTasks(_ values: [TaskItem]) -> [TaskItem] {
        values.sorted { lhs, rhs in
            let lhsStatus = TaskStatus.allCases.firstIndex(of: lhs.status) ?? 0
            let rhsStatus = TaskStatus.allCases.firstIndex(of: rhs.status) ?? 0
            if lhsStatus != rhsStatus { return lhsStatus < rhsStatus }
            let lhsPriority = lhs.priority.sortOrder
            let rhsPriority = rhs.priority.sortOrder
            if lhsPriority != rhsPriority { return lhsPriority < rhsPriority }
            let lhsDate = lhs.timeBlockDate
            let rhsDate = rhs.timeBlockDate
            if lhsDate != rhsDate { return lhsDate < rhsDate }
            let lhsMinute = lhs.timeBlock?.startMinute ?? -1
            let rhsMinute = rhs.timeBlock?.startMinute ?? -1
            if lhsMinute != rhsMinute { return lhsMinute < rhsMinute }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    private func projectName(for task: TaskItem) -> String? {
        projectsByID[task.projectID]?.name
    }

    private func assigneeNames(for task: TaskItem) -> [String] {
        task.assigneeIDs.map { peopleByID[$0]?.name ?? $0 }
    }

    private func statusColor(_ status: TaskStatus) -> Color {
        switch status {
        case .todo: .secondary
        case .inProgress: .blue
        case .blocked: .orange
        case .done: .green
        }
    }

    private func formattedDate(_ iso: String) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        guard let date = KshiftDate.date(from: iso, calendar: calendar) else {
            return iso
        }
        return date.formatted(
            Date.FormatStyle(timeZone: calendar.timeZone)
                .month(.abbreviated)
                .day()
                .weekday(.abbreviated)
                .locale(Locale(identifier: "zh_CN"))
        )
    }
}

private struct PersonalSchedulePersonGroup: Identifiable {
    let id: String
    let person: Person?
    let name: String
    let tasks: [TaskItem]
}

private struct PersonalProjectWorkGroup: Identifiable {
    let project: ProjectSummary
    let tasks: [TaskItem]
    var id: String { project.id }
}

private struct PersonalDateWorkGroup: Identifiable {
    let date: String
    let tasks: [TaskItem]
    var id: String { date }
}

private struct PersonalWorkTaskRow: View {
    let task: TaskItem
    let projectName: String?
    let assigneeNames: [String]
    let showsAssignees: Bool
    var showsTime = false
    var verticalMetadata = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: task.status.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(statusColor)
                .frame(width: 18, height: 18)
                .accessibilityLabel(task.status.title)

            VStack(alignment: .leading, spacing: 4) {
                Text(task.title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(task.status == .done ? .secondary : .primary)
                    .strikethrough(task.status == .done, color: .secondary)
                    .lineLimit(2)

                if verticalMetadata {
                    VStack(alignment: .leading, spacing: 2) {
                        if let projectName {
                            Label(projectName, systemImage: "folder")
                                .lineLimit(1)
                        }
                        if showsTime || task.timeBlock != nil {
                            Label(timeLabel, systemImage: "clock")
                                .lineLimit(1)
                        } else {
                            Label(formattedDate, systemImage: "calendar")
                                .lineLimit(1)
                        }
                        if showsAssignees {
                            Text(assigneeLabel)
                                .lineLimit(1)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 9) {
                        if let projectName {
                            Label(projectName, systemImage: "folder")
                                .lineLimit(1)
                        }
                        if showsTime || task.timeBlock != nil {
                            Label(timeLabel, systemImage: "clock")
                        } else {
                            Label(formattedDate, systemImage: "calendar")
                        }
                        if showsAssignees {
                            Text(assigneeLabel)
                                .lineLimit(1)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
    }

    private var accessibilityLabel: String {
        var parts = [task.title, task.status.title]
        if let projectName { parts.append(projectName) }
        if showsTime || task.timeBlock != nil { parts.append(timeLabel) }
        if showsAssignees { parts.append(assigneeLabel) }
        return parts.joined(separator: "，")
    }

    private var assigneeLabel: String {
        assigneeNames.isEmpty ? "未分配" : assigneeNames.joined(separator: "、")
    }

    private var timeLabel: String {
        guard let timeBlock = task.timeBlock else { return "全天" }
        let start = Self.clock(timeBlock.startMinute)
        let end = Self.clock(timeBlock.endMinute)
        return "\(start)–\(end)"
    }

    private var formattedDate: String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        guard let date = KshiftDate.date(from: task.timeBlockDate, calendar: calendar) else {
            return task.timeBlockDate
        }
        return date.formatted(
            Date.FormatStyle(timeZone: calendar.timeZone)
                .month(.abbreviated)
                .day()
                .locale(Locale(identifier: "zh_CN"))
        )
    }

    private static func clock(_ minute: Int) -> String {
        let normalized = ((minute % 1_440) + 1_440) % 1_440
        return String(format: "%02d:%02d", normalized / 60, normalized % 60)
    }

    private var statusColor: Color {
        switch task.status {
        case .todo: .secondary
        case .inProgress: .blue
        case .blocked: .orange
        case .done: .green
        }
    }
}
