import KshiftCore
import SwiftUI

struct MacWorkspaceShell<Detail: View>: View {
    @ObservedObject var model: AppModel
    @ObservedObject var workspace: WorkspaceModel
    private let detail: Detail

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSidebarCollapsed = false
    @State private var titlebarWidth: CGFloat = 0

    init(
        model: AppModel,
        workspace: WorkspaceModel,
        @ViewBuilder detail: () -> Detail
    ) {
        self.model = model
        self.workspace = workspace
        self.detail = detail()
    }

    var body: some View {
        HStack(spacing: 0) {
            if !isSidebarCollapsed {
                sidebar
                    .frame(width: MacWorkspaceShellMetrics.sidebarWidth)
                    .transition(.move(edge: .leading).combined(with: .opacity))

                Rectangle()
                    .fill(.separator.opacity(0.72))
                    .frame(width: 1)
                    .accessibilityHidden(true)
            }

            VStack(spacing: 0) {
                workspaceTitlebar
                detail
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.background)
        .ignoresSafeArea(.container, edges: .top)
        .animation(
            reduceMotion ? nil : .snappy(duration: 0.22),
            value: isSidebarCollapsed
        )
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Color.clear
                    .frame(width: MacWorkspaceShellMetrics.trafficLightClearance)
                    .accessibilityHidden(true)

                Spacer(minLength: 0)

                sidebarToggleButton
                    .padding(.trailing, 8)
            }
            .frame(height: MacWorkspaceShellMetrics.titlebarHeight)

            MacFullHeightSidebarView(
                model: model,
                workspace: workspace
            )
        }
        .background(.bar)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-sidebar-column")
    }

    private var workspaceTitlebar: some View {
        HStack(spacing: 0) {
            if isSidebarCollapsed {
                HStack(spacing: 4) {
                    Color.clear
                        .frame(width: MacWorkspaceShellMetrics.trafficLightClearance)
                        .accessibilityHidden(true)

                    sidebarToggleButton

                    Rectangle()
                        .fill(.separator.opacity(0.7))
                        .frame(width: 1, height: 18)
                        .padding(.horizontal, 5)
                        .accessibilityHidden(true)
                }
                .frame(height: MacWorkspaceShellMetrics.titlebarHeight)
            }

            ProjectTabBar(workspace: workspace, presentation: .windowTitle)
                .frame(maxWidth: .infinity)

            MacSnapshotStatusControl(
                model: model,
                compact: titlebarWidth < 860
            )
            .padding(.trailing, 8)
        }
        .frame(height: MacWorkspaceShellMetrics.titlebarHeight)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            titlebarWidth = size.width
        }
        .background(.bar)
        .overlay(alignment: .bottom) {
            Divider()
                .opacity(0.6)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-workspace-titlebar")
    }

    private var sidebarToggleButton: some View {
        MacWorkspaceSidebarToggleButton(isSidebarCollapsed: $isSidebarCollapsed)
    }
}

/// Full-height workspace chrome that stays mounted while a Project Tab has no
/// ready AppModel yet (launcher, loading, restricted, unavailable or failed).
struct MacWorkspaceLauncherShell<Detail: View>: View {
    @ObservedObject var workspace: WorkspaceModel
    @ObservedObject var launcherState: ProjectLauncherState
    private let detail: Detail

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSidebarCollapsed = false

    init(
        workspace: WorkspaceModel,
        launcherState: ProjectLauncherState,
        @ViewBuilder detail: () -> Detail
    ) {
        self.workspace = workspace
        _launcherState = ObservedObject(wrappedValue: launcherState)
        self.detail = detail()
    }

    var body: some View {
        HStack(spacing: 0) {
            if !isSidebarCollapsed {
                sidebar
                    .frame(width: MacWorkspaceShellMetrics.sidebarWidth)
                    .transition(.move(edge: .leading).combined(with: .opacity))

                Rectangle()
                    .fill(.separator.opacity(0.72))
                    .frame(width: 1)
                    .accessibilityHidden(true)
            }

            VStack(spacing: 0) {
                workspaceTitlebar
                detail
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.background)
        .ignoresSafeArea(.container, edges: .top)
        .animation(
            reduceMotion ? nil : .snappy(duration: 0.22),
            value: isSidebarCollapsed
        )
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Color.clear
                    .frame(width: MacWorkspaceShellMetrics.trafficLightClearance)
                    .accessibilityHidden(true)

                Spacer(minLength: 0)

                sidebarToggleButton
                    .padding(.trailing, 8)
            }
            .frame(height: MacWorkspaceShellMetrics.titlebarHeight)

            MacWorkspaceLauncherSidebarView(
                workspace: workspace,
                launcherState: launcherState
            )
        }
        .background(.bar)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-sidebar-column")
    }

    private var workspaceTitlebar: some View {
        HStack(spacing: 0) {
            if isSidebarCollapsed {
                HStack(spacing: 4) {
                    Color.clear
                        .frame(width: MacWorkspaceShellMetrics.trafficLightClearance)
                        .accessibilityHidden(true)

                    sidebarToggleButton

                    Rectangle()
                        .fill(.separator.opacity(0.7))
                        .frame(width: 1, height: 18)
                        .padding(.horizontal, 5)
                        .accessibilityHidden(true)
                }
                .frame(height: MacWorkspaceShellMetrics.titlebarHeight)
            }

            ProjectTabBar(workspace: workspace, presentation: .windowTitle)
                .frame(maxWidth: .infinity)

            Text(titlebarStatus)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.trailing, 12)
                .accessibilityIdentifier("mac-workspace-launcher-status")
        }
        .frame(height: MacWorkspaceShellMetrics.titlebarHeight)
        .background(.bar)
        .overlay(alignment: .bottom) {
            Divider()
                .opacity(0.6)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-workspace-titlebar")
    }

    private var sidebarToggleButton: some View {
        MacWorkspaceSidebarToggleButton(isSidebarCollapsed: $isSidebarCollapsed)
    }

    private var titlebarStatus: String {
        guard let tab = workspace.activeTab else { return "未选择项目" }
        switch tab.state {
        case .launcher:
            return workspace.currentWorkspace?.kind == .personal ? "个人空间" : "未选择项目"
        default:
            return tab.state.title
        }
    }
}

private struct MacWorkspaceLauncherSidebarView: View {
    @ObservedObject var workspace: WorkspaceModel
    @ObservedObject var launcherState: ProjectLauncherState

    var body: some View {
        VStack(spacing: 0) {
            WorkspaceSwitcherButton(workspace: workspace, style: .macSidebar)
                .padding(.horizontal, 8)
                .padding(.top, 4)

            Divider()
                .opacity(0.55)

            if isPersonalWorkspace {
                personalSidebarContent
            } else {
                teamSidebarContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-full-height-sidebar")
    }

    private var isPersonalWorkspace: Bool {
        workspace.currentWorkspace?.kind == .personal
    }

    private var personalSidebarContent: some View {
        VStack(spacing: 0) {
            ScrollView {
                PersonalWorkspaceSidebarSections(
                    workspace: workspace,
                    selectedMode: workspace.personalWorkViewSelection
                ) { mode in
                    Swift.Task { await workspace.openPersonalWorkView(mode) }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 10)
            }
            .scrollIndicators(.never)

            Divider()
                .opacity(0.55)

            PersonalProfileSettingsButton(
                workspace: workspace,
                actor: workspace.activeModel?.currentActor
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var teamSidebarContent: some View {
        Group {
            if workspace.activeTab?.state == .launcher {
                launcherContent
            } else {
                nonLauncherContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var launcherContent: some View {
        VStack(spacing: 0) {
            launcherSearchField
                .padding(.horizontal, 10)
                .padding(.top, 10)
                .padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    launcherSectionTitle("项目")

                    if workspace.projects.isEmpty {
                        launcherSidebarHint("还没有项目")
                    } else if launcherState.filteredProjects.isEmpty {
                        launcherSidebarHint("没有匹配项目")
                    } else {
                        ForEach(launcherState.filteredProjects) { project in
                            LauncherSidebarProjectRow(
                                project: project,
                                isSelected: launcherState.selectedProjectID == project.id,
                                isRestricted: workspace.isProjectRestricted(project),
                                accessibilityLabel: launcherState.projectAccessibilityLabel(project),
                                onSelect: { launcherState.selectProject(project) },
                                onOpen: {
                                    launcherState.open(project, behavior: .currentTab)
                                },
                                onOpenInNewTab: {
                                    launcherState.open(project, behavior: .newTab)
                                }
                            )
                        }
                    }

                    if workspace.canCreateProject || launcherState.canImportGitHub {
                        Divider()
                            .opacity(0.55)
                            .padding(.vertical, 8)
                            .padding(.horizontal, 4)

                        launcherSectionTitle("新建")

                        if workspace.canCreateProject {
                            LauncherSidebarActionRow(
                                title: "新建项目…",
                                symbol: "plus",
                                isActive: launcherState.section == .create,
                                identifier: "project-create-entry",
                                action: { launcherState.showCreateProject() }
                            )
                        }

                        if launcherState.canImportGitHub {
                            LauncherSidebarActionRow(
                                title: "从 GitHub 导入…",
                                symbol: "square.and.arrow.down",
                                isActive: launcherState.section == .github,
                                identifier: "project-github-import-entry",
                                action: { launcherState.showGitHubImport() }
                            )
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 10)
            }
            .scrollIndicators(.never)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var nonLauncherContent: some View {
        VStack(spacing: 10) {
            Image(systemName: stateSymbol)
                .font(.system(size: 28, weight: .regular))
                .foregroundStyle(.secondary)

            Text(stateTitle)
                .font(.callout.weight(.semibold))
                .multilineTextAlignment(.center)

            Text(stateDescription)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(stateTitle)，\(stateDescription)")
        .accessibilityIdentifier("mac-launcher-sidebar-empty")
    }

    private var launcherSearchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField("搜索项目", text: $launcherState.searchText)
                .textFieldStyle(.plain)
                .font(.callout)
                .accessibilityLabel("搜索项目")
                .accessibilityIdentifier("project-search")

            if !launcherState.searchText.isEmpty {
                Button {
                    launcherState.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
                .accessibilityIdentifier("project-search-clear-button")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(
            .background,
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(.separator.opacity(0.65), lineWidth: 0.5)
        }
    }

    private func launcherSectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }

    private func launcherSidebarHint(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
    }

    private var stateTitle: String {
        switch workspace.activeTab?.state {
        case .idle, .loading, .ready, .none: return "正在打开项目"
        case .restricted: return "未加入项目"
        case .unavailable: return "项目不可访问"
        case .failed: return "加载失败"
        case .launcher: return "未打开项目"
        }
    }

    private var stateDescription: String {
        switch workspace.activeTab?.state {
        case .idle, .loading, .ready, .none: return "项目内容即将显示。"
        case .restricted: return "在右侧查看访问状态。"
        case .unavailable, .failed: return "在右侧重试或返回启动器。"
        case .launcher: return "在右侧选择或新建项目。"
        }
    }

    private var stateSymbol: String {
        switch workspace.activeTab?.state {
        case .idle, .loading, .ready, .none: return "hourglass"
        case .restricted: return "lock"
        case .unavailable, .failed: return "exclamationmark.triangle"
        case .launcher: return "rectangle.stack"
        }
    }
}

private struct LauncherSidebarProjectRow: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    let project: ProjectSummary
    let isSelected: Bool
    let isRestricted: Bool
    let accessibilityLabel: String
    let onSelect: () -> Void
    let onOpen: () -> Void
    let onOpenInNewTab: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 10) {
                Image(systemName: isRestricted ? "lock.fill" : "folder.fill")
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 20, height: 20)
                    .foregroundStyle(
                        isSelected ? Color.accentColor : Color(hex: project.colorHex)
                    )

                Text(project.name)
                    .font(.callout.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .contentShape(Capsule(style: .continuous))
            .background {
                if isSelected || isHovering {
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(rowFillOpacity))
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .simultaneousGesture(
            TapGesture(count: 2).onEnded { _ in onOpen() }
        )
        .contextMenu {
            Button("打开项目", action: onOpen)
            Button("在新 Tab 打开", action: onOpenInNewTab)
        }
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(isSelected ? "已选择" : "未选择")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(named: "在新 Tab 打开") {
            onOpenInNewTab()
        }
        .accessibilityIdentifier("launcher-project-\(project.id)")
    }

    private var rowFillOpacity: Double {
        if isSelected {
            return colorScheme == .dark ? 0.13 : 0.075
        }
        return colorScheme == .dark ? 0.07 : 0.04
    }
}

private struct LauncherSidebarActionRow: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    let title: String
    let symbol: String
    let isActive: Bool
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 20, height: 20)
                    .foregroundStyle(isActive ? Color.accentColor : Color.secondary)

                Text(title)
                    .font(.callout.weight(isActive ? .semibold : .regular))
                    .foregroundStyle(isActive ? Color.accentColor : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .contentShape(Capsule(style: .continuous))
            .background {
                if isActive || isHovering {
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(rowFillOpacity))
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    private var rowFillOpacity: Double {
        if isActive {
            return colorScheme == .dark ? 0.13 : 0.075
        }
        return colorScheme == .dark ? 0.07 : 0.04
    }
}

private struct MacWorkspaceSidebarToggleButton: View {
    @Binding var isSidebarCollapsed: Bool

    var body: some View {
        Button {
            isSidebarCollapsed.toggle()
        } label: {
            Image(systemName: isSidebarCollapsed ? "sidebar.left" : "sidebar.left")
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(KshiftCompactGlassButtonStyle())
        .keyboardShortcut("s", modifiers: [.command, .control])
        .help(isSidebarCollapsed ? "展开侧边栏" : "收起侧边栏")
        .accessibilityLabel(isSidebarCollapsed ? "展开侧边栏" : "收起侧边栏")
        .accessibilityValue(isSidebarCollapsed ? "已收起" : "已展开")
        .accessibilityIdentifier("mac-sidebar-toggle")
    }
}

enum MacWorkspaceShellMetrics {
    static let sidebarWidth: CGFloat = 226
    static let titlebarHeight: CGFloat = 44
    static let trafficLightClearance: CGFloat = 74
}
