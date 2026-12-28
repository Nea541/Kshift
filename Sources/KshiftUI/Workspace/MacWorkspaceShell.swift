import KshiftCore
import KshiftPresentation
import SwiftUI

struct MacWorkspaceShell<Detail: View>: View {
    @ObservedObject var model: AppModel
    @ObservedObject var workspace: WorkspaceModel
    private let detail: Detail

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.kshiftAdaptiveLayoutMode) private var adaptiveLayoutMode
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

    private var showsDesktopChrome: Bool {
        adaptiveLayoutMode == .desktop
    }

    private var sidebarLeadingInset: CGFloat {
        guard showsDesktopChrome, !isSidebarCollapsed else { return 0 }
        return MacWorkspaceShellMetrics.sidebarWidth + 1
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            detail
                .padding(.leading, sidebarLeadingInset)
                .padding(.top, showsDesktopChrome ? MacWorkspaceShellMetrics.titlebarHeight : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if showsDesktopChrome {
                HStack(spacing: 0) {
                    if !isSidebarCollapsed {
                        sidebar
                            .frame(width: MacWorkspaceShellMetrics.sidebarWidth)
                            .frame(maxHeight: .infinity, alignment: .top)

                        Rectangle()
                            .fill(.separator.opacity(0.72))
                            .frame(width: 1)
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .topLeading)

                VStack(spacing: 0) {
                    workspaceTitlebar
                    Spacer(minLength: 0)
                }
                .padding(.leading, sidebarLeadingInset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .background(.background)
        .ignoresSafeArea(.container, edges: showsDesktopChrome ? .top : Edge.Set())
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
    private let detail: Detail

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.kshiftAdaptiveLayoutMode) private var adaptiveLayoutMode
    @State private var isSidebarCollapsed = false

    init(
        workspace: WorkspaceModel,
        @ViewBuilder detail: () -> Detail
    ) {
        self.workspace = workspace
        self.detail = detail()
    }

    private var showsDesktopChrome: Bool {
        adaptiveLayoutMode == .desktop
    }

    private var sidebarLeadingInset: CGFloat {
        guard showsDesktopChrome, !isSidebarCollapsed else { return 0 }
        return MacWorkspaceShellMetrics.sidebarWidth + 1
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            detail
                .padding(.leading, sidebarLeadingInset)
                .padding(.top, showsDesktopChrome ? MacWorkspaceShellMetrics.titlebarHeight : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if showsDesktopChrome {
                HStack(spacing: 0) {
                    if !isSidebarCollapsed {
                        sidebar
                            .frame(width: MacWorkspaceShellMetrics.sidebarWidth)
                            .frame(maxHeight: .infinity, alignment: .top)

                        Rectangle()
                            .fill(.separator.opacity(0.72))
                            .frame(width: 1)
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .topLeading)

                VStack(spacing: 0) {
                    workspaceTitlebar
                    Spacer(minLength: 0)
                }
                .padding(.leading, sidebarLeadingInset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .background(.background)
        .ignoresSafeArea(.container, edges: showsDesktopChrome ? .top : Edge.Set())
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

            MacWorkspaceLauncherSidebarView(workspace: workspace)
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

            if workspace.activeTab?.utilityKind == nil {
                Text(titlebarStatus)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.trailing, 12)
                    .accessibilityIdentifier("mac-workspace-launcher-status")
            }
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
            guard workspace.currentWorkspace?.kind == .personal else { return "未选择项目" }
            let trimmed = workspace.currentWorkspace?.name
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? "个人空间" : trimmed
        default:
            return tab.state.title
        }
    }
}

struct MacWorkspaceLauncherSidebarView: View {
    @ObservedObject var workspace: WorkspaceModel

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
                actor: workspace.settingsContextModel?.currentActor
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var teamSidebarContent: some View {
        nonLauncherContent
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

    private var stateTitle: String {
        if let utilityKind = workspace.activeTab?.utilityKind {
            return utilityKind.title(for: workspace.currentWorkspace?.kind)
        }
        switch workspace.activeTab?.state {
        case .idle, .loading, .ready, .none: return "正在打开项目"
        case .restricted: return "未加入项目"
        case .unavailable: return "项目不可访问"
        case .failed: return "加载失败"
        case .launcher: return "未打开项目"
        }
    }

    private var stateDescription: String {
        if let utilityKind = workspace.activeTab?.utilityKind {
            switch utilityKind {
            case .settings:
                return "当前工作区设置已在右侧标签页中打开。"
            case .workspaceManagement:
                return "在右侧标签页中管理名称、成员与权限。"
            }
        }
        switch workspace.activeTab?.state {
        case .idle, .loading, .ready, .none: return "项目内容即将显示。"
        case .restricted: return "在右侧查看访问状态。"
        case .unavailable, .failed: return "在右侧重试或返回启动器。"
        case .launcher: return "从项目启动器选择或新建项目。"
        }
    }

    private var stateSymbol: String {
        if let utilityKind = workspace.activeTab?.utilityKind {
            return utilityKind.systemImage
        }
        switch workspace.activeTab?.state {
        case .idle, .loading, .ready, .none: return "hourglass"
        case .restricted: return "lock"
        case .unavailable, .failed: return "exclamationmark.triangle"
        case .launcher: return "rectangle.stack"
        }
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
