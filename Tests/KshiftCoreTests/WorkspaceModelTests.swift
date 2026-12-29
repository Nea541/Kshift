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
        focusModel.viewScrollAnchors[.board] = "task-1"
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
        XCTAssertEqual(restoredFocus.viewScrollAnchors[.board], "task-1")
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

    func testUtilityTabsDeduplicatePersistAndRestoreInWorkspaceOrder() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()

        let projectTab = try XCTUnwrap(workspace.activeTab)
        let projectTabID = projectTab.id
        workspace.openUtilityTab(.settings)
        let settingsTabID = try XCTUnwrap(workspace.activeTabID)
        workspace.openUtilityTab(.workspaceManagement)
        let managementTabID = try XCTUnwrap(workspace.activeTabID)
        workspace.openUtilityTab(.settings)

        XCTAssertEqual(workspace.activeTabID, settingsTabID)
        XCTAssertEqual(workspace.tabs.map(\.utilityKind), [nil, .settings, .workspaceManagement])
        XCTAssertEqual(workspace.tabs.count, 3)
        XCTAssertEqual(workspace.activeTab?.projectID, nil)
        XCTAssertNil(workspace.activeTab?.model)
        XCTAssertEqual(workspace.settingsContextModel?.snapshot?.project.id, projectTab.model?.snapshot?.project.id)

        await workspace.activateTab(managementTabID)
        XCTAssertEqual(workspace.activeTab?.utilityKind, .workspaceManagement)
        XCTAssertEqual(workspace.activeTab?.isLauncher, false)

        let restored = context.workspace()
        await restored.bootstrap()
        XCTAssertEqual(restored.tabs.map(\.utilityKind), [nil, .settings, .workspaceManagement])
        XCTAssertEqual(restored.tabs.map(\.id), [projectTabID, settingsTabID, managementTabID])
        XCTAssertEqual(restored.activeTabID, managementTabID)
        XCTAssertEqual(restored.activeTab?.utilityKind, .workspaceManagement)

        await restored.activateTab(projectTabID)
        XCTAssertNotNil(restored.activeModel)
        await restored.activateTab(settingsTabID)
        XCTAssertNotNil(restored.settingsContextModel)
        XCTAssertNil(restored.activeModel)

        await restored.closeTab(managementTabID)
        XCTAssertEqual(restored.activeTabID, settingsTabID)
        await restored.closeTab(settingsTabID)
        XCTAssertEqual(restored.activeTabID, projectTabID)
        XCTAssertEqual(restored.activeTab?.state, .ready)
    }

    func testAdaptiveModeTransitionsPreserveSessionIdentityAndDraft() async throws {
        let context = makeContext()
        defer { context.cleanup() }

        let workspace = context.workspace()
        await workspace.bootstrap()

        let session = try XCTUnwrap(workspace.activeTab)
        let model = try XCTUnwrap(workspace.activeModel)
        let sessionIdentity = ObjectIdentifier(session)
        let modelIdentity = ObjectIdentifier(model)
        model.searchText = "launch"
        model.editorDraft = TaskDraft(
            projectID: Fixture.focus.id,
            title: "Adaptive draft",
            assigneeIDs: [],
            dueDate: Date()
        )

        var layout = KshiftAdaptiveLayoutState()
        let toMobile = layout.update(width: 402)
        let backToDesktop = layout.update(width: 880)

        XCTAssertEqual(toMobile.currentMode, .mobile)
        XCTAssertEqual(backToDesktop.currentMode, .desktop)
        XCTAssertEqual(workspace.activeTabID, session.id)
        XCTAssertTrue(workspace.activeTab === session)
        XCTAssertTrue(workspace.activeModel === model)
        XCTAssertEqual(ObjectIdentifier(try XCTUnwrap(workspace.activeTab)), sessionIdentity)
        XCTAssertEqual(ObjectIdentifier(try XCTUnwrap(workspace.activeModel)), modelIdentity)
        XCTAssertEqual(workspace.activeModel?.searchText, "launch")
        XCTAssertEqual(workspace.activeModel?.editorDraft?.title, "Adaptive draft")
    }

    func testUtilityTabDoesNotBindProjectOrDiscardDraft() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()

        let focusTab = try XCTUnwrap(workspace.activeTab)
        let focusModel = try XCTUnwrap(workspace.activeModel)
        focusModel.editorDraft = TaskDraft(
            projectID: Fixture.focus.id,
            title: "Unsaved draft",
            assigneeIDs: [],
            dueDate: Date()
        )
        workspace.openUtilityTab(.settings)
        let settingsTab = try XCTUnwrap(workspace.activeTab)
        let settingsTabID = settingsTab.id
        XCTAssertEqual(settingsTab.utilityKind, .settings)

        await workspace.openProject(Fixture.customer, behavior: .currentTab)
        let customerTab = try XCTUnwrap(workspace.activeTab)
        XCTAssertEqual(customerTab.projectID, Fixture.customer.id)
        XCTAssertNotEqual(customerTab.id, settingsTabID)
        XCTAssertEqual(settingsTab.utilityKind, .settings)
        XCTAssertNil(settingsTab.projectID)
        XCTAssertNil(settingsTab.model)
        XCTAssertEqual(focusModel.editorDraft?.title, "Unsaved draft")
        XCTAssertTrue(workspace.tabs.contains(where: { $0.id == focusTab.id }))

        await workspace.activateTab(settingsTabID)
        workspace.openLauncherInCurrentTab()
        let launcherTab = try XCTUnwrap(workspace.activeTab)
        XCTAssertEqual(launcherTab.state, .launcher)
        XCTAssertNotEqual(launcherTab.id, settingsTabID)
        XCTAssertEqual(workspace.tabs.filter { $0.utilityKind == .settings }.count, 1)
        XCTAssertEqual(settingsTab.utilityKind, .settings)
    }

    func testLegacyWorkspaceTabRecordDecodesWithoutUtilityKind() throws {
        let id = UUID()
        let json = """
        {
          "tabs": [
            {
              "id": "\(id.uuidString)",
              "projectID": "project-focus",
              "projectName": "Focus"
            }
          ],
          "activeTabID": "\(id.uuidString)"
        }
        """
        let decoded = try JSONDecoder().decode(
            WorkspacePreferences.self,
            from: Data(json.utf8)
        )
        XCTAssertEqual(decoded.tabs.count, 1)
        XCTAssertEqual(decoded.tabs.first?.projectID, "project-focus")
        XCTAssertNil(decoded.tabs.first?.utilityKind)
        XCTAssertEqual(
            WorkspaceUtilityTabKind.settings.title(for: .personal),
            "个人设置"
        )
        XCTAssertEqual(
            WorkspaceUtilityTabKind.settings.title(for: .team),
            "设置"
        )
        XCTAssertEqual(
            WorkspaceUtilityTabKind.workspaceManagement.systemImage,
            "slider.horizontal.3"
        )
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

    func testGitHubImportLoadsRepositoriesCreatesProjectAndShowsBackfillProgress() async throws {
        let importedProject = ProjectSummary(
            id: "project-github-imported",
            name: "Kshift GitHub",
            code: "KSHIFTGITHUB",
            colorHex: "#0A84FF",
            timeZone: "Asia/Shanghai",
            memberIDs: Fixture.people.map(\.id),
            revision: 1
        )
        var snapshots = [
            Fixture.focus.id: Fixture.focusSnapshot,
            Fixture.customer.id: Fixture.customerSnapshot,
        ]
        snapshots[importedProject.id] = ProjectSnapshot(
            project: importedProject,
            people: Fixture.people,
            tasks: [],
            audit: []
        )
        let client = FakeKshiftClient(
            projects: [Fixture.focus, Fixture.customer],
            snapshots: snapshots
        )
        let boundary = FakeGitHubImportBoundary(importedProject: importedProject)
        let context = makeContext(client: client, boundary: boundary)
        defer { context.cleanup() }
        await client.addProject(
            importedProject,
            snapshot: ProjectSnapshot(
                project: importedProject,
                people: Fixture.people,
                tasks: [],
                audit: []
            )
        )
        let workspace = context.workspace()
        await workspace.bootstrap()

        await workspace.gitHubImportFlow.start(projects: workspace.projects)
        XCTAssertEqual(workspace.gitHubImportFlow.phase, .repositorySelection)
        XCTAssertEqual(workspace.gitHubImportFlow.repositories.map(\.fullName), ["wyz541/Kshift"])

        workspace.gitHubImportFlow.selectRepository(try XCTUnwrap(boundary.repository))
        workspace.gitHubImportFlow.projectName = "Kshift GitHub"
        workspace.gitHubImportFlow.timeZone = "Asia/Shanghai"
        await workspace.gitHubImportFlow.importSelectedRepository()

        XCTAssertTrue(workspace.gitHubImportFlow.importCompleted)
        let importRequest = try XCTUnwrap(boundary.importRequests.last)
        XCTAssertNotNil(UUID(uuidString: importRequest.projectID))
        XCTAssertTrue(boundary.syncStatusCalls > 0)
        XCTAssertEqual(workspace.projects.first(where: { $0.id == importedProject.id })?.name, "Kshift GitHub")
        XCTAssertEqual(workspace.activeTab?.projectID, importedProject.id)
        XCTAssertEqual(workspace.activeTab?.state, .ready)
        XCTAssertEqual(workspace.activeTab?.repositoryFullName, "wyz541/Kshift")
        XCTAssertEqual(workspace.activeTab?.githubPendingCount, 3)
        XCTAssertEqual(workspace.activeTab?.githubHealthTitle, "回填 2/5")
    }

    func testDuplicateGitHubImportReusesExistingProjectAndTab() async throws {
        let importedProject = ProjectSummary(
            id: "project-github-imported",
            name: "Kshift GitHub",
            code: "KSHIFTGITHUB",
            colorHex: "#0A84FF",
            timeZone: "Asia/Shanghai",
            memberIDs: Fixture.people.map(\.id),
            revision: 1
        )
        let binding = FakeGitHubImportBoundary.makeBinding(
            project: importedProject,
            permissionAllowed: true
        )
        let existingProject = importedProject
        let existingSnapshot = ProjectSnapshot(
            project: existingProject,
            people: Fixture.people,
            tasks: [],
            audit: []
        )
        let client = FakeKshiftClient(
            projects: [Fixture.focus, existingProject],
            snapshots: [
                Fixture.focus.id: Fixture.focusSnapshot,
                existingProject.id: existingSnapshot,
            ]
        )
        let boundary = FakeGitHubImportBoundary(
            importedProject: existingProject,
            binding: binding,
            reusedExisting: true
        )
        let context = makeContext(client: client, boundary: boundary)
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()
        await workspace.openProject(existingProject, behavior: .newTab)
        let existingTabID = try XCTUnwrap(workspace.activeTabID)
        let projectCount = workspace.projects.count
        let tabCount = workspace.tabs.count

        await workspace.gitHubImportFlow.start(projects: workspace.projects)
        workspace.gitHubImportFlow.selectRepository(try XCTUnwrap(boundary.repository))
        await workspace.gitHubImportFlow.importSelectedRepository()

        XCTAssertTrue(workspace.gitHubImportFlow.reusedExisting)
        XCTAssertEqual(workspace.projects.count, projectCount)
        XCTAssertEqual(workspace.tabs.count, tabCount)
        XCTAssertEqual(workspace.activeTabID, existingTabID)
    }

    func testUnauthorizedGitHubBindingExposesRecoveryWithoutSyncContent() async {
        let importedProject = ProjectSummary(
            id: "project-github-restricted",
            name: "Restricted GitHub",
            code: "RESTRICTED",
            colorHex: "#FF9F0A",
            timeZone: "Asia/Shanghai",
            memberIDs: Fixture.people.map(\.id),
            revision: 1
        )
        let client = FakeKshiftClient(
            projects: [importedProject],
            snapshots: [
                importedProject.id: ProjectSnapshot(
                    project: importedProject,
                    people: Fixture.people,
                    tasks: [],
                    audit: []
                ),
            ]
        )
        let boundary = FakeGitHubImportBoundary(
            importedProject: importedProject,
            permissionAllowed: false
        )
        let context = makeContext(client: client, boundary: boundary)
        defer { context.cleanup() }
        let workspace = context.workspace()

        await workspace.bootstrap()

        XCTAssertEqual(workspace.activeTab?.githubHealthTitle, "需重新授权")
        XCTAssertEqual(workspace.activeTab?.githubPendingCount, 0)
        XCTAssertEqual(boundary.syncStatusCalls, 0)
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
        workList.applyFilter(WorkItemFilter())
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

    private func makeContext(
        client: FakeKshiftClient = Fixture.client(),
        boundary: FakeGitHubImportBoundary = FakeGitHubImportBoundary(
            importedProject: Fixture.focus
        )
    ) -> WorkspaceTestContext {
        let suiteName = "WorkspaceModelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return WorkspaceTestContext(
            suiteName: suiteName,
            defaults: defaults,
            client: client,
            gitHubImportBoundary: boundary
        )
    }
}

@MainActor
private struct WorkspaceTestContext {
    let suiteName: String
    let defaults: UserDefaults
    let client: FakeKshiftClient
    let gitHubImportBoundary: FakeGitHubImportBoundary
    let workspaceStore: WorkspacePreferencesStore
    let selectionStore: WorkspaceSelectionStore
    let workListStore: WorkListPreferencesStore

    init(
        suiteName: String,
        defaults: UserDefaults,
        client: FakeKshiftClient,
        gitHubImportBoundary: FakeGitHubImportBoundary
    ) {
        self.suiteName = suiteName
        self.defaults = defaults
        self.client = client
        self.gitHubImportBoundary = gitHubImportBoundary
        workspaceStore = WorkspacePreferencesStore(defaults: defaults)
        selectionStore = WorkspaceSelectionStore(defaults: defaults)
        workListStore = WorkListPreferencesStore(defaults: defaults)
    }

    func workspace() -> WorkspaceModel {
        let plannerStore = PlannerViewPreferencesStore(defaults: defaults)
        let guideStore = WorkspaceGuideStore(defaults: defaults)
        guideStore.suppress(actorID: client.actorID)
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
            selectionStore: selectionStore,
            onboardingStore: WorkspaceOnboardingStore(defaults: defaults),
            guideStore: guideStore,
            workListPreferencesStore: workListStore,
            gitHubImportBoundary: gitHubImportBoundary
        )
    }

    func cleanup() {
        defaults.removePersistentDomain(forName: suiteName)
    }
}

@MainActor
private final class FakeGitHubImportBoundary: GitHubImportBoundary {
    let importedProject: ProjectSummary
    let binding: GitHubBindingSummary
    let permissionAllowed: Bool
    let reusedExisting: Bool
    private(set) var syncStatusCalls = 0
    private(set) var importRequests: [GitHubRepositoryImportRequest] = []

    init(
        importedProject: ProjectSummary,
        binding: GitHubBindingSummary? = nil,
        permissionAllowed: Bool = true,
        reusedExisting: Bool = false
    ) {
        self.importedProject = importedProject
        self.permissionAllowed = permissionAllowed
        self.reusedExisting = reusedExisting
        self.binding = binding ?? Self.makeBinding(
            project: importedProject,
            permissionAllowed: permissionAllowed
        )
    }

    static func makeBinding(
        project: ProjectSummary,
        permissionAllowed: Bool
    ) -> GitHubBindingSummary {
        GitHubBindingSummary(
            bindingID: "binding-\(project.id)",
            projectID: project.id,
            connectionID: "connection-demo",
            repository: repository,
            freshness: .backfilling,
            projectionRevision: 3,
            version: 1,
            lastSuccessAt: nil,
            lastAttemptAt: Date(),
            errorClass: nil,
            errorSummary: nil,
            permissionAllowed: permissionAllowed,
            permissionReason: permissionAllowed ? "allowed" : "authorization_missing"
        )
    }

    static let repository = GitHubRepositorySummary(
        repositoryID: 101,
        fullName: "wyz541/Kshift",
        visibility: "private",
        defaultBranch: "main",
        archived: false,
        sourceURL: URL(string: "https://github.com/wyz541/Kshift")!
    )

    let repository = FakeGitHubImportBoundary.repository

    func connections() async throws -> [GitHubConnectionSummary] {
        [
            GitHubConnectionSummary(
                id: "connection-demo",
                host: "github.com",
                state: .active,
                appID: 1,
                installationID: 2,
                providerVersion: "3.18",
                clientID: "client-demo"
            ),
        ]
    }

    func authorizationStatus(connectionID: String) async throws -> GitHubAuthorizationStatus {
        GitHubAuthorizationStatus(
            connectionID: connectionID,
            state: .active,
            githubUserID: 9001,
            login: "wyz541",
            checkedAt: Date(),
            actionURL: nil,
            message: "active"
        )
    }

    func repositories(
        connectionID: String,
        pageToken: String?
    ) async throws -> GitHubRepositoryPage {
        _ = connectionID
        _ = pageToken
        return GitHubRepositoryPage(repositories: [repository])
    }

    func bindings(projectID: String) async throws -> GitHubBindingsResult {
        guard projectID == importedProject.id else {
            return GitHubBindingsResult(
                bindings: [],
                permissionAllowed: true,
                permissionReason: "allowed"
            )
        }
        return GitHubBindingsResult(
            bindings: [binding],
            permissionAllowed: permissionAllowed,
            permissionReason: permissionAllowed ? "allowed" : "authorization_missing"
        )
    }

    func importRepository(
        _ request: GitHubRepositoryImportRequest
    ) async throws -> GitHubRepositoryImportOutcome {
        importRequests.append(request)
        return GitHubRepositoryImportOutcome(
            project: importedProject,
            binding: binding,
            reusedExisting: reusedExisting
        )
    }

    func syncStatus(projectID: String, bindingID: String) async throws -> GitHubSyncSnapshot {
        syncStatusCalls += 1
        return GitHubSyncSnapshot(
            binding: binding,
            scanGeneration: 1,
            backfillComplete: false,
            completedStreams: 2,
            totalStreams: 5,
            pendingStreams: 3,
            runState: "running",
            pagesSeen: 6,
            objectsSeen: 90,
            objectsChanged: 70,
            runStartedAt: Date(),
            lastErrorClass: nil,
            lastErrorSummary: nil
        )
    }

    func reconcile(projectID: String, bindingID: String) async throws -> GitHubReconcileReceipt {
        _ = projectID
        return GitHubReconcileReceipt(
            bindingID: bindingID,
            scanGeneration: 2,
            alreadyRunning: false
        )
    }
}
