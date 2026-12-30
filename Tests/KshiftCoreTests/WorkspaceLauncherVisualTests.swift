#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import KshiftPresentation
import SwiftUI
import XCTest
@testable import KshiftCore
@testable import KshiftUI

@MainActor
final class WorkspaceLauncherVisualTests: XCTestCase {
    func testMacLauncherRendersAcrossWidthsDarkModeAndAccessibility3() async throws {
        guard let output = ProcessInfo.processInfo.environment["KSHIFT_LAUNCHER_VISUAL_DIR"] else {
            throw XCTSkip("Set KSHIFT_LAUNCHER_VISUAL_DIR for launcher visual evidence.")
        }

        let workspace = try await makeLauncherWorkspace()

        let regular = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_142, height: 845),
            name: "launcher-1142-light",
            appearance: .aqua,
            output: output
        )
        let narrow = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.light),
            size: CGSize(width: 940, height: 760),
            name: "launcher-940-light",
            appearance: .aqua,
            output: output
        )
        let dark = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.dark),
            size: CGSize(width: 1_142, height: 845),
            name: "launcher-1142-dark",
            appearance: .darkAqua,
            output: output
        )
        let accessibility = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_142, height: 845),
            name: "launcher-1142-accessibility3",
            appearance: .aqua,
            output: output
        )

        XCTAssertGreaterThan(regular.count, 20_000)
        XCTAssertGreaterThan(narrow.count, 20_000)
        XCTAssertGreaterThan(narrow.count, 20_000)
        XCTAssertGreaterThan(dark.count, 20_000)
        XCTAssertGreaterThan(accessibility.count, 20_000)
        XCTAssertNotEqual(regular, narrow)
        XCTAssertNotEqual(regular, dark)
    }

    func testAdaptiveDesktopToMobileViewportRendersAcrossBreakpointsAndThemes() async throws {
        guard let output = ProcessInfo.processInfo.environment["KSHIFT_LAUNCHER_VISUAL_DIR"] else {
            throw XCTSkip("Set KSHIFT_LAUNCHER_VISUAL_DIR for adaptive viewport visual evidence.")
        }

        let workspace = try await makeWorkspace()
        let project = try XCTUnwrap(workspace.projects.first)
        await workspace.openProject(project, behavior: .currentTab)
        XCTAssertEqual(workspace.activeTab?.state, .ready)

        let desktopLight = try await capture(
            KshiftRootView(model: workspace).preferredColorScheme(.light),
            size: CGSize(width: 1_180, height: 800),
            name: "adaptive-1180-light",
            appearance: .aqua,
            output: output
        )
        let boundary = try await capture(
            KshiftRootView(model: workspace).preferredColorScheme(.light),
            size: CGSize(width: 768, height: 874),
            name: "adaptive-768-light",
            appearance: .aqua,
            output: output
        )
        let mobileLight = try await capture(
            KshiftRootView(model: workspace).preferredColorScheme(.light),
            size: CGSize(width: 402, height: 874),
            name: "adaptive-402-light",
            appearance: .aqua,
            output: output
        )
        let mobileDark = try await capture(
            KshiftRootView(model: workspace).preferredColorScheme(.dark),
            size: CGSize(width: 402, height: 874),
            name: "adaptive-402-dark",
            appearance: .darkAqua,
            output: output
        )
        let mobileAccessibility = try await capture(
            KshiftRootView(model: workspace)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: CGSize(width: 402, height: 874),
            name: "adaptive-402-accessibility3",
            appearance: .aqua,
            output: output
        )
        let desktopReturn = try await capture(
            KshiftRootView(model: workspace).preferredColorScheme(.light),
            size: CGSize(width: 800, height: 800),
            name: "adaptive-800-light",
            appearance: .aqua,
            output: output
        )

        let projectTabID = try XCTUnwrap(
            workspace.tabs.first(where: { $0.projectID == project.id })?.id
        )
        workspace.openUtilityTab(.settings)
        let mobileSettings = try await capture(
            KshiftRootView(model: workspace).preferredColorScheme(.light),
            size: CGSize(width: 402, height: 874),
            name: "adaptive-402-settings",
            appearance: .aqua,
            output: output
        )

        await workspace.activateTab(projectTabID)
        let activeModel = try XCTUnwrap(workspace.activeModel)

        activeModel.viewMode = .workList
        let mobileWorkList = try await capture(
            KshiftRootView(model: workspace).preferredColorScheme(.light),
            size: CGSize(width: 402, height: 874),
            name: "adaptive-402-worklist",
            appearance: .aqua,
            output: output
        )
        let mobileWorkListDark = try await capture(
            KshiftRootView(model: workspace).preferredColorScheme(.dark),
            size: CGSize(width: 402, height: 874),
            name: "adaptive-402-worklist-dark",
            appearance: .darkAqua,
            output: output
        )
        let mobileWorkListAccessibility = try await capture(
            KshiftRootView(model: workspace)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: CGSize(width: 402, height: 874),
            name: "adaptive-402-worklist-accessibility3",
            appearance: .aqua,
            output: output
        )

        activeModel.viewMode = .calendar
        let mobileCalendar = try await capture(
            KshiftRootView(model: workspace).preferredColorScheme(.light),
            size: CGSize(width: 402, height: 874),
            name: "adaptive-402-calendar",
            appearance: .aqua,
            output: output
        )
        let mobileCalendarDark = try await capture(
            KshiftRootView(model: workspace).preferredColorScheme(.dark),
            size: CGSize(width: 402, height: 874),
            name: "adaptive-402-calendar-dark",
            appearance: .darkAqua,
            output: output
        )
        let mobileCalendarAccessibility = try await capture(
            KshiftRootView(model: workspace)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: CGSize(width: 402, height: 874),
            name: "adaptive-402-calendar-accessibility3",
            appearance: .aqua,
            output: output
        )

        activeModel.viewMode = .peopleSchedule
        let mobileSchedule = try await capture(
            KshiftRootView(model: workspace).preferredColorScheme(.light),
            size: CGSize(width: 402, height: 874),
            name: "adaptive-402-people-schedule",
            appearance: .aqua,
            output: output
        )
        let mobileScheduleDark = try await capture(
            KshiftRootView(model: workspace).preferredColorScheme(.dark),
            size: CGSize(width: 402, height: 874),
            name: "adaptive-402-people-schedule-dark",
            appearance: .darkAqua,
            output: output
        )
        let mobileScheduleAccessibility = try await capture(
            KshiftRootView(model: workspace)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: CGSize(width: 402, height: 874),
            name: "adaptive-402-people-schedule-accessibility3",
            appearance: .aqua,
            output: output
        )

        let mobileEditorDraft = try XCTUnwrap(
            activeModel.newTaskDraftForCurrentView(assigneeIDs: [])
        )
        let mobileEditor = try await capture(
            TaskEditorView(
                model: activeModel,
                initialDraft: mobileEditorDraft,
                presentation: .sheet
            )
            .environment(\.kshiftAdaptiveLayoutMode, .mobile)
            .environment(\.horizontalSizeClass, .compact)
            .preferredColorScheme(.light),
            size: CGSize(width: 402, height: 735),
            name: "adaptive-402-task-editor",
            appearance: .aqua,
            output: output
        )
        let mobileEditorDetail = try await capture(
            TaskEditorView(
                model: activeModel,
                initialDraft: mobileEditorDraft,
                presentation: .sheet,
                layoutMode: .detail
            )
            .environment(\.kshiftAdaptiveLayoutMode, .mobile)
            .environment(\.horizontalSizeClass, .compact)
            .preferredColorScheme(.light),
            size: CGSize(width: 402, height: 735),
            name: "adaptive-402-task-editor-detail",
            appearance: .aqua,
            output: output
        )

        workspace.openUtilityTab(.workspaceManagement)
        let mobileManagement = try await capture(
            KshiftRootView(model: workspace).preferredColorScheme(.light),
            size: CGSize(width: 402, height: 874),
            name: "adaptive-402-workspace-management",
            appearance: .aqua,
            output: output
        )

        for png in [
            desktopLight,
            boundary,
            mobileLight,
            mobileDark,
            mobileAccessibility,
            desktopReturn,
            mobileSettings,
            mobileManagement,
            mobileWorkList,
            mobileWorkListDark,
            mobileWorkListAccessibility,
            mobileCalendar,
            mobileCalendarDark,
            mobileCalendarAccessibility,
            mobileSchedule,
            mobileScheduleDark,
            mobileScheduleAccessibility,
            mobileEditor,
            mobileEditorDetail,
        ] {
            XCTAssertGreaterThan(png.count, 20_000)
        }
        XCTAssertNotEqual(desktopLight, boundary)
        XCTAssertNotEqual(boundary, mobileLight)
        XCTAssertNotEqual(mobileLight, mobileDark)
    }

    func testPersonalWorkspaceDefaultHomeRendersAcrossThemesAndAccessibility() async throws {
        guard let output = ProcessInfo.processInfo.environment["KSHIFT_LAUNCHER_VISUAL_DIR"] else {
            throw XCTSkip("Set KSHIFT_LAUNCHER_VISUAL_DIR for personal workspace visual evidence.")
        }

        let workspace = try await makeWorkspace()

        let light = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_142, height: 845),
            name: "personal-home-1142-light",
            appearance: .aqua,
            output: output
        )
        let dark = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.dark),
            size: CGSize(width: 1_142, height: 845),
            name: "personal-home-1142-dark",
            appearance: .darkAqua,
            output: output
        )
        let accessibility = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_142, height: 845),
            name: "personal-home-1142-accessibility3",
            appearance: .aqua,
            output: output
        )

        XCTAssertGreaterThan(light.count, 20_000)
        XCTAssertGreaterThan(dark.count, 20_000)
        XCTAssertGreaterThan(accessibility.count, 20_000)
        XCTAssertNotEqual(light, dark)
    }

    func testPersonalWorkspaceOnboardingRendersAcrossThemesAndAccessibility() async throws {
        guard let output = ProcessInfo.processInfo.environment["KSHIFT_LAUNCHER_VISUAL_DIR"] else {
            throw XCTSkip("Set KSHIFT_LAUNCHER_VISUAL_DIR for onboarding visual evidence.")
        }

        let workspace = try await makeWorkspace(completedOnboarding: false)
        XCTAssertTrue(workspace.shouldPresentPersonalOnboarding)

        let light = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_142, height: 845),
            name: "personal-onboarding-1142-light",
            appearance: .aqua,
            output: output
        )
        let narrow = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.light),
            size: CGSize(width: 940, height: 760),
            name: "personal-onboarding-940-light",
            appearance: .aqua,
            output: output
        )
        let dark = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.dark),
            size: CGSize(width: 1_142, height: 845),
            name: "personal-onboarding-1142-dark",
            appearance: .darkAqua,
            output: output
        )
        let accessibility = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_142, height: 845),
            name: "personal-onboarding-1142-accessibility3",
            appearance: .aqua,
            output: output
        )

        XCTAssertGreaterThan(light.count, 20_000)
        XCTAssertGreaterThan(narrow.count, 20_000)
        XCTAssertGreaterThan(dark.count, 20_000)
        XCTAssertGreaterThan(accessibility.count, 20_000)
        XCTAssertNotEqual(light, narrow)
        XCTAssertNotEqual(light, dark)
    }

    func testWorkspaceGuidePopoverAndContextualTipsRenderAcrossThemes() async throws {
        guard let output = ProcessInfo.processInfo.environment["KSHIFT_LAUNCHER_VISUAL_DIR"] else {
            throw XCTSkip("Set KSHIFT_LAUNCHER_VISUAL_DIR for operation guide visual evidence.")
        }

        let workspace = try await makeWorkspace(showGuide: true)
        XCTAssertTrue(workspace.isWorkspaceGuidePresented)

        let popoverLight = try await capture(
            WorkspaceGuidePopover(workspace: workspace)
                .frame(width: 420, height: 620)
                .preferredColorScheme(.light),
            size: CGSize(width: 420, height: 620),
            name: "workspace-guide-popover-420-light",
            appearance: .aqua,
            output: output
        )
        let popoverDark = try await capture(
            WorkspaceGuidePopover(workspace: workspace)
                .frame(width: 420, height: 620)
                .preferredColorScheme(.dark),
            size: CGSize(width: 420, height: 620),
            name: "workspace-guide-popover-420-dark",
            appearance: .darkAqua,
            output: output
        )
        let popoverAccessibility = try await capture(
            WorkspaceGuidePopover(workspace: workspace)
                .frame(width: 420, height: 620)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: CGSize(width: 420, height: 620),
            name: "workspace-guide-popover-420-accessibility3",
            appearance: .aqua,
            output: output
        )

        workspace.dismissWorkspaceGuide()
        XCTAssertFalse(workspace.isWorkspaceGuidePresented)
        XCTAssertTrue(workspace.isWorkspaceGuideTipVisible(.personalLauncher))

        let launcherTip = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_142, height: 845),
            name: "workspace-guide-tip-personal-launcher-1142-light",
            appearance: .aqua,
            output: output
        )
        let launcherTipNarrow = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.light),
            size: CGSize(width: 940, height: 760),
            name: "workspace-guide-tip-personal-launcher-940-light",
            appearance: .aqua,
            output: output
        )

        await workspace.openPersonalWorkView(.board)
        XCTAssertTrue(workspace.isWorkspaceGuideTipVisible(.personalAggregateBoard))
        let aggregateBoardTip = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_142, height: 845),
            name: "workspace-guide-tip-personal-board-1142-light",
            appearance: .aqua,
            output: output
        )

        XCTAssertGreaterThan(popoverLight.count, 20_000)
        XCTAssertGreaterThan(popoverDark.count, 20_000)
        XCTAssertGreaterThan(popoverAccessibility.count, 20_000)
        XCTAssertGreaterThan(launcherTip.count, 20_000)
        XCTAssertGreaterThan(launcherTipNarrow.count, 20_000)
        XCTAssertGreaterThan(aggregateBoardTip.count, 20_000)
        XCTAssertNotEqual(popoverLight, popoverDark)
        XCTAssertNotEqual(launcherTip, launcherTipNarrow)
    }

    func testPersonalWorkspaceWorkViewsRenderAggregateDetails() async throws {
        guard let output = ProcessInfo.processInfo.environment["KSHIFT_LAUNCHER_VISUAL_DIR"] else {
            throw XCTSkip("Set KSHIFT_LAUNCHER_VISUAL_DIR for personal work-view visual evidence.")
        }

        let workspace = try await makeWorkspace()
        var snapshots: [Data] = []

        for mode in PlannerViewMode.allCases {
            await workspace.openPersonalWorkView(mode)
            XCTAssertEqual(workspace.pendingPersonalViewMode, mode)
            XCTAssertEqual(workspace.activeTab?.state, .launcher)
            XCTAssertEqual(workspace.personalWorkSnapshots.count, 2)
            XCTAssertEqual(workspace.personalWorkModel?.viewMode, mode)
            XCTAssertEqual(workspace.personalWorkModel?.isReadOnlyAggregate, true)
            XCTAssertNotNil(workspace.personalWorkListSession)
            let png = try await capture(
                KshiftRootView(model: workspace)
                    .environment(\.horizontalSizeClass, .regular)
                    .preferredColorScheme(.light),
                size: CGSize(width: 1_142, height: 845),
                name: "personal-work-\(mode.rawValue)-1142-light",
                appearance: .aqua,
                output: output
            )
            XCTAssertGreaterThan(png.count, 20_000)
            snapshots.append(png)
        }

        await workspace.openPersonalWorkView(.peopleSchedule)
        let narrow = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.light),
            size: CGSize(width: 940, height: 760),
            name: "personal-work-people_schedule-940-light",
            appearance: .aqua,
            output: output
        )
        let dark = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.dark),
            size: CGSize(width: 1_142, height: 845),
            name: "personal-work-people_schedule-1142-dark",
            appearance: .darkAqua,
            output: output
        )
        let accessibility = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_142, height: 845),
            name: "personal-work-people_schedule-1142-accessibility3",
            appearance: .aqua,
            output: output
        )

        XCTAssertGreaterThan(dark.count, 20_000)
        XCTAssertGreaterThan(accessibility.count, 20_000)
        XCTAssertGreaterThan(Set(snapshots.map(\.count)).count, 1)
    }

    func testPersonalSettingsRendersWorkspaceContextAndScheduleFallback() async throws {
        guard let output = ProcessInfo.processInfo.environment["KSHIFT_LAUNCHER_VISUAL_DIR"] else {
            throw XCTSkip("Set KSHIFT_LAUNCHER_VISUAL_DIR for personal settings visual evidence.")
        }

        let workspace = try await makeWorkspace()

        let more = try await capture(
            KshiftAppSettingsView(workspace: workspace)
                .frame(width: 920, height: 680)
                .preferredColorScheme(.light),
            size: CGSize(width: 920, height: 680),
            name: "personal-settings-more-920-light",
            appearance: .aqua,
            output: output
        )
        let schedule = try await capture(
            KshiftAppSettingsView(workspace: workspace, initialCategory: .schedule)
                .frame(width: 920, height: 680)
                .preferredColorScheme(.dark),
            size: CGSize(width: 920, height: 680),
            name: "personal-settings-schedule-920-dark",
            appearance: .darkAqua,
            output: output
        )

        XCTAssertGreaterThan(more.count, 20_000)
        XCTAssertGreaterThan(schedule.count, 20_000)
        XCTAssertNotEqual(more, schedule)
    }

    func testUtilityTabsRenderInPageAcrossThemesAndAccessibility() async throws {
        guard let output = ProcessInfo.processInfo.environment["KSHIFT_LAUNCHER_VISUAL_DIR"] else {
            throw XCTSkip("Set KSHIFT_LAUNCHER_VISUAL_DIR for utility tab visual evidence.")
        }

        for utilityKind in WorkspaceUtilityTabKind.allCases {
            let workspace = try await makeWorkspace()
            workspace.openUtilityTab(utilityKind)
            XCTAssertEqual(workspace.activeTab?.utilityKind, utilityKind)

            let prefix = utilityKind == .settings
                ? "workspace-settings-tab"
                : "workspace-management-tab"
            let light = try await capture(
                KshiftRootView(model: workspace)
                    .environment(\.horizontalSizeClass, .regular)
                    .preferredColorScheme(.light),
                size: CGSize(width: 1_142, height: 845),
                name: "\(prefix)-1142-light",
                appearance: .aqua,
                output: output
            )
            let narrow = try await capture(
                KshiftRootView(model: workspace)
                    .environment(\.horizontalSizeClass, .regular)
                    .preferredColorScheme(.light),
                size: CGSize(width: 940, height: 760),
                name: "\(prefix)-940-light",
                appearance: .aqua,
                output: output
            )
            let dark = try await capture(
                KshiftRootView(model: workspace)
                    .environment(\.horizontalSizeClass, .regular)
                    .preferredColorScheme(.dark),
                size: CGSize(width: 1_142, height: 845),
                name: "\(prefix)-1142-dark",
                appearance: .darkAqua,
                output: output
            )
            let accessibility = try await capture(
                KshiftRootView(model: workspace)
                    .environment(\.horizontalSizeClass, .regular)
                    .dynamicTypeSize(.accessibility3)
                    .preferredColorScheme(.light),
                size: CGSize(width: 1_142, height: 845),
                name: "\(prefix)-1142-accessibility3",
                appearance: .aqua,
                output: output
            )

            XCTAssertGreaterThan(light.count, 20_000)
            XCTAssertGreaterThan(narrow.count, 20_000)
            XCTAssertGreaterThan(dark.count, 20_000)
            XCTAssertGreaterThan(accessibility.count, 20_000)
            XCTAssertNotEqual(light, narrow)
            XCTAssertNotEqual(light, dark)
        }
    }

    func testTeamWorkspaceManagementRendersMemberInviteComposer() async throws {
        guard let output = ProcessInfo.processInfo.environment["KSHIFT_LAUNCHER_VISUAL_DIR"] else {
            throw XCTSkip("Set KSHIFT_LAUNCHER_VISUAL_DIR for workspace management visual evidence.")
        }

        let workspace = try await makeWorkspace()
        let selected = await workspace.selectWorkspace(DemoKshiftClient.teamWorkspaceID)
        XCTAssertTrue(selected)
        workspace.openUtilityTab(.workspaceManagement)
        XCTAssertEqual(workspace.currentWorkspace?.kind, .team)
        XCTAssertEqual(workspace.activeTab?.utilityKind, .workspaceManagement)

        let light = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_142, height: 1_000),
            name: "team-workspace-management-1142-light",
            appearance: .aqua,
            output: output
        )
        let narrow = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.light),
            size: CGSize(width: 940, height: 900),
            name: "team-workspace-management-940-light",
            appearance: .aqua,
            output: output
        )
        let dark = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .preferredColorScheme(.dark),
            size: CGSize(width: 1_142, height: 1_000),
            name: "team-workspace-management-1142-dark",
            appearance: .darkAqua,
            output: output
        )
        let accessibility = try await capture(
            KshiftRootView(model: workspace)
                .environment(\.horizontalSizeClass, .regular)
                .dynamicTypeSize(.accessibility3)
                .preferredColorScheme(.light),
            size: CGSize(width: 1_142, height: 1_000),
            name: "team-workspace-management-1142-accessibility3",
            appearance: .aqua,
            output: output
        )

        XCTAssertGreaterThan(light.count, 20_000)
        XCTAssertGreaterThan(narrow.count, 20_000)
        XCTAssertGreaterThan(dark.count, 20_000)
        XCTAssertGreaterThan(accessibility.count, 20_000)
        XCTAssertNotEqual(light, narrow)
        XCTAssertNotEqual(light, dark)
    }

    func testCompactPanelFitsWindowAndRestoresBaseAfterReplacingLayer() async throws {
        _ = NSApplication.shared
        let state = WindowLayerProbeState()
        let size = CGSize(width: 360, height: 480)
        let host = NSHostingView(rootView: WindowLayerProbe(state: state))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.setContentSize(size)
        window.orderFront(nil)
        defer { window.close() }

        func waitFor(_ condition: () -> Bool) async throws {
            for _ in 0..<60 {
                host.layoutSubtreeIfNeeded()
                if condition() { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTFail("The compact presentation did not reach the expected state.")
        }

        try await waitFor { state.baseEnabled == true }
        state.first = true
        try await waitFor { state.pageSize.width == size.width && state.baseEnabled == false }
        XCTAssertEqual(window.contentView?.bounds.size, size)
        XCTAssertGreaterThan(state.pageSize.height, 0)
        XCTAssertLessThanOrEqual(state.pageSize.height, size.height)
        XCTAssertNil(window.attachedSheet)
        state.first = false
        state.second = true
        try await waitFor { state.secondVisible }
        XCTAssertNil(window.attachedSheet)
        XCTAssertEqual(state.baseEnabled, false)
        state.second = false
        try await waitFor { state.baseEnabled == true && !state.secondVisible }
        XCTAssertEqual(window.contentView?.bounds.size, size)
    }

    func testCompactWorkspaceUtilities() async throws {
        guard let output = ProcessInfo.processInfo.environment["KSHIFT_LAUNCHER_VISUAL_DIR"] else {
            throw XCTSkip("Set KSHIFT_LAUNCHER_VISUAL_DIR for mobile workspace evidence.")
        }
        let workspace = try await makeWorkspace()
        let team = await workspace.selectWorkspace(DemoKshiftClient.teamWorkspaceID)
        XCTAssertTrue(team)
        workspace.openUtilityTab(.workspaceManagement)
        for (suffix, size, dark) in [("light", DynamicTypeSize.large, false), ("dark", .large, true), ("ax", .accessibility3, false)] {
            let image = try await capture(
                KshiftRootView(model: workspace)
                    .dynamicTypeSize(size)
                    .preferredColorScheme(dark ? .dark : .light),
                size: CGSize(width: 402, height: 874),
                name: "mobile-team-\(suffix)",
                appearance: dark ? .darkAqua : .aqua,
                output: output
            )
            XCTAssertGreaterThan(image.count, 20_000)
        }
        workspace.openUtilityTab(.settings)
        _ = try await capture(
            KshiftRootView(model: workspace),
            size: CGSize(width: 402, height: 874),
            name: "mobile-settings", appearance: .aqua, output: output
        )
    }

    private func makeLauncherWorkspace() async throws -> WorkspaceModel {
        try await makeWorkspace()
    }

    private func makeWorkspace(
        completedOnboarding: Bool = true,
        showGuide: Bool = false
    ) async throws -> WorkspaceModel {
        let suiteName = "WorkspaceLauncherVisualTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        let client = DemoKshiftClient()
        let platform = KshiftNoopPlatformCapabilities(platform: .macOS)
        let plannerStore = PlannerViewPreferencesStore(defaults: defaults)
        let onboardingStore = WorkspaceOnboardingStore(defaults: defaults)
        if completedOnboarding {
            onboardingStore.markCompleted(actorID: client.actorID)
        }
        let guideStore = WorkspaceGuideStore(defaults: defaults)
        if !showGuide {
            guideStore.suppress(actorID: client.actorID)
        }
        let workspace = WorkspaceModel(
            client: client,
            platform: platform,
            tabModelFactory: { _ in
                AppModel(
                    client: client,
                    platform: platform,
                    now: Date.init,
                    scheduleFirstWeekday: 2,
                    initialViewMode: .board,
                    preferencesStore: plannerStore
                )
            },
            preferencesStore: WorkspacePreferencesStore(defaults: defaults),
            selectionStore: WorkspaceSelectionStore(defaults: defaults),
            onboardingStore: onboardingStore,
            guideStore: guideStore,
            workListPreferencesStore: WorkListPreferencesStore(defaults: defaults)
        )
        await workspace.bootstrap()
        XCTAssertEqual(workspace.activeTab?.state, .launcher)
        XCTAssertNil(workspace.activeTab?.projectID)
        return workspace
    }

    private func capture<V: View>(
        _ view: V,
        size: CGSize,
        name: String,
        appearance: NSAppearance.Name,
        output: String
    ) async throws -> Data {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view)
        let window = NSWindow(
            contentRect: NSRect(origin: CGPoint(x: 40, y: 40), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        window.setContentSize(size)
        window.orderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(450))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let image = try XCTUnwrap(windowImage(window))
        let bitmap = NSBitmapImageRep(cgImage: image)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try png.write(to: directory.appendingPathComponent("\(name).png"))
        return png
    }

    private func windowImage(_ window: NSWindow) -> CGImage? {
        typealias WindowImageFunction = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let handle = dlopen(
            "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics",
            RTLD_LAZY
        ), let symbol = dlsym(handle, "CGWindowListCreateImage") else {
            return nil
        }
        defer { dlclose(handle) }
        let createImage = unsafeBitCast(symbol, to: WindowImageFunction.self)
        return createImage(.null, 8, UInt32(window.windowNumber), 9)?.takeRetainedValue()
    }
}

@MainActor
private final class WindowLayerProbeState: ObservableObject {
    @Published var first = false
    @Published var second = false
    var baseEnabled: Bool?
    var secondVisible = false
    var pageSize = CGSize.zero
}

private struct WindowLayerProbe: View {
    @ObservedObject var state: WindowLayerProbeState

    var body: some View {
        WindowLayerBaseProbe(state: state)
            .mobileSheet(isPresented: $state.first) {
                GeometryReader { proxy in
                    Color.clear.onAppear { state.pageSize = proxy.size }
                }
                .frame(idealWidth: 520, idealHeight: 900)
            }
            .mobileSheet(isPresented: $state.second) {
                Color.clear
                    .onAppear { state.secondVisible = true }
                    .onDisappear { state.secondVisible = false }
            }
            .mobileWindowHost(enabled: true)
    }
}

private struct WindowLayerBaseProbe: View {
    let state: WindowLayerProbeState
    @Environment(\.mobilePageCovered) private var covered

    var body: some View {
        Color.clear
            .onChange(of: covered, initial: true) { _, value in state.baseEnabled = !value }
    }
}
#endif
