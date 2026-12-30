import KshiftCore
import SwiftUI

enum ProjectSwitcherStyle: Equatable {
    case sidebar
    case title
    case titlebar
}

struct ProjectSwitcherButton: View {
    @ObservedObject var workspace: WorkspaceModel
    let project: ProjectSummary?
    var style: ProjectSwitcherStyle = .sidebar
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var isPresented = false
    @State private var isHovering = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            label
                .frame(
                    maxWidth: usesSidebarLayout ? .infinity : nil,
                    minHeight: 44,
                    alignment: .leading
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help("切换、新建或导入项目")
        .accessibilityLabel("切换项目，当前 \(project?.name ?? "未选择项目")")
        .accessibilityValue(projectSubtitle)
        .accessibilityIdentifier("project-switcher")
        .modifier(
            ProjectSwitcherPresentationModifier(
                isPresented: $isPresented,
                usesFullScreenCover: horizontalSizeClass == .compact,
                workspace: workspace
            )
        )
    }

    @ViewBuilder
    private var label: some View {
        switch style {
        case .sidebar:
            HStack(spacing: 9) {
                Circle()
                    .fill(Color(hex: project?.colorHex ?? "#8E8E93"))
                    .frame(width: 12, height: 12)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(project?.name ?? "新项目")
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                    Text(projectSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        case .title:
            HStack(spacing: 8) {
                Text(project?.name ?? "新项目")
                    .font(.title2.weight(.bold))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: 44, alignment: .leading)
        case .titlebar:
            HStack(spacing: 6) {
                Image(systemName: "folder")
                    .font(.system(size: 13, weight: .medium))
                    .accessibilityHidden(true)
                Text("项目")
                    .font(.callout.weight(.semibold))
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 9)
            .frame(minHeight: 28)
            .background {
                if isHovering {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.08))
                }
            }
        }
    }

    private var usesSidebarLayout: Bool {
        style == .sidebar
    }

    private var projectSubtitle: String {
        guard let project else { return "选择或创建项目" }
        if workspace.isProjectRestricted(project) {
            return "未加入项目 · 仅可查看元数据"
        }
        if project.role == nil, workspace.currentWorkspace?.isLegacyCompatibility != true {
            return "未加入项目 · 仅可查看元数据"
        }
        guard let binding = project.githubBinding else {
            return "\(project.code) · 本地项目"
        }
        let repository = binding.repository?.fullName ?? "GitHub Repository"
        let health = binding.permissionAllowed
            ? bindingFreshnessTitle(binding.freshness)
            : "需重新授权"
        return "\(repository) · \(health)"
    }

    private func bindingFreshnessTitle(_ freshness: GitHubSyncFreshness) -> String {
        switch freshness {
        case .backfilling: "首次回填中"
        case .fresh: "已同步"
        case .stale: "同步已过期"
        case .unauthorized: "需重新授权"
        case .error: "同步失败"
        case .disabled: "同步已停用"
        case .unknown: "状态未知"
        }
    }
}

private struct ProjectSwitcherPresentationModifier: ViewModifier {
    @Binding var isPresented: Bool
    let usesFullScreenCover: Bool
    @ObservedObject var workspace: WorkspaceModel

    func body(content: Content) -> some View {
        if usesFullScreenCover {
            content.mobileSheet(isPresented: $isPresented) {
                ProjectSwitcherView(workspace: workspace, onClose: { isPresented = false })
            }
        } else {
            content.popover(isPresented: $isPresented, arrowEdge: .bottom) {
                ProjectSwitcherView(workspace: workspace, onClose: { isPresented = false })
                    .frame(width: 640, height: 620)
            }
        }
    }
}

private struct ProjectSwitcherView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ObservedObject var workspace: WorkspaceModel
    let onClose: () -> Void
    @StateObject private var launcherState: ProjectLauncherState

    init(workspace: WorkspaceModel, onClose: @escaping () -> Void) {
        _workspace = ObservedObject(wrappedValue: workspace)
        self.onClose = onClose
        _launcherState = StateObject(
            wrappedValue: ProjectLauncherState(workspace: workspace)
        )
    }

    private var launcher: some View {
        ProjectLauncherView(
            workspace: workspace,
            launcherState: launcherState,
            context: .switcher,
            onFinished: onClose
        )
    }

    var body: some View {
        if horizontalSizeClass == .compact && workspace.platform.platform == .macOS {
            MobileUtilityPage(
                title: "切换项目",
                isMac: true,
                trailing: MobileBarAction(title: "关闭", identifier: "close-project-switcher", perform: onClose)
            ) {
                launcher
            }
        } else {
            NavigationStack {
                launcher
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭", action: onClose)
                                .accessibilityIdentifier("close-project-switcher")
                        }
                    }
                    .navigationTitle("切换项目")
            }
        }
    }
}
