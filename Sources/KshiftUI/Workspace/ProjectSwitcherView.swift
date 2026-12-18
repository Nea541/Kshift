import KshiftCore
import SwiftUI

enum ProjectSwitcherStyle: Equatable {
    case sidebar
    case macSidebar
    case title
}

struct ProjectSwitcherButton: View {
    @ObservedObject var workspace: WorkspaceModel
    let project: ProjectSummary?
    var style: ProjectSwitcherStyle = .sidebar
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var isPresented = false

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
        .accessibilityLabel("切换项目，当前 \(project?.name ?? "新项目")")
        .accessibilityValue(projectSubtitle)
        .accessibilityIdentifier("project-switcher")
        .modifier(ProjectSwitcherOptionalHelp(text: style == .macSidebar ? projectSubtitle : nil))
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
        case .macSidebar:
            HStack(spacing: 10) {
                Circle()
                    .fill(Color(hex: project?.colorHex ?? "#8E8E93"))
                    .frame(width: 8, height: 8)
                    .frame(width: 20, height: 20)
                    .accessibilityHidden(true)

                Text(project?.name ?? "新项目")
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)

                Spacer(minLength: 4)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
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
        }
    }

    private var usesSidebarLayout: Bool {
        style == .sidebar || style == .macSidebar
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

private struct ProjectSwitcherOptionalHelp: ViewModifier {
    let text: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let text {
            content.help(text)
        } else {
            content
        }
    }
}

private struct ProjectSwitcherPresentationModifier: ViewModifier {
    @Binding var isPresented: Bool
    let usesFullScreenCover: Bool
    @ObservedObject var workspace: WorkspaceModel

    func body(content: Content) -> some View {
        if usesFullScreenCover {
            content.sheet(isPresented: $isPresented) {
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
    @ObservedObject var workspace: WorkspaceModel
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            ProjectLauncherView(
                workspace: workspace,
                context: .switcher,
                onFinished: onClose
            )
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
