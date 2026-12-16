import XCTest
import KshiftPresentation
@testable import KshiftCore
@testable import KshiftUI

final class WorkItemProjectionTests: XCTestCase {
    private let today = "2026-12-01"

    func testNativeAndLocalHierarchyKindsRemainDistinct() {
        let parent = item("parent", kind: .issue, title: "Parent", status: .inProgress)
        let native = item("native", kind: .issue, title: "Native child", status: .done)
        let local = item("local", kind: .task, title: "Local child", status: .blocked, due: "2026-11-30")
        let projection = WorkItemProjection(
            items: [parent, native, local],
            hierarchyLinks: [
                WorkItemHierarchyLink(child: native.id, parent: parent.id, kind: .nativeSubIssue),
                WorkItemHierarchyLink(child: local.id, parent: parent.id, kind: .localParentChild),
            ]
        )
        let presentation = projection.presentation(
            query: WorkItemQueryState(),
            expandedItemIDs: [parent.id],
            today: today
        )

        XCTAssertEqual(presentation.flatRows.map(\.item.title), ["Parent", "Native child", "Local child"])
        XCTAssertEqual(presentation.flatRows.map(\.depth), [0, 1, 1])
        XCTAssertEqual(projection.allHierarchyLinks(for: native.id).map(\.kind), [.nativeSubIssue])
        XCTAssertEqual(projection.allHierarchyLinks(for: local.id).map(\.kind), [.localParentChild])
        XCTAssertEqual(presentation.flatRows.first?.aggregate.total, 2)
        XCTAssertEqual(presentation.flatRows.first?.aggregate.done, 1)
        XCTAssertEqual(presentation.flatRows.first?.aggregate.blocked, 1)
        XCTAssertEqual(presentation.flatRows.first?.aggregate.overdue, 1)
        XCTAssertEqual(projection.item(parent.id)?.status, .inProgress)
    }

    func testCycleAndOrphanAreReportedAsDiagnosticsWithoutRecursing() {
        let a = item("a", title: "A")
        let b = item("b", title: "B")
        let orphan = item("orphan", title: "Orphan")
        let missingParent = item("missing", title: "Missing")
        let projection = WorkItemProjection(
            items: [a, b, orphan],
            hierarchyLinks: [
                WorkItemHierarchyLink(child: a.id, parent: b.id, kind: .localParentChild),
                WorkItemHierarchyLink(child: b.id, parent: a.id, kind: .localParentChild),
                WorkItemHierarchyLink(child: orphan.id, parent: missingParent.id, kind: .localParentChild),
            ]
        )
        let presentation = projection.presentation(
            query: WorkItemQueryState(),
            expandedItemIDs: [a.id, b.id, orphan.id],
            today: today
        )

        XCTAssertEqual(presentation.flatRows.count, 3)
        XCTAssertTrue(projection.diagnostics.contains { diagnostic in
            if case .cycle = diagnostic { return true }
            return false
        })
        XCTAssertTrue(projection.diagnostics.contains { diagnostic in
            if case .missingParent = diagnostic { return true }
            return false
        })
    }

    func testMultipleParentsPreferNativeLinkAndExposeDiagnostic() {
        let child = item("child", kind: .issue, title: "Child")
        let nativeParent = item("native-parent", kind: .issue, title: "Native parent")
        let localParent = item("local-parent", kind: .task, title: "Local parent")
        let projection = WorkItemProjection(
            items: [child, nativeParent, localParent],
            hierarchyLinks: [
                WorkItemHierarchyLink(child: child.id, parent: localParent.id, kind: .localParentChild),
                WorkItemHierarchyLink(child: child.id, parent: nativeParent.id, kind: .nativeSubIssue),
            ]
        )

        XCTAssertEqual(projection.effectiveParent(of: child.id), nativeParent.id)
        XCTAssertTrue(projection.diagnostics.contains { diagnostic in
            if case .multipleParents = diagnostic { return true }
            return false
        })
    }

    func testBlocksBlockedByAndRelatedLinksDoNotCollapse() {
        let blocked = item("blocked", title: "Blocked")
        let blocker = item("blocker", title: "Blocker")
        let discussion = item("discussion", kind: .discussion, title: "Discussion")
        let projection = WorkItemProjection(
            items: [blocked, blocker, discussion],
            links: [
                WorkItemLink(source: blocked.id, target: blocker.id, kind: .blockedBy),
                WorkItemLink(source: discussion.id, target: blocked.id, kind: .relatesTo),
            ]
        )

        XCTAssertEqual(projection.blockedByItems(for: blocked.id).map(\.title), ["Blocker"])
        XCTAssertEqual(projection.blockingItems(for: blocker.id).map(\.title), ["Blocked"])
        XCTAssertEqual(projection.relatedItems(for: blocked.id).map(\.title), ["Discussion"])
        XCTAssertTrue(projection.blockingItems(for: discussion.id).isEmpty)
    }

    func testHierarchyFilterIncludesAncestorContext() {
        let parent = item("parent", kind: .issue, title: "Parent")
        let issueChild = item("issue-child", kind: .issue, title: "Issue child")
        let taskChild = item("task-child", kind: .task, title: "Task child")
        let projection = WorkItemProjection(
            items: [parent, issueChild, taskChild],
            hierarchyLinks: [
                WorkItemHierarchyLink(child: issueChild.id, parent: parent.id, kind: .nativeSubIssue),
                WorkItemHierarchyLink(child: taskChild.id, parent: parent.id, kind: .localParentChild),
            ]
        )
        var query = WorkItemQueryState()
        query.filter.sourceKinds = [.issue]
        let presentation = projection.presentation(
            query: query,
            expandedItemIDs: [parent.id],
            today: today
        )

        XCTAssertEqual(presentation.flatRows.map(\.item.title), ["Parent", "Issue child"])
        XCTAssertEqual(presentation.flatRows.first?.isContextOnly, false)
        XCTAssertEqual(presentation.flatRows.last?.isContextOnly, false)
    }

    func testFieldGroupingUsesTheSameFilteredWorkItems() {
        let issue = item("issue", kind: .issue, title: "Issue", status: .review)
        let task = item("task", kind: .task, title: "Task", status: .todo)
        let stale = item("stale", kind: .commit, title: "Stale commit", status: .done, freshness: .stale)
        let projection = WorkItemProjection(items: [issue, task, stale])
        var query = WorkItemQueryState()
        query.groupingMode = .field
        query.groupField = .status
        let presentation = projection.presentation(query: query, expandedItemIDs: [], today: today)

        XCTAssertEqual(presentation.flatRows.map(\.item.title), ["Task", "Issue", "Stale commit"])
        XCTAssertEqual(presentation.groups.map(\.title), ["待处理", "评审中", "已完成"])
    }

    func testReviewOverdueAndStaleAggregatesAreDerivedOnly() {
        let parent = item("parent", title: "Parent", status: .inProgress)
        let review = item("review", title: "Review", status: .review, due: "2026-11-20", freshness: .stale)
        let done = item("done", title: "Done", status: .done)
        let projection = WorkItemProjection(
            items: [parent, review, done],
            hierarchyLinks: [
                WorkItemHierarchyLink(child: review.id, parent: parent.id, kind: .localParentChild),
                WorkItemHierarchyLink(child: done.id, parent: parent.id, kind: .localParentChild),
            ]
        )
        let aggregate = projection.aggregate(for: parent.id, today: today)

        XCTAssertEqual(aggregate.total, 2)
        XCTAssertEqual(aggregate.done, 1)
        XCTAssertEqual(aggregate.overdue, 1)
        XCTAssertEqual(aggregate.review, 1)
        XCTAssertEqual(aggregate.stale, 1)
        XCTAssertEqual(projection.item(parent.id)?.status, .inProgress)
    }

    func testTaskItemDecodesParentAndDependencyFields() throws {
        let json = """
        {
          "id": "child",
          "project_id": "project",
          "title": "Child",
          "notes": "",
          "status": "todo",
          "priority": "medium",
          "assignee_ids": [],
          "due_date": "2026-12-01",
          "starts_on": null,
          "tags": [],
          "parent_task_id": "parent",
          "dependency_task_ids": ["dep-a", "dep-b"],
          "position": 1,
          "version": 1,
          "updated_at": "2026-12-01T00:00:00Z",
          "updated_by": "user",
          "history": []
        }
        """
        let task = try JSONDecoder().decode(TaskItem.self, from: Data(json.utf8))

        XCTAssertEqual(task.parentID, "parent")
        XCTAssertEqual(task.dependencyTaskIDs, ["dep-a", "dep-b"])
    }

    private func item(
        _ objectID: String,
        kind: WorkItemKind = .task,
        title: String,
        status: WorkItemStatus = .todo,
        priority: WorkItemPriority = .medium,
        due: String? = "2026-12-15",
        freshness: WorkItemFreshness = .fresh
    ) -> WorkItem {
        let provider: WorkItemProvider = kind == .task ? .kshift : .github
        return WorkItem(
            id: WorkItemID(
                projectID: "project",
                provider: provider,
                kind: kind,
                objectID: objectID
            ),
            kind: kind,
            title: title,
            status: status,
            priority: priority,
            dueDate: due,
            position: 0,
            source: WorkItemSource(
                provider: provider,
                displayName: provider == .github ? "wyz541/Kshift" : "Project",
                objectID: objectID,
                externalObjectID: objectID,
                freshness: freshness
            )
        )
    }
}

@MainActor
final class WorkListSessionTests: XCTestCase {
    func testPresentationCacheReusesUntilRelevantQueryOrExpansionChanges() async throws {
        let context = try await makeCachedSession(externalItemCount: 1_000)
        defer { context.cleanup() }
        let session = context.session

        session.query = WorkItemQueryState(
            filter: WorkItemFilter(),
            groupingMode: .hierarchy,
            groupField: .status,
            sort: .manual
        )
        session.expandedItemIDs = []

        let first = session.presentation
        XCTAssertEqual(session.projectionBuildCount, 1)
        XCTAssertEqual(session.presentationBuildCount, 1)
        XCTAssertGreaterThanOrEqual(first.flatRows.count, 10)

        for _ in 0..<20 {
            XCTAssertEqual(session.presentation, first)
        }
        XCTAssertEqual(session.projectionBuildCount, 1)
        XCTAssertEqual(session.presentationBuildCount, 1)

        let selected = try XCTUnwrap(first.flatRows.first?.id)
        session.select(selected)
        _ = session.presentation
        XCTAssertEqual(session.projectionBuildCount, 1)
        XCTAssertEqual(session.presentationBuildCount, 1)

        session.query.layout = .board
        _ = session.presentation
        XCTAssertEqual(session.projectionBuildCount, 1)
        XCTAssertEqual(session.presentationBuildCount, 1)

        session.query.sort = .title
        _ = session.presentation
        XCTAssertEqual(session.presentationBuildCount, 2)

        session.expandedItemIDs.insert(selected)
        _ = session.presentation
        XCTAssertEqual(session.projectionBuildCount, 1)
        XCTAssertEqual(session.presentationBuildCount, 3)
    }

    func testMatrixPresentationAndBoardCachesInvalidateForEveryQueryDimension() async throws {
        let context = try await makeCachedSession(externalItemCount: 160)
        defer { context.cleanup() }
        let session = context.session
        session.query = WorkItemQueryState(
            filter: WorkItemFilter(),
            groupingMode: .field,
            groupField: .status,
            sort: .manual,
            layout: .list
        )
        session.expandedItemIDs = []

        let first = session.presentation
        XCTAssertEqual(session.projectionBuildCount, 1)
        XCTAssertEqual(session.presentationBuildCount, 1)
        let selected = try XCTUnwrap(first.flatRows.first?.id)

        session.query.filter = WorkItemFilter(statuses: [.blocked])
        _ = session.presentation
        XCTAssertEqual(session.presentationBuildCount, 2)

        session.query.groupingMode = .hierarchy
        _ = session.presentation
        XCTAssertEqual(session.presentationBuildCount, 3)

        session.query.groupField = .priority
        _ = session.presentation
        XCTAssertEqual(session.presentationBuildCount, 4)

        session.query.sort = .title
        _ = session.presentation
        XCTAssertEqual(session.presentationBuildCount, 5)

        session.expandedItemIDs.insert(selected)
        _ = session.presentation
        XCTAssertEqual(session.presentationBuildCount, 6)

        session.query.layout = .board
        _ = session.presentation
        XCTAssertEqual(session.projectionBuildCount, 1)
        XCTAssertEqual(session.presentationBuildCount, 6)

        _ = session.boardRowsByStatus
        XCTAssertEqual(session.boardPresentationBuildCount, 1)
        session.query.filter = WorkItemFilter(priorities: [.urgent])
        _ = session.boardRowsByStatus
        XCTAssertEqual(session.boardPresentationBuildCount, 2)
        session.query.sort = .recentlyUpdated
        _ = session.boardRowsByStatus
        XCTAssertEqual(session.boardPresentationBuildCount, 3)

        session.select(selected)
        _ = session.boardRowsByStatus
        XCTAssertEqual(session.boardPresentationBuildCount, 3)

        context.model.externalWorkItems = []
        context.model.externalWorkItemHierarchyLinks = []
        context.model.externalWorkItemLinks = []
        _ = session.presentation
        _ = session.boardRowsByStatus
        XCTAssertEqual(session.projectionBuildCount, 2)
        XCTAssertEqual(session.presentationBuildCount, 7)
        XCTAssertEqual(session.boardPresentationBuildCount, 4)
    }

    func testBoardPresentationBuildsRowsByStatusOnceAndSelectionDoesNotInvalidate() async throws {
        let context = try await makeCachedSession(externalItemCount: 1_000)
        defer { context.cleanup() }
        let session = context.session
        session.query = WorkItemQueryState(filter: WorkItemFilter(), sort: .manual)

        let first = session.boardRowsByStatus
        XCTAssertEqual(session.boardPresentationBuildCount, 1)
        XCTAssertEqual(
            first.values.reduce(0) { $0 + $1.count },
            session.projection.items.count
        )

        for _ in 0..<20 {
            XCTAssertEqual(session.boardRowsByStatus, first)
        }
        XCTAssertEqual(session.boardPresentationBuildCount, 1)

        let selected = try XCTUnwrap(first[.blocked]?.first?.id)
        session.select(selected)
        _ = session.boardRowsByStatus
        XCTAssertEqual(session.boardPresentationBuildCount, 1)

        session.query.sort = .title
        _ = session.boardRowsByStatus
        XCTAssertEqual(session.boardPresentationBuildCount, 2)
    }

    func testFilterPreviewCacheDoesNotEvictAppliedPresentationAndPreservesStaleFiltering() async throws {
        let context = try await makeCachedSession(externalItemCount: 1_000)
        defer { context.cleanup() }
        let session = context.session
        session.query = WorkItemQueryState(filter: WorkItemFilter(), sort: .manual)

        let applied = session.presentation
        XCTAssertEqual(session.presentationBuildCount, 1)

        var staleQuery = session.query
        staleQuery.filter.onlyStale = true
        let preview = session.previewPresentation(for: staleQuery)
        XCTAssertTrue(preview.flatRows.filter { !$0.isContextOnly }.allSatisfy {
            !$0.item.source.freshness.isFresh || $0.item.source.isTruncated
        })
        XCTAssertEqual(session.previewPresentationBuildCount, 1)

        for _ in 0..<10 {
            XCTAssertEqual(session.previewPresentation(for: staleQuery), preview)
        }
        XCTAssertEqual(session.previewPresentationBuildCount, 1)
        XCTAssertEqual(session.presentation, applied)
        XCTAssertEqual(session.presentationBuildCount, 1)

        staleQuery.filter.onlyNeedsReview = true
        _ = session.previewPresentation(for: staleQuery)
        XCTAssertEqual(session.previewPresentationBuildCount, 2)
        XCTAssertEqual(session.presentationBuildCount, 1)
    }

    func testExternalProjectionRevisionInvalidatesCachedProjectionAndPresentation() async throws {
        let context = try await makeCachedSession(externalItemCount: 100)
        defer { context.cleanup() }
        let session = context.session
        session.query = WorkItemQueryState(filter: WorkItemFilter(), sort: .manual)

        let before = session.presentation
        XCTAssertEqual(session.projectionBuildCount, 1)
        XCTAssertEqual(session.presentationBuildCount, 1)

        context.model.externalWorkItems = []
        context.model.externalWorkItemHierarchyLinks = []
        context.model.externalWorkItemLinks = []

        let after = session.presentation
        XCTAssertEqual(session.projectionBuildCount, 2)
        XCTAssertEqual(session.presentationBuildCount, 2)
        XCTAssertLessThan(after.flatRows.count, before.flatRows.count)
    }

    func testLargePresentationCacheAvoidsRepeatedProjectionConstruction() async throws {
        let context = try await makeCachedSession(externalItemCount: 10_000)
        defer { context.cleanup() }
        let session = context.session
        let query = WorkItemQueryState(
            filter: WorkItemFilter(),
            groupingMode: .field,
            groupField: .status,
            sort: .manual
        )
        session.query = query
        session.expandedItemIDs = []

        let uncachedStart = ContinuousClock.now
        for _ in 0..<3 {
            _ = context.model.workItemProjection.presentation(
                query: query,
                expandedItemIDs: [],
                today: context.model.workItemToday
            )
        }
        let uncached = uncachedStart.duration(to: .now)

        let cachedColdStart = ContinuousClock.now
        _ = session.presentation
        let cachedCold = cachedColdStart.duration(to: .now)

        let cachedReadsStart = ContinuousClock.now
        for _ in 0..<50 {
            _ = session.presentation
        }
        let cachedReads = cachedReadsStart.duration(to: .now)

        XCTAssertEqual(session.projectionBuildCount, 1)
        XCTAssertEqual(session.presentationBuildCount, 1)
        XCTAssertLessThan(cachedReads, uncached)
        let projectedItemCount = session.projection.items.count
        print(
            "KSHIFT_WORKLIST_CACHE_BENCH items=\(projectedItemCount) uncached_3=\(milliseconds(uncached))ms "
                + "cached_cold=\(milliseconds(cachedCold))ms cached_50=\(milliseconds(cachedReads))ms"
        )
    }

    func testDemoProjectionExposesAllKindsAndExpandsParents() async {
        let suite = "WorkListSessionTests.\(UUID().uuidString)"
        let defaults = try! XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let model = AppModel(
            client: DemoKshiftClient(),
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            preferencesStore: PlannerViewPreferencesStore(defaults: defaults)
        )
        await model.bootstrap()
        let session = WorkListSession(
            model: model,
            preferencesStore: WorkListPreferencesStore(defaults: defaults, keyPrefix: "test.work-list")
        )
        session.synchronizeWithProject()

        XCTAssertTrue(model.workItems.contains { $0.kind == .issue })
        XCTAssertTrue(model.workItems.contains { $0.kind == .pullRequest })
        XCTAssertTrue(model.workItems.contains { $0.kind == .discussion })
        XCTAssertTrue(model.workItems.contains { $0.kind == .commit })
        XCTAssertTrue(session.expandedItemIDs.contains { itemID in
            !session.projection.childIDs(of: itemID).isEmpty
        })
    }

    func testFreshWorkListStartsWithDiscussionDemandScope() async {
        let suite = "WorkListSessionTests.\(UUID().uuidString)"
        let defaults = try! XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let model = AppModel(
            client: DemoKshiftClient(),
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            preferencesStore: PlannerViewPreferencesStore(defaults: defaults)
        )
        await model.bootstrap()
        let session = WorkListSession(
            model: model,
            preferencesStore: WorkListPreferencesStore(defaults: defaults, keyPrefix: "test.work-list")
        )
        session.synchronizeWithProject()

        XCTAssertEqual(session.query.filter.sourceKinds, [.discussion])
        XCTAssertEqual(session.query.groupingMode, .field)
        XCTAssertEqual(session.query.groupField, .source)
        XCTAssertEqual(session.query.sort, .recentlyUpdated)
        XCTAssertTrue(session.presentation.flatRows.allSatisfy { $0.item.kind == .discussion })
    }

    func testDemoCreatePreservesParentAndDependencyFields() async throws {
        let client = DemoKshiftClient()
        let before = try await client.snapshot(projectID: "project-focus")
        let response = try await client.execute(
            projectID: "project-focus",
            envelope: CommandEnvelope(
                requestID: "req-child",
                expectedRevision: before.project.revision,
                actorID: "person-mia",
                command: .create(
                    CreateTaskCommand(
                        title: "Child task",
                        notes: "",
                        status: .todo,
                        priority: .medium,
                        assigneeIDs: [],
                        dueDate: "2026-12-01",
                        parentTaskID: "task-launch-brief",
                        dependencyTaskIDs: ["task-schedule"]
                    )
                )
            )
        )
        let child = try XCTUnwrap(response.snapshot?.tasks.first(where: { $0.title == "Child task" }))
        XCTAssertEqual(child.parentID, "task-launch-brief")
        XCTAssertEqual(child.dependencyTaskIDs, ["task-schedule"])
    }

    func testProjectTabSessionRetainsWorkListSession() async throws {
        let suite = "WorkListSessionTests.\(UUID().uuidString)"
        let defaults = try! XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let model = AppModel(
            client: DemoKshiftClient(),
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            preferencesStore: PlannerViewPreferencesStore(defaults: defaults)
        )
        await model.bootstrap()
        let tab = ProjectTabSession(project: Fixture.focus)
        tab.attach(model: model)
        let first = try XCTUnwrap(tab.workListSession)
        first.synchronizeWithProject()
        first.applyInitialConfiguration(layout: .board, selectedObjectID: nil)
        let second = try XCTUnwrap(tab.workListSession)
        second.synchronizeWithProject()

        XCTAssertTrue(first === second)
        XCTAssertEqual(first.query.layout, .board)
    }

    func testKeyboardSelectionAndSavedViewRoundTrip() async {
        let suite = "WorkListSessionTests.\(UUID().uuidString)"
        let defaults = try! XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let model = AppModel(
            client: DemoKshiftClient(),
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            preferencesStore: PlannerViewPreferencesStore(defaults: defaults)
        )
        await model.bootstrap()
        let store = WorkListPreferencesStore(defaults: defaults, keyPrefix: "test.work-list")
        let tabID = UUID()
        let session = WorkListSession(model: model, tabID: tabID, preferencesStore: store)
        session.synchronizeWithProject()

        session.selectNext(1)
        XCTAssertNotNil(session.selectedItemID)
        session.query.filter.onlyStale = true
        session.query.sort = .dueDate
        session.saveView(named: "Stale work")
        XCTAssertEqual(session.savedViews.map(\.name), ["Stale work"])

        let restored = WorkListSession(model: model, tabID: tabID, preferencesStore: store)
        restored.synchronizeWithProject()
        XCTAssertEqual(restored.savedViews.map(\.name), ["Stale work"])
        XCTAssertEqual(restored.query.filter.onlyStale, true)
        XCTAssertEqual(restored.query.sort, .dueDate)
    }

    func testTabScopedSelectionPeekAndPerLayoutAnchorsRestore() async throws {
        let suite = "WorkListSessionTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let model = AppModel(
            client: DemoKshiftClient(),
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            preferencesStore: PlannerViewPreferencesStore(defaults: defaults)
        )
        await model.bootstrap()

        let store = WorkListPreferencesStore(defaults: defaults, keyPrefix: "test.work-list")
        let tabID = UUID()
        let otherTabID = UUID()
        let first = WorkListSession(model: model, tabID: tabID, preferencesStore: store)
        first.synchronizeWithProject()
        first.applyFilter(WorkItemFilter())
        let selected = try XCTUnwrap(
            first.projection.items.first(where: { $0.id.objectID == "issue-233" })
        )
        first.select(selected.id)
        first.query.layout = .table
        first.recordScrollAnchor(selected.id, for: .list)
        first.recordScrollAnchor(selected.id, for: .table)
        first.recordScrollAnchor(selected.id, for: .timeline)
        first.recordBoardColumnAnchor(selected.id, for: selected.status)
        first.recordBoardVisibleStatus(selected.status)
        XCTAssertEqual(first.boardVisibleStatus, selected.status)
        XCTAssertEqual(
            store.load(tabID: tabID, projectID: try XCTUnwrap(model.selectedProjectID))?
                .boardVisibleStatus,
            selected.status
        )

        let restored = WorkListSession(model: model, tabID: tabID, preferencesStore: store)
        restored.synchronizeWithProject()

        XCTAssertEqual(restored.selectedItemID, selected.id)
        XCTAssertTrue(restored.isPeekPresented)
        XCTAssertEqual(restored.query.layout, .table)
        XCTAssertEqual(restored.resolvedScrollAnchorID(for: .list), selected.id)
        XCTAssertEqual(restored.resolvedScrollAnchorID(for: .table), selected.id)
        XCTAssertEqual(restored.resolvedScrollAnchorID(for: .timeline), selected.id)
        XCTAssertEqual(restored.resolvedBoardColumnAnchorID(for: selected.status), selected.id)
        XCTAssertEqual(restored.boardVisibleStatus, selected.status)

        let unrelatedTab = WorkListSession(model: model, tabID: otherTabID, preferencesStore: store)
        unrelatedTab.synchronizeWithProject()
        XCTAssertNil(unrelatedTab.selectedItemID)
        XCTAssertFalse(unrelatedTab.isPeekPresented)
        XCTAssertNil(unrelatedTab.resolvedScrollAnchorID(for: .list))
    }

    func testV1ProjectPreferencesMigrateToTabScopedV2Payload() async throws {
        let suite = "WorkListSessionTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let store = WorkListPreferencesStore(defaults: defaults, keyPrefix: "test.work-list")
        let projectID = "project-focus"
        let tabID = UUID()
        var query = WorkItemQueryState()
        query.layout = .timeline
        query.filter.onlyStale = true
        let encoded = try JSONEncoder().encode(
            WorkListPreferences(
                query: query,
                savedViews: [WorkListSavedView(name: "Legacy", query: query)],
                activeSavedViewID: nil
            )
        )
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        object.removeValue(forKey: "schemaVersion")
        object.removeValue(forKey: "expandedItemIDs")
        object.removeValue(forKey: "selectedItemID")
        object.removeValue(forKey: "isPeekPresented")
        object.removeValue(forKey: "scrollAnchors")
        object.removeValue(forKey: "boardColumnAnchors")
        object.removeValue(forKey: "boardVisibleStatus")
        let legacyData = try JSONSerialization.data(withJSONObject: object)
        defaults.set(legacyData, forKey: "test.work-list.v1.\(projectID)")

        let migrated = try XCTUnwrap(store.load(tabID: tabID, projectID: projectID))
        XCTAssertEqual(migrated.schemaVersion, WorkListPreferences.currentSchemaVersion)
        XCTAssertEqual(migrated.query.layout, .timeline)
        XCTAssertTrue(migrated.query.filter.onlyStale)
        XCTAssertEqual(migrated.query.filter.sourceKinds, [.discussion])
        XCTAssertEqual(migrated.savedViews.map(\.name), ["Legacy"])
        XCTAssertTrue(store.hasStoredPreferences(tabID: tabID, projectID: projectID))
    }

    func testUnavailableSelectedItemClearsPeekAndExplainsDegradation() async throws {
        let suite = "WorkListSessionTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let model = AppModel(
            client: DemoKshiftClient(),
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            preferencesStore: PlannerViewPreferencesStore(defaults: defaults)
        )
        await model.bootstrap()
        let store = WorkListPreferencesStore(defaults: defaults, keyPrefix: "test.work-list")
        let tabID = UUID()
        let projectID = try XCTUnwrap(model.selectedProjectID)
        let missingID = WorkItemID(
            projectID: projectID,
            provider: .github,
            kind: .issue,
            objectID: "issue-deleted"
        )
        store.save(
            WorkListPreferences(
                selectedItemID: missingID,
                isPeekPresented: true,
                scrollAnchors: [
                    .list: WorkListScrollAnchor(itemID: missingID, fallbackIndex: 4)
                ]
            ),
            tabID: tabID,
            projectID: projectID
        )

        let session = WorkListSession(model: model, tabID: tabID, preferencesStore: store)
        session.synchronizeWithProject()

        XCTAssertNil(session.selectedItemID)
        XCTAssertFalse(session.isPeekPresented)
        XCTAssertNil(session.scrollAnchors[.list])
        XCTAssertNotNil(session.restorationNotice)
    }

    func testStoreRemovesClosedTabAndDeletedProjectState() throws {
        let suite = "WorkListSessionTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let store = WorkListPreferencesStore(defaults: defaults, keyPrefix: "test.work-list")
        let tabID = UUID()
        store.save(WorkListPreferences(), tabID: tabID, projectID: "project-focus")
        store.save(WorkListPreferences(), tabID: tabID, projectID: "project-customer")
        XCTAssertTrue(store.hasStoredPreferences(tabID: tabID, projectID: "project-focus"))
        XCTAssertTrue(store.hasStoredPreferences(tabID: tabID, projectID: "project-customer"))

        store.remove(tabID: tabID, projectID: "project-focus")
        XCTAssertFalse(store.hasStoredPreferences(tabID: tabID, projectID: "project-focus"))
        XCTAssertTrue(store.hasStoredPreferences(tabID: tabID, projectID: "project-customer"))

        store.removeAll(tabID: tabID)
        XCTAssertFalse(store.hasStoredPreferences(tabID: tabID, projectID: "project-customer"))
    }

    private func makeCachedSession(
        externalItemCount: Int
    ) async throws -> CachedSessionContext {
        let suite = "WorkListSessionCacheTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let model = AppModel(
            client: DemoKshiftClient(),
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            preferencesStore: PlannerViewPreferencesStore(defaults: defaults)
        )
        await model.bootstrap()
        let projectID = try XCTUnwrap(model.selectedProjectID)
        let fixture = Self.largeExternalProjection(
            projectID: projectID,
            itemCount: externalItemCount,
            rootCount: 10
        )
        model.externalWorkItems = fixture.items
        model.externalWorkItemHierarchyLinks = fixture.hierarchyLinks
        model.externalWorkItemLinks = fixture.links

        let session = WorkListSession(
            model: model,
            preferencesStore: WorkListPreferencesStore(defaults: defaults, keyPrefix: "test.work-list")
        )
        session.synchronizeWithProject()
        return CachedSessionContext(
            suite: suite,
            defaults: defaults,
            model: model,
            session: session
        )
    }

    private static func largeExternalProjection(
        projectID: String,
        itemCount: Int,
        rootCount: Int
    ) -> (items: [WorkItem], hierarchyLinks: [WorkItemHierarchyLink], links: [WorkItemLink]) {
        let items = (0..<itemCount).map { index in
            let isRoot = index < rootCount
            let kind: WorkItemKind = isRoot ? .discussion : .issue
            let status = WorkItemStatus.allCases[index % WorkItemStatus.allCases.count]
            let id = WorkItemID(
                projectID: projectID,
                provider: .github,
                kind: kind,
                objectID: "cache-perf-\(index)"
            )
            return WorkItem(
                id: id,
                kind: kind,
                title: isRoot ? "Root demand \(index)" : "Delivery item \(index)",
                summary: "Large cached Work List fixture",
                status: status,
                priority: WorkItemPriority.allCases[index % WorkItemPriority.allCases.count],
                assigneeIDs: ["person-\(index % 50)"],
                labels: ["area-\(index % 12)"],
                startDate: "2026-12-01",
                dueDate: "2026-12-\(String(format: "%02d", index % 28 + 1))",
                position: Int64(index),
                updatedAt: Date(timeIntervalSince1970: 1_790_000_000 + Double(index)),
                source: WorkItemSource(
                    provider: .github,
                    displayName: "wyz541/Kshift",
                    objectID: "cache-perf-\(index)",
                    externalObjectID: "cache-perf-\(index)",
                    sourceVersion: "v\(index)",
                    freshness: index % 17 == 0 ? .stale : .fresh,
                    metadata: WorkItemSourceMetadata(number: index, authorLogin: "author-\(index % 80)")
                )
            )
        }

        var hierarchyLinks: [WorkItemHierarchyLink] = []
        if rootCount > 0 {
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

        let links = (0..<min(itemCount / 10, 1_000)).map { index in
            WorkItemLink(
                source: items[index % rootCount].id,
                target: items[rootCount + (index % max(itemCount - rootCount, 1))].id,
                kind: index.isMultiple(of: 2) ? .relatesTo : .blockedBy
            )
        }
        return (items, hierarchyLinks, links)
    }

    private func milliseconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) * 1_000
            + Double(components.attoseconds) / 1_000_000_000_000_000
    }

    private struct CachedSessionContext {
        let suite: String
        let defaults: UserDefaults
        let model: AppModel
        let session: WorkListSession

        func cleanup() {
            defaults.removePersistentDomain(forName: suite)
        }
    }
}
