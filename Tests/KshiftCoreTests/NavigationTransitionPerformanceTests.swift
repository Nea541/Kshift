import CryptoKit
import Foundation
import KshiftPresentation
import XCTest

@testable import KshiftCore
@testable import KshiftUI

/// App-owned navigation/layout transition benchmarks and cache-contract tests.
///
/// These tests intentionally exclude SwiftUI body evaluation, layout, AppKit/
/// UIKit accessibility work, compositing, GPU time, and OS scheduling. The
/// env-gated timing rows cover only the Kshift data transforms named in each
/// test.
@MainActor
final class NavigationTransitionPerformanceTests: XCTestCase {
    private static let workListItemCount = 10_006
    private static let plannerTableTaskCount = 5_000
    private static let warmupCount = 5
    private static let sampleCount = 30

    private struct Percentiles {
        let p50: Double
        let p95: Double
    }

    private struct WorkListContext {
        let suiteName: String
        let defaults: UserDefaults
        let model: AppModel
        let session: WorkListSession
        let projectID: String

        var query: WorkItemQueryState {
            WorkItemQueryState(
                filter: WorkItemFilter(),
                groupingMode: .field,
                groupField: .status,
                sort: .manual,
                layout: .list
            )
        }

        func cleanup() {
            defaults.removePersistentDomain(forName: suiteName)
        }
    }

    private struct PlannerTableContext {
        let suiteName: String
        let defaults: UserDefaults
        let model: AppModel
        let projectID: String

        func cleanup() {
            defaults.removePersistentDomain(forName: suiteName)
        }
    }

    func testWorkListPresentationAndBoardMatchLegacyAndRespectCacheInvalidation() async throws {
        let context = try await makeWorkListContext()
        defer { context.cleanup() }
        let model = context.model
        let session = context.session

        session.query = context.query
        session.expandedItemIDs = []
        let source = session.projection

        let initial = assertPresentationMatchesLegacy(
            session: session,
            source: source,
            query: session.query,
            expandedItemIDs: session.expandedItemIDs,
            today: model.workItemToday
        )
        let initialBoard = assertBoardPresentationMatchesLegacy(
            session: session,
            source: source,
            query: session.query,
            today: model.workItemToday
        )

        XCTAssertEqual(source.items.count, Self.workListItemCount)
        XCTAssertEqual(session.projectionBuildCount, 1)
        XCTAssertEqual(session.presentationBuildCount, 1)
        XCTAssertEqual(session.boardPresentationBuildCount, 1)
        XCTAssertFalse(initial.flatRows.isEmpty)
        XCTAssertFalse(initialBoard.flatRows.isEmpty)

        let selectionBuilds = (
            projection: session.projectionBuildCount,
            presentation: session.presentationBuildCount,
            board: session.boardPresentationBuildCount
        )
        session.selectedItemID = try XCTUnwrap(initial.flatRows.first?.id)
        _ = session.presentation
        _ = session.boardPresentation
        XCTAssertEqual(session.projectionBuildCount, selectionBuilds.projection)
        XCTAssertEqual(session.presentationBuildCount, selectionBuilds.presentation)
        XCTAssertEqual(session.boardPresentationBuildCount, selectionBuilds.board)

        for layout in [WorkListLayout.table, .timeline, .list] {
            session.query.layout = layout
            _ = session.presentation
            _ = session.boardPresentation
            XCTAssertEqual(session.projectionBuildCount, selectionBuilds.projection)
            XCTAssertEqual(session.presentationBuildCount, selectionBuilds.presentation)
            XCTAssertEqual(session.boardPresentationBuildCount, selectionBuilds.board)
        }

        let beforeFilter = (
            projection: session.projectionBuildCount,
            presentation: session.presentationBuildCount,
            board: session.boardPresentationBuildCount
        )
        var filteredQuery = session.query
        filteredQuery.filter.statuses = [.blocked]
        session.query = filteredQuery
        let filtered = session.presentation
        _ = session.presentation
        let filteredBoard = session.boardPresentation
        _ = session.boardPresentation
        XCTAssertEqual(session.projectionBuildCount, beforeFilter.projection)
        XCTAssertEqual(session.presentationBuildCount, beforeFilter.presentation + 1)
        XCTAssertEqual(session.boardPresentationBuildCount, beforeFilter.board + 1)
        XCTAssertFalse(filtered.flatRows.isEmpty)
        XCTAssertFalse(filteredBoard.flatRows.isEmpty)
        XCTAssertTrue(filtered.flatRows.allSatisfy { $0.item.status == .blocked })

        let beforeSort = (
            presentation: session.presentationBuildCount,
            board: session.boardPresentationBuildCount
        )
        session.query.sort = .title
        _ = session.presentation
        _ = session.presentation
        _ = session.boardPresentation
        _ = session.boardPresentation
        XCTAssertEqual(session.presentationBuildCount, beforeSort.presentation + 1)
        XCTAssertEqual(session.boardPresentationBuildCount, beforeSort.board + 1)

        session.query.groupingMode = .hierarchy
        session.query.groupField = .status
        session.expandedItemIDs = []
        _ = session.presentation
        let hierarchyBoard = session.boardPresentation
        let beforeExpansion = (
            presentation: session.presentationBuildCount,
            board: session.boardPresentationBuildCount
        )
        let rootID = try XCTUnwrap(session.projection.parentIDs().first)
        session.expandedItemIDs.insert(rootID)
        _ = session.presentation
        _ = session.presentation
        XCTAssertEqual(session.presentationBuildCount, beforeExpansion.presentation + 1)
        XCTAssertEqual(session.boardPresentationBuildCount, beforeExpansion.board)
        XCTAssertEqual(session.boardPresentation, hierarchyBoard)

        let beforeRevision = (
            projection: session.projectionBuildCount,
            presentation: session.presentationBuildCount,
            board: session.boardPresentationBuildCount
        )
        var changedItems = model.externalWorkItems
        changedItems[0].title = "Navigation benchmark revised item"
        model.externalWorkItems = changedItems

        _ = assertPresentationMatchesLegacy(
            session: session,
            source: session.projection,
            query: session.query,
            expandedItemIDs: session.expandedItemIDs,
            today: model.workItemToday
        )
        _ = session.presentation
        _ = assertBoardPresentationMatchesLegacy(
            session: session,
            source: session.projection,
            query: session.query,
            today: model.workItemToday
        )
        _ = session.boardPresentation
        XCTAssertEqual(session.projectionBuildCount, beforeRevision.projection + 1)
        XCTAssertEqual(session.presentationBuildCount, beforeRevision.presentation + 1)
        XCTAssertEqual(session.boardPresentationBuildCount, beforeRevision.board + 1)
    }

    func testPlannerTableMatchesLegacyAndCachesByQueryAndDataRevision() async throws {
        let context = try await makePlannerTableContext()
        defer { context.cleanup() }
        let model = context.model

        XCTAssertEqual(model.tasks.count, Self.plannerTableTaskCount)
        model.searchText = "navigation"
        var filter = TaskFilter()
        filter.statuses = [.todo, .inProgress, .blocked]
        filter.priorities = [.high, .urgent]
        filter.tags = ["alpha"]
        model.filter = filter
        model.sortOption = .priority

        model.resetRuntimeIndexPerformanceCounters()
        let cold = model.filteredTasks
        XCTAssertEqual(cold, legacyFilteredTasks(model))
        XCTAssertEqual(model.runtimeTaskDataIndexBuildCount, 1)
        XCTAssertEqual(model.runtimeFilteredTaskIndexBuildCount, 1)

        for _ in 0..<5 {
            XCTAssertEqual(model.filteredTasks, legacyFilteredTasks(model))
        }
        XCTAssertEqual(model.runtimeTaskDataIndexBuildCount, 1)
        XCTAssertEqual(model.runtimeFilteredTaskIndexBuildCount, 1)

        model.selectedTaskIDs = [try XCTUnwrap(cold.first?.id)]
        _ = model.filteredTasks
        XCTAssertEqual(model.runtimeFilteredTaskIndexBuildCount, 1)

        let beforeFilter = model.runtimeFilteredTaskIndexBuildCount
        model.filter.statuses = [.blocked]
        XCTAssertEqual(model.filteredTasks, legacyFilteredTasks(model))
        _ = model.filteredTasks
        XCTAssertEqual(model.runtimeFilteredTaskIndexBuildCount, beforeFilter + 1)

        let beforeSort = model.runtimeFilteredTaskIndexBuildCount
        model.sortOption = .title
        XCTAssertEqual(model.filteredTasks, legacyFilteredTasks(model))
        _ = model.filteredTasks
        XCTAssertEqual(model.runtimeFilteredTaskIndexBuildCount, beforeSort + 1)

        let beforeRevision = model.runtimeFilteredTaskIndexBuildCount
        await model.refresh()
        XCTAssertEqual(model.filteredTasks, legacyFilteredTasks(model))
        _ = model.filteredTasks
        XCTAssertEqual(model.runtimeFilteredTaskIndexBuildCount, beforeRevision + 1)
    }

    func testNavigationTransitionBenchmarks() async throws {
        guard ProcessInfo.processInfo.environment["KSHIFT_NAVIGATION_BENCHMARK"] == "1" else {
            throw XCTSkip("set KSHIFT_NAVIGATION_BENCHMARK=1 to run navigation transition benchmarks")
        }

        let workList = try await makeWorkListContext()
        defer { workList.cleanup() }
        workList.session.query = workList.query
        workList.session.expandedItemIDs = []

        // Exact boundaries:
        // before = new WorkItemProjection construction plus presentation construction.
        // after = a warm WorkListSession.presentation cache read.
        // SwiftUI body/layout, AX, rendering, and OS scheduling are excluded.
        let source = workList.session.projection
        let today = workList.model.workItemToday
        var sink = 0

        for _ in 0..<Self.warmupCount {
            sink &+= touch(
                legacyPresentation(
                    source: source,
                    query: workList.session.query,
                    expandedItemIDs: workList.session.expandedItemIDs,
                    today: today
                )
            )
            sink &+= touch(workList.session.presentation)
        }
        XCTAssertEqual(workList.session.projectionBuildCount, 1)
        XCTAssertEqual(workList.session.presentationBuildCount, 1)

        var legacyPresentationSamples: [Double] = []
        var cachedPresentationSamples: [Double] = []
        for _ in 0..<Self.sampleCount {
            let legacyStart = DispatchTime.now().uptimeNanoseconds
            let legacy = legacyPresentation(
                source: source,
                query: workList.session.query,
                expandedItemIDs: workList.session.expandedItemIDs,
                today: today
            )
            let legacyEnd = DispatchTime.now().uptimeNanoseconds
            legacyPresentationSamples.append(Double(legacyEnd - legacyStart))
            sink &+= touch(legacy)

            let cachedStart = DispatchTime.now().uptimeNanoseconds
            let cached = workList.session.presentation
            let cachedEnd = DispatchTime.now().uptimeNanoseconds
            cachedPresentationSamples.append(Double(cachedEnd - cachedStart))
            sink &+= touch(cached)
        }
        XCTAssertEqual(workList.session.projectionBuildCount, 1)
        XCTAssertEqual(workList.session.presentationBuildCount, 1)
        let presentationBefore = percentiles(legacyPresentationSamples)
        let presentationAfter = percentiles(cachedPresentationSamples)
        print(
            String(
                format: "NAV_WORK_LIST_PRESENTATION_NS before_p50_ns=%.0f before_p95_ns=%.0f after_p50_ns=%.0f after_p95_ns=%.0f p50_ratio=%.2f p95_ratio=%.2f fixture_items=%d projection_builds=%d presentation_builds=%d scope=app_owned_projection_and_presentation",
                presentationBefore.p50,
                presentationBefore.p95,
                presentationAfter.p50,
                presentationAfter.p95,
                presentationBefore.p50 / presentationAfter.p50,
                presentationBefore.p95 / presentationAfter.p95,
                source.items.count,
                workList.session.projectionBuildCount,
                workList.session.presentationBuildCount
            )
        )

        // Exact boundaries:
        // before = new WorkItemProjection construction plus boardPresentation construction.
        // after = a warm WorkListSession.boardPresentation cache read.
        for _ in 0..<Self.warmupCount {
            sink &+= touch(
                legacyBoardPresentation(
                    source: source,
                    query: workList.session.query,
                    today: today
                )
            )
            sink &+= touch(workList.session.boardPresentation)
        }
        XCTAssertEqual(workList.session.boardPresentationBuildCount, 1)

        var legacyBoardSamples: [Double] = []
        var cachedBoardSamples: [Double] = []
        for _ in 0..<Self.sampleCount {
            let legacyStart = DispatchTime.now().uptimeNanoseconds
            let legacy = legacyBoardPresentation(
                source: source,
                query: workList.session.query,
                today: today
            )
            let legacyEnd = DispatchTime.now().uptimeNanoseconds
            legacyBoardSamples.append(Double(legacyEnd - legacyStart))
            sink &+= touch(legacy)

            let cachedStart = DispatchTime.now().uptimeNanoseconds
            let cached = workList.session.boardPresentation
            let cachedEnd = DispatchTime.now().uptimeNanoseconds
            cachedBoardSamples.append(Double(cachedEnd - cachedStart))
            sink &+= touch(cached)
        }
        XCTAssertEqual(workList.session.boardPresentationBuildCount, 1)
        let boardBefore = percentiles(legacyBoardSamples)
        let boardAfter = percentiles(cachedBoardSamples)
        print(
            String(
                format: "NAV_WORK_LIST_BOARD_NS before_p50_ns=%.0f before_p95_ns=%.0f after_p50_ns=%.0f after_p95_ns=%.0f p50_ratio=%.2f p95_ratio=%.2f fixture_items=%d projection_builds=%d board_builds=%d scope=app_owned_projection_and_board_presentation",
                boardBefore.p50,
                boardBefore.p95,
                boardAfter.p50,
                boardAfter.p95,
                boardBefore.p50 / boardAfter.p50,
                boardBefore.p95 / boardAfter.p95,
                source.items.count,
                workList.session.projectionBuildCount,
                workList.session.boardPresentationBuildCount
            )
        )

        // Warm aggregate boundary for entering Work List after data and query
        // caches are already populated: cached projection lookup followed by a
        // cached presentation lookup. It excludes SwiftUI tree construction.
        for _ in 0..<Self.warmupCount {
            sink &+= touch(workList.session.projection)
            sink &+= touch(workList.session.presentation)
        }
        var enterWorkListSamples: [Double] = []
        for _ in 0..<Self.sampleCount {
            let start = DispatchTime.now().uptimeNanoseconds
            let projection = workList.session.projection
            let presentation = workList.session.presentation
            let end = DispatchTime.now().uptimeNanoseconds
            enterWorkListSamples.append(Double(end - start))
            sink &+= touch(projection)
            sink &+= touch(presentation)
        }
        let enterWorkList = percentiles(enterWorkListSamples)
        print(
            String(
                format: "NAV_WORK_LIST_ENTER_AGGREGATE_NS p50_ns=%.0f p95_ns=%.0f fixture_items=%d projection_builds=%d presentation_builds=%d scope=app_owned_warm_cache_reads",
                enterWorkList.p50,
                enterWorkList.p95,
                source.items.count,
                workList.session.projectionBuildCount,
                workList.session.presentationBuildCount
            )
        )

        let table = try await makePlannerTableContext()
        defer { table.cleanup() }
        let model = table.model
        model.searchText = "navigation"
        var filter = TaskFilter()
        filter.statuses = [.todo, .inProgress, .blocked]
        filter.priorities = [.high, .urgent]
        filter.tags = ["alpha"]
        model.filter = filter
        model.sortOption = .priority
        model.resetRuntimeIndexPerformanceCounters()

        // Exact boundaries:
        // before = full legacy filter plus sort over AppModel.tasks per sample.
        // after = warm RuntimeFilteredTaskIndex read through AppModel.filteredTasks.
        for _ in 0..<Self.warmupCount {
            sink &+= legacyFilteredTasks(model).count
            sink &+= model.filteredTasks.count
        }
        XCTAssertEqual(model.runtimeTaskDataIndexBuildCount, 1)
        XCTAssertEqual(model.runtimeFilteredTaskIndexBuildCount, 1)

        var legacyTableSamples: [Double] = []
        var cachedTableSamples: [Double] = []
        for _ in 0..<Self.sampleCount {
            let legacyStart = DispatchTime.now().uptimeNanoseconds
            let legacy = legacyFilteredTasks(model)
            let legacyEnd = DispatchTime.now().uptimeNanoseconds
            legacyTableSamples.append(Double(legacyEnd - legacyStart))
            sink &+= legacy.count

            let cachedStart = DispatchTime.now().uptimeNanoseconds
            let cached = model.filteredTasks
            let cachedEnd = DispatchTime.now().uptimeNanoseconds
            cachedTableSamples.append(Double(cachedEnd - cachedStart))
            sink &+= cached.count
        }
        XCTAssertEqual(model.runtimeTaskDataIndexBuildCount, 1)
        XCTAssertEqual(model.runtimeFilteredTaskIndexBuildCount, 1)
        let tableBefore = percentiles(legacyTableSamples)
        let tableAfter = percentiles(cachedTableSamples)
        print(
            String(
                format: "NAV_PLANNER_TABLE_NS before_p50_ns=%.0f before_p95_ns=%.0f after_p50_ns=%.0f after_p95_ns=%.0f p50_ratio=%.2f p95_ratio=%.2f fixture_tasks=%d filtered_tasks=%d filtered_builds=%d sort=priority scope=app_owned_filter_and_sort",
                tableBefore.p50,
                tableBefore.p95,
                tableAfter.p50,
                tableAfter.p95,
                tableBefore.p50 / tableAfter.p50,
                tableBefore.p95 / tableAfter.p95,
                model.tasks.count,
                model.filteredTasks.count,
                model.runtimeFilteredTaskIndexBuildCount
            )
        )

        XCTAssertGreaterThan(sink, 0)
    }

    private func makeWorkListContext() async throws -> WorkListContext {
        let suiteName = "NavigationTransitionPerformanceTests.work-list.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        let model = AppModel(
            client: DemoKshiftClient(),
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            userTimeZone: TimeZone(identifier: "Asia/Shanghai"),
            now: { Date(timeIntervalSince1970: 1_796_000_000) },
            scheduleFirstWeekday: 2,
            preferencesStore: PlannerViewPreferencesStore(defaults: defaults)
        )
        await model.bootstrap()
        let projectID = try XCTUnwrap(model.selectedProjectID)
        let localItemCount = model.tasks.count
        XCTAssertLessThanOrEqual(localItemCount, Self.workListItemCount)
        let external = makeExternalWorkItems(
            projectID: projectID,
            itemCount: Self.workListItemCount - localItemCount,
            rootCount: 10
        )
        model.externalWorkItems = external.items
        model.externalWorkItemHierarchyLinks = external.hierarchyLinks
        model.externalWorkItemLinks = external.links
        XCTAssertEqual(model.workItems.count, Self.workListItemCount)

        let session = WorkListSession(
            model: model,
            preferencesStore: WorkListPreferencesStore(
                defaults: defaults,
                keyPrefix: "navigation-transition.work-list"
            )
        )
        session.synchronizeWithProject()
        return WorkListContext(
            suiteName: suiteName,
            defaults: defaults,
            model: model,
            session: session,
            projectID: projectID
        )
    }

    private func makeExternalWorkItems(
        projectID: String,
        itemCount: Int,
        rootCount: Int
    ) -> (items: [WorkItem], hierarchyLinks: [WorkItemHierarchyLink], links: [WorkItemLink]) {
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        let items = (0..<itemCount).map { index in
            let isRoot = index < rootCount
            let kind: WorkItemKind = isRoot ? .discussion : .issue
            let objectID = "navigation-work-item-\(index)"
            return WorkItem(
                id: WorkItemID(
                    projectID: projectID,
                    provider: .github,
                    kind: kind,
                    objectID: objectID
                ),
                kind: kind,
                title: isRoot ? "Demand \(index)" : "Delivery item \(index)",
                summary: "Deterministic navigation transition fixture",
                status: WorkItemStatus.allCases[index % WorkItemStatus.allCases.count],
                priority: WorkItemPriority.allCases[index % WorkItemPriority.allCases.count],
                assigneeIDs: index.isMultiple(of: 19) ? [] : ["person-\(index % 50)"],
                labels: ["area-\(index % 12)"],
                startDate: "2026-12-01",
                dueDate: String(format: "2026-12-%02d", index % 28 + 1),
                position: Int64(index),
                updatedAt: now.addingTimeInterval(Double(index)),
                source: WorkItemSource(
                    provider: .github,
                    displayName: "wyz541/Kshift",
                    objectID: objectID,
                    externalObjectID: objectID,
                    sourceVersion: "v\(index)",
                    externalUpdatedAt: now.addingTimeInterval(Double(index)),
                    lastSyncedAt: now.addingTimeInterval(Double(index)),
                    freshness: index % 17 == 0 ? .stale : .fresh,
                    visibility: .visible,
                    metadata: WorkItemSourceMetadata(
                        number: index,
                        authorLogin: "author-\(index % 80)"
                    )
                )
            )
        }

        var hierarchyLinks: [WorkItemHierarchyLink] = []
        if rootCount > 0, itemCount > rootCount {
            hierarchyLinks.reserveCapacity(itemCount - rootCount)
            for index in rootCount..<itemCount {
                let rootIndex = (index - rootCount) % rootCount
                hierarchyLinks.append(
                    WorkItemHierarchyLink(
                        child: items[index].id,
                        parent: items[rootIndex].id,
                        kind: .nativeSubIssue
                    )
                )
            }
        }

        let linkCount = rootCount > 0 ? min(itemCount / 10, 1_000) : 0
        let links = (0..<linkCount).map { index in
            WorkItemLink(
                source: items[index % rootCount].id,
                target: items[rootCount + (index % max(itemCount - rootCount, 1))].id,
                kind: index.isMultiple(of: 2) ? .relatesTo : .blockedBy
            )
        }
        return (items, hierarchyLinks, links)
    }

    private func makePlannerTableContext() async throws -> PlannerTableContext {
        let suiteName = "NavigationTransitionPerformanceTests.table.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        let people = (0..<50).map { index in
            Person(
                id: String(format: "person-%02d", index),
                name: String(format: "Person %02d", index),
                initials: String(format: "P%02d", index),
                colorHex: "#0A84FF"
            )
        }
        let project = ProjectSummary(
            id: "navigation-transition-table",
            name: "Navigation Transition Table",
            code: "NAV",
            colorHex: "#0A84FF",
            timeZone: "Asia/Shanghai",
            memberIDs: people.map(\.id),
            revision: 1
        )
        let tasks = (0..<Self.plannerTableTaskCount).map { index in
            let assignees: [String]
            if index.isMultiple(of: 23) {
                assignees = []
            } else if index.isMultiple(of: 11) {
                assignees = [
                    people[index % people.count].id,
                    people[(index + 1) % people.count].id,
                ]
            } else {
                assignees = [people[index % people.count].id]
            }
            let dueDay = index % 30 + 1
            let startDay = max(1, dueDay - (index % 5))
            return TaskItem(
                id: String(format: "navigation-task-%05d", index),
                projectID: project.id,
                title: "Navigation Task \(index)",
                notes: "deterministic navigation table fixture \(index % 7)",
                status: TaskStatus.allCases[index % TaskStatus.allCases.count],
                priority: TaskPriority.allCases[index % TaskPriority.allCases.count],
                assigneeIDs: assignees,
                dueDate: String(format: "2026-11-%02d", dueDay),
                startsOn: String(format: "2026-11-%02d", startDay),
                tags: index.isMultiple(of: 3) ? ["alpha", "beta"] : ["alpha"],
                position: Int64((index * 37) % Self.plannerTableTaskCount),
                version: 1,
                updatedAt: String(
                    format: "2026-11-%02dT%02d:%02d:00Z",
                    dueDay,
                    index % 24,
                    index % 60
                ),
                updatedBy: people[index % people.count].id,
                history: []
            )
        }
        let snapshot = ProjectSnapshot(
            project: project,
            people: people,
            tasks: tasks,
            audit: []
        )
        let client = FakeKshiftClient(
            projects: [project],
            snapshots: [project.id: snapshot]
        )
        let model = AppModel(
            client: client,
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            userTimeZone: TimeZone(identifier: "Asia/Shanghai"),
            now: { Date(timeIntervalSince1970: 1_796_000_000) },
            scheduleFirstWeekday: 2,
            preferencesStore: PlannerViewPreferencesStore(defaults: defaults)
        )
        await model.bootstrap()
        return PlannerTableContext(
            suiteName: suiteName,
            defaults: defaults,
            model: model,
            projectID: project.id
        )
    }

    private func assertPresentationMatchesLegacy(
        session: WorkListSession,
        source: WorkItemProjection,
        query: WorkItemQueryState,
        expandedItemIDs: Set<WorkItemID>,
        today: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> WorkItemPresentation {
        let legacy = legacyPresentation(
            source: source,
            query: query,
            expandedItemIDs: expandedItemIDs,
            today: today
        )
        let cached = session.presentation
        XCTAssertEqual(legacy.groups.map(\.key), cached.groups.map(\.key), file: file, line: line)
        XCTAssertEqual(legacy.flatRows.map(\.id), cached.flatRows.map(\.id), file: file, line: line)
        XCTAssertEqual(presentationDigest(legacy), presentationDigest(cached), file: file, line: line)
        XCTAssertEqual(legacy, cached, file: file, line: line)
        return cached
    }

    private func assertBoardPresentationMatchesLegacy(
        session: WorkListSession,
        source: WorkItemProjection,
        query: WorkItemQueryState,
        today: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> WorkItemPresentation {
        let legacy = legacyBoardPresentation(source: source, query: query, today: today)
        let cached = session.boardPresentation
        XCTAssertEqual(legacy.groups.map(\.key), cached.groups.map(\.key), file: file, line: line)
        XCTAssertEqual(legacy.flatRows.map(\.id), cached.flatRows.map(\.id), file: file, line: line)
        XCTAssertEqual(presentationDigest(legacy), presentationDigest(cached), file: file, line: line)
        XCTAssertEqual(legacy, cached, file: file, line: line)
        return cached
    }

    private func legacyPresentation(
        source: WorkItemProjection,
        query: WorkItemQueryState,
        expandedItemIDs: Set<WorkItemID>,
        today: String
    ) -> WorkItemPresentation {
        WorkItemProjection(
            items: source.items,
            hierarchyLinks: source.hierarchyLinks,
            links: source.links
        ).presentation(
            query: query,
            expandedItemIDs: expandedItemIDs,
            today: today
        )
    }

    private func legacyBoardPresentation(
        source: WorkItemProjection,
        query: WorkItemQueryState,
        today: String
    ) -> WorkItemPresentation {
        WorkItemProjection(
            items: source.items,
            hierarchyLinks: source.hierarchyLinks,
            links: source.links
        ).boardPresentation(query: query, today: today)
    }

    private func presentationDigest(_ presentation: WorkItemPresentation) -> String {
        var hasher = SHA256()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]

        func update(_ value: String) {
            hasher.update(data: Data(value.utf8))
            hasher.update(data: Data([0x1F]))
        }

        for group in presentation.groups {
            update("group")
            update(group.key)
            update(group.title)
            update(String(group.aggregate.total))
            update(String(group.aggregate.done))
            update(String(group.aggregate.blocked))
            update(String(group.aggregate.overdue))
            update(String(group.aggregate.review))
            update(String(group.aggregate.stale))
            for row in group.rows {
                update(row.id.id)
                update(String(row.depth))
                update(String(row.hasChildren))
                update(String(row.isExpanded))
                update(String(row.isContextOnly))
                update(String(row.aggregate.total))
                update(String(row.aggregate.done))
                update(String(row.aggregate.blocked))
                update(String(row.aggregate.overdue))
                update(String(row.aggregate.review))
                update(String(row.aggregate.stale))
                if let encoded = try? encoder.encode(row.item) {
                    hasher.update(data: encoded)
                    hasher.update(data: Data([0x1E]))
                }
            }
        }
        for diagnostic in presentation.diagnostics {
            update(diagnostic.id)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func legacyFilteredTasks(_ model: AppModel) -> [TaskItem] {
        let queryKey = PlannerQuery.searchKey(model.searchText)
        let selectedTags = Set(model.filter.tags.map(PlannerQuery.tagKey))
        let filtered = model.tasks.filter { task in
            if !queryKey.isEmpty {
                let haystack = "\(task.title) \(task.notes) \(task.tags.joined(separator: " "))"
                guard PlannerQuery.matches(haystack, queryKey: queryKey) else { return false }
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

        switch model.sortOption {
        case .manual:
            return filtered.sorted(by: manualTaskOrder)
        case .priority:
            return filtered.sorted {
                if $0.priority.sortOrder == $1.priority.sortOrder {
                    return manualTaskOrder($0, $1)
                }
                return $0.priority.sortOrder < $1.priority.sortOrder
            }
        case .title:
            return PlannerQuery.byTitle(filtered, title: \.title)
        case .recentlyUpdated:
            return PlannerQuery.recentlyUpdated(filtered, timestamp: \.updatedAt)
        }
    }

    private func manualTaskOrder(_ lhs: TaskItem, _ rhs: TaskItem) -> Bool {
        if lhs.position == rhs.position {
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
        return lhs.position < rhs.position
    }

    private func percentiles(_ values: [Double]) -> Percentiles {
        let sorted = values.sorted()
        let p50Index = max(0, Int((Double(sorted.count) * 0.50).rounded(.up)) - 1)
        let p95Index = max(0, Int((Double(sorted.count) * 0.95).rounded(.up)) - 1)
        return Percentiles(p50: sorted[p50Index], p95: sorted[p95Index])
    }

    @inline(never)
    private func touch(_ presentation: WorkItemPresentation) -> Int {
        presentation.groups.reduce(0) { partial, group in
            partial &+ group.rows.count
        }
    }

    @inline(never)
    private func touch(_ projection: WorkItemProjection) -> Int {
        projection.items.count &+ projection.hierarchyLinks.count &+ projection.links.count
    }
}
