import Foundation
import KshiftPresentation
import XCTest
@testable import KshiftCore
@testable import KshiftUI

@MainActor
final class WorkspaceIsolationTests: XCTestCase {
    func testViewerCanInspectProjectWithoutTaskWriteActions() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()
        let switched = await workspace.selectWorkspace(context.client.readOnlyWorkspaceID)
        XCTAssertTrue(switched)
        await workspace.openProject(try XCTUnwrap(workspace.projects.first), behavior: .newTab)
        let model = try XCTUnwrap(workspace.activeModel)
        XCTAssertFalse(model.isReadOnlyAggregate)
        XCTAssertTrue(model.isTaskReadOnly)
        XCTAssertNil(model.newTaskDraft(assigneeIDs: []))
        let task = try XCTUnwrap(model.tasks.first)
        model.boardGrouping = .status
        XCTAssertEqual(model.mobileBoardGrouping, .status)
        await model.moveOnBoard(task, to: .priority(.urgent))
        await model.moveOnBoard(task, to: .status(.done))
        XCTAssertEqual(model.tasks.first, task)
        model.requestDelete(task)
        XCTAssertNil(model.taskPendingDeletion)
        let deleted = await model.deleteTask(task)
        XCTAssertFalse(deleted)
        XCTAssertEqual(model.tasks.first?.id, task.id)
    }

    func testBootstrapStartsInPersonalHomeAndLoadsOnlyItsProjects() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()

        await workspace.bootstrap()

        XCTAssertEqual(workspace.currentWorkspaceID, context.client.personalWorkspaceID)
        XCTAssertEqual(workspace.workspaces.first?.kind, .personal)
        XCTAssertEqual(workspace.projects.map(\.id), ["personal-1", "personal-2"])
        XCTAssertEqual(workspace.tabs.count, 1)
        XCTAssertEqual(workspace.activeTab?.state, .launcher)
        XCTAssertNil(workspace.activeTab?.projectID)
        XCTAssertNil(workspace.activeModel)
        XCTAssertFalse(workspace.projects.contains(where: { $0.id.hasPrefix("team-") }))
    }

    func testPersonalWorkViewLeavesUtilityTabAndRestoresContentContext() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()

        let launcherTabID = try XCTUnwrap(workspace.activeTabID)
        workspace.openUtilityTab(.settings)
        let settingsTabID = try XCTUnwrap(workspace.activeTabID)
        XCTAssertEqual(workspace.activeTab?.utilityKind, .settings)

        await workspace.openPersonalWorkView(.board)

        XCTAssertEqual(workspace.activeTabID, launcherTabID)
        XCTAssertNil(workspace.activeTab?.utilityKind)
        XCTAssertEqual(workspace.activeTab?.state, .launcher)
        XCTAssertEqual(workspace.pendingPersonalViewMode, .board)
        XCTAssertNotNil(workspace.personalWorkModel)
        XCTAssertTrue(
            workspace.tabs.contains(where: {
                $0.id == settingsTabID && $0.utilityKind == .settings
            })
        )
    }

    func testRuntimeEnvironmentShowsOnboardingOnlyWhenExplicitlyRequestedForAutomatedResets() async throws {
        let explicitSuite = "WorkspaceIsolationTests.runtime-onboarding.\(UUID().uuidString)"
        let automationSuite = "WorkspaceIsolationTests.runtime-automation.\(UUID().uuidString)"
        let guideSuite = "WorkspaceIsolationTests.runtime-guide.\(UUID().uuidString)"
        let explicitDefaults = try XCTUnwrap(UserDefaults(suiteName: explicitSuite))
        let automationDefaults = try XCTUnwrap(UserDefaults(suiteName: automationSuite))
        let guideDefaults = try XCTUnwrap(UserDefaults(suiteName: guideSuite))
        defer {
            explicitDefaults.removePersistentDomain(forName: explicitSuite)
            automationDefaults.removePersistentDomain(forName: automationSuite)
            guideDefaults.removePersistentDomain(forName: guideSuite)
        }
        explicitDefaults.removePersistentDomain(forName: explicitSuite)
        automationDefaults.removePersistentDomain(forName: automationSuite)
        guideDefaults.removePersistentDomain(forName: guideSuite)
        let client = DemoKshiftClient()
        let platform = KshiftNoopPlatformCapabilities(platform: .macOS)

        let explicitModel = KshiftRuntimeEnvironment.makeModel(
            client: client,
            platform: platform,
            environment: [
                "KSHIFT_DEMO_MODE": "1",
                "KSHIFT_USE_FFI": "0",
                "KSHIFT_UI_TEST_DEFAULTS_SUITE": explicitSuite,
                "KSHIFT_RESET_PLANNER_VIEW_STATE": "1",
                "KSHIFT_PERSONAL_ONBOARDING": "1",
            ]
        )
        await explicitModel.bootstrap()
        XCTAssertTrue(explicitModel.shouldPresentPersonalOnboarding)
        XCTAssertFalse(
            WorkspaceOnboardingStore(defaults: explicitDefaults)
                .hasCompleted(actorID: client.actorID)
        )

        let automatedModel = KshiftRuntimeEnvironment.makeModel(
            client: client,
            platform: platform,
            environment: [
                "KSHIFT_DEMO_MODE": "1",
                "KSHIFT_USE_FFI": "0",
                "KSHIFT_UI_TEST_DEFAULTS_SUITE": automationSuite,
                "KSHIFT_RESET_PLANNER_VIEW_STATE": "1",
            ]
        )
        await automatedModel.bootstrap()
        XCTAssertFalse(automatedModel.shouldPresentPersonalOnboarding)
        XCTAssertTrue(
            WorkspaceOnboardingStore(defaults: automationDefaults)
                .hasCompleted(actorID: client.actorID)
        )
        XCTAssertFalse(automatedModel.isWorkspaceGuidePresented)

        let guideModel = KshiftRuntimeEnvironment.makeModel(
            client: client,
            platform: platform,
            environment: [
                "KSHIFT_DEMO_MODE": "1",
                "KSHIFT_USE_FFI": "0",
                "KSHIFT_UI_TEST_DEFAULTS_SUITE": guideSuite,
                "KSHIFT_RESET_PLANNER_VIEW_STATE": "1",
                "KSHIFT_PERSONAL_ONBOARDING": "0",
                "KSHIFT_WORKSPACE_GUIDE": "1",
            ]
        )
        await guideModel.bootstrap()
        XCTAssertFalse(guideModel.shouldPresentPersonalOnboarding)
        XCTAssertTrue(guideModel.isWorkspaceGuidePresented)
    }

    func testWorkspaceGuideAutoPresentsOnceAfterOnboardingAndCanReopen() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()

        await workspace.bootstrap()
        XCTAssertTrue(workspace.shouldPresentPersonalOnboarding)
        XCTAssertFalse(workspace.isWorkspaceGuidePresented)

        workspace.skipPersonalWorkspaceOnboarding()

        XCTAssertFalse(workspace.shouldPresentPersonalOnboarding)
        XCTAssertTrue(workspace.isWorkspaceGuidePresented)
        XCTAssertFalse(workspace.isWorkspaceGuideTipVisible(.personalLauncher))

        workspace.dismissWorkspaceGuide()

        XCTAssertFalse(workspace.isWorkspaceGuidePresented)
        XCTAssertTrue(context.guideStore.hasSeenChecklist(actorID: context.client.actorID))

        let reopened = context.workspace()
        await reopened.bootstrap()
        XCTAssertFalse(reopened.isWorkspaceGuidePresented)

        reopened.openWorkspaceGuide()
        XCTAssertTrue(reopened.isWorkspaceGuidePresented)
    }

    func testWorkspaceGuideProgressPersistsTracksSuccessAndIsActorScoped() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()
        workspace.skipPersonalWorkspaceOnboarding()
        workspace.dismissWorkspaceGuide()

        let project = try XCTUnwrap(workspace.project(withID: "personal-1"))
        await workspace.openProject(project, behavior: .newTab)
        XCTAssertTrue(workspace.guideCompletedTopics.contains(.openProject))
        XCTAssertTrue(context.guideStore.dismissedSurfaces(actorID: context.client.actorID).contains(.personalLauncher))

        let model = try XCTUnwrap(workspace.activeModel)
        model.viewMode = .calendar
        await workspace.performWorkspaceGuideAction(.switchViews)
        XCTAssertEqual(model.viewMode, .workList)
        XCTAssertTrue(workspace.guideCompletedTopics.contains(.switchViews))

        workspace.recordWorkspaceGuideTopic(.completeTodo)
        XCTAssertTrue(workspace.guideCompletedTopics.contains(.completeTodo))
        XCTAssertTrue(context.guideStore.dismissedSurfaces(actorID: context.client.actorID).contains(.projectBoard))
        XCTAssertFalse(context.guideStore.completedTopics(actorID: "another-actor").contains(.completeTodo))

        workspace.toggleWorkspaceGuideTopic(.completeTodo)
        XCTAssertFalse(workspace.guideCompletedTopics.contains(.completeTodo))
        workspace.toggleWorkspaceGuideTopic(.completeTodo)
        XCTAssertTrue(workspace.guideCompletedTopics.contains(.completeTodo))

        let restored = context.workspace()
        await restored.bootstrap()
        XCTAssertTrue(restored.guideCompletedTopics.contains(.openProject))
        XCTAssertTrue(restored.guideCompletedTopics.contains(.switchViews))
        XCTAssertTrue(restored.guideCompletedTopics.contains(.completeTodo))
    }

    func testWorkspaceGuideTipsArePerSurfacePersistedAndExplainTodoCompletion() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()
        workspace.skipPersonalWorkspaceOnboarding()
        workspace.dismissWorkspaceGuide()

        XCTAssertTrue(workspace.isWorkspaceGuideTipVisible(.personalLauncher))
        XCTAssertTrue(workspace.isWorkspaceGuideTipVisible(.personalAggregateBoard))
        XCTAssertTrue(workspace.isWorkspaceGuideTipVisible(.projectBoard))

        workspace.dismissWorkspaceGuideTip(.personalLauncher)

        XCTAssertFalse(workspace.isWorkspaceGuideTipVisible(.personalLauncher))
        XCTAssertTrue(workspace.isWorkspaceGuideTipVisible(.personalAggregateBoard))
        XCTAssertFalse(
            context.guideStore.dismissedSurfaces(actorID: context.client.actorID)
                .contains(.personalAggregateBoard)
        )

        let restored = context.workspace()
        await restored.bootstrap()
        XCTAssertFalse(restored.isWorkspaceGuideTipVisible(.personalLauncher))
        XCTAssertTrue(restored.isWorkspaceGuideTipVisible(.projectBoard))

        let aggregateCopy = WorkspaceGuideSurface.personalAggregateBoard.tip.message
        XCTAssertTrue(aggregateCopy.contains("只读汇总"))
        XCTAssertTrue(aggregateCopy.contains("具体项目"))
        XCTAssertTrue(aggregateCopy.contains("圆圈"))
        let boardCopy = WorkspaceGuideSurface.projectBoard.tip.message
        XCTAssertTrue(boardCopy.contains("卡片左侧"))
        XCTAssertTrue(boardCopy.contains("恢复为待处理"))
    }

    func testWorkspaceGuideActionsOpenLauncherOpenTaskEditorAndSelectBoard() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()
        workspace.skipPersonalWorkspaceOnboarding()
        workspace.dismissWorkspaceGuide()

        await workspace.openPersonalWorkView(.board)
        XCTAssertNotNil(workspace.pendingPersonalViewMode)
        await workspace.performWorkspaceGuideAction(.openProject)
        XCTAssertNil(workspace.pendingPersonalViewMode)
        XCTAssertEqual(workspace.activeTab?.state, .launcher)

        let project = try XCTUnwrap(workspace.project(withID: "personal-1"))
        await workspace.openProject(project, behavior: .newTab)
        let model = try XCTUnwrap(workspace.activeModel)
        model.viewMode = .calendar

        await workspace.performWorkspaceGuideAction(.completeTodo)
        XCTAssertEqual(model.viewMode, .board)

        await workspace.performWorkspaceGuideAction(.createTodo)
        XCTAssertEqual(model.editorDraft?.isNew, true)
    }

    func testPersonalOnboardingPromptsThenSavesAuthoritativeProfileAndCompletes() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()

        await workspace.bootstrap()

        XCTAssertTrue(workspace.shouldPresentPersonalOnboarding)
        XCTAssertEqual(workspace.currentWorkspace?.kind, .personal)
        XCTAssertEqual(workspace.currentWorkspace?.name, "个人空间")
        XCTAssertEqual(workspace.currentWorkspace?.colorHex, "#0A84FF")
        XCTAssertFalse(context.onboardingStore.hasCompleted(actorID: context.client.actorID))

        await workspace.openPersonalWorkView(.workList)
        let updated = try await workspace.completePersonalWorkspaceOnboarding(
            name: "  Mia Studio  ",
            colorHex: "#ff9f0a"
        )

        XCTAssertEqual(updated.name, "Mia Studio")
        XCTAssertEqual(updated.colorHex, "#FF9F0A")
        XCTAssertEqual(workspace.currentWorkspace?.name, "Mia Studio")
        XCTAssertEqual(workspace.currentWorkspace?.colorHex, "#FF9F0A")
        XCTAssertEqual(workspace.personalWorkModel?.selectedProject?.name, "Mia Studio")
        XCTAssertFalse(workspace.shouldPresentPersonalOnboarding)
        XCTAssertTrue(context.onboardingStore.hasCompleted(actorID: context.client.actorID))

        let recorded = await context.client.lastWorkspaceCommand()
        let command = try XCTUnwrap(recorded)
        XCTAssertEqual(command.workspaceID, context.client.personalWorkspaceID)
        XCTAssertEqual(
            command.command,
            .updateWorkspace(name: "Mia Studio", colorHex: "#FF9F0A")
        )

        let reopened = context.workspace()
        await reopened.bootstrap()
        XCTAssertFalse(reopened.shouldPresentPersonalOnboarding)
        XCTAssertEqual(reopened.currentWorkspace?.name, "Mia Studio")
    }

    func testPersonalOnboardingSkipIsLocalActorScopedAndDoesNotWriteWorkspace() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()

        await workspace.bootstrap()
        XCTAssertTrue(workspace.shouldPresentPersonalOnboarding)

        workspace.skipPersonalWorkspaceOnboarding()

        XCTAssertFalse(workspace.shouldPresentPersonalOnboarding)
        XCTAssertTrue(context.onboardingStore.hasCompleted(actorID: context.client.actorID))
        XCTAssertFalse(context.onboardingStore.hasCompleted(actorID: "another-actor"))
        let recorded = await context.client.lastWorkspaceCommand()
        XCTAssertNil(recorded)

        let reopened = context.workspace()
        await reopened.bootstrap()
        XCTAssertFalse(reopened.shouldPresentPersonalOnboarding)

        context.onboardingStore.remove(actorID: context.client.actorID)
        let reset = context.workspace()
        await reset.bootstrap()
        XCTAssertTrue(reset.shouldPresentPersonalOnboarding)
    }

    func testPersonalOnboardingFailureAndInvalidInputDoNotPersistCompletion() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()
        XCTAssertTrue(workspace.shouldPresentPersonalOnboarding)

        do {
            _ = try await workspace.completePersonalWorkspaceOnboarding(
                name: "   ",
                colorHex: "#0A84FF"
            )
            XCTFail("Whitespace-only personal workspace names must be rejected")
        } catch {
            XCTAssertTrue(workspace.shouldPresentPersonalOnboarding)
            XCTAssertFalse(context.onboardingStore.hasCompleted(actorID: context.client.actorID))
        }

        await context.client.failNextWorkspaceCommand()
        do {
            _ = try await workspace.completePersonalWorkspaceOnboarding(
                name: "Mia Studio",
                colorHex: "#FF9F0A"
            )
            XCTFail("A failed workspace command must not complete onboarding")
        } catch {
            XCTAssertTrue(workspace.shouldPresentPersonalOnboarding)
            XCTAssertFalse(context.onboardingStore.hasCompleted(actorID: context.client.actorID))
            XCTAssertEqual(workspace.currentWorkspace?.name, "个人空间")
            XCTAssertEqual(workspace.currentWorkspace?.colorHex, "#0A84FF")
        }

        await context.client.forceConflictOnNextUpdate()
        do {
            _ = try await workspace.completePersonalWorkspaceOnboarding(
                name: "Mia Studio",
                colorHex: "#FF9F0A"
            )
            XCTFail("A version conflict must not complete onboarding")
        } catch {
            XCTAssertTrue(workspace.shouldPresentPersonalOnboarding)
            XCTAssertFalse(context.onboardingStore.hasCompleted(actorID: context.client.actorID))
        }
    }

    func testPersonalOnboardingUnchangedDefaultsCompleteWithoutRedundantCommand() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()

        _ = try await workspace.completePersonalWorkspaceOnboarding(
            name: "个人空间",
            colorHex: "#0A84FF"
        )

        let recorded = await context.client.lastWorkspaceCommand()
        XCTAssertNil(recorded)
        XCTAssertFalse(workspace.shouldPresentPersonalOnboarding)
        XCTAssertTrue(context.onboardingStore.hasCompleted(actorID: context.client.actorID))
    }

    func testPersonalOnboardingDoesNotShowForSavedTeamWorkspaceSelection() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        context.selectionStore.save(
            workspaceID: context.client.teamWorkspaceID,
            actorID: context.client.actorID
        )
        let workspace = context.workspace()

        await workspace.bootstrap()

        XCTAssertEqual(workspace.currentWorkspaceID, context.client.teamWorkspaceID)
        XCTAssertFalse(workspace.shouldPresentPersonalOnboarding)
        XCTAssertFalse(context.onboardingStore.hasCompleted(actorID: context.client.actorID))
    }

    func testReleaseEvidenceReadinessCoversPersonalHomeAndLoadedProjectTab() async throws {
        let workspaceID = "11111111-1111-4111-8111-111111111111"
        XCTAssertFalse(
            WorkspaceEvidenceReadiness.isReady(
                currentWorkspaceID: nil,
                isBootstrapping: false,
                activeModelLoaded: nil
            )
        )
        XCTAssertFalse(
            WorkspaceEvidenceReadiness.isReady(
                currentWorkspaceID: workspaceID,
                isBootstrapping: true,
                activeModelLoaded: nil
            )
        )
        XCTAssertTrue(
            WorkspaceEvidenceReadiness.isReady(
                currentWorkspaceID: workspaceID,
                isBootstrapping: false,
                activeModelLoaded: nil
            )
        )
        XCTAssertFalse(
            WorkspaceEvidenceReadiness.isReady(
                currentWorkspaceID: workspaceID,
                isBootstrapping: false,
                activeModelLoaded: false
            )
        )
        XCTAssertTrue(
            WorkspaceEvidenceReadiness.isReady(
                currentWorkspaceID: workspaceID,
                isBootstrapping: false,
                activeModelLoaded: true
            )
        )

        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        XCTAssertFalse(workspace.isReleaseEvidenceReady)
        await workspace.bootstrap()
        XCTAssertNil(workspace.activeModel)
        XCTAssertTrue(workspace.isReleaseEvidenceReady)

        await workspace.openProject(
            try XCTUnwrap(workspace.projects.first(where: { $0.id == "personal-1" })),
            behavior: .newTab
        )
        XCTAssertEqual(workspace.activeModel?.hasLoaded, true)
        XCTAssertTrue(workspace.isReleaseEvidenceReady)
    }

    func testSelectionPersistsPerActorAndMissingSavedSelectionFallsBackToPersonal() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let first = context.workspace()
        await first.bootstrap()
        let firstSwitched = await first.selectWorkspace(context.client.teamWorkspaceID)
        XCTAssertTrue(firstSwitched)
        XCTAssertEqual(
            context.selectionStore.selectedWorkspaceID(actorID: context.client.actorID),
            context.client.teamWorkspaceID
        )

        let restored = context.workspace()
        await restored.bootstrap()
        XCTAssertEqual(restored.currentWorkspaceID, context.client.teamWorkspaceID)

        context.selectionStore.save(workspaceID: "workspace-missing", actorID: context.client.actorID)
        let fallback = context.workspace()
        await fallback.bootstrap()
        XCTAssertEqual(fallback.currentWorkspaceID, context.client.personalWorkspaceID)

        let otherActorSelection = context.selectionStore.selectedWorkspaceID(actorID: "another-actor")
        XCTAssertNil(otherActorSelection)
    }

    func testSwitchingWorkspacesIsolatesProjectsTabsTasksSearchAndFilters() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()

        await workspace.openProject(
            try XCTUnwrap(workspace.projects.first(where: { $0.id == "personal-2" })),
            behavior: .newTab
        )
        let personalTab = try XCTUnwrap(workspace.activeTab)
        let personalModel = try XCTUnwrap(workspace.activeModel)
        personalModel.searchText = "personal-query"
        personalModel.filter.statuses = [.inProgress]

        let teamSelected = await workspace.selectWorkspace(context.client.teamWorkspaceID)
        XCTAssertTrue(teamSelected)
        XCTAssertEqual(workspace.currentWorkspaceID, context.client.teamWorkspaceID)
        XCTAssertEqual(workspace.projects.map(\.id), ["team-1", "team-2", "team-restricted"])
        XCTAssertEqual(workspace.activeTab?.projectID, "team-1")
        XCTAssertEqual(workspace.activeModel?.tasks.map(\.id), ["task-team-1"])
        XCTAssertFalse(workspace.tabs.contains(where: { $0.id == personalTab.id }))
        XCTAssertEqual(workspace.activeModel?.searchText, "")

        await workspace.openProject(
            try XCTUnwrap(workspace.projects.first(where: { $0.id == "team-2" })),
            behavior: .newTab
        )
        let teamModel = try XCTUnwrap(workspace.activeModel)
        let personalDraft = try XCTUnwrap(personalModel.newTaskDraft(assigneeIDs: []))
        let savedInDifferentProject = await teamModel.saveTask(personalDraft)
        XCTAssertFalse(savedInDifferentProject)
        XCTAssertEqual(teamModel.tasks.map(\.id), ["task-team-2"])
        XCTAssertNotNil(teamModel.errorMessage)
        teamModel.clearError()
        teamModel.searchText = "team-query"
        teamModel.filter.statuses = [.done]

        let personalSelected = await workspace.selectWorkspace(context.client.personalWorkspaceID)
        XCTAssertTrue(personalSelected)
        XCTAssertEqual(workspace.projects.map(\.id), ["personal-1", "personal-2"])
        XCTAssertEqual(workspace.tabs.map(\.projectID), [nil, "personal-2"])
        XCTAssertEqual(workspace.activeTab?.projectID, "personal-2")
        XCTAssertEqual(workspace.activeModel?.tasks.map(\.id), ["task-personal-2"])
        XCTAssertEqual(workspace.activeModel?.searchText, "personal-query")
        XCTAssertEqual(workspace.activeModel?.filter.statuses, [.inProgress])
        XCTAssertTrue(workspace.activeModel !== personalModel)

        let teamSelectedAgain = await workspace.selectWorkspace(context.client.teamWorkspaceID)
        XCTAssertTrue(teamSelectedAgain)
        XCTAssertEqual(workspace.activeTab?.projectID, "team-2")
        XCTAssertEqual(workspace.activeModel?.tasks.map(\.id), ["task-team-2"])
        XCTAssertEqual(workspace.activeModel?.searchText, "team-query")
        XCTAssertEqual(workspace.activeModel?.filter.statuses, [.done])
        XCTAssertTrue(workspace.activeModel !== teamModel)
    }

    func testRestrictedOrMissingPersonalTabFallsBackToPersonalHome() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        await context.client.addRestrictedPersonalProject()

        let missingTabID = UUID()
        let restrictedTabID = UUID()
        let preferencesStore = WorkspacePreferencesStore(defaults: context.defaults)
        preferencesStore.save(
            WorkspacePreferences(
                tabs: [
                    WorkspaceTabRecord(
                        id: missingTabID,
                        projectID: "personal-missing",
                        projectName: "Removed Personal Project"
                    ),
                    WorkspaceTabRecord(
                        id: restrictedTabID,
                        projectID: "personal-restricted",
                        projectName: "Restricted Personal Project"
                    ),
                ],
                activeTabID: restrictedTabID
            ),
            workspaceID: context.client.personalWorkspaceID
        )

        let workspace = context.workspace()
        await workspace.bootstrap()

        XCTAssertEqual(workspace.personalAccessibleProjects.map(\.id), ["personal-1", "personal-2"])
        XCTAssertEqual(workspace.tabs.count, 1)
        XCTAssertEqual(workspace.activeTab?.state, .launcher)
        XCTAssertNil(workspace.activeTab?.projectID)
        XCTAssertNil(workspace.activeModel)
        XCTAssertFalse(workspace.tabs.contains(where: { $0.projectID == "personal-missing" }))
        XCTAssertFalse(workspace.tabs.contains(where: { $0.projectID == "personal-restricted" }))
    }

    func testPersonalWorkspaceWithoutAccessibleProjectsShowsLauncher() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        await context.client.restrictAllPersonalProjects()

        let workspace = context.workspace()
        await workspace.bootstrap()

        XCTAssertTrue(workspace.personalAccessibleProjects.isEmpty)
        XCTAssertEqual(workspace.activeTab?.state, .launcher)
        XCTAssertNil(workspace.personalWorkViewSelection)
        await workspace.openPersonalWorkView(.calendar)
        XCTAssertEqual(workspace.activeTab?.state, .launcher)
        XCTAssertEqual(workspace.tabs.count, 1)
        XCTAssertEqual(workspace.pendingPersonalViewMode, .calendar)
        XCTAssertEqual(workspace.personalWorkViewSelection, .calendar)
    }

    func testPersonalWorkViewFromHomeDoesNotOpenProjectUntilExplicitSelection() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()
        XCTAssertEqual(workspace.activeTab?.state, .launcher)
        XCTAssertNil(workspace.personalWorkViewSelection)

        await workspace.openPersonalWorkView(.calendar)

        XCTAssertEqual(workspace.activeTab?.state, .launcher)
        XCTAssertNil(workspace.activeTab?.projectID)
        XCTAssertEqual(workspace.tabs.count, 1)
        XCTAssertNil(workspace.activeModel)
        XCTAssertEqual(workspace.pendingPersonalViewMode, .calendar)

        let project = try XCTUnwrap(workspace.personalAccessibleProjects.first(where: { $0.id == "personal-2" }))
        await workspace.openProject(project, behavior: .currentTab)

        XCTAssertEqual(workspace.activeTab?.projectID, "personal-2")
        XCTAssertEqual(workspace.activeModel?.viewMode, .calendar)
        XCTAssertNil(workspace.pendingPersonalViewMode)
    }

    func testPersonalWorkViewLoadsAggregateSnapshotsWithoutOpeningProject() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()

        await workspace.openPersonalWorkView(.peopleSchedule)

        XCTAssertEqual(workspace.activeTab?.state, .launcher)
        XCTAssertNil(workspace.activeTab?.projectID)
        XCTAssertEqual(workspace.tabs.count, 1)
        XCTAssertEqual(workspace.pendingPersonalViewMode, .peopleSchedule)
        XCTAssertEqual(workspace.personalWorkSnapshots.map(\.project.id), ["personal-1", "personal-2"])
        XCTAssertEqual(
            workspace.personalWorkSnapshots.flatMap(\.tasks).map(\.id).sorted(),
            ["task-personal-1", "task-personal-2"]
        )
        XCTAssertFalse(workspace.isLoadingPersonalWork)
        XCTAssertNil(workspace.personalWorkLoadMessage)
        let aggregate = try XCTUnwrap(workspace.personalWorkModel)
        XCTAssertTrue(aggregate.isReadOnlyAggregate)
        XCTAssertEqual(aggregate.viewMode, .peopleSchedule)
        XCTAssertEqual(aggregate.selectedProject?.name, "个人空间")
        XCTAssertEqual(
            aggregate.tasks.map(\.id).sorted(),
            ["task-personal-1", "task-personal-2"]
        )
        XCTAssertEqual(
            Set(aggregate.workItems.map(\.id.projectID)),
            Set(["personal-1", "personal-2"])
        )
        XCTAssertEqual(
            Set(aggregate.workItems.map(\.source.displayName)),
            Set(["Personal One", "Personal Two"])
        )
        XCTAssertNotNil(workspace.personalWorkListSession)

        let firstProjectCalls = await context.client.snapshotCallCount(projectID: "personal-1")
        let secondProjectCalls = await context.client.snapshotCallCount(projectID: "personal-2")
        XCTAssertEqual(firstProjectCalls, 1)
        XCTAssertEqual(secondProjectCalls, 1)

        await workspace.openPersonalWorkView(.board)

        XCTAssertEqual(workspace.pendingPersonalViewMode, .board)
        XCTAssertEqual(workspace.personalWorkModel?.viewMode, .board)
        XCTAssertEqual(workspace.activeTab?.state, .launcher)
        let cachedFirstProjectCalls = await context.client.snapshotCallCount(projectID: "personal-1")
        let cachedSecondProjectCalls = await context.client.snapshotCallCount(projectID: "personal-2")
        XCTAssertEqual(cachedFirstProjectCalls, 1)
        XCTAssertEqual(cachedSecondProjectCalls, 1)
    }

    func testPersonalWorkAggregateKeepsOnlyWorkspaceProjectMembersAsPeople() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()

        await workspace.openPersonalWorkView(.peopleSchedule)

        let aggregate = try XCTUnwrap(workspace.personalWorkModel)
        XCTAssertEqual(aggregate.people.map(\.id), [context.client.actorID])
        XCTAssertEqual(
            aggregate.runtimeScheduleRows().compactMap(\.person).map(\.id),
            [context.client.actorID]
        )
        XCTAssertFalse(aggregate.people.contains(where: { $0.id == "user-noah" }))
    }

    func testAggregateProjectionDropsPeopleOutsideProjectMembership() {
        let project = ProjectSummary(
            id: "project-personal",
            name: "Personal",
            code: "PERSONAL",
            colorHex: "#0A84FF",
            timeZone: "Asia/Shanghai",
            memberIDs: ["person-mia"],
            revision: 1,
            workspaceID: "workspace-personal",
            role: .admin
        )
        let snapshot = ProjectSnapshot(
            project: project,
            people: Fixture.people,
            tasks: [],
            audit: []
        )
        let model = AppModel(
            client: FakeKshiftClient(
                projects: [project],
                snapshots: [project.id: snapshot]
            ),
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            workspaceID: "workspace-personal",
            tabID: UUID()
        )

        model.applyWorkspaceAggregate(
            workspaceID: "workspace-personal",
            workspaceName: "个人空间",
            workspaceColorHex: "#0A84FF",
            projects: [project],
            snapshots: [snapshot],
            viewMode: .peopleSchedule,
            isLoading: false
        )

        XCTAssertEqual(model.people.map(\.id), ["person-mia"])
        XCTAssertEqual(model.columns.compactMap(\.person).map(\.id), ["person-mia"])
    }

    func testPersonalWorkViewPartialFailureKeepsLoadedProjectsAndRetries() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()
        await context.client.setSnapshotFailure(projectID: "personal-2", failing: true)

        await workspace.openPersonalWorkView(.workList)

        XCTAssertEqual(workspace.personalWorkSnapshots.map(\.project.id), ["personal-1"])
        XCTAssertTrue(workspace.personalWorkLoadMessage?.contains("部分项目未加载") == true)
        XCTAssertFalse(workspace.isLoadingPersonalWork)
        XCTAssertEqual(workspace.personalWorkModel?.tasks.map(\.id), ["task-personal-1"])
        XCTAssertEqual(workspace.activeTab?.state, .launcher)

        await context.client.setSnapshotFailure(projectID: "personal-2", failing: false)
        await workspace.loadPersonalWorkSnapshots(force: true)

        XCTAssertEqual(workspace.personalWorkSnapshots.map(\.project.id), ["personal-1", "personal-2"])
        XCTAssertEqual(workspace.personalWorkModel?.tasks.count, 2)
        XCTAssertNil(workspace.personalWorkLoadMessage)
        XCTAssertFalse(workspace.isLoadingPersonalWork)
    }

    func testPersonalWorkViewAllFailuresAndWorkspaceSwitchClearSnapshots() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()
        await context.client.setSnapshotFailure(projectID: "personal-1", failing: true)
        await context.client.setSnapshotFailure(projectID: "personal-2", failing: true)

        await workspace.openPersonalWorkView(.calendar)

        XCTAssertTrue(workspace.personalWorkSnapshots.isEmpty)
        XCTAssertTrue(workspace.personalWorkLoadMessage?.contains("无法加载个人空间详情") == true)
        XCTAssertFalse(workspace.isLoadingPersonalWork)
        XCTAssertEqual(workspace.personalWorkModel?.tasks, [])
        XCTAssertEqual(workspace.personalWorkModel?.viewMode, .calendar)
        XCTAssertEqual(workspace.activeTab?.state, .launcher)

        await context.client.setSnapshotFailure(projectID: "personal-1", failing: false)
        await context.client.setSnapshotFailure(projectID: "personal-2", failing: false)
        await workspace.loadPersonalWorkSnapshots(force: true)
        XCTAssertEqual(workspace.personalWorkSnapshots.count, 2)
        XCTAssertEqual(workspace.personalWorkModel?.tasks.count, 2)

        let switched = await workspace.selectWorkspace(context.client.teamWorkspaceID)
        XCTAssertTrue(switched)
        XCTAssertTrue(workspace.personalWorkSnapshots.isEmpty)
        XCTAssertNil(workspace.personalWorkLoadMessage)
        XCTAssertFalse(workspace.isLoadingPersonalWork)
        XCTAssertNil(workspace.pendingPersonalViewMode)
        XCTAssertNil(workspace.personalWorkModel)
        XCTAssertNil(workspace.personalWorkListSession)
    }

    func testPersonalWorkViewPermissionRevocationClearsStaleSnapshots() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()

        await workspace.openPersonalWorkView(.calendar)
        XCTAssertEqual(workspace.personalWorkSnapshots.count, 2)

        await context.client.restrictAllPersonalProjects()
        await workspace.refreshProjects(refreshGitHub: false)

        XCTAssertTrue(workspace.personalAccessibleProjects.isEmpty)
        XCTAssertTrue(workspace.personalWorkSnapshots.isEmpty)
        XCTAssertNil(workspace.personalWorkLoadMessage)
        XCTAssertFalse(workspace.isLoadingPersonalWork)
        XCTAssertEqual(workspace.personalWorkModel?.tasks, [])
        XCTAssertEqual(workspace.pendingPersonalViewMode, .calendar)
        XCTAssertEqual(workspace.activeTab?.state, .launcher)
        XCTAssertEqual(workspace.tabs.count, 1)
    }

    func testPersonalWorkAggregateBlocksWritesAndPreservesTaskProjectOwnership() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()
        await workspace.openPersonalWorkView(.board)

        let aggregate = try XCTUnwrap(workspace.personalWorkModel)
        let task = try XCTUnwrap(aggregate.tasks.first(where: { $0.id == "task-personal-1" }))
        let originalTasks = aggregate.tasks
        let editDraft = aggregate.editDraft(for: task)

        XCTAssertTrue(aggregate.isReadOnlyAggregate)
        XCTAssertNil(aggregate.newTaskDraft(assigneeIDs: [], date: aggregate.selectedDate))
        let saved = await aggregate.saveTask(editDraft)
        let deleted = await aggregate.deleteTask(task)
        XCTAssertFalse(saved)
        XCTAssertFalse(deleted)
        await aggregate.setStatus(task, to: .done)
        await aggregate.toggleDone(task)

        XCTAssertEqual(aggregate.tasks, originalTasks)
        XCTAssertNil(aggregate.editorDraft)
        XCTAssertNil(aggregate.taskPendingDeletion)
        XCTAssertNil(aggregate.errorMessage)
        XCTAssertEqual(
            aggregate.workItems.first(where: { $0.id.objectID == task.id })?.id.projectID,
            "personal-1"
        )
        XCTAssertEqual(
            aggregate.workItems.first(where: { $0.id.objectID == task.id })?.source.displayName,
            "Personal One"
        )
    }

    func testPersonalWorkViewChangesOnlyCurrentProjectModeWithoutSwitchingProjects() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()
        let first = try XCTUnwrap(workspace.personalAccessibleProjects.first(where: { $0.id == "personal-1" }))
        let second = try XCTUnwrap(workspace.personalAccessibleProjects.first(where: { $0.id == "personal-2" }))
        await workspace.openProject(first, behavior: .currentTab)
        await workspace.openProject(second, behavior: .newTab)
        let activeTabID = workspace.activeTabID
        let tabIDs = workspace.tabs.map(\.id)
        workspace.activeModel?.viewMode = .board

        await workspace.openPersonalWorkView(.calendar)

        XCTAssertEqual(workspace.activeTabID, activeTabID)
        XCTAssertEqual(workspace.activeTab?.projectID, "personal-2")
        XCTAssertEqual(workspace.activeModel?.viewMode, .calendar)
        XCTAssertEqual(workspace.tabs.map(\.id), tabIDs)
        XCTAssertEqual(workspace.tabs.map(\.projectID), ["personal-1", "personal-2"])
    }

    func testLegacyPersonalProjectTabMigratesToInactiveHomeOnce() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let personalProjectTabID = UUID()
        let store = WorkspacePreferencesStore(defaults: context.defaults)
        store.save(
            WorkspacePreferences(
                tabs: [
                    WorkspaceTabRecord(
                        id: personalProjectTabID,
                        projectID: "personal-1",
                        projectName: "Personal One"
                    ),
                ],
                activeTabID: personalProjectTabID
            ),
            workspaceID: context.client.personalWorkspaceID
        )

        let workspace = context.workspace()
        await workspace.bootstrap()

        XCTAssertEqual(workspace.tabs.count, 2)
        XCTAssertEqual(workspace.tabs.filter { $0.state == .launcher }.count, 1)
        XCTAssertEqual(workspace.activeTab?.state, .launcher)
        XCTAssertNotEqual(workspace.activeTab?.id, personalProjectTabID)
        XCTAssertTrue(workspace.tabs.contains(where: { $0.id == personalProjectTabID && $0.projectID == "personal-1" }))
        XCTAssertEqual(store.load(workspaceID: context.client.personalWorkspaceID)?.personalHomeVersion, 1)

        let relaunched = context.workspace()
        await relaunched.bootstrap()
        XCTAssertEqual(relaunched.tabs.count, 2)
        XCTAssertEqual(relaunched.tabs.filter { $0.state == .launcher }.count, 1)
        XCTAssertEqual(relaunched.activeTab?.state, .launcher)
        XCTAssertTrue(relaunched.tabs.contains(where: { $0.id == personalProjectTabID && $0.projectID == "personal-1" }))
    }

    func testUnsavedDraftRequiresConfirmationAndSurvivesWorkspaceRoundTrip() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()
        let personalProject = try XCTUnwrap(workspace.personalAccessibleProjects.first(where: { $0.id == "personal-1" }))
        await workspace.openProject(personalProject, behavior: .currentTab)
        let personalModel = try XCTUnwrap(workspace.activeModel)
        personalModel.editorDraft = TaskDraft(
            projectID: "personal-1",
            title: "Unsaved draft",
            assigneeIDs: [],
            dueDate: Date()
        )

        let switched = await workspace.selectWorkspace(context.client.teamWorkspaceID)
        XCTAssertFalse(switched)
        XCTAssertEqual(workspace.currentWorkspaceID, context.client.personalWorkspaceID)
        XCTAssertEqual(workspace.pendingWorkspaceSwitchID, context.client.teamWorkspaceID)
        XCTAssertEqual(workspace.activeModel?.editorDraft?.title, "Unsaved draft")

        let performSwitch = try XCTUnwrap(workspace.takePendingWorkspaceSwitch())
        // The prompt resets its binding immediately after invoking the action.
        workspace.cancelPendingWorkspaceSwitch()
        XCTAssertNil(workspace.takePendingWorkspaceSwitch())
        await performSwitch()
        XCTAssertEqual(workspace.currentWorkspaceID, context.client.teamWorkspaceID)
        XCTAssertNil(workspace.pendingWorkspaceSwitchID)
        XCTAssertEqual(workspace.activeModel?.tasks.map(\.id), ["task-team-1"])

        let returnedToPersonal = await workspace.selectWorkspace(context.client.personalWorkspaceID)
        XCTAssertTrue(returnedToPersonal)
        XCTAssertEqual(workspace.activeTab?.projectID, "personal-1")
        XCTAssertEqual(workspace.activeModel?.editorDraft?.title, "Unsaved draft")
    }

    func testWorkspacePermissionRevocationClearsStateAndFallsBackToPersonal() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()
        let selected = await workspace.selectWorkspace(context.client.teamWorkspaceID)
        XCTAssertTrue(selected)
        XCTAssertEqual(workspace.activeModel?.tasks.map(\.id), ["task-team-1"])

        await context.client.revokeAccess(to: context.client.teamWorkspaceID)
        await workspace.refreshProjects()

        XCTAssertEqual(workspace.currentWorkspaceID, context.client.personalWorkspaceID)
        XCTAssertEqual(workspace.projects.map(\.id), ["personal-1", "personal-2"])
        XCTAssertEqual(workspace.tabs.count, 1)
        XCTAssertEqual(workspace.activeTab?.state, .launcher)
        XCTAssertNil(workspace.activeTab?.projectID)
        XCTAssertNil(workspace.activeModel)
        XCTAssertFalse(workspace.tabs.contains(where: { $0.projectID?.hasPrefix("team-") == true }))
        XCTAssertTrue(workspace.errorMessage?.contains("撤销") == true || workspace.errorMessage?.contains("拒绝") == true)
    }

    func testRestrictedProjectShowsServerDenialWithoutTaskContent() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()
        let selected = await workspace.selectWorkspace(context.client.teamWorkspaceID)
        XCTAssertTrue(selected)

        let restricted = try XCTUnwrap(workspace.projects.first(where: { $0.id == "team-restricted" }))
        XCTAssertTrue(workspace.isProjectRestricted(restricted))
        await workspace.openProject(restricted)

        XCTAssertEqual(workspace.activeTab?.state.title, "未加入项目")
        guard case let .restricted(message) = workspace.activeTab?.state else {
            return XCTFail("Expected restricted tab state")
        }
        XCTAssertTrue(message.contains("未加入项目"))
        XCTAssertTrue(message.contains("权限不足"))
        XCTAssertNil(workspace.activeModel)
    }

    func testCreateTeamWorkspaceUsesTypedCommandAndSelectsAuthoritativeWorkspace() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()

        let created = try await workspace.createTeamWorkspace(
            name: "Design Review",
            colorHex: "#aabbcc"
        )

        XCTAssertEqual(created.name, "Design Review")
        XCTAssertEqual(created.colorHex, "#AABBCC")
        XCTAssertEqual(created.role, .owner)
        XCTAssertEqual(workspace.currentWorkspaceID, created.id)
        XCTAssertEqual(workspace.projects, [])
        XCTAssertEqual(workspace.activeTab?.state, .launcher)

        let recordedCommand = await context.client.lastWorkspaceCommand()
        let command = try XCTUnwrap(recordedCommand)
        XCTAssertEqual(command.workspaceID, created.id)
        XCTAssertNil(command.expectedWorkspaceVersion)
        guard case let .createWorkspace(name, colorHex) = command.command else {
            return XCTFail("Expected createWorkspace typed command")
        }
        XCTAssertEqual(name, "Design Review")
        XCTAssertEqual(colorHex, "#AABBCC")

        await context.client.failNextWorkspaceCommand()
        let currentBeforeFailure = workspace.currentWorkspaceID
        do {
            _ = try await workspace.createTeamWorkspace(name: "Broken", colorHex: "#123456")
            XCTFail("Expected server failure")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("输入无效") || error.localizedDescription.contains("失败"))
        }
        XCTAssertEqual(workspace.currentWorkspaceID, currentBeforeFailure)
    }

    func testLegacyClientFallbackDoesNotClearProjects() async throws {
        let client = LegacyOnlyClient()
        let suiteName = "WorkspaceIsolationLegacy.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = makeModel(client: client, defaults: defaults)

        await model.bootstrap()

        XCTAssertEqual(model.workspaces.count, 1)
        XCTAssertTrue(model.workspaces[0].isLegacyCompatibility)
        XCTAssertTrue(model.currentWorkspace?.isLegacyCompatibility == true)
        XCTAssertEqual(model.projects.map(\.id), ["personal-1", "personal-2"])
        XCTAssertEqual(model.activeTab?.projectID, "personal-1")
        XCTAssertEqual(model.activeModel?.tasks.map(\.id), ["task-personal-1"])
    }

    func testCompactWorkspaceShowsCurrentMemberAndProtectsTheOnlyOwner() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()
        await workspace.switchWorkspaceForManagement(context.client.teamWorkspaceID)
        let management = WorkspaceManagementModel(workspace: workspace)
        await management.load(includeCandidates: false)
        XCTAssertTrue(management.candidates.isEmpty)
        let owner = try XCTUnwrap(management.snapshot?.memberSummaries.first { $0.role == .owner })
        XCTAssertEqual(management.memberName(owner), "Mia Chen（我）")
        let missing = WorkspaceMemberSummary(userID: owner.userID, displayName: "用户 \(owner.userID)", role: .owner)
        XCTAssertEqual(management.memberName(missing), "我")
        XCTAssertTrue(management.isSoleOwner(owner))
        XCTAssertTrue(management.selectableMemberRoles(owner).isEmpty)
        XCTAssertFalse(management.canRemove(owner))
        management.requestRoleChange(owner, to: .guest)
        management.requestRemoval(owner)
        XCTAssertNil(management.pendingRoleChange)
        XCTAssertNil(management.memberPendingRemoval)
        let other = try XCTUnwrap(management.snapshot?.memberSummaries.first { $0.role == .admin })
        XCTAssertTrue(management.canRemove(other))
        management.requestRoleChange(other, to: .owner)
        await management.confirmRoleChange()
        XCTAssertFalse(management.isSoleOwner(owner))
        XCTAssertTrue(management.canRemove(owner))
    }

    func testCompactWorkspaceEditsAreExplicitAndInvitesResetOnOpen() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()
        await workspace.switchWorkspaceForManagement(context.client.teamWorkspaceID)
        let management = WorkspaceManagementModel(workspace: workspace)
        await management.load(includeCandidates: false)
        XCTAssertFalse(management.canSaveGeneral)
        management.nameDraft = "  "
        XCTAssertFalse(management.canSaveGeneral)
        management.nameDraft = "Release Team"
        XCTAssertTrue(management.canSaveGeneral)
        management.cancelGeneralEdits()
        XCTAssertFalse(management.canSaveGeneral)
        management.colorDraft = "#FF9F0A"
        XCTAssertTrue(management.canSaveGeneral)
        await management.saveGeneral()
        XCTAssertEqual(management.snapshot?.workspace.colorHex, "#FF9F0A")
        XCTAssertFalse(management.canSaveGeneral)
        management.prepareInvitation()
        await management.loadCandidates()
        let candidate = try XCTUnwrap(management.candidates.first)
        management.selectCandidate(candidate)
        management.selectedCandidateRole = .admin
        management.candidateQuery = candidate.displayName
        management.prepareInvitation()
        XCTAssertNil(management.selectedCandidateID)
        XCTAssertEqual(management.selectedCandidateRole, .member)
        XCTAssertTrue(management.candidateQuery.isEmpty)
        XCTAssertTrue(management.candidates.isEmpty)
    }

    func testManagementGeneralDraftStateTracksAuthoritativeSnapshotAndResets() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()
        let management = WorkspaceManagementModel(workspace: workspace)
        await management.load()

        let snapshot = try XCTUnwrap(management.snapshot)
        XCTAssertFalse(management.hasUnsavedGeneralChanges)
        XCTAssertFalse(management.hasEditedGeneral)

        management.nameDraft = "Mia Studio"
        management.markGeneralEdited()
        XCTAssertTrue(management.hasUnsavedGeneralChanges)
        XCTAssertTrue(management.hasEditedGeneral)

        management.cancelGeneralEdits()

        XCTAssertEqual(management.nameDraft, snapshot.workspace.name)
        XCTAssertEqual(management.colorDraft, snapshot.workspace.colorHex)
        XCTAssertFalse(management.hasUnsavedGeneralChanges)
        XCTAssertFalse(management.hasEditedGeneral)
        XCTAssertNil(management.errorMessage)
        XCTAssertNil(management.successMessage)
    }

    func testPersonalManagementCanSwitchToTeamAndInviteCandidate() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()

        let personalManagement = WorkspaceManagementModel(workspace: workspace)
        await personalManagement.load()
        XCTAssertEqual(
            personalManagement.manageableTeamWorkspaces.map(\.id),
            [context.client.teamWorkspaceID]
        )
        XCTAssertEqual(personalManagement.candidateEmptyMessage, "当前没有可邀请的成员。")
        personalManagement.candidateQuery = "missing"
        XCTAssertTrue(personalManagement.candidateEmptyMessage.contains("missing"))

        await workspace.switchWorkspaceForManagement(context.client.teamWorkspaceID)

        XCTAssertEqual(workspace.currentWorkspaceID, context.client.teamWorkspaceID)
        XCTAssertEqual(workspace.activeTab?.utilityKind, .workspaceManagement)
        XCTAssertNotNil(workspace.activeTab?.utilityKind)
        XCTAssertEqual(workspace.activeTab?.projectID, nil)

        let management = WorkspaceManagementModel(workspace: workspace)
        await management.load()
        XCTAssertTrue(management.canManageMembers)
        let candidate = try XCTUnwrap(
            management.candidates.first(where: { $0.id == "user-ada" })
        )
        management.selectCandidate(candidate)
        management.selectedCandidateRole = .guest
        XCTAssertEqual(management.selectedCandidateName, "Ada Lin")

        await management.addSelectedCandidate()

        XCTAssertTrue(
            management.snapshot?.members.contains(where: {
                $0.userID == "user-ada" && $0.role == .guest
            }) == true
        )
        XCTAssertNil(management.selectedCandidateID)
        XCTAssertTrue(management.successMessage?.contains("Ada Lin") == true)
    }

    func testManagementTeamSwitchResumesAfterDraftSwitchConfirmation() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()
        let personalProject = try XCTUnwrap(
            workspace.personalAccessibleProjects.first(where: { $0.id == "personal-1" })
        )
        await workspace.openProject(personalProject, behavior: .currentTab)
        let personalModel = try XCTUnwrap(workspace.activeModel)
        personalModel.editorDraft = TaskDraft(
            projectID: "personal-1",
            title: "Unsaved draft",
            assigneeIDs: [],
            dueDate: Date()
        )

        await workspace.switchWorkspaceForManagement(context.client.teamWorkspaceID)

        XCTAssertEqual(workspace.currentWorkspaceID, context.client.personalWorkspaceID)
        XCTAssertEqual(workspace.pendingWorkspaceSwitchID, context.client.teamWorkspaceID)

        let performSwitch = try XCTUnwrap(workspace.takePendingWorkspaceSwitch())
        // The prompt resets its binding immediately after invoking the action.
        workspace.cancelPendingWorkspaceSwitch()
        XCTAssertNil(workspace.takePendingWorkspaceSwitch())
        await performSwitch()

        XCTAssertEqual(workspace.currentWorkspaceID, context.client.teamWorkspaceID)
        XCTAssertEqual(workspace.activeTab?.utilityKind, .workspaceManagement)
        XCTAssertNil(workspace.activeTab?.projectID)
    }

    func testManagementModelConflictRefreshesAndKeepsExplicitVersionError() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()
        let selected = await workspace.selectWorkspace(context.client.teamWorkspaceID)
        XCTAssertTrue(selected)
        let management = WorkspaceManagementModel(workspace: workspace)

        await management.load()
        XCTAssertTrue(management.canEditGeneral)
        XCTAssertTrue(management.canManageMembers)
        XCTAssertTrue(management.candidates.contains(where: { $0.id == "user-ada" }))

        await context.client.forceConflictOnNextUpdate()
        management.nameDraft = "Renamed"
        management.markGeneralEdited()
        await management.saveGeneral()

        XCTAssertTrue(management.errorMessage?.contains("版本冲突") == true)
        XCTAssertTrue(management.errorMessage?.contains("3") == true)
        XCTAssertEqual(management.snapshot?.workspace.version, 3)
        XCTAssertEqual(management.snapshot?.workspace.name, "Launch Team")
    }

    func testManagementModelReadOnlyAndErrorCopy() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()
        let selectedReadOnly = await workspace.selectWorkspace(context.client.readOnlyWorkspaceID)
        XCTAssertTrue(selectedReadOnly)
        let management = WorkspaceManagementModel(workspace: workspace)
        await management.load()

        XCTAssertFalse(management.canEditGeneral)
        XCTAssertFalse(management.canManageMembers)
        XCTAssertEqual(management.snapshot?.actorRole, .member)
        XCTAssertTrue(management.snapshot?.members.isEmpty == true)

        let activeTask = KshiftClientError.remote(
            KshiftRemoteError(
                code: "failed_precondition",
                message: "member still has active tasks"
            )
        )
        XCTAssertTrue(WorkspaceManagementModel.userFacingMessage(for: activeTask).contains("活跃任务"))
        let lastOwner = KshiftClientError.remote(
            KshiftRemoteError(
                code: "failed_precondition",
                message: "workspace must keep at least one owner"
            )
        )
        XCTAssertTrue(WorkspaceManagementModel.userFacingMessage(for: lastOwner).contains("所有者"))
        let denied = KshiftClientError.remote(
            KshiftRemoteError(code: "permission_denied", message: "not allowed")
        )
        XCTAssertTrue(WorkspaceManagementModel.userFacingMessage(for: denied).contains("权限不足"))
    }

    func testMemberConfirmationActionsUsePresentedTargetAfterDialogDismissal() async throws {
        let context = makeContext()
        defer { context.cleanup() }
        let workspace = context.workspace()
        await workspace.bootstrap()
        let selected = await workspace.selectWorkspace(context.client.teamWorkspaceID)
        XCTAssertTrue(selected)
        let management = WorkspaceManagementModel(workspace: workspace)
        await management.load()

        let noah = try XCTUnwrap(
            management.snapshot?.memberSummaries.first(where: { $0.userID == "user-noah" })
        )
        management.requestRoleChange(noah, to: .guest)
        let change = try XCTUnwrap(management.pendingRoleChange)
        // SwiftUI clears the presentation state when the confirmation dialog dismisses.
        management.pendingRoleChange = nil
        await management.confirmRoleChange(change)
        XCTAssertEqual(
            management.snapshot?.members.first(where: { $0.userID == "user-noah" })?.role,
            .guest
        )

        let updated = try XCTUnwrap(
            management.snapshot?.memberSummaries.first(where: { $0.userID == "user-noah" })
        )
        management.requestRemoval(updated)
        let target = try XCTUnwrap(management.memberPendingRemoval)
        management.memberPendingRemoval = nil
        await management.confirmRemoval(target)
        XCTAssertFalse(
            management.snapshot?.members.contains(where: { $0.userID == "user-noah" }) ?? true
        )
    }

    private func makeContext() -> WorkspaceIsolationContext {
        let suiteName = "WorkspaceIsolationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return WorkspaceIsolationContext(suiteName: suiteName, defaults: defaults)
    }

    private func makeModel(
        client: any KshiftClientProtocol,
        defaults: UserDefaults
    ) -> WorkspaceModel {
        let plannerStore = PlannerViewPreferencesStore(defaults: defaults)
        return WorkspaceModel(
            client: client,
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            scopedTabModelFactory: { workspaceID, tabID, projectID in
                AppModel(
                    client: client,
                    platform: KshiftNoopPlatformCapabilities(platform: .macOS),
                    workspaceID: workspaceID,
                    tabID: tabID,
                    preferencesStore: plannerStore
                )
            },
            preferencesStore: WorkspacePreferencesStore(defaults: defaults),
            selectionStore: WorkspaceSelectionStore(defaults: defaults),
            onboardingStore: WorkspaceOnboardingStore(defaults: defaults),
            guideStore: WorkspaceGuideStore(defaults: defaults),
            workListPreferencesStore: WorkListPreferencesStore(defaults: defaults),
            gitHubImportBoundary: DemoGitHubImportBoundary(mode: .unauthorized)
        )
    }
}

@MainActor
private struct WorkspaceIsolationContext {
    let suiteName: String
    let defaults: UserDefaults
    let client: MultiWorkspaceFakeClient
    let selectionStore: WorkspaceSelectionStore
    let onboardingStore: WorkspaceOnboardingStore
    let guideStore: WorkspaceGuideStore

    init(suiteName: String, defaults: UserDefaults) {
        self.suiteName = suiteName
        self.defaults = defaults
        self.client = MultiWorkspaceFakeClient()
        self.selectionStore = WorkspaceSelectionStore(defaults: defaults)
        self.onboardingStore = WorkspaceOnboardingStore(defaults: defaults)
        self.guideStore = WorkspaceGuideStore(defaults: defaults)
    }

    func workspace() -> WorkspaceModel {
        let plannerStore = PlannerViewPreferencesStore(defaults: defaults)
        return WorkspaceModel(
            client: client,
            platform: KshiftNoopPlatformCapabilities(platform: .macOS),
            scopedTabModelFactory: { workspaceID, tabID, projectID in
                AppModel(
                    client: client,
                    platform: KshiftNoopPlatformCapabilities(platform: .macOS),
                    workspaceID: workspaceID,
                    tabID: tabID,
                    preferencesStore: plannerStore
                )
            },
            preferencesStore: WorkspacePreferencesStore(defaults: defaults),
            selectionStore: selectionStore,
            onboardingStore: onboardingStore,
            guideStore: guideStore,
            workListPreferencesStore: WorkListPreferencesStore(defaults: defaults),
            gitHubImportBoundary: DemoGitHubImportBoundary(mode: .unauthorized)
        )
    }

    func cleanup() {
        defaults.removePersistentDomain(forName: suiteName)
    }
}

private actor MultiWorkspaceFakeClient: KshiftClientProtocol {
    nonisolated let actorID = "actor-mia"
    let personalWorkspaceID = "workspace-personal"
    let teamWorkspaceID = "workspace-team"
    let readOnlyWorkspaceID = "workspace-readonly"

    private var workspaceValues: [Workspace]
    private var projectsByWorkspace: [String: [ProjectSummary]]
    private var snapshots: [String: ProjectSnapshot]
    private var membersByWorkspace: [String: [WorkspaceMember]]
    private var users: [WorkspaceUserSummary]
    private var revokedWorkspaceIDs: Set<String> = []
    private var recordedCommands: [WorkspaceCommandRequest] = []
    private var conflictNextUpdate = false
    private var failNextCommand = false
    private var failingSnapshotProjectIDs: Set<String> = []
    private var snapshotCallCounts: [String: Int] = [:]

    init() {
        let personal = Workspace(
            id: personalWorkspaceID,
            name: "个人空间",
            kind: .personal,
            colorHex: "#0A84FF",
            version: 1,
            role: .owner
        )
        let team = Workspace(
            id: teamWorkspaceID,
            name: "Launch Team",
            kind: .team,
            colorHex: "#5E5CE6",
            version: 3,
            role: .owner
        )
        let readOnly = Workspace(
            id: readOnlyWorkspaceID,
            name: "Review Room",
            kind: .team,
            colorHex: "#30D158",
            version: 1,
            role: .member
        )
        workspaceValues = [team, personal, readOnly]
        membersByWorkspace = [
            personalWorkspaceID: [WorkspaceMember(userID: actorID, role: .owner)],
            teamWorkspaceID: [
                WorkspaceMember(userID: actorID, role: .owner),
                WorkspaceMember(userID: "user-noah", role: .admin),
            ],
            readOnlyWorkspaceID: [
                WorkspaceMember(userID: actorID, role: .member),
                WorkspaceMember(userID: "user-mia", role: .owner),
            ],
        ]
        users = [
            WorkspaceUserSummary(id: actorID, displayName: "Mia Chen"),
            WorkspaceUserSummary(id: "user-noah", displayName: "Noah Li"),
            WorkspaceUserSummary(id: "user-ada", displayName: "Ada Lin"),
        ]

        let personalProjects = [
            Self.makeProject(id: "personal-1", workspaceID: personalWorkspaceID, name: "Personal One", role: .admin),
            Self.makeProject(id: "personal-2", workspaceID: personalWorkspaceID, name: "Personal Two", role: .admin),
        ]
        let teamProjects = [
            Self.makeProject(id: "team-1", workspaceID: teamWorkspaceID, name: "Team One", role: .admin),
            Self.makeProject(id: "team-2", workspaceID: teamWorkspaceID, name: "Team Two", role: .editor),
            Self.makeProject(id: "team-restricted", workspaceID: teamWorkspaceID, name: "Team Restricted", role: nil),
        ]
        let readOnlyProjects = [
            Self.makeProject(id: "review-1", workspaceID: readOnlyWorkspaceID, name: "Review Project", role: .viewer),
        ]
        projectsByWorkspace = [
            personalWorkspaceID: personalProjects,
            teamWorkspaceID: teamProjects,
            readOnlyWorkspaceID: readOnlyProjects,
        ]
        var snapshotValues: [String: ProjectSnapshot] = [:]
        for project in personalProjects + teamProjects + readOnlyProjects {
            snapshotValues[project.id] = Self.makeSnapshot(project, actorID: self.actorID)
        }
        snapshots = snapshotValues
    }

    private static func makeProject(
        id: String,
        workspaceID: String,
        name: String,
        role: ProjectRole?
    ) -> ProjectSummary {
        ProjectSummary(
            id: id,
            name: name,
            code: id.uppercased(),
            colorHex: "#0A84FF",
            timeZone: "Asia/Shanghai",
            memberIDs: role == nil ? [] : ["actor-mia"],
            revision: 1,
            workspaceID: workspaceID,
            role: role
        )
    }

    private static func makeSnapshot(_ project: ProjectSummary, actorID: String) -> ProjectSnapshot {
        let memberIDs = Set(project.memberIDs)
        let people = memberIDs.contains(actorID)
            ? [
                Person(
                    id: actorID,
                    name: "Mia Chen",
                    initials: "MC",
                    colorHex: "#0A84FF",
                    role: .editor
                ),
            ]
            : []
        let task = Fixture.task(
            id: "task-\(project.id)",
            projectID: project.id,
            title: "Task \(project.name)",
            status: project.id == "personal-2" ? .inProgress : .todo,
            assigneeIDs: memberIDs.contains(actorID) ? [actorID] : []
        )
        return ProjectSnapshot(
            project: project,
            people: people,
            tasks: project.role == nil ? [] : [task],
            audit: []
        )
    }

    func projects() async throws -> [ProjectSummary] {
        projectsByWorkspace[personalWorkspaceID] ?? []
    }

    func createProject(name: String, timeZone: String) async throws -> ProjectSummary {
        try await createProject(name: name, timeZone: timeZone, workspaceID: personalWorkspaceID)
    }

    func createProject(
        name: String,
        timeZone: String,
        workspaceID: String
    ) async throws -> ProjectSummary {
        guard !revokedWorkspaceIDs.contains(workspaceID) else {
            throw permissionDenied(workspaceID: workspaceID)
        }
        let id = "project-created-\(UUID().uuidString.lowercased())"
        let project = ProjectSummary(
            id: id,
            name: name,
            code: String(name.uppercased().prefix(8)),
            colorHex: "#5E5CE6",
            timeZone: timeZone,
            memberIDs: [actorID],
            revision: 1,
            workspaceID: workspaceID,
            role: .admin
        )
        projectsByWorkspace[workspaceID, default: []].append(project)
        snapshots[id] = Self.makeSnapshot(project, actorID: actorID)
        return project
    }

    func snapshot(projectID: String) async throws -> ProjectSnapshot {
        snapshotCallCounts[projectID, default: 0] += 1
        if failingSnapshotProjectIDs.contains(projectID) {
            throw KshiftClientError.transport("simulated snapshot failure")
        }
        guard let project = allProjects.first(where: { $0.id == projectID }) else {
            throw KshiftClientError.invalidResponse("missing snapshot")
        }
        if let workspaceID = project.workspaceID,
           revokedWorkspaceIDs.contains(workspaceID) {
            throw permissionDenied(workspaceID: workspaceID)
        }
        guard project.role != nil else {
            throw KshiftClientError.remote(
                KshiftRemoteError(
                    code: "permission_denied",
                    message: "project membership is required",
                    workspaceID: project.workspaceID
                )
            )
        }
        guard let snapshot = snapshots[projectID] else {
            throw KshiftClientError.invalidResponse("missing snapshot")
        }
        return snapshot
    }

    func execute(projectID: String, envelope: CommandEnvelope) async throws -> CommandResponse {
        guard let snapshot = snapshots[projectID] else {
            throw KshiftClientError.invalidResponse("missing snapshot")
        }
        return CommandResponse(
            ok: true,
            requestID: envelope.requestID,
            snapshot: snapshot,
            affectedTaskIDs: [],
            error: nil
        )
    }

    func listWorkspaces() async throws -> [Workspace] {
        workspaceValues
            .filter { !revokedWorkspaceIDs.contains($0.id) }
            .map { workspace in
                var mapped = workspace
                mapped.role = membersByWorkspace[workspace.id]?.first(where: { $0.userID == actorID })?.role
                return mapped
            }
    }

    func listWorkspaceProjects(workspaceID: String) async throws -> [ProjectSummary] {
        guard !revokedWorkspaceIDs.contains(workspaceID) else {
            throw permissionDenied(workspaceID: workspaceID)
        }
        return projectsByWorkspace[workspaceID] ?? []
    }

    func getWorkspaceSnapshot(workspaceID: String) async throws -> WorkspaceSnapshot {
        guard !revokedWorkspaceIDs.contains(workspaceID),
              let workspace = workspaceValues.first(where: { $0.id == workspaceID }),
              let role = membersByWorkspace[workspaceID]?.first(where: { $0.userID == actorID })?.role
        else {
            throw permissionDenied(workspaceID: workspaceID)
        }
        var nested = workspace
        nested.role = nil
        let canRead = role == .owner || role == .admin
        return WorkspaceSnapshot(
            schemaVersion: "1",
            workspace: nested,
            actorRole: role,
            users: canRead ? users : [],
            members: canRead ? (membersByWorkspace[workspaceID] ?? []) : [],
            generatedAt: "2026-12-18T00:00:00Z"
        )
    }

    func searchWorkspaceMemberCandidates(
        workspaceID: String,
        query: String,
        limit: UInt32?
    ) async throws -> [WorkspaceMemberCandidate] {
        guard !revokedWorkspaceIDs.contains(workspaceID) else {
            throw permissionDenied(workspaceID: workspaceID)
        }
        let existing = Set((membersByWorkspace[workspaceID] ?? []).map(\.userID))
        let normalized = query.lowercased()
        return Array(
            users
                .filter { !existing.contains($0.id) }
                .filter { normalized.isEmpty || $0.displayName.lowercased().contains(normalized) }
                .prefix(Int(limit ?? 20))
        )
    }

    func executeWorkspaceCommand(
        _ request: WorkspaceCommandRequest
    ) async throws -> WorkspaceCommandResult {
        recordedCommands.append(request)
        if failNextCommand {
            failNextCommand = false
            throw KshiftClientError.remote(
                KshiftRemoteError(code: "invalid_argument", message: "simulated failure", workspaceID: request.workspaceID)
            )
        }
        guard !revokedWorkspaceIDs.contains(request.workspaceID) else {
            throw permissionDenied(workspaceID: request.workspaceID)
        }
        switch request.command {
        case let .createWorkspace(name, colorHex):
            let workspace = Workspace(
                id: request.workspaceID,
                name: name,
                kind: .team,
                colorHex: colorHex,
                version: 1
            )
            workspaceValues.append(workspace)
            membersByWorkspace[workspace.id] = [WorkspaceMember(userID: actorID, role: .owner)]
            projectsByWorkspace[workspace.id] = []
            return WorkspaceCommandResult(
                commandID: UUID().uuidString,
                workspaceVersion: 1,
                workspace: workspace
            )
        case let .updateWorkspace(name, colorHex):
            guard let index = workspaceValues.firstIndex(where: { $0.id == request.workspaceID }) else {
                throw permissionDenied(workspaceID: request.workspaceID)
            }
            let current = workspaceValues[index]
            if conflictNextUpdate {
                conflictNextUpdate = false
                throw KshiftClientError.remote(
                    KshiftRemoteError(
                        code: "workspace_conflict",
                        message: "workspace version is stale",
                        workspaceID: current.id,
                        currentWorkspaceVersion: current.version
                    )
                )
            }
            guard request.expectedWorkspaceVersion == current.version else {
                throw KshiftClientError.remote(
                    KshiftRemoteError(
                        code: "workspace_conflict",
                        message: "workspace version is stale",
                        workspaceID: current.id,
                        currentWorkspaceVersion: current.version
                    )
                )
            }
            var updated = current
            if let name { updated.name = name }
            if let colorHex { updated.colorHex = colorHex }
            updated.version += 1
            workspaceValues[index] = updated
            var nested = updated
            nested.role = nil
            return WorkspaceCommandResult(
                commandID: UUID().uuidString,
                workspaceVersion: updated.version,
                workspace: nested
            )
        case let .upsertWorkspaceMember(userID, role):
            let workspace = try workspaceForCommand(request.workspaceID)
            let currentRole = membersByWorkspace[request.workspaceID]?.first(where: { $0.userID == actorID })?.role
            guard currentRole == .owner || currentRole == .admin else {
                throw permissionDenied(workspaceID: request.workspaceID)
            }
            var members = membersByWorkspace[request.workspaceID] ?? []
            if let index = members.firstIndex(where: { $0.userID == userID }) {
                members[index] = WorkspaceMember(userID: userID, role: role)
            } else {
                members.append(WorkspaceMember(userID: userID, role: role))
            }
            membersByWorkspace[request.workspaceID] = members
            var updated = workspace
            updated.version += 1
            workspaceValues[workspaceValues.firstIndex(where: { $0.id == workspace.id })!] = updated
            var nested = updated
            nested.role = nil
            return WorkspaceCommandResult(
                commandID: UUID().uuidString,
                workspaceVersion: updated.version,
                workspace: nested,
                member: WorkspaceMember(userID: userID, role: role)
            )
        case let .removeWorkspaceMember(userID):
            let workspace = try workspaceForCommand(request.workspaceID)
            guard memberRole(workspaceID: request.workspaceID) == .owner
                    || memberRole(workspaceID: request.workspaceID) == .admin
            else {
                throw permissionDenied(workspaceID: request.workspaceID)
            }
            var members = membersByWorkspace[request.workspaceID] ?? []
            members.removeAll { $0.userID == userID }
            membersByWorkspace[request.workspaceID] = members
            var updated = workspace
            updated.version += 1
            workspaceValues[workspaceValues.firstIndex(where: { $0.id == workspace.id })!] = updated
            var nested = updated
            nested.role = nil
            return WorkspaceCommandResult(
                commandID: UUID().uuidString,
                workspaceVersion: updated.version,
                workspace: nested,
                removedUserID: userID
            )
        }
    }

    func lastWorkspaceCommand() -> WorkspaceCommandRequest? {
        recordedCommands.last
    }

    func failNextWorkspaceCommand() {
        failNextCommand = true
    }

    func forceConflictOnNextUpdate() {
        conflictNextUpdate = true
    }

    func restrictAllPersonalProjects() {
        projectsByWorkspace[personalWorkspaceID] = (projectsByWorkspace[personalWorkspaceID] ?? []).map {
            var project = $0
            project.role = nil
            return project
        }
    }

    func addRestrictedPersonalProject() {
        let project = Self.makeProject(
            id: "personal-restricted",
            workspaceID: personalWorkspaceID,
            name: "Restricted Personal Project",
            role: nil
        )
        projectsByWorkspace[personalWorkspaceID, default: []].append(project)
        snapshots[project.id] = Self.makeSnapshot(project, actorID: actorID)
    }

    func revokeAccess(to workspaceID: String) {
        revokedWorkspaceIDs.insert(workspaceID)
    }

    func setSnapshotFailure(projectID: String, failing: Bool) {
        if failing {
            failingSnapshotProjectIDs.insert(projectID)
        } else {
            failingSnapshotProjectIDs.remove(projectID)
        }
    }

    func snapshotCallCount(projectID: String) -> Int {
        snapshotCallCounts[projectID, default: 0]
    }

    private var allProjects: [ProjectSummary] {
        projectsByWorkspace.values.flatMap { $0 }
    }

    private func workspaceForCommand(_ id: String) throws -> Workspace {
        guard let workspace = workspaceValues.first(where: { $0.id == id }) else {
            throw permissionDenied(workspaceID: id)
        }
        return workspace
    }

    private func memberRole(workspaceID: String) -> WorkspaceRole? {
        membersByWorkspace[workspaceID]?.first(where: { $0.userID == actorID })?.role
    }

    private func permissionDenied(workspaceID: String) -> KshiftClientError {
        .remote(
            KshiftRemoteError(
                code: "permission_denied",
                message: "access denied",
                workspaceID: workspaceID
            )
        )
    }
}

private actor LegacyOnlyClient: KshiftClientProtocol {
    nonisolated let actorID = "legacy-actor"

    private let projectsValue: [ProjectSummary]
    private let snapshots: [String: ProjectSnapshot]

    init() {
        let first = ProjectSummary(
            id: "personal-1",
            name: "Legacy One",
            code: "LEGACY1",
            colorHex: "#0A84FF",
            timeZone: "Asia/Shanghai",
            memberIDs: ["legacy-actor"],
            revision: 1
        )
        let second = ProjectSummary(
            id: "personal-2",
            name: "Legacy Two",
            code: "LEGACY2",
            colorHex: "#5E5CE6",
            timeZone: "Asia/Shanghai",
            memberIDs: ["legacy-actor"],
            revision: 1
        )
        projectsValue = [first, second]
        snapshots = [
            first.id: ProjectSnapshot(
                project: first,
                people: [],
                tasks: [Fixture.task(id: "task-personal-1", projectID: first.id, title: "Legacy task")],
                audit: []
            ),
            second.id: ProjectSnapshot(project: second, people: [], tasks: [], audit: []),
        ]
    }

    func projects() async throws -> [ProjectSummary] {
        projectsValue
    }

    func createProject(name: String, timeZone: String) async throws -> ProjectSummary {
        ProjectSummary(
            id: "legacy-created",
            name: name,
            code: "LEGACY",
            colorHex: "#0A84FF",
            timeZone: timeZone,
            memberIDs: [actorID],
            revision: 1
        )
    }

    func snapshot(projectID: String) async throws -> ProjectSnapshot {
        guard let snapshot = snapshots[projectID] else {
            throw KshiftClientError.invalidResponse("missing")
        }
        return snapshot
    }

    func execute(projectID: String, envelope: CommandEnvelope) async throws -> CommandResponse {
        throw KshiftClientError.invalidResponse("unused")
    }
}
