import Foundation
import KshiftPresentation
import XCTest

@testable import KshiftCore
@testable import KshiftUI

@MainActor
final class RuntimeIndexPerformanceTests: XCTestCase {
    private struct Percentiles {
        let p50: Double
        let p95: Double
        let min: Double
        let max: Double
    }

    private struct LegacyScheduleSnapshot {
        let id: String
        let taskIDs: [String]
        let slices: [PeopleScheduleTaskSlice]
    }

    func testRuntimeIndexMatchesLegacyProjectionAndCachesByRevision() async throws {
        let context = try await makeFixtureContext(peopleCount: 8, tasksPerPerson: 6)
        defer { context.cleanup() }
        let model = context.model
        model.schedulePeriod = .month
        model.resetRuntimeIndexPerformanceCounters()

        assertRuntimeProjectionMatchesLegacy(model)

        XCTAssertEqual(model.runtimeTaskDataIndexBuildCount, 1)
        XCTAssertEqual(model.runtimeFilteredTaskIndexBuildCount, 1)
        XCTAssertEqual(model.runtimeScheduleProjectionBuildCount, 1)

        for _ in 0..<3 {
            _ = model.runtimeScheduleRows()
            _ = model.scheduleDays.map(model.taskCount)
        }
        XCTAssertEqual(model.runtimeTaskDataIndexBuildCount, 1)
        XCTAssertEqual(model.runtimeFilteredTaskIndexBuildCount, 1)
        XCTAssertEqual(model.runtimeScheduleProjectionBuildCount, 1)

        model.searchText = "synthetic fixture notes"
        model.filter.priorities = [.high, .urgent]
        model.sortOption = .recentlyUpdated
        assertRuntimeProjectionMatchesLegacy(model)

        XCTAssertEqual(model.runtimeTaskDataIndexBuildCount, 1)
        XCTAssertEqual(model.runtimeFilteredTaskIndexBuildCount, 2)
        XCTAssertEqual(model.runtimeScheduleProjectionBuildCount, 2)

        let previousGeneration = model.runtimeTaskDataGeneration
        await model.refresh()
        XCTAssertGreaterThan(model.runtimeTaskDataGeneration, previousGeneration)
        assertRuntimeProjectionMatchesLegacy(model)
        XCTAssertEqual(model.runtimeTaskDataIndexBuildCount, 2)
        XCTAssertEqual(model.runtimeFilteredTaskIndexBuildCount, 3)
        XCTAssertEqual(model.runtimeScheduleProjectionBuildCount, 3)
    }

    func testRuntimeFilteredTaskOrderMatchesLegacyForEverySort() async throws {
        let context = try await makeFixtureContext(peopleCount: 8, tasksPerPerson: 6)
        defer { context.cleanup() }
        let model = context.model
        model.filter.statuses = [.todo, .inProgress, .blocked]
        model.filter.tags = ["macos"]
        model.searchText = "task"

        for sortOption in TaskSortOption.allCases {
            model.sortOption = sortOption
            XCTAssertEqual(
                model.filteredTasks.map(\.id),
                legacyFilteredTasks(model).map(\.id),
                "sort mismatch for \(sortOption.rawValue)"
            )
        }
    }

    func testLargeFixtureBeforeAfter() async throws {
        guard ProcessInfo.processInfo.environment["KSHIFT_RUNTIME_INDEX_BENCHMARK"] == "1" else {
            throw XCTSkip("set KSHIFT_RUNTIME_INDEX_BENCHMARK=1 to run the large fixture benchmark")
        }

        let context = try await makeLargeFixtureContext()
        defer { context.cleanup() }
        let model = context.model
        model.schedulePeriod = .month

        for _ in 0..<5 {
            _ = legacyScheduleSnapshot(model)
            _ = legacyCalendarCounts(model)
        }

        var scheduleSamples: [Double] = []
        var calendarSamples: [Double] = []
        var scheduleSink = 0
        var countSink = 0
        for _ in 0..<30 {
            let scheduleStart = DispatchTime.now().uptimeNanoseconds
            let rows = legacyScheduleSnapshot(model)
            let scheduleEnd = DispatchTime.now().uptimeNanoseconds
            scheduleSamples.append(Double(scheduleEnd - scheduleStart))
            scheduleSink &+= rows.count + rows.reduce(0) { $0 + $1.slices.count }

            let countStart = DispatchTime.now().uptimeNanoseconds
            let counts = legacyCalendarCounts(model)
            let countEnd = DispatchTime.now().uptimeNanoseconds
            calendarSamples.append(Double(countEnd - countStart))
            countSink &+= counts.reduce(0, +)
        }

        let legacySchedule = percentiles(scheduleSamples)
        let legacyCalendar = percentiles(calendarSamples)
        XCTAssertGreaterThan(scheduleSink, 0)
        XCTAssertGreaterThan(countSink, 0)

        model.resetRuntimeIndexPerformanceCounters()
        let coldStart = DispatchTime.now().uptimeNanoseconds
        let indexedRows = model.runtimeScheduleRows()
        let coldEnd = DispatchTime.now().uptimeNanoseconds
        let indexedCounts = model.scheduleDays.map(model.taskCount)
        let coldBuild = Double(coldEnd - coldStart)
        let legacyRows = legacyScheduleSnapshot(model)
        assertScheduleRows(indexedRows, equal: legacyRows)
        XCTAssertEqual(indexedCounts, legacyCalendarCounts(model))
        XCTAssertEqual(model.runtimeTaskDataIndexBuildCount, 1)
        XCTAssertEqual(model.runtimeFilteredTaskIndexBuildCount, 1)
        XCTAssertEqual(model.runtimeScheduleProjectionBuildCount, 1)

        for _ in 0..<5 {
            consume(model.runtimeScheduleRows(), sink: &scheduleSink)
            consume(model.scheduleDays.map(model.taskCount), sink: &countSink)
        }

        var indexedScheduleSamples: [Double] = []
        var indexedCalendarSamples: [Double] = []
        for _ in 0..<30 {
            let scheduleStart = DispatchTime.now().uptimeNanoseconds
            let rows = model.runtimeScheduleRows()
            let scheduleEnd = DispatchTime.now().uptimeNanoseconds
            indexedScheduleSamples.append(Double(scheduleEnd - scheduleStart))
            consume(rows, sink: &scheduleSink)

            let countStart = DispatchTime.now().uptimeNanoseconds
            let counts = model.scheduleDays.map(model.taskCount)
            let countEnd = DispatchTime.now().uptimeNanoseconds
            indexedCalendarSamples.append(Double(countEnd - countStart))
            consume(counts, sink: &countSink)
        }

        let indexedSchedule = percentiles(indexedScheduleSamples)
        let indexedCalendar = percentiles(indexedCalendarSamples)
        let scheduleP50Ratio = legacySchedule.p50 / indexedSchedule.p50
        let scheduleP95Ratio = legacySchedule.p95 / indexedSchedule.p95
        let calendarP50Ratio = legacyCalendar.p50 / indexedCalendar.p50
        let calendarP95Ratio = legacyCalendar.p95 / indexedCalendar.p95
        print(
            "RUNTIME_INDEX_FIXTURE tasks=\(model.tasks.count) people=\(model.people.count) days=\(model.scheduleDays.count)"
        )
        print(
            String(
                format: "LEGACY_SCHEDULE_NS p50=%.0f p95=%.0f min=%.0f max=%.0f sink=%d",
                legacySchedule.p50, legacySchedule.p95, legacySchedule.min,
                legacySchedule.max, scheduleSink))
        print(
            String(
                format: "INDEXED_SCHEDULE_NS p50=%.0f p95=%.0f min=%.0f max=%.0f sink=%d",
                indexedSchedule.p50, indexedSchedule.p95, indexedSchedule.min,
                indexedSchedule.max, scheduleSink))
        print(
            String(
                format: "SCHEDULE_RATIO p50=%.2f p95=%.2f cold_build_ns=%.0f",
                scheduleP50Ratio, scheduleP95Ratio, coldBuild))
        print(
            String(
                format: "LEGACY_CALENDAR_NS p50=%.0f p95=%.0f min=%.0f max=%.0f sink=%d",
                legacyCalendar.p50, legacyCalendar.p95, legacyCalendar.min,
                legacyCalendar.max, countSink))
        print(
            String(
                format: "INDEXED_CALENDAR_NS p50=%.0f p95=%.0f min=%.0f max=%.0f sink=%d",
                indexedCalendar.p50, indexedCalendar.p95, indexedCalendar.min,
                indexedCalendar.max, countSink))
        print(
            String(
                format: "CALENDAR_RATIO p50=%.2f p95=%.2f",
                calendarP50Ratio, calendarP95Ratio))
        print(
            "BUILD_COUNTERS data=\(model.runtimeTaskDataIndexBuildCount) filtered=\(model.runtimeFilteredTaskIndexBuildCount) schedule=\(model.runtimeScheduleProjectionBuildCount)"
        )
        XCTAssertEqual(model.runtimeTaskDataIndexBuildCount, 1)
        XCTAssertEqual(model.runtimeFilteredTaskIndexBuildCount, 1)
        XCTAssertEqual(model.runtimeScheduleProjectionBuildCount, 1)
        XCTAssertGreaterThan(scheduleP50Ratio, 100)
        XCTAssertGreaterThan(scheduleP95Ratio, 100)
        XCTAssertGreaterThan(calendarP50Ratio, 100)
        XCTAssertGreaterThan(calendarP95Ratio, 100)
    }

    private struct LargeFixtureContext {
        let model: AppModel
        let preferences: PlannerViewPreferencesStore
        let projectID: String

        func cleanup() {
            preferences.remove(projectID: projectID)
        }
    }

    private func makeLargeFixtureContext() async throws -> LargeFixtureContext {
        try await makeFixtureContext(peopleCount: 50, tasksPerPerson: 20)
    }

    private func makeFixtureContext(
        peopleCount: Int,
        tasksPerPerson: Int
    ) async throws -> LargeFixtureContext {
        let people = (0..<peopleCount).map { index in
            Person(
                id: String(format: "person-%02d", index),
                name: String(format: "Person %02d", index),
                initials: String(format: "P%02d", index),
                colorHex: "#0A84FF"
            )
        }
        let project = ProjectSummary(
            id: "project-runtime-index-\(peopleCount)-\(tasksPerPerson)",
            name: "Runtime Index Fixture",
            code: "RUNTIME",
            colorHex: "#0A84FF",
            timeZone: "Asia/Shanghai",
            memberIDs: people.map(\.id),
            revision: 1
        )
        var tasks: [TaskItem] = []
        tasks.reserveCapacity(people.count * tasksPerPerson)
        for personIndex in people.indices {
            for taskIndex in 0..<tasksPerPerson {
                let day = (taskIndex * 3 + personIndex) % 30 + 1
                let startDay = max(1, day - (taskIndex % 4))
                let assigneeIDs: [String]
                if (personIndex + taskIndex).isMultiple(of: 17) {
                    assigneeIDs = []
                } else if taskIndex.isMultiple(of: 7) {
                    assigneeIDs = [
                        people[personIndex].id,
                        people[(personIndex + 1) % people.count].id,
                    ]
                } else {
                    assigneeIDs = [people[personIndex].id]
                }
                tasks.append(
                    TaskItem(
                        id: "task-\(personIndex)-\(taskIndex)",
                        projectID: project.id,
                        title: "Task \(personIndex)-\(taskIndex)",
                        notes: "synthetic fixture notes \(taskIndex % 3)",
                        status: TaskStatus.allCases[taskIndex % TaskStatus.allCases.count],
                        priority: TaskPriority.allCases[taskIndex % TaskPriority.allCases.count],
                        assigneeIDs: assigneeIDs,
                        dueDate: String(format: "2026-11-%02d", day),
                        startsOn: String(format: "2026-11-%02d", startDay),
                        tags: taskIndex.isMultiple(of: 4) ? ["ios"] : ["macos"],
                        position: Int64(taskIndex * 1024),
                        version: 1,
                        updatedAt: String(format: "2026-11-13T02:%02d:00Z", taskIndex % 60),
                        updatedBy: people[personIndex].id,
                        history: []
                    )
                )
            }
        }
        let snapshot = ProjectSnapshot(project: project, people: people, tasks: tasks, audit: [])
        let client = FakeKshiftClient(projects: [project], snapshots: [project.id: snapshot])
        let preferences = PlannerViewPreferencesStore(
            keyPrefix: "kshift.runtime-index.benchmark.\(UUID())")
        let model = AppModel(
            client: client,
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            userTimeZone: TimeZone(identifier: "Asia/Shanghai"),
            now: { try! Date("2026-11-13T04:00:00Z", strategy: .iso8601) },
            scheduleFirstWeekday: 2,
            preferencesStore: preferences
        )
        await model.bootstrap()
        return LargeFixtureContext(model: model, preferences: preferences, projectID: project.id)
    }

    private func assertRuntimeProjectionMatchesLegacy(_ model: AppModel) {
        let indexedRows = model.runtimeScheduleRows()
        let legacyRows = legacyScheduleSnapshot(model)
        assertScheduleRows(indexedRows, equal: legacyRows)
        let indexedCounts = model.scheduleDays.map(model.taskCount)
        XCTAssertEqual(indexedCounts, legacyCalendarCounts(model))
        XCTAssertEqual(model.filteredTasks.map(\.id), legacyFilteredTasks(model).map(\.id))
        XCTAssertEqual(model.selectedDateTasks.map(\.id), legacyFilteredTasks(model).filter { $0.dueDate == model.selectedDateString }.map(\.id))
    }

    private func assertScheduleRows(
        _ rows: [RuntimeScheduleRow],
        equal legacyRows: [LegacyScheduleSnapshot],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(rows.map(\.id), legacyRows.map(\.id), file: file, line: line)
        guard rows.count == legacyRows.count else { return }
        for (row, legacy) in zip(rows, legacyRows) {
            XCTAssertEqual(Set(row.tasks.map(\.id)), Set(legacy.taskIDs), file: file, line: line)
            XCTAssertEqual(row.slices, legacy.slices, file: file, line: line)
            for dayIndex in modelDayIndices(row: row) {
                XCTAssertEqual(
                    row.tasks(onDayIndex: dayIndex).map(\.id),
                    PeopleScheduleLayout.distinctTasks(on: dayIndex, in: legacy.slices)
                        .sorted(by: RuntimeTaskOrdering.matrixCell)
                        .map(\.id),
                    file: file,
                    line: line
                )
            }
        }
    }

    private func modelDayIndices(row: RuntimeScheduleRow) -> Range<Int> {
        0..<row.tasksByDayIndex.count
    }

    private func consume(_ rows: [RuntimeScheduleRow], sink: inout Int) {
        sink &+= rows.count + rows.reduce(0) { $0 + $1.slices.count }
    }

    private func consume(_ values: [Int], sink: inout Int) {
        sink &+= values.reduce(0, +)
    }

    private func legacyScheduleSnapshot(_ model: AppModel) -> [LegacyScheduleSnapshot] {
        var result = model.people.map { person in
            let tasks = legacyFilteredTasks(model).filter { $0.assigneeIDs.contains(person.id) }
            return makeLegacyScheduleRow(id: person.id, tasks: tasks, model: model)
        }
        let unassigned = legacyFilteredTasks(model).filter(\.assigneeIDs.isEmpty)
        if !unassigned.isEmpty {
            let row = makeLegacyScheduleRow(id: "unassigned", tasks: unassigned, model: model)
            if !row.slices.isEmpty { result.append(row) }
        }
        return result
    }

    private func makeLegacyScheduleRow(
        id: String,
        tasks: [TaskItem],
        model: AppModel
    ) -> LegacyScheduleSnapshot {
        let slices = PeopleScheduleLayout.slices(
            for: tasks,
            days: model.scheduleDays,
            calendar: model.projectCalendar
        )
        let visibleTasks = Dictionary(grouping: slices, by: \.task.id)
            .compactMap { $0.value.first?.task }
            .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
        return LegacyScheduleSnapshot(id: id, taskIDs: visibleTasks.map(\.id), slices: slices)
    }

    private func legacyCalendarCounts(_ model: AppModel) -> [Int] {
        model.scheduleDays.map { day in
            let key = KshiftDate.isoString(from: day, calendar: model.projectCalendar)
            return legacyFilteredTasks(model).filter { $0.dueDate == key }.count
        }
    }

    private func legacyFilteredTasks(_ model: AppModel) -> [TaskItem] {
        let query = PlannerQuery.searchKey(model.searchText)
        let selectedTags = Set(model.filter.tags.map(PlannerQuery.tagKey))
        let filtered = model.tasks.filter { task in
            if !query.isEmpty {
                let haystack = "\(task.title) \(task.notes) \(task.tags.joined(separator: " "))"
                guard PlannerQuery.matches(haystack, queryKey: query) else { return false }
            }
            if !model.filter.assigneeIDs.isEmpty {
                let matches =
                    task.assigneeIDs.isEmpty
                    ? model.filter.assigneeIDs.contains("unassigned")
                    : !model.filter.assigneeIDs.isDisjoint(with: task.assigneeIDs)
                guard matches else { return false }
            }
            if !model.filter.statuses.isEmpty, !model.filter.statuses.contains(task.status) {
                return false
            }
            if !model.filter.priorities.isEmpty, !model.filter.priorities.contains(task.priority) {
                return false
            }
            if !selectedTags.isEmpty,
                !task.tags.contains(where: { selectedTags.contains(PlannerQuery.tagKey($0)) })
            {
                return false
            }
            return true
        }
        return legacySorted(model, filtered)
    }

    private func legacySorted(_ model: AppModel, _ tasks: [TaskItem]) -> [TaskItem] {
        switch model.sortOption {
        case .manual:
            return tasks.sorted(by: manualSort)
        case .priority:
            return tasks.sorted {
                if $0.priority.sortOrder == $1.priority.sortOrder {
                    return manualSort($0, $1)
                }
                return $0.priority.sortOrder < $1.priority.sortOrder
            }
        case .title:
            return PlannerQuery.byTitle(tasks, title: \.title)
        case .recentlyUpdated:
            return PlannerQuery.recentlyUpdated(tasks, timestamp: \.updatedAt)
        }
    }

    private func manualSort(_ lhs: TaskItem, _ rhs: TaskItem) -> Bool {
        if lhs.position == rhs.position {
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
        return lhs.position < rhs.position
    }

    private func percentiles(_ values: [Double]) -> Percentiles {
        let sorted = values.sorted()
        let p50 = sorted[Int(Double(sorted.count - 1) * 0.50)]
        let p95 = sorted[Int((Double(sorted.count) * 0.95).rounded(.up)) - 1]
        return Percentiles(p50: p50, p95: p95, min: sorted.first ?? 0, max: sorted.last ?? 0)
    }
}
