import Foundation
import XCTest

final class WorkspaceSwiftUISourceTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    func testSwitcherExposesWorkspaceHIGAndStableIdentifiers() throws {
        let source = try read("Sources/KshiftUI/Workspace/WorkspaceSwitcherView.swift")
        for marker in [
            "workspace-switcher-menu",
            "workspace-switcher\"",
            "workspace-create-entry",
            "workspace-manage-entry",
            "新建工作区…",
            "管理工作区…",
            "workspace-create-name",
            "workspace-create-color",
            "已激活",
            "minHeight: 44",
            "workspaceRoleSemantic(",
            "WorkspaceSwitcherMenuContent",
            "workspace-switcher-item-",
            "checkmark",
        ] {
            XCTAssertTrue(source.contains(marker), "Missing switcher marker: \(marker)")
        }
        XCTAssertTrue(source.contains("item.kind.title"))
        XCTAssertTrue(source.contains("item.role?.title"))
        XCTAssertTrue(source.contains("WorkspaceInputValidation.normalizedColorHex"))
    }

    func testManagementUsesNativeGroupedSectionsAndRoleAwareCopy() throws {
        let source = try read("Sources/KshiftUI/Workspace/WorkspaceManagementView.swift")
        for marker in [
            "Form {",
            "Section(\"通用\")",
            "Section(\"成员\")",
            "Section(\"权限\")",
            "workspace-name-field",
            "workspace-color-picker",
            "workspace-members-list",
            "workspace-member-add",
            "workspace-member-role-",
            "workspace-member-remove-",
            "workspace-permissions-matrix",
            "workspace-readonly-banner",
            "仅所有者/管理员可查看成员",
            "个人工作区不支持添加成员",
            "移除成员？",
            "工作区版本冲突",
            "活跃任务",
            "最后一名所有者",
            "权限不足",
        ] {
            XCTAssertTrue(source.contains(marker), "Missing management marker: \(marker)")
        }
        XCTAssertFalse(source.contains("GlassEffectContainer"))
        XCTAssertFalse(source.contains("ultraThinMaterial"))
        XCTAssertFalse(source.contains("RoundedRectangle"))
        XCTAssertFalse(source.contains("background(Color"))
        XCTAssertEqual(
            source.components(separatedBy: "Section(\"通用\")").count - 1,
            1
        )
        XCTAssertEqual(
            source.components(separatedBy: "Section(\"成员\")").count - 1,
            1
        )
        XCTAssertEqual(
            source.components(separatedBy: "Section(\"权限\")").count - 1,
            1
        )
    }

    func testMacSidebarShowsOnlyWorkspaceSwitcherWhileTitlebarOwnsProjectTabs() throws {
        let source = try read("Sources/KshiftUI/Workspace/MacFullHeightSidebarView.swift")
        XCTAssertEqual(source.components(separatedBy: "WorkspaceSwitcherButton").count - 1, 1)
        XCTAssertFalse(source.contains("ProjectSwitcherButton"))
        XCTAssertFalse(source.contains("ProjectSwitcherStyle"))

        let shell = try read("Sources/KshiftUI/Workspace/MacWorkspaceShell.swift")
        XCTAssertTrue(
            shell.contains("ProjectTabBar(workspace: workspace, presentation: .windowTitle)"),
            "The titlebar must own project switching when the sidebar shows only the Workspace Switcher"
        )

        let sidebar = try read("Sources/KshiftUI/SidebarView.swift")
        XCTAssertNotNil(sidebar.range(of: "WorkspaceSwitcherButton"))
        XCTAssertNotNil(sidebar.range(of: "ProjectSwitcherButton"))
    }

    func testMacFullHeightSidebarOmitsFavoritesWhileAdvancedToolsRemainReachable() throws {
        let sidebar = try read("Sources/KshiftUI/Workspace/MacFullHeightSidebarView.swift")
        for forbidden in [
            "收藏",
            "favoritesSection",
            "favoriteItems",
            "SidebarFavoriteItem",
            "sidebarDivider",
            "sidebar-workflow",
            "sidebar-plan-depth",
            "project-audit",
        ] {
            XCTAssertFalse(sidebar.contains(forbidden), "Sidebar favorites content was reintroduced: \(forbidden)")
        }

        let shell = try read("Sources/KshiftUI/Workspace/MacWorkspaceShell.swift")
        for forbidden in [
            "workflowEntryTitle",
            "onOpenWorkflow",
            "onOpenPlanDepth",
            "onOpenProjectAudit",
        ] {
            XCTAssertFalse(shell.contains(forbidden), "Sidebar-only favorites plumbing should be removed: \(forbidden)")
        }

        let schedule = try read("Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift")
        let workList = try read("Sources/KshiftUI/WorkList/WorkListView.swift")
        let planner = try read("Sources/KshiftUI/PlannerView.swift")
        XCTAssertTrue(schedule.contains("项目审计"))
        XCTAssertTrue(workList.contains("项目审计"))
        XCTAssertTrue(planner.contains("onOpenPlanDepth"))
        XCTAssertTrue(planner.contains("workflowEntryTitle"))
    }

    func testCompactAndCompactRegularContextDisplayCurrentWorkspace() throws {
        let planner = try read("Sources/KshiftUI/PlannerView.swift")
        XCTAssertTrue(planner.contains("WorkspaceSwitcherButton(workspace: workspace, style: .compact)"))
        XCTAssertTrue(planner.contains("current-workspace-context"))
        XCTAssertTrue(planner.contains("workspaceContextText"))
    }

    func testMacLauncherKeepsFullHeightShellAcrossNonReadyTabs() throws {
        let root = try read("Sources/KshiftUI/KshiftRootView.swift")
        for marker in [
            "&& workspace.activeTab != nil",
            "MacWorkspaceLauncherShell(",
            "launcherState: launcherState",
            "ProjectLauncherState(workspace: workspace)",
            "private var nonReadyDetail",
            "private var hasReadyWorkspace",
            "ProjectLauncherView(",
        ] {
            XCTAssertTrue(root.contains(marker), "Missing root launcher-shell marker: \(marker)")
        }
        XCTAssertFalse(
            root.contains("&& workspace.activeModel != nil"),
            "Regular macOS shell must not depend on activeModel or launcher tabs will unmount it"
        )

        let shell = try read("Sources/KshiftUI/Workspace/MacWorkspaceShell.swift")
        for marker in [
            "struct MacWorkspaceLauncherShell",
            "WorkspaceSwitcherButton(workspace: workspace, style: .macSidebar)",
            "ProjectTabBar(workspace: workspace, presentation: .windowTitle)",
            "MacWorkspaceLauncherSidebarView(",
            "project-search",
            "launcher-project-\\(project.id)",
            "LauncherSidebarProjectRow",
            "LauncherSidebarActionRow",
            "TapGesture(count: 2)",
            "project-create-entry",
            "project-github-import-entry",
            "mac-launcher-sidebar-empty",
            "mac-workspace-launcher-status",
            "MacWorkspaceSidebarToggleButton",
            ".background(.background)",
        ] {
            XCTAssertTrue(shell.contains(marker), "Missing launcher-shell marker: \(marker)")
        }
        XCTAssertEqual(
            shell.components(separatedBy: "WorkspaceSwitcherButton").count - 1,
            1,
            "Launcher Sidebar must keep the Workspace Switcher as the only top switcher"
        )
        XCTAssertFalse(
            shell.contains("ProjectSwitcherButton"),
            "Launcher Sidebar must not render a second project switcher"
        )
    }

    func testPersonalWorkspaceSidebarProvidesDefaultViewsProjectsAndSettings() throws {
        let sidebar = try read("Sources/KshiftUI/Workspace/MacFullHeightSidebarView.swift")
        for marker in [
            "PersonalWorkspaceSidebarSections",
            "SidebarSectionTitle(\"工作视图\")",
            "SidebarSectionTitle(\"项目\"",
            "workspace.personalAccessibleProjects",
            "personal-project-\\(project.id)",
            "personal-projects-empty",
            "personal-project-launcher",
            "PersonalProfileSettingsButton",
        ] {
            XCTAssertTrue(sidebar.contains(marker), "Missing personal sidebar marker: \(marker)")
        }

        let shell = try read("Sources/KshiftUI/Workspace/MacWorkspaceShell.swift")
        for marker in [
            "if isPersonalWorkspace {",
            "personalSidebarContent",
            "PersonalWorkspaceSidebarSections(",
            "selectedMode: workspace.personalWorkViewSelection",
            "workspace.openPersonalWorkView(mode)",
            "PersonalProfileSettingsButton(",
            "return workspace.currentWorkspace?.kind == .personal ? \"个人空间\" : \"未选择项目\"",
            "teamSidebarContent",
            "launcherContent",
        ] {
            XCTAssertTrue(shell.contains(marker), "Missing personal launcher shell marker: \(marker)")
        }

        let model = try read("Sources/KshiftUI/Workspace/WorkspaceModel.swift")
        for marker in [
            "public var personalAccessibleProjects",
            "public var personalWorkViewSelection",
            "public private(set) var pendingPersonalViewMode",
            "public func openPersonalWorkView",
            "personalHomeVersion",
            "if isPersonalWorkspace && project.role == nil",
            "if isPersonalWorkspace {",
        ] {
            XCTAssertTrue(model.contains(marker), "Missing personal workspace model marker: \(marker)")
        }

        let openPersonalStart = try XCTUnwrap(model.range(of: "public func openPersonalWorkView"))
        let pendingApplyStart = try XCTUnwrap(model.range(of: "private func applyPendingPersonalViewModeIfNeeded"))
        let openPersonalBody = model[openPersonalStart.lowerBound..<pendingApplyStart.lowerBound]
        XCTAssertFalse(openPersonalBody.contains("openProject("))
        XCTAssertFalse(openPersonalBody.contains("personalAccessibleProjects.first"))

        let tabBar = try read("Sources/KshiftUI/Workspace/ProjectTabBar.swift")
        for marker in [
            "private var displayTitle: String",
            "return \"个人空间\"",
            "个人空间，个人空间主页",
        ] {
            XCTAssertTrue(tabBar.contains(marker), "Missing personal home tab marker: \(marker)")
        }

        let profile = try read("Sources/KshiftUI/Settings/SettingsGearButton.swift")
        for marker in [
            "struct PersonalProfileSettingsButton",
            "KshiftAppSettingsView(workspace: workspace, title: \"个人设置\")",
            ".accessibilityLabel(\"个人设置\")",
            ".accessibilityIdentifier(\"settings-button\")",
        ] {
            XCTAssertTrue(profile.contains(marker), "Missing personal settings entry marker: \(marker)")
        }

        let settings = try read("Sources/KshiftUI/Settings/KshiftAppSettingsView.swift")
        for marker in [
            "init(\n        workspace: WorkspaceModel",
            "WorkspaceManagementView(workspace: workspace)",
            "管理个人空间…",
            "settings-manage-workspace",
            "settings-schedule-requires-project",
            "Section(\"当前空间\")",
        ] {
            XCTAssertTrue(settings.contains(marker), "Missing workspace settings marker: \(marker)")
        }
    }

    func testMacProjectLauncherUsesSidebarBrowserAndFocusedContent() throws {
        let source = try read("Sources/KshiftUI/Workspace/ProjectLauncherView.swift")
        let macSource = source.components(
            separatedBy: "// MARK: - Compact / iOS / Project Switcher fallback"
        ).first ?? ""
        for marker in [
            "final class ProjectLauncherState",
            "@Published var selectedProjectID",
            "func selectProject(",
            "func showCreateProject(",
            "private var macOSProjectBrowser",
            "private var macContentHeader",
            "macProjectHero",
            "project-browser-detail",
            "launcher-open-project",
            "keyboardShortcut(.defaultAction)",
            "projectDetailRow",
            "macEmptyProjects",
            "macEmptySearch",
            "createProjectForm",
            "lastSelectedProjectID",
            "project-launcher-workspace-context",
            "Form {",
            ".formStyle(.grouped)",
            "GitHubImportFlowView(",
        ] {
            XCTAssertTrue(macSource.contains(marker), "Missing native project-launcher marker: \(marker)")
        }
        XCTAssertFalse(macSource.contains("LazyVStack"))
        XCTAssertFalse(macSource.contains("project-browser-list"))
        XCTAssertFalse(macSource.contains("Picker(\"项目入口\""))
        XCTAssertFalse(macSource.contains("Button(restricted ? \"查看访问\" : \"打开\")"))
        XCTAssertFalse(macSource.contains("background(Color.secondary.opacity(0.08)"))
    }

    func testProjectTabBarSuppressesDuplicateLauncherSubtitle() throws {
        let tabs = try read("Sources/KshiftUI/Workspace/ProjectTabBar.swift")
        for marker in [
            "private var secondaryLine: String?",
            "if case .launcher = tab.state",
            #"return "\(tab.projectName)，项目启动器""#,
        ] {
            XCTAssertTrue(tabs.contains(marker), "Missing launcher tab marker: \(marker)")
        }
    }

    func testWorkspaceModelOwnsScopedSelectionDraftConfirmationAndPermissionFallback() throws {
        let source = try read("Sources/KshiftUI/Workspace/WorkspaceModel.swift")
        for marker in [
            "selectedWorkspaceID(actorID:",
            "listWorkspaceProjects(workspaceID: workspace.id)",
            "preservedDrafts",
            "pendingWorkspaceSwitchID",
            "isSwitchingWorkspace",
            "workspaceGeneration",
            "handleWorkspacePermissionRevocation",
            "clearVisibleWorkspaceState",
            "WorkspaceInputValidation.normalizedColorHex",
            "scopedTabModelFactory",
        ] {
            XCTAssertTrue(source.contains(marker), "Missing WorkspaceModel marker: \(marker)")
        }
    }

    func testRestrictedProjectAndNoAccessRecoveryAreRendered() throws {
        let source = try read("Sources/KshiftUI/KshiftRootView.swift")
        for marker in [
            "project-access-restricted",
            "project-access-retry",
            "project-access-launcher",
            "workspace-access-recovery",
            "workspace-reload",
            "切换工作区？",
            "保留草稿并切换",
        ] {
            XCTAssertTrue(source.contains(marker), "Missing root recovery marker: \(marker)")
        }
    }

    private func read(_ relativePath: String) throws -> String {
        try String(
            contentsOf: root.appendingPathComponent(relativePath),
            encoding: .utf8
        )
    }
}
