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
            "workspace.openUtilityTab(.workspaceManagement)",
            "新建工作区…",
            "管理工作区…",
            "workspace-create-name",
            "workspace-create-color",
            "Picker(\"团队工作区标识颜色\"",
            "WorkspaceColorOption.options(including: colorHex)",
            "onCreated: ((Workspace) -> Void)?",
            "onCreated?(created)",
            "已激活",
            "minHeight: 44",
            "workspaceRoleSemantic(",
            "WorkspaceSwitcherMenuContent",
            "workspace-switcher-item-",
            "checkmark",
            "Text(item.name)",
        ] {
            XCTAssertTrue(source.contains(marker), "Missing switcher marker: \(marker)")
        }
        XCTAssertTrue(source.contains("item.kind.title"))
        XCTAssertTrue(source.contains("item.role?.title"))
        XCTAssertTrue(source.contains("WorkspaceInputValidation.normalizedColorHex"))
        XCTAssertFalse(source.contains("semanticText"))
        XCTAssertFalse(source.contains("Text(workspaceRoleSemantic("))
        XCTAssertFalse(source.contains("VStack(alignment: .leading, spacing: 1)"))
        XCTAssertFalse(source.contains("isPresentingManagement"))
        XCTAssertFalse(source.contains("WorkspaceManagementView(workspace: workspace)"))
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
            "workspace-save-general",
            "workspace-cancel-general",
            "workspace-members-list",
            "workspace-member-search",
            "workspace-member-candidate-",
            "workspace-member-add",
            "workspace-member-add-role",
            "workspace-member-selected-summary",
            "workspace-member-candidates-empty",
            "candidateEmptyMessage",
            "Color.secondary",
            "邀请成员",
            "Picker(\"工作区标识颜色\"",
            "Picker(\"邀请角色\"",
            "textFieldStyle(.roundedBorder)",
            "workspace-member-role-",
            "workspace-member-remove-",
            "workspace-permissions-matrix",
            "workspace-readonly-banner",
            "workspace-management-tab-content",
            "embeddedInTab",
            "managementForm",
            "if embeddedInTab",
            "仅所有者/管理员可查看成员",
            "个人空间仅你本人使用",
            "workspace-personal-create-team",
            "workspace-personal-open-team",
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
        XCTAssertFalse(source.contains("isPresentingAddRolePicker"))
        XCTAssertFalse(source.contains("addRoleOptionButton"))
        XCTAssertFalse(source.contains("TextField(\"\", text: $model.colorDraft)"))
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

    func testPersonalOnboardingUsesNativeGroupedSetupAndStableIdentifiers() throws {
        let onboarding = try read("Sources/KshiftUI/Workspace/PersonalWorkspaceOnboardingView.swift")
        for marker in [
            "struct PersonalWorkspaceOnboardingView",
            "Form {",
            ".formStyle(.grouped)",
            "Section(\"个人空间\")",
            "LabeledContent(\"名称\")",
            "TextField(",
            "Picker(",
            "KshiftThemeMode.allCases",
            "WorkspaceInputValidation.normalizedName",
            "WorkspaceInputValidation.normalizedColorHex",
            "completePersonalWorkspaceOnboarding",
            "skipPersonalWorkspaceOnboarding",
            "personal-onboarding-name",
            "personal-onboarding-color",
            "personal-onboarding-theme",
            "personal-onboarding-submit",
            "personal-onboarding-skip",
            "personal-onboarding-error",
            "开始使用",
            "稍后设置",
        ] {
            XCTAssertTrue(onboarding.contains(marker), "Missing onboarding marker: \(marker)")
        }
        for forbidden in [
            "LinearGradient",
            "GlassEffectContainer",
            "ultraThinMaterial",
            "RoundedRectangle",
            "background(Color",
            "shadow(",
        ] {
            XCTAssertFalse(
                onboarding.contains(forbidden),
                "Onboarding must stay a native grouped form: \(forbidden)"
            )
        }

        let root = try read("Sources/KshiftUI/KshiftRootView.swift")
        for marker in [
            "if workspace.shouldPresentPersonalOnboarding",
            "PersonalWorkspaceOnboardingView(workspace: workspace)",
            "await workspace.bootstrap()",
        ] {
            XCTAssertTrue(root.contains(marker), "Missing onboarding root marker: \(marker)")
        }

        let models = try read("Sources/KshiftUI/Workspace/WorkspaceModels.swift")
        for marker in [
            "public final class WorkspaceOnboardingStore",
            "public func hasCompleted(actorID:",
            "public func markCompleted(actorID:",
        ] {
            XCTAssertTrue(models.contains(marker), "Missing onboarding store marker: \(marker)")
        }

        let runtime = try read("Sources/KshiftUI/RuntimeEnvironment.swift")
        XCTAssertTrue(runtime.contains("WorkspaceOnboardingStore(defaults: defaults)"))
        XCTAssertTrue(runtime.contains("onboardingStore: workspaceOnboardingStore"))
        XCTAssertTrue(runtime.contains("KSHIFT_PERSONAL_ONBOARDING"))

        let shell = try read("Sources/KshiftUI/Workspace/MacWorkspaceShell.swift")
        XCTAssertTrue(shell.contains("trimmed.isEmpty ? \"个人空间\" : trimmed"))
        let tabs = try read("Sources/KshiftUI/Workspace/ProjectTabBar.swift")
        XCTAssertTrue(tabs.contains("private var personalWorkspaceTitle: String"))
        XCTAssertTrue(tabs.contains("personalWorkspaceTitle)，个人空间主页"))
    }

    func testWorkspaceOperationGuideUsesNativePopoverChecklistAndContextTips() throws {
        let views = try read("Sources/KshiftUI/Workspace/WorkspaceGuideViews.swift")
        for marker in [
            "struct WorkspaceGuideButton",
            "struct WorkspaceGuidePopover",
            "struct WorkspaceGuideTipBar",
            "ProgressView(value: Double(completedCount)",
            #"Text("已完成 \(completedCount)/\(topics.count)")"#,
            "快速上手 Kshift",
            "workspace-guide-button",
            "workspace-guide-popover",
            "workspace-guide-progress",
            "workspace-guide-topic-",
            "workspace-guide-checkbox-",
            "workspace-guide-action-",
            "workspace-guide-dismiss",
            "workspace-guide-tip-",
            "workspace-guide-tip-dismiss",
            "workspace-guide-tip-action",
            "WorkspaceGuideTipBar",
        ] {
            XCTAssertTrue(views.contains(marker), "Missing operation guide view marker: \(marker)")
        }
        for forbidden in [
            "LinearGradient",
            "GlassEffectContainer",
            "ultraThinMaterial",
            "RoundedRectangle",
            "shadow(",
        ] {
            XCTAssertFalse(views.contains(forbidden), "Guide must stay native and restrained: \(forbidden)")
        }

        let models = try read("Sources/KshiftUI/Workspace/WorkspaceGuideModels.swift")
        for marker in [
            "public enum WorkspaceGuideTopic",
            "public enum WorkspaceGuideSurface",
            "public final class WorkspaceGuideStore",
            "case switchViews",
            "case openProject",
            "case createTodo",
            "case completeTodo",
            "case quickEdit",
            "personalAggregateBoard",
            "projectBoard",
            "这里是个人项目的只读汇总",
            "再点一次会恢复为待处理",
            "markChecklistSeen",
            "setTopic",
            "dismiss(surface:",
            "workspaceGuideRecorder",
        ] {
            XCTAssertTrue(models.contains(marker), "Missing operation guide model marker: \(marker)")
        }

        let workspaceModel = try read("Sources/KshiftUI/Workspace/WorkspaceModel.swift")
        for marker in [
            "isWorkspaceGuidePresented",
            "guideCompletedTopics",
            "dismissedWorkspaceGuideTips",
            "openWorkspaceGuide",
            "dismissWorkspaceGuide",
            "toggleWorkspaceGuideTopic",
            "recordWorkspaceGuideTopic",
            "performWorkspaceGuideAction",
            "performWorkspaceGuideTipAction",
            "isWorkspaceGuideTipVisible",
            "dismissWorkspaceGuideTip",
            "updateWorkspaceGuidePresentation",
        ] {
            XCTAssertTrue(workspaceModel.contains(marker), "Missing WorkspaceModel guide marker: \(marker)")
        }

        let root = try read("Sources/KshiftUI/KshiftRootView.swift")
        for marker in [
            "WorkspaceGuideTipBar(",
            "surface: .personalLauncher",
            "workspaceGuideSurface",
            "workspaceGuideRecorder",
            "recordWorkspaceGuideTopic(.switchViews)",
        ] {
            XCTAssertTrue(root.contains(marker), "Missing root guide marker: \(marker)")
        }

        let tabBar = try read("Sources/KshiftUI/Workspace/ProjectTabBar.swift")
        XCTAssertTrue(tabBar.contains("WorkspaceGuideButton(workspace: workspace)"))

        let taskCard = try read("Sources/KshiftUI/TaskCard.swift")
        for marker in [
            "guideRecorder?(.completeTodo)",
            "guideRecorder?(.quickEdit)",
            "model.task(withID: task.id)?.status == .done",
        ] {
            XCTAssertTrue(taskCard.contains(marker), "Missing task-card guide recording marker: \(marker)")
        }

        let editor = try read("Sources/KshiftUI/TaskEditorView.swift")
        XCTAssertTrue(editor.contains("guideRecorder?(.createTodo)"))
        XCTAssertTrue(editor.contains("if createsTask"))

        let row = try read("Sources/KshiftUI/WorkList/WorkListRow.swift")
        XCTAssertTrue(row.contains("guideRecorder?(.quickEdit)"))

        let runtime = try read("Sources/KshiftUI/RuntimeEnvironment.swift")
        XCTAssertTrue(runtime.contains("KSHIFT_WORKSPACE_GUIDE"))
        XCTAssertTrue(runtime.contains("workspaceGuideStore.suppress(actorID: client.actorID)"))
    }

    func testWorkspaceSettingsAndManagementUseInPageUtilityTabs() throws {
        let models = try read("Sources/KshiftUI/Workspace/WorkspaceModels.swift")
        for marker in [
            "enum WorkspaceUtilityTabKind",
            "case settings",
            "case workspaceManagement",
            "workspace-tab-settings",
            "workspace-tab-management",
            "public let utilityKind: WorkspaceUtilityTabKind?",
            "public var isUtility: Bool",
        ] {
            XCTAssertTrue(models.contains(marker), "Missing utility tab model marker: \(marker)")
        }

        let model = try read("Sources/KshiftUI/Workspace/WorkspaceModel.swift")
        for marker in [
            "public var settingsContextModel",
            "public func openUtilityTab",
            "seenUtilityKinds",
            "utilityKind: $0.utilityKind",
            "activeTab.utilityKind == nil",
            "activeTab?.utilityKind != nil",
        ] {
            XCTAssertTrue(model.contains(marker), "Missing utility tab model behavior: \(marker)")
        }

        let tabBar = try read("Sources/KshiftUI/Workspace/ProjectTabBar.swift")
        for marker in [
            "utilityKind.systemImage",
            "utilityKind.accessibilityIdentifier",
            "utilityKind.title(for: workspace.currentWorkspace?.kind)",
            "tab.utilityKind == nil",
        ] {
            XCTAssertTrue(tabBar.contains(marker), "Missing utility tab bar marker: \(marker)")
        }

        let root = try read("Sources/KshiftUI/KshiftRootView.swift")
        for marker in [
            "if tab.utilityKind != nil",
            "MacWorkspaceLauncherShell(workspace: workspace)",
            "KshiftAppSettingsView(",
            "embeddedInTab: true",
            "onOpenWorkspaceManagement",
            "workspace.openUtilityTab(.workspaceManagement)",
            "WorkspaceManagementView(",
        ] {
            XCTAssertTrue(root.contains(marker), "Missing utility tab content marker: \(marker)")
        }

        let settingsGear = try read("Sources/KshiftUI/Settings/SettingsGearButton.swift")
        XCTAssertTrue(settingsGear.contains("workspace.openUtilityTab(.settings)"))
        XCTAssertFalse(settingsGear.contains(".sheet"))

        let settings = try read("Sources/KshiftUI/Settings/KshiftAppSettingsView.swift")
        XCTAssertTrue(settings.contains("workspace.settingsContextModel"))
        XCTAssertTrue(settings.contains("settingsSidebarList"))
        XCTAssertTrue(settings.contains("if embeddedInTab"))
        XCTAssertTrue(settings.contains("if !embeddedInTab"))
        XCTAssertTrue(settings.contains("onOpenWorkspaceManagement"))

        let management = try read("Sources/KshiftUI/Workspace/WorkspaceManagementView.swift")
        XCTAssertTrue(management.contains("embeddedInTab"))
        XCTAssertTrue(management.contains("workspace-management-tab-content"))
    }

    func testLeftWorkspaceSwitcherIsSoleProjectSwitcherAndTitlebarKeepsProjectTabs() throws {
        let source = try read("Sources/KshiftUI/Workspace/MacFullHeightSidebarView.swift")
        XCTAssertEqual(source.components(separatedBy: "WorkspaceSwitcherButton").count - 1, 1)
        XCTAssertFalse(source.contains("ProjectSwitcherButton"))
        XCTAssertFalse(source.contains("ProjectSwitcherStyle"))

        let shell = try read("Sources/KshiftUI/Workspace/MacWorkspaceShell.swift")
        XCTAssertFalse(shell.contains("MacWorkspaceProjectSwitcher"))
        XCTAssertFalse(shell.contains("ProjectSwitcherButton("))
        XCTAssertFalse(shell.contains("style: .titlebar"))
        XCTAssertTrue(shell.contains("ProjectTabBar(workspace: workspace, presentation: .windowTitle)"))

        let sidebar = try read("Sources/KshiftUI/SidebarView.swift")
        XCTAssertNotNil(sidebar.range(of: "WorkspaceSwitcherButton"))
        XCTAssertFalse(sidebar.contains("ProjectSwitcherButton"))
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
            "MacWorkspaceLauncherShell(workspace: workspace)",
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
            "MacWorkspaceLauncherSidebarView(workspace: workspace)",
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
        for forbidden in [
            "project-search",
            "launcher-project-",
            "LauncherSidebarProjectRow",
            "LauncherSidebarActionRow",
            "project-create-entry",
            "project-github-import-entry",
            "launcherContent",
        ] {
            XCTAssertFalse(
                shell.contains(forbidden),
                "Launcher Sidebar must not render project browsing content: \(forbidden)"
            )
        }
    }

    func testPersonalWorkspaceSidebarProvidesDefaultViewsAndSettings() throws {
        let sidebar = try read("Sources/KshiftUI/Workspace/MacFullHeightSidebarView.swift")
        for marker in [
            "PersonalWorkspaceSidebarSections",
            "SidebarSectionTitle(\"工作视图\")",
            "PersonalProfileSettingsButton",
        ] {
            XCTAssertTrue(sidebar.contains(marker), "Missing personal sidebar marker: \(marker)")
        }
        for forbidden in [
            "SidebarSectionTitle(\"项目\"",
            "workspace.personalAccessibleProjects",
            "personal-project-",
            "personal-projects-empty",
            "personal-project-launcher",
            "PersonalWorkspaceProjectRow",
        ] {
            XCTAssertFalse(
                sidebar.contains(forbidden),
                "Personal sidebar must not render project browsing content: \(forbidden)"
            )
        }

        let shell = try read("Sources/KshiftUI/Workspace/MacWorkspaceShell.swift")
        for marker in [
            "if isPersonalWorkspace {",
            "personalSidebarContent",
            "PersonalWorkspaceSidebarSections(",
            "selectedMode: workspace.personalWorkViewSelection",
            "workspace.openPersonalWorkView(mode)",
            "PersonalProfileSettingsButton(",
            "guard workspace.currentWorkspace?.kind == .personal else { return \"未选择项目\" }",
            "trimmed.isEmpty ? \"个人空间\" : trimmed",
            "teamSidebarContent",
            "从项目启动器选择或新建项目。",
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
            "private var personalWorkspaceTitle: String",
            "private var displayTitle: String",
            "return trimmed.isEmpty ? \"个人空间\" : trimmed",
            "personalWorkspaceTitle)，个人空间主页",
        ] {
            XCTAssertTrue(tabBar.contains(marker), "Missing personal home tab marker: \(marker)")
        }

        let profile = try read("Sources/KshiftUI/Settings/SettingsGearButton.swift")
        for marker in [
            "struct PersonalProfileSettingsButton",
            "workspace.openUtilityTab(.settings)",
            ".accessibilityLabel(\"个人设置\")",
            ".accessibilityIdentifier(\"settings-button\")",
        ] {
            XCTAssertTrue(profile.contains(marker), "Missing personal settings entry marker: \(marker)")
        }
        XCTAssertFalse(profile.contains("isShowingSettings"))
        XCTAssertFalse(profile.contains("KshiftAppSettingsView"))

        let settings = try read("Sources/KshiftUI/Settings/KshiftAppSettingsView.swift")
        for marker in [
            "init(\n        workspace: WorkspaceModel",
            "embeddedInTab",
            "onOpenWorkspaceManagement",
            "workspace.settingsContextModel",
            "settingsSidebarList",
            "if embeddedInTab",
            "管理工作区…",
            "settings-manage-workspace",
            "settings-schedule-requires-project",
            "Section(\"当前空间\")",
        ] {
            XCTAssertTrue(settings.contains(marker), "Missing workspace settings marker: \(marker)")
        }
        XCTAssertTrue(settings.contains("if !embeddedInTab"))
    }

    func testMacProjectLauncherUsesFocusedContentAndProjectSwitcherList() throws {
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
            "workspaceAccessibilityContextText",
            "workspace.currentWorkspace?.name ?? \"未选择工作区\"",
            "context == .switcher ? \"project-switcher-list\" : \"project-launcher\"",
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
        XCTAssertTrue(source.contains("project-switcher-workspace-context"))
        XCTAssertTrue(source.contains("launcher-open-new-tab-"))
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

    func testPersonalWorkViewReusesProjectWorkViewTemplateAsReadOnlyAggregate() throws {
        let workspaceModel = try read("Sources/KshiftUI/Workspace/WorkspaceModel.swift")
        for marker in [
            "public private(set) var personalWorkSnapshots",
            "public private(set) var personalWorkModel",
            "personalWorkListSession: WorkListSession?",
            "public private(set) var isLoadingPersonalWork",
            "public private(set) var personalWorkLoadMessage",
            "public func loadPersonalWorkSnapshots",
            "withTaskGroup(of: PersonalSnapshotFetch.self)",
            "orderedPersonalSnapshots(for:",
            "personalSnapshotCache",
            "applyWorkspaceAggregate(",
        ] {
            XCTAssertTrue(workspaceModel.contains(marker), "Missing personal aggregate marker: \(marker)")
        }
        let loadStart = try XCTUnwrap(workspaceModel.range(of: "public func loadPersonalWorkSnapshots"))
        let applyStart = try XCTUnwrap(workspaceModel.range(of: "private func applyPendingPersonalViewModeIfNeeded"))
        let loadBody = workspaceModel[loadStart.lowerBound..<applyStart.lowerBound]
        XCTAssertFalse(loadBody.contains("execute("), "Personal aggregate loading must stay read-only")
        XCTAssertFalse(loadBody.contains("saveTask("), "Personal aggregate loading must not mutate tasks")

        let appModel = try read("Sources/KshiftUI/AppModel.swift")
        for marker in [
            "public var isReadOnlyAggregate: Bool",
            "func applyWorkspaceAggregate(",
            "aggregateProjectLookup",
            "aggregateRefreshHandler",
            "guard !isReadOnlyAggregate",
            "guard !isTaskReadOnly else { return false }",
        ] {
            XCTAssertTrue(appModel.contains(marker), "Missing read-only aggregate guard: \(marker)")
        }

        let root = try read("Sources/KshiftUI/KshiftRootView.swift")
        for marker in [
            "workspace.personalWorkModel",
            "workspace.personalWorkListSession",
            "ProjectWorkspaceContentView(",
            "identifiedRootContent",
            #"personal-work-view-\(model.viewMode.rawValue)"#,
            "personal-work-aggregate-loading",
            "personal-work-aggregate-error",
            "personal-work-aggregate-empty",
            "personal-work-aggregate-retry",
        ] {
            XCTAssertTrue(root.contains(marker), "Missing shared-template personal aggregate marker: \(marker)")
        }
        XCTAssertFalse(root.contains("PersonalWorkspaceWorkView"))
        XCTAssertFalse(root.contains("PersonalSchedulePersonGroup"))
        XCTAssertFalse(root.contains("PersonalProjectWorkGroup"))
        XCTAssertFalse(root.contains("PersonalDateWorkGroup"))

        let planner = try read("Sources/KshiftUI/PlannerView.swift")
        for marker in [
            "PeopleScheduleView(model: model",
            "WorkListView(",
            "BoardView(model: model)",
            "CalendarView(model: model)",
            "showsFloatingAddButton",
        ] {
            XCTAssertTrue(planner.contains(marker), "Planner template is missing shared concrete view: \(marker)")
        }

        let oldPersonalView = self.root.appendingPathComponent(
            "Sources/KshiftUI/Workspace/PersonalWorkspaceWorkView.swift"
        )
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: oldPersonalView.path),
            "Personal work views must not keep a second custom list template"
        )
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
            "shouldPresentPersonalOnboarding",
            "completePersonalWorkspaceOnboarding",
            "skipPersonalWorkspaceOnboarding",
            "WorkspaceOnboardingStore",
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

    func testPeopleScheduleCountsOnlyRealMembersAndAggregateHonorsProjectMembership() throws {
        let schedule = try read("Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift")
        for marker in [
            "private var personCount: Int",
            "rows.filter { $0.person != nil }.count",
            #"人员排期，\(personCount) 人"#,
            #"\(visibleTaskCount) 项任务 · \(personCount) 人"#,
        ] {
            XCTAssertTrue(schedule.contains(marker), "Missing member-count marker: \(marker)")
        }
        XCTAssertFalse(
            schedule.contains("rows.count"),
            "Unassigned rows must not be counted as workspace members"
        )

        let appModel = try read("Sources/KshiftUI/AppModel.swift")
        for marker in [
            #"let projectMemberIDs = Set(snapshots.flatMap(\.project.memberIDs))"#,
            "projectMemberIDs.contains($0.id) && seenPeople.insert($0.id).inserted",
            #"let memberIDs = snapshots.flatMap(\.project.memberIDs)"#,
        ] {
            XCTAssertTrue(appModel.contains(marker), "Missing aggregate membership marker: \(marker)")
        }
        XCTAssertFalse(appModel.contains(#"snapshots.flatMap(\.project.memberIDs) + people.map(\.id)"#))

        let demo = try read("Sources/KshiftCore/DemoClient.swift")
        for marker in [
            #"let personalMemberIDs = personalPeople.map(\.id)"#,
            "func projectPeople(_ project: ProjectSummary) -> [Person]",
            "private func scopedPeople(_ candidates: [Person], project: ProjectSummary) -> [Person]",
            "private func validateDemoAssignees(projectID: String, command: TaskCommand) throws",
        ] {
            XCTAssertTrue(demo.contains(marker), "Missing demo membership invariant marker: \(marker)")
        }

        let migration = try read("migrations/0020_workspace_boundary.sql")
        XCTAssertTrue(migration.contains("personal workspace only permits its owner"))
        XCTAssertTrue(migration.contains("project member must belong to the project workspace"))
    }

    func testAdaptiveMobileShellIsContainerDrivenAndKeepsSessionTreeMounted() throws {
        let root = try read("Sources/KshiftUI/KshiftRootView.swift")
        for marker in [
            "KshiftAdaptiveLayoutState",
            "GeometryReader",
            "systemCompactOverride: systemCompactOverride",
            "workspace.platform.platform == .iOS && systemHorizontalSizeClass == .compact",
            "mode.usesCompactLayout ? .compact : .regular",
            ".environment(\\.kshiftAdaptiveLayoutMode, mode)",
            "adaptive-shell-",
            "synchronizeAdaptiveLayout",
            ".id(tab.id)",
            "model.platformCapabilities.platform == .macOS",
            "MacWorkspaceShell(",
            "macWorkspaceDetail",
            "hidesPlannerHeader: usesFullHeightMacShell",
            "showsSystemWindowToolbar",
            "model.platformCapabilities.platform != .macOS",
        ] {
            XCTAssertTrue(root.contains(marker), "Missing adaptive root marker: \(marker)")
        }
        XCTAssertFalse(root.contains(".id(layoutMode)"))
        XCTAssertFalse(root.contains(".id(adaptiveLayoutMode)"))
        XCTAssertFalse(root.contains("minWidth: 940"))

        let macApp = try read("Apps/KshiftMacOS/KshiftMacOSApp.swift")
        for marker in [
            "AppKitResponsiveWindowCoordinator",
            "onAdaptiveLayoutModeChange",
            "responsiveWindowCoordinator.update(layoutMode: mode)",
            "responsiveWindowCoordinator.attach(to: window)",
            "KshiftAdaptiveViewportMetrics.minimumWindowWidth",
            "KshiftAdaptiveViewportMetrics.minimumWindowHeight",
        ] {
            XCTAssertTrue(macApp.contains(marker), "Missing adaptive app marker: \(marker)")
        }
        XCTAssertFalse(macApp.contains("minWidth: 940"))

        let coordinator = try read("Sources/KshiftAppKitAdapter/AppKitResponsiveWindowCoordinator.swift")
        for marker in [
            "applyMinimumSize(for: .mobile",
            "mobileMinimumWidth",
            "window.minSize",
            "applyMobileViewport",
            "applyDesktopViewport",
            "lastDesktopContentSize",
            "NSWindow.didResizeNotification",
            "window.setFrame",
        ] {
            XCTAssertTrue(coordinator.contains(marker), "Missing window coordinator marker: \(marker)")
        }
        XCTAssertFalse(coordinator.contains("maxSize"))

        let shell = try read("Sources/KshiftUI/Workspace/MacWorkspaceShell.swift")
        for marker in [
            "adaptiveLayoutMode == .desktop",
            "detail",
            ".padding(.leading, sidebarLeadingInset)",
            ".padding(.top, showsDesktopChrome",
        ] {
            XCTAssertTrue(shell.contains(marker), "Missing adaptive shell marker: \(marker)")
        }

        let planner = try read("Sources/KshiftUI/PlannerView.swift")
        for marker in [
            "compactViewModeMenu",
            "compactSearchButton",
            "compactBoardToolbar",
            "compactBoardOverflowMenu",
            "horizontalSizeClass == .regular",
        ] {
            XCTAssertTrue(planner.contains(marker), "Missing compact planner marker: \(marker)")
        }

        let tabs = try read("Sources/KshiftUI/Workspace/ProjectTabBar.swift")
        XCTAssertTrue(tabs.contains("if horizontalSizeClass == .compact"))
        XCTAssertTrue(tabs.contains("SettingsGearButton(workspace: workspace)"))

        let timeline = try read("Sources/KshiftUI/CalendarTimelineView.swift")
        XCTAssertEqual(timeline.components(separatedBy: ".modifier(PinnedMobileGutter())").count - 1, 3)
        XCTAssertTrue(timeline.contains(".scrollView(axis: .horizontal)"))
        XCTAssertTrue(timeline.contains("mobileGutter"))
        XCTAssertTrue(timeline.contains("mobileHeader"))
        XCTAssertTrue(timeline.contains("mobileColumn"))
        XCTAssertTrue(timeline.contains("initialVisibleDayCount"))

        let launcher = try read("Sources/KshiftUI/Workspace/ProjectLauncherView.swift")
        XCTAssertTrue(launcher.contains("adaptiveLayoutMode == .desktop"))
        XCTAssertTrue(launcher.contains("workspace.platform.platform == .iOS || adaptiveLayoutMode == .mobile"))

        let settings = try read("Sources/KshiftUI/Settings/KshiftAppSettingsView.swift")
        XCTAssertTrue(settings.contains("updateController.platform.platform == .macOS && adaptiveLayoutMode == .desktop"))
        XCTAssertTrue(settings.contains(".onChange(of: adaptiveLayoutMode)"))

        let taskCard = try read("Sources/KshiftUI/TaskCard.swift")
        XCTAssertTrue(taskCard.contains("model.platformCapabilities.platform == .macOS && horizontalSizeClass == .regular"))

        let editor = try read("Sources/KshiftUI/TaskEditorView.swift")
        XCTAssertTrue(editor.contains("usesMacOSPointerLayout ? .menu : .segmented"))
        XCTAssertTrue(editor.contains("usesMacOSPointerLayout ? .pointer : .touch"))

        let workList = try read("Sources/KshiftUI/WorkList/WorkListView.swift")
        XCTAssertTrue(workList.contains("usesMacOSPointerChrome"))

        let schedule = try read("Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift")
        XCTAssertTrue(schedule.contains("usesMacOSPointerChrome"))
        XCTAssertTrue(schedule.contains("usesTouchMetrics: model.platformCapabilities.platform == .iOS"))
    }


    func testCompactMacUsesBoundedMobilePresentationsAndFourTaskLists() throws {
        let root = try read("Sources/KshiftUI/KshiftRootView.swift")
        XCTAssertTrue(root.contains(".mobileWindowHost(enabled: mode == .mobile && workspace.platform.platform == .macOS)"))
        let surface = try read("Sources/KshiftUI/Mobile/MobilePresentation.swift")
        for marker in ["MobileLayerHost", "usesMobileWindow", ".accessibilityHidden(", ".allowsHitTesting(",
                       "source.sheet(", "source.alert(", "source.popover(", "mobilePageCovered, covered", "MobileMenu", "MobilePicker"] {
            XCTAssertTrue(surface.contains(marker), marker)
        }
        for file in ["Mobile/MobileShellView", "Settings/KshiftAppSettingsView", "Workspace/WorkspaceManagementView",
                     "Workspace/ProjectLauncherView", "Mobile/MobileComponents", "Mobile/MobileBoardView",
                     "Mobile/MobileCalendarView", "Mobile/MobilePeopleScheduleView"] {
            let view = try read("Sources/KshiftUI/\(file).swift")
            for marker in [".sheet(", ".alert(", ".confirmationDialog("] {
                XCTAssertFalse(view.contains(marker), "\(file) bypasses the window presentation host: \(marker)")
            }
        }
        let board = try read("Sources/KshiftUI/Mobile/MobileBoardView.swift")
        XCTAssertTrue(board.contains("mobile-board-quadrant-"))
        XCTAssertTrue(board.contains("metadataStyle: .quadrant"))
        XCTAssertTrue(board.contains("mobile-board-items-"))
        XCTAssertTrue(board.contains("mobile-board-empty-"))
        XCTAssertFalse(board.contains("firstTitle"))
        XCTAssertFalse(board.contains("summary.count"))
        let shell = try read("Sources/KshiftUI/Mobile/MobileShellView.swift")
        for marker in ["boardNavigationBar", "mobileBoardScope.navigationTitle", "BoardGroupingPicker(model: model, fallback: .priority)", "mobile-board-list", "mobile-board-back"] {
            XCTAssertTrue(shell.contains(marker), marker)
        }
    }

    func testMobileShellUsesDedicatedIOSNavigationTabsAndSheets() throws {
        let root = try read("Sources/KshiftUI/KshiftRootView.swift")
        for marker in [
            "else if mode == .mobile {",
            "MobileShellView(workspace: workspace)",
        ] {
            XCTAssertTrue(root.contains(marker), "Missing mobile root marker: \(marker)")
        }

        let shell = try read("Sources/KshiftUI/Mobile/MobileShellView.swift")
        for marker in [
            "struct MobileShellView",
            "private enum MobileDestination",
            "private enum MobilePanel",
            "private enum MobilePresentedSheet",
            "case todos",
            "case calendar",
            "case board",
            "case schedule",
            "private var topNavigationBar",
            "private var mobileTabBar",
            "private var mobileTabBarSurface",
            "MobileGlassCapsule",
            "MobileGlassActionGroup",
            "mobile-navigation-actions",
            "contextIdentityIcon",
            "contextIdentityColorHex",
            "contextIdentitySymbol",
            "square.stack.3d.up.fill",
            ".frame(width: 28, height: 28)",
            "mobile-navigation-bar",
            "mobile-utility-navigation-bar",
            "frame(maxWidth: 348)",
            "mobile-context-button",
            "mobile-search-button",
            "mobile-overflow-menu",
            "mobile-tab-todos",
            "mobile-tab-calendar",
            "mobile-tab-board",
            "mobile-tab-schedule",
            "presentNewTaskForCurrentView",
            "ProjectLauncherView(",
            "showsWorkspaceSwitcher: false",
            "TaskEditorView(",
            "onQuickDismiss:",
            "TaskDetailView(model: model, taskID: taskID)",
            "KshiftAppSettingsView(",
            "WorkspaceManagementView(",
            "embeddedInTab: false",
            "MobileContextSheet",
            "mobile-context-sheet",
            "FilterPopover(model: model, adaptsToSheet: true)",
            "TabView(selection: Binding(",
            "Tab(destination.title, systemImage: destination.symbol, value: destination)",
            "NavigationStack {",
            "projectToolbar(model)",
            "get: { MobileDestination(viewMode: model.viewMode) }",
            ".safeAreaInset(edge: .bottom",
            "ToolbarSpacer(.fixed, placement: .primaryAction)",
            ".presentationDetents([.large])",
            "WorkspaceGuidePopover",
            "NewWorkspaceSheet",
            ".mobileSheet(item: presentedSheetBinding, onDismiss: finishContextAction)",
        ] {
            XCTAssertTrue(shell.contains(marker), "Missing mobile shell marker: \(marker)")
        }
        let glassChrome = try read("Sources/KshiftUI/Mobile/MobileGlassChrome.swift")
        for marker in [
            "struct MobileGlassCapsule",
            "struct MobileGlassActionGroup",
            "GlassEffectContainer",
            ".glassEffect(",
            ".regular.interactive()",
            "Capsule(style: .continuous)",
            "reduceTransparency",
            "colorSchemeContrast",
        ] {
            XCTAssertTrue(glassChrome.contains(marker), "Missing mobile glass chrome marker: \(marker)")
        }
        if let barStart = shell.range(of: "private var standardNavigationBar: some View"),
           let barEnd = shell.range(of: "private var searchButton: some View") {
            let standardBar = String(shell[barStart.lowerBound..<barEnd.lowerBound])
            XCTAssertTrue(standardBar.contains("contextButton"))
            XCTAssertTrue(standardBar.contains("MobileGlassActionGroup"))
            XCTAssertFalse(
                standardBar.contains("MobileGlassCapsule"),
                "The project context must not be wrapped in a glass capsule."
            )
        } else {
            XCTFail("Could not isolate standardNavigationBar source.")
        }
        if let contextStart = shell.range(of: "private var contextButton: some View"),
           let contextEnd = shell.range(of: "private var contextIdentityIcon: some View") {
            let context = String(shell[contextStart.lowerBound..<contextEnd.lowerBound])
            XCTAssertTrue(context.contains("contextIdentityIcon"))
            XCTAssertTrue(context.contains("Text(contextPrimaryTitle)"))
            XCTAssertFalse(context.contains("Text(contextSecondaryTitle)"))
            XCTAssertFalse(context.contains("VStack"))
            XCTAssertFalse(context.contains("Circle()"))
        } else {
            XCTFail("Could not isolate contextButton source.")
        }
        XCTAssertFalse(shell.contains("background(.bar)"))
        for forbidden in [
            "ProjectTabBar",
            "MacWorkspaceShell",
            "SummaryStrip",
            "ProjectWorkspaceContentView",
            "NavigationSplitView",
            "macWorkspaceToolbar",
            "taskEditorPopover",
            "MobileFloatingAddButton",
            "maxWidth: 402",
            "ultraThinMaterial",
        ] {
            XCTAssertFalse(
                shell.contains(forbidden),
                "Mobile shell must not leak desktop chrome: \(forbidden)"
            )
        }
        XCTAssertEqual(
            shell.components(separatedBy: "mobile-add-task").count - 1,
            1,
            "Mobile shell must expose only one primary creation control"
        )
        XCTAssertEqual(
            shell.components(separatedBy: "presentNewTaskForCurrentView").count - 1,
            1,
            "Mobile shell must expose only one creation action"
        )
        XCTAssertFalse(shell.contains("+ 新建任务"))
        XCTAssertFalse(shell.contains("ProjectTabBar"))
    }

    func testMobileViewsUseNativeGroupedRowsAndSingleDateNavigation() throws {
        let schedule = try read("Sources/KshiftUI/Mobile/MobilePeopleScheduleView.swift")
        for marker in [
            "identifier: \"mobile-schedule\"",
            "mobile-schedule-date-strip",
            "mobile-schedule-presentation",
            "MobileDateNavigation(",
            "model.schedulePresentation.symbol",
            "@ScaledMetric(relativeTo: .body)",
            "private var stripDays",
            "ForEach(days, id: \\.self)",
            "dateCell",
            "Section(\"周期\")",
            "List",
            "MobileTaskRow(",
            "showsContextHeader: false",
            "mobile-people-schedule",
        ] {
            XCTAssertTrue(schedule.contains(marker), "Missing mobile schedule marker: \(marker)")
        }
        for forbidden in [
            "periodRow",
            "SummaryStrip",
            "ProjectTabBar",
            "PlannerViewMode",
            "scheduleDensity",
        ] {
            XCTAssertFalse(
                schedule.contains(forbidden),
                "Mobile schedule must not leak desktop controls: \(forbidden)"
            )
        }

        let board = try read("Sources/KshiftUI/Mobile/MobileBoardView.swift")
        for marker in [
            "PlannerBoardLayout.columns",
            "boardGrid(",
            "mobile-board-statuses",
            "listHeading(count:",
            "mobile-board-status-picker",
            "TaskStatus.allCases",
            ".pickerStyle(.inline)",
            "mobile-add-task",
            "List",
            "MobileTaskRow(",
            "showsTrailingMenu: true",
            "mobile-board-task-list",
            "mobile-board-empty",
        ] {
            XCTAssertTrue(board.contains(marker), "Missing mobile board marker: \(marker)")
        }
        XCTAssertFalse(board.contains(".pickerStyle(.segmented)"))
        XCTAssertFalse(board.contains("ScrollView(.horizontal"))
        XCTAssertFalse(board.contains("ProjectTabBar"))

        let taskList = try read("Sources/KshiftUI/Mobile/MobileTaskListView.swift")
        for marker in [
            "case overdue",
            "case today",
            "case tomorrow",
            "case thisWeek",
            "case later",
            "case completed",
            "groupedTasks",
            "List",
            "MobileTaskRow(",
            "metadataStyle: .list",
            "mobile-task-list-view",
        ] {
            XCTAssertTrue(taskList.contains(marker), "Missing mobile task list marker: \(marker)")
        }
        XCTAssertFalse(taskList.contains("ProjectTabBar"))
        XCTAssertFalse(taskList.contains("summary"))

        let components = try read("Sources/KshiftUI/Mobile/MobileComponents.swift")
        for marker in [
            "struct MobileEmptyState",
            "struct MobileDateNavigation",
            "ViewThatFits(in: .horizontal)",
            "if !model.isTaskReadOnly",
            "model.filter.reset()",
            "struct MobileTaskRow",
            "task.priority.tint",
            "task.status.symbol",
            ".fixedSize(horizontal: false, vertical: true)",
            ".frame(width: 3, height: 30)",
            ".frame(minHeight: 56)",
            ".frame(width: 44, height: 44)",
            ".mobileContextMenu",
            "mobile-task-row-",
            "mobile-task-status-",
            "mobile-task-more-",
            ".listRowInsets(EdgeInsets())",
            "struct MobileRangeDatePickerButton",
        ] {
            XCTAssertTrue(components.contains(marker), "Missing mobile component marker: \(marker)")
        }
        for forbidden in [
            "StatusBadge",
            "PriorityBadge",
            "Capsule()",
            "GlassEffectContainer",
            "ultraThinMaterial",
        ] {
            XCTAssertFalse(
                components.contains(forbidden),
                "Mobile components must avoid duplicate pills and glass chrome: \(forbidden)"
            )
        }

        let calendar = try read("Sources/KshiftUI/Mobile/MobileCalendarView.swift")
        for marker in [
            "MobileDateNavigation(",
            "identifier: \"mobile-calendar\"",
            "presentationMenu",
            "ForEach(CalendarPresentation.allCases)",
            ".pickerStyle(.inline)",
            "model.calendarPresentation.title",
            "CalendarView(model: model)",
            "mobileAgendaList",
            "MobileTaskRow(",
            "mobile-calendar-list-view",
            "mobile-calendar-presentation",
            "mobile-calendar-container",
        ] {
            XCTAssertTrue(calendar.contains(marker), "Missing mobile calendar marker: \(marker)")
        }
        for forbidden in [
            "PlannerViewMode", "SummaryStrip", "ProjectTabBar", "scheduleDensity",
            ".pickerStyle(.segmented)", "timeScalePicker", "mobile-calendar-presentation-list",
        ] {
            XCTAssertFalse(
                calendar.contains(forbidden),
                "Mobile calendar must not leak desktop controls: \(forbidden)"
            )
        }
    }

    func testMobileTaskSheetsUseIOSNavigationBarAndNarrowForm() throws {
        let shell = try read("Sources/KshiftUI/Mobile/MobileShellView.swift")
        XCTAssertTrue(shell.contains("presentedSheetBinding"))
        XCTAssertTrue(shell.contains("private var quickDraft: TaskDraft?"))
        XCTAssertTrue(shell.contains(".accessibilityHidden(composer != nil)"))
        XCTAssertTrue(shell.contains(".allowsHitTesting(composer == nil)"))
        XCTAssertTrue(shell.contains("case detail(String)"))

        let editor = try read("Sources/KshiftUI/TaskEditorView.swift")
        for marker in [
            "private var quickComposer",
            "mobile-quick-composer",
            "mobile-input-expand",
            "discard-task-changes",
            "private var mobileSheetBody",
            "private var mobileEditorNavigationBar",
            "private var mobileEditorContent",
            "private var mobileInputSection",
            "private var mobilePropertySection",
            "private var mobileScheduleSection",
            "private var mobileKeyboardAccessoryBar",
            "private var mobileTitleKeyboardToolbar",
            "safeAreaInset(edge: .bottom",
            "showsToolbar: false",
            "pendingMobileMarkdownCommand",
            "MobileMarkdownKeyboardToolbar(",
            "mobile-keyboard-task-toolbar",
            "mobile-input-priority-menu",
            "mobile-input-status-menu",
            "mobile-input-schedule-menu",
            "mobile-input-assignee-menu",
            "mobile-input-repeat",
            "mobile-input-travel",
            "mobile-input-reminder",
            "mobile-input-tags",
            "mobile-task-project",
            "adaptiveLayoutMode == .mobile",
            "content.mobileSheet(item: $draft)",
            "if adaptiveLayoutMode == .mobile",
            "ToolbarItem(placement: .cancellationAction)",
            "ToolbarItem(placement: .confirmationAction)",
            "ToolbarItem(placement: .principal)",
            ".accessibilityIdentifier(\"task-editor-more\")",
            ".accessibilityIdentifier(\"save-task\")",
            "isReadOnly ? \"close-task-editor\" : \"cancel-task-editor\"",
        ] {
            XCTAssertTrue(editor.contains(marker), "Missing mobile editor marker: \(marker)")
        }

        let mobileBody = editor
            .components(separatedBy: "private var mobileSheetBody: some View {")
            .last?
            .components(separatedBy: "private var titleText: String {")
            .first ?? ""
        XCTAssertTrue(mobileBody.contains("NavigationStack"))
        XCTAssertTrue(mobileBody.contains("mobileEditorNavigationBar"))
        XCTAssertTrue(mobileBody.contains("mobileEditorContent"))
        XCTAssertTrue(mobileBody.contains("safeAreaInset(edge: .bottom"))
        XCTAssertFalse(mobileBody.contains("compactSheetContent"))
        XCTAssertFalse(mobileBody.contains(".navigationTitle(titleText)"))
        XCTAssertFalse(mobileBody.contains("sheetFooter"))
        XCTAssertTrue(mobileBody.contains(".formStyle(.grouped)"))
        XCTAssertFalse(mobileBody.contains("maxWidth: isCompactWidth ? 402"))
        XCTAssertFalse(mobileBody.contains("minHeight: isCompactWidth ? 560"))
        XCTAssertFalse(editor.contains("TaskEditorView(model: model, initialDraft: draft, presentation: .popover)"))
        XCTAssertFalse(editor.contains(".popover(item: $draft, attachmentAnchor: .rect(.bounds), arrowEdge: .top)"))

        for relativePath in [
            "Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift",
            "Sources/KshiftUI/PeopleSchedule/PeopleScheduleCalendarView.swift",
        ] {
            let source = try read(relativePath)
            XCTAssertFalse(source.contains("presentation: .popover"))
            XCTAssertFalse(source.contains(".popover(item: $draft"))
            XCTAssertTrue(source.contains(".taskEditorPopover("))
        }

        let components = try read("Sources/KshiftUI/Mobile/MobileComponents.swift")
        let toolbar = try XCTUnwrap(components.components(separatedBy: "struct MobileInputToolbar").last)
        for identifier in ["mobile-keyboard-more-menu", "mobile-keyboard-back", "mobile-input-dismiss-keyboard"] {
            XCTAssertTrue(toolbar.contains(identifier), identifier)
        }
        XCTAssertFalse(toolbar.contains("ScrollView(.horizontal"))
        XCTAssertTrue(toolbar.contains(".frame(height: 52)"))
        XCTAssertTrue(mobileBody.contains("MobileInputToolbar(onDismiss:"))
        XCTAssertFalse(mobileBody.contains("ScrollView(.horizontal"))

        let markdown = try read("Sources/KshiftUI/Markdown/MarkdownEditorView.swift")
        for marker in [
            "struct MobileMarkdownKeyboardToolbar",
            "MobileInputToolbar(onDismiss:",
            "activeFormatsBinding",
            "formatCommandBinding",
            "onFocusChange",
            "mobile-keyboard-markdown-toolbar",
            "mobile-markdown-formats",
            "mobile-markdown-mode-source",
            "mobile-markdown-mode-live",
            "MarkdownViewMode.allCases",
        ] {
            XCTAssertTrue(markdown.contains(marker), "Missing mobile markdown input marker: \(marker)")
        }

        let filter = try read("Sources/KshiftUI/FilterPopover.swift")
        for marker in [
            "let adaptsToSheet: Bool",
            "init(model: AppModel, adaptsToSheet: Bool = false)",
            "if adaptsToSheet",
            "MobileUtilityPage(",
            "mobileFilterForm",
            "mobile-filter-summary",
            "dynamicTypeSize.isAccessibilitySize ? 1 : 2",
            ".accessibilityElement(children: .contain)",
            "close-filter-popover",
        ] {
            XCTAssertTrue(filter.contains(marker), "Missing adaptive mobile filter marker: \(marker)")
        }
    }

    private func read(_ relativePath: String) throws -> String {
        try String(
            contentsOf: root.appendingPathComponent(relativePath),
            encoding: .utf8
        )
    }
}
