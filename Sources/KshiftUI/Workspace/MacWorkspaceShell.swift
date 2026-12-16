import KshiftCore
import SwiftUI

struct MacWorkspaceShell<Detail: View>: View {
    @ObservedObject var model: AppModel
    @ObservedObject var workspace: WorkspaceModel
    let project: ProjectSummary?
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
        project: ProjectSummary?,
        workflowEntryTitle: String?,
        onOpenWorkflow: (() -> Void)?,
        onOpenPlanDepth: (() -> Void)?,
        onOpenProjectAudit: (() -> Void)?,
        @ViewBuilder detail: () -> Detail
    ) {
        self.model = model
        self.workspace = workspace
        self.project = project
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
                project: project,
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
