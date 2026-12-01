import KshiftPresentation
import XCTest
@testable import KshiftCore
@testable import KshiftUI

@MainActor
final class WorkspaceModelTests: XCTestCase {
    func testBootstrapLoadsFirstProjectIntoAReadyTab() async {
        let context = makeContext()
        defer { context.cleanup() }

        let workspace = context.workspace()
        await workspace.bootstrap()

        XCTAssertEqual(workspace.projects.map(\.id), [Fixture.focus.id, Fixture.customer.id])
        XCTAssertEqual(workspace.tabs.count, 1)
        XCTAssertEqual(workspace.activeTab?.projectID, Fixture.focus.id)
        XCTAssertEqual(workspace.activeTab?.state, .ready)
        XCTAssertEqual(workspace.activeModel?.snapshot?.project.id, Fixture.focus.id)
    }

    func testTabsKeepProjectSpecificViewFilterSelectionPeekAndScrollState() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()

        let focusTab = try XCTUnwrap(workspace.activeTab)
        let focusModel = try XCTUnwrap(workspace.activeModel)
        focusModel.searchText = "focus"
        focusModel.filter.statuses = [.inProgress]
        focusModel.sortOption = .priority
        focusModel.selectedTaskIDs = ["task-1"]
        focusModel.peekTaskID = "task-1"
        focusModel.viewScrollAnchors[.table] = "task-1"
        let focusWorkList = try XCTUnwrap(focusTab.workListSession)
        focusWorkList.synchronizeWithProject()
        focusWorkList.query.layout = .timeline
        focusWorkList.query.filter.onlyStale = true
        let focusAnchor = try XCTUnwrap(focusWorkList.projection.items.last?.id)
        focusWorkList.select(focusAnchor)
        focusWorkList.recordScrollAnchor(focusAnchor, for: .timeline)

        await workspace.openProject(Fixture.customer, behavior: .newTab)
        let customerTab = try XCTUnwrap(workspace.activeTab)
        let customerModel = try XCTUnwrap(workspace.activeModel)
        XCTAssertNotEqual(customerTab.id, focusTab.id)
        XCTAssertEqual(customerModel.searchText, "")
        XCTAssertTrue(customerModel.filter.statuses.isEmpty)
        XCTAssertEqual(customerModel.selectedTaskIDs, Set<String>())

        customerModel.searchText = "customer"
        customerModel.filter.statuses = [.todo]
        customerModel.sortOption = .title
        customerModel.selectedTaskIDs = ["customer-1"]
        customerModel.peekTaskID = "customer-1"
        customerModel.viewScrollAnchors[.calendar] = "2026-11-13"
        let customerWorkList = try XCTUnwrap(customerTab.workListSession)
        customerWorkList.synchronizeWithProject()
        customerWorkList.query.layout = .board
        let customerAnchor = try XCTUnwrap(customerWorkList.projection.items.last?.id)
        customerWorkList.select(customerAnchor)
        customerWorkList.recordScrollAnchor(customerAnchor, for: .board)

        await workspace.activateTab(focusTab.id)
        let restoredFocus = try XCTUnwrap(workspace.activeModel)
        XCTAssertEqual(restoredFocus.searchText, "focus")
        XCTAssertEqual(restoredFocus.filter.statuses, [.inProgress])
        XCTAssertEqual(restoredFocus.sortOption, .priority)
        XCTAssertEqual(restoredFocus.selectedTaskIDs, ["task-1"])
        XCTAssertEqual(restoredFocus.peekTaskID, "task-1")
        XCTAssertEqual(restoredFocus.viewScrollAnchors[.table], "task-1")
        let restoredFocusWorkList = try XCTUnwrap(focusTab.workListSession)
        XCTAssertTrue(restoredFocusWorkList === focusWorkList)
        XCTAssertEqual(restoredFocusWorkList.query.layout, .timeline)
        XCTAssertTrue(restoredFocusWorkList.query.filter.onlyStale)
        XCTAssertEqual(restoredFocusWorkList.selectedItemID, focusAnchor)
        XCTAssertTrue(restoredFocusWorkList.isPeekPresented)

        await workspace.activateTab(customerTab.id)
        let restoredCustomer = try XCTUnwrap(workspace.activeModel)
        XCTAssertEqual(restoredCustomer.searchText, "customer")
        XCTAssertEqual(restoredCustomer.filter.statuses, [.todo])
        XCTAssertEqual(restoredCustomer.sortOption, .title)
        XCTAssertEqual(restoredCustomer.selectedTaskIDs, ["customer-1"])
        XCTAssertEqual(restoredCustomer.peekTaskID, "customer-1")
        XCTAssertEqual(restoredCustomer.viewScrollAnchors[.calendar], "2026-11-13")
        let restoredCustomerWorkList = try XCTUnwrap(customerTab.workListSession)
        XCTAssertTrue(restoredCustomerWorkList === customerWorkList)
        XCTAssertEqual(restoredCustomerWorkList.query.layout, .board)
        XCTAssertFalse(restoredCustomerWorkList.query.filter.onlyStale)
        XCTAssertEqual(restoredCustomerWorkList.selectedItemID, customerAnchor)
        XCTAssertTrue(restoredCustomerWorkList.isPeekPresented)
    }

    func testOpeningAnAlreadyOpenProjectFocusesExistingTab() async {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()

        let originalTabID = workspace.activeTabID
        await workspace.openProject(Fixture.focus, behavior: .newTab)

        XCTAssertEqual(workspace.tabs.count, 1)
        XCTAssertEqual(workspace.activeTabID, originalTabID)
    }

    func testClosingTabDoesNotDeleteProject() async {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()
        let tabID = workspace.activeTabID

        await workspace.closeTab(tabID!)

        XCTAssertEqual(workspace.projects.count, 2)
        XCTAssertEqual(workspace.tabs.count, 1)
        XCTAssertEqual(workspace.activeTab?.state, .launcher)
    }

    func testLauncherCanBindSelectedProjectInCurrentTab() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()
        workspace.openLauncherInCurrentTab()
        let launcherID = try XCTUnwrap(workspace.activeTabID)
        XCTAssertEqual(workspace.activeTab?.state, .launcher)

        await workspace.openProject(Fixture.customer, behavior: .currentTab)

        XCTAssertEqual(workspace.activeTabID, launcherID)
        XCTAssertEqual(workspace.activeTab?.projectID, Fixture.customer.id)
        XCTAssertEqual(workspace.activeTab?.state, .ready)
    }

    func testCreateProjectUsesClientAndOpensNewTab() async throws {
        let client = Fixture.client()
        let context = makeContext(client: client)
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()

        let project = await workspace.createProject(
            name: "Release Train",
            timeZone: "Asia/Shanghai",
            behavior: .newTab
        )

        let created = try XCTUnwrap(project)
        XCTAssertEqual(created.name, "Release Train")
        XCTAssertEqual(workspace.activeTab?.projectID, created.id)
        XCTAssertEqual(workspace.activeTab?.state, .ready)
        XCTAssertEqual(workspace.activeModel?.tasks, [])
        let requests = await client.createProjectRequests
        XCTAssertEqual(requests.map(\.name), ["Release Train"])
    }

    func testGitHubImportRemainsPendingWithoutCreatingFakeProject() async {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()
        let originalProjectCount = workspace.projects.count
        let originalTab = workspace.activeTabID

        await workspace.importFromGitHub(
            GitHubRepositoryImportRequest(
                repositoryID: "123456789",
                fullName: "wyz541/Kshift"
            )
        )

        guard case let .pending(message) = workspace.gitHubImportState else {
            return XCTFail("Expected a pending GitHub import state, got \(workspace.gitHubImportState)")
        }
        XCTAssertTrue(message.contains("尚未启用"))
        XCTAssertEqual(workspace.projects.count, originalProjectCount)
        XCTAssertEqual(workspace.activeTabID, originalTab)
    }

    func testWorkspaceTabsRestoreWithActiveTab() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let first = context.workspace()
        await first.bootstrap()
        await first.openProject(Fixture.customer, behavior: .newTab)
        let expectedTabs = first.tabs.map { ($0.id, $0.projectID) }
        let expectedActiveTabID = try XCTUnwrap(first.activeTabID)

        let restored = context.workspace()
        await restored.bootstrap()

        XCTAssertEqual(restored.tabs.map(\.id), expectedTabs.map(\.0))
        XCTAssertEqual(restored.tabs.map(\.projectID), expectedTabs.map(\.1))
        XCTAssertEqual(restored.activeTabID, expectedActiveTabID)
        XCTAssertEqual(restored.activeTab?.projectID, Fixture.customer.id)
    }

    func testTabViewStateRestoresFromProjectPreferencesAfterRelaunch() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let first = context.workspace()
        await first.bootstrap()
        let workList = try XCTUnwrap(first.activeTab?.workListSession)
        workList.synchronizeWithProject()
        workList.query.layout = .table
        let selected = try XCTUnwrap(workList.presentation.flatRows.last?.id)
        workList.select(selected)
        workList.recordScrollAnchor(selected, for: .table)

        let restored = context.workspace()
        await restored.bootstrap()
        let restoredWorkList = try XCTUnwrap(restored.activeTab?.workListSession)
        restoredWorkList.synchronizeWithProject()

        XCTAssertEqual(restoredWorkList.query.layout, .table)
        XCTAssertEqual(restoredWorkList.selectedItemID, selected)
        XCTAssertTrue(restoredWorkList.isPeekPresented)
        XCTAssertEqual(restoredWorkList.resolvedScrollAnchorID(for: .table), selected)
    }

    func testUnavailableProjectTabIsRestoredWithRecoveryState() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let tabID = UUID()
        context.workspaceStore.save(
            WorkspacePreferences(
                tabs: [
                    WorkspaceTabRecord(
                        id: tabID,
                        projectID: "project-deleted",
                        projectName: "Removed Project"
                    ),
                ],
                activeTabID: tabID
            )
        )
        context.workListStore.save(
            WorkListPreferences(selectedItemID: nil),
            tabID: tabID,
            projectID: "project-deleted"
        )

        let workspace = context.workspace()
        await workspace.bootstrap()

        XCTAssertEqual(workspace.activeTab?.id, tabID)
        XCTAssertEqual(workspace.activeTab?.projectName, "Removed Project")
        guard case let .unavailable(message) = workspace.activeTab?.state else {
            return XCTFail("Expected unavailable tab state")
        }
        XCTAssertTrue(message.contains("无权访问"))
        XCTAssertFalse(
            context.workListStore.hasStoredPreferences(
                tabID: tabID,
                projectID: "project-deleted"
            )
        )
    }

    private func makeContext(client: FakeKshiftClient = Fixture.client()) -> WorkspaceTestContext {
        let suiteName = "WorkspaceModelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return WorkspaceTestContext(
            suiteName: suiteName,
            defaults: defaults,
            client: client
        )
    }
}

@MainActor
private struct WorkspaceTestContext {
    let suiteName: String
    let defaults: UserDefaults
    let client: FakeKshiftClient
    let workspaceStore: WorkspacePreferencesStore
    let workListStore: WorkListPreferencesStore

    init(suiteName: String, defaults: UserDefaults, client: FakeKshiftClient) {
        self.suiteName = suiteName
        self.defaults = defaults
        self.client = client
        workspaceStore = WorkspacePreferencesStore(defaults: defaults)
        workListStore = WorkListPreferencesStore(defaults: defaults)
    }

    func workspace() -> WorkspaceModel {
        let plannerStore = PlannerViewPreferencesStore(defaults: defaults)
        return WorkspaceModel(
            client: client,
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            tabModelFactory: { _ in
                AppModel(
                    client: client,
                    platform: KshiftNoopPlatformCapabilities(platform: .macOS),
                    preferencesStore: plannerStore
                )
            },
            preferencesStore: workspaceStore,
            workListPreferencesStore: workListStore
        )
    }

    func cleanup() {
        defaults.removePersistentDomain(forName: suiteName)
    }
}
