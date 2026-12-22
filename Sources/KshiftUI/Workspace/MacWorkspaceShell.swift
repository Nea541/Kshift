import KshiftCore
import SwiftUI

struct MacWorkspaceShell<Detail: View>: View {
    @ObservedObject var model: AppModel
    @ObservedObject var workspace: WorkspaceModel
    let workflowEntryTitle: String?
    let onOpenWorkflow: (() -> Void)?
    let onOpenPlanDepth: (() -> Void)?
    let onOpenProjectAudit: (() -> Void)?
    private let detail: Detail

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSidebarCollapsed = false
    @State private var titlebarWidth: CGFloat = 0

    init(
        model: AppModel,
        workspace: WorkspaceModel,
        workflowEntryTitle: String?,
        onOpenWorkflow: (() -> Void)?,
        onOpenPlanDepth: (() -> Void)?,
        onOpenProjectAudit: (() -> Void)?,
        @ViewBuilder detail: () -> Detail
    ) {
        self.model = model
        self.workspace = workspace
        self.workflowEntryTitle = workflowEntryTitle
        self.onOpenWorkflow = onOpenWorkflow
        self.onOpenPlanDepth = onOpenPlanDepth
        self.onOpenProjectAudit = onOpenProjectAudit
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
                workspace: workspace,
                workflowEntryTitle: workflowEntryTitle,
                onOpenWorkflow: onOpenWorkflow,
                onOpenPlanDepth: onOpenPlanDepth,
                onOpenProjectAudit: onOpenProjectAudit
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
    @State private var isSidebarCollapsed = false

    init(
        workspace: WorkspaceModel,
        @ViewBuilder detail: () -> Detail
    ) {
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
        case .launcher: return "未选择项目"
        default: return tab.state.title
        }
    }
}

private struct MacWorkspaceLauncherSidebarView: View {
    @ObservedObject var workspace: WorkspaceModel

    var body: some View {
        VStack(spacing: 0) {
            WorkspaceSwitcherButton(workspace: workspace, style: .macSidebar)
                .padding(.horizontal, 8)
                .padding(.top, 4)

            Divider()
                .opacity(0.55)

            Spacer(minLength: 0)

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
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(stateTitle)，\(stateDescription)")
            .accessibilityIdentifier("mac-launcher-sidebar-empty")

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-full-height-sidebar")
    }

    private var stateTitle: String {
        switch workspace.activeTab?.state {
        case .launcher, .none: return "未打开项目"
        case .idle, .loading, .ready: return "正在打开项目"
        case .restricted: return "未加入项目"
        case .unavailable: return "项目不可访问"
        case .failed: return "加载失败"
        }
    }

    private var stateDescription: String {
        switch workspace.activeTab?.state {
        case .launcher, .none: return "在右侧选择或新建项目。"
        case .idle, .loading, .ready: return "项目内容即将显示。"
        case .restricted: return "在右侧查看访问状态。"
        case .unavailable, .failed: return "在右侧重试或返回启动器。"
        }
    }

    private var stateSymbol: String {
        switch workspace.activeTab?.state {
        case .launcher, .none: return "rectangle.stack"
        case .idle, .loading, .ready: return "hourglass"
        case .restricted: return "lock"
        case .unavailable, .failed: return "exclamationmark.triangle"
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
