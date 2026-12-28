import KshiftCore
import SwiftUI

enum ProjectTabBarPresentation {
    case standalone
    case windowTitle
}

struct ProjectTabBar: View {
    @ObservedObject var workspace: WorkspaceModel
    var presentation: ProjectTabBarPresentation = .standalone
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var isHoveringNewTab = false

    var body: some View {
        HStack(spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(workspace.tabs) { tab in
                            ProjectTabChip(
                                workspace: workspace,
                                tab: tab,
                                isActive: workspace.activeTabID == tab.id,
                                presentation: presentation
                            )
                            .id(tab.id)
                        }

                        newTabButton
                    }
                    .padding(.vertical, horizontalSizeClass == .compact ? 2 : 6)
                }
                .onChange(of: workspace.activeTabID) { _, activeTabID in
                    guard let activeTabID else { return }
                    withAnimation(.snappy(duration: 0.2)) {
                        proxy.scrollTo(activeTabID, anchor: .center)
                    }
                }
                .onChange(of: workspace.tabs.map { $0.projectID ?? $0.id.uuidString }) { _, _ in
                    guard let activeTabID = workspace.activeTabID else { return }
                    proxy.scrollTo(activeTabID, anchor: .center)
                }
                .onAppear {
                    guard let activeTabID = workspace.activeTabID else { return }
                    proxy.scrollTo(activeTabID, anchor: .center)
                }
            }

            if horizontalSizeClass == .compact {
                SettingsGearButton(workspace: workspace)
                    .padding(.trailing, 2)
            }

            WorkspaceGuideButton(workspace: workspace)
                .padding(.trailing, presentation == .windowTitle ? 2 : 4)
        }
        .padding(.horizontal, presentation == .windowTitle ? 8 : 10)
        .frame(height: presentation == .windowTitle ? 44 : nil)
        .background(presentation == .windowTitle ? AnyShapeStyle(Color.clear) : AnyShapeStyle(.bar))
        .overlay(alignment: .bottom) {
            if presentation == .standalone {
                Divider()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("project-tabs")
    }

    @ViewBuilder
    private var newTabButton: some View {
        if presentation == .windowTitle {
            Button {
                workspace.openLauncherInNewTab()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 28, height: 28)
                    .background(
                        isHoveringNewTab ? Color.primary.opacity(0.08) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { isHoveringNewTab = $0 }
            .help("新建项目 Tab")
            .accessibilityLabel("新建项目 Tab")
            .accessibilityIdentifier("new-project-tab")
        } else {
            Button {
                workspace.openLauncherInNewTab()
            } label: {
                Image(systemName: "plus")
                    .frame(
                        width: horizontalSizeClass == .compact ? 44 : 30,
                        height: horizontalSizeClass == .compact ? 44 : 30
                    )
            }
            .buttonStyle(KshiftCompactGlassButtonStyle())
            .help("新建项目 Tab")
            .accessibilityLabel("新建项目 Tab")
            .accessibilityIdentifier("new-project-tab")
        }
    }
}

private struct ProjectTabChip: View {
    @ObservedObject var workspace: WorkspaceModel
    @ObservedObject var tab: ProjectTabSession
    let isActive: Bool
    let presentation: ProjectTabBarPresentation
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        HStack(spacing: 4) {
            Button {
                Swift.Task { await workspace.activateTab(tab.id) }
            } label: {
                HStack(spacing: 7) {
                    statusIndicator
                    if presentation == .windowTitle {
                        HStack(spacing: 4) {
                            Text(displayTitle)
                                .lineLimit(1)
                                .font(.callout.weight(isActive ? .semibold : .regular))
                                .foregroundStyle(isActive ? Color.primary : Color.secondary)
                            if case .restricted = tab.state {
                                Text("未加入")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(displayTitle)
                                .lineLimit(1)
                                .font(.callout.weight(isActive ? .semibold : .regular))
                            if let secondaryLine {
                                Text(secondaryLine)
                                    .font(.caption2)
                                    .foregroundStyle(githubLineColor)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .frame(
                    minHeight: horizontalSizeClass == .compact
                        ? 44
                        : (presentation == .windowTitle ? 26 : 30)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                if tab.utilityKind == nil {
                    if tab.githubBinding != nil {
                        Button("立即刷新同步状态") {
                            Swift.Task { await workspace.refreshGitHubBindings() }
                        }
                        Button("手动对账") {
                            Swift.Task { await workspace.reconcileGitHub(tab) }
                        }
                    }
                    Button("打开项目启动器") {
                        workspace.openLauncherInNewTab()
                    }
                }
            }
            .accessibilityLabel(tabAccessibilityLabel)
            .accessibilityValue(isActive ? "已激活" : "未激活")
            .accessibilityIdentifier(tabAccessibilityIdentifier)

            if tab.canClose {
                Button {
                    Swift.Task { await workspace.closeTab(tab.id) }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .frame(
                            width: horizontalSizeClass == .compact ? 44 : 22,
                            height: horizontalSizeClass == .compact ? 44 : 22
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("关闭 \(displayTitle) Tab")
            }
        }
        .padding(.leading, presentation == .windowTitle ? 8 : 10)
        .padding(.trailing, 5)
        .padding(.vertical, horizontalSizeClass == .compact ? 1 : (presentation == .windowTitle ? 2 : 3))
        .background {
            if presentation == .windowTitle {
                if isActive {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.07))
                }
            } else {
                Capsule().fill(isActive ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.08))
            }
        }
        .overlay {
            if isActive, presentation == .standalone {
                Capsule().stroke(Color.accentColor.opacity(0.42), lineWidth: 1)
            }
        }
    }

    @ViewBuilder
    private var statusIndicator: some View {
        if let utilityKind = tab.utilityKind {
            Image(systemName: utilityKind.systemImage)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
                .frame(width: 14, height: 14)
                .accessibilityHidden(true)
        } else if tab.githubBinding?.freshness == .backfilling,
                  tab.githubBinding?.permissionAllowed != false {
            ProgressView().controlSize(.mini)
        } else if let freshness = effectiveGitHubFreshness {
            Circle()
                .fill(githubStatusColor(freshness))
                .frame(width: 7, height: 7)
        } else {
            switch tab.state {
            case .loading:
                ProgressView().controlSize(.mini)
            case .ready:
                Circle().fill(.green).frame(width: 7, height: 7)
            case .restricted:
                Image(systemName: "lock.fill")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
            case .failed, .unavailable:
                Circle().fill(.orange).frame(width: 7, height: 7)
            case .launcher, .idle:
                Circle().fill(.secondary.opacity(0.55)).frame(width: 7, height: 7)
            }
        }
    }

    private var effectiveGitHubFreshness: GitHubSyncFreshness? {
        guard let binding = tab.githubBinding else { return nil }
        if !binding.permissionAllowed { return .unauthorized }
        return tab.githubSync?.binding.freshness ?? binding.freshness
    }

    private var githubLine: String? {
        tab.repositoryFullName
    }

    private var secondaryLine: String? {
        if tab.utilityKind != nil {
            return nil
        }
        if let githubLine {
            return githubLine
        }
        guard !tab.state.isReady else { return nil }
        if case .launcher = tab.state {
            return nil
        }
        let title = tab.state.title
        return title == tab.projectName ? nil : title
    }

    private var githubLineColor: Color {
        .secondary
    }

    private func githubStatusColor(_ freshness: GitHubSyncFreshness) -> Color {
        switch freshness {
        case .fresh: .green
        case .backfilling: .blue
        case .stale: .orange
        case .unauthorized: .orange
        case .error: .red
        case .disabled, .unknown: .secondary
        }
    }

    private var personalWorkspaceTitle: String {
        let trimmed = workspace.currentWorkspace?.name
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "个人空间" : trimmed
    }

    private var displayTitle: String {
        if let utilityKind = tab.utilityKind {
            return utilityKind.title(for: workspace.currentWorkspace?.kind)
        }
        if case .launcher = tab.state, workspace.currentWorkspace?.kind == .personal {
            return personalWorkspaceTitle
        }
        return tab.projectName
    }

    private var tabAccessibilityIdentifier: String {
        if let utilityKind = tab.utilityKind {
            return utilityKind.accessibilityIdentifier
        }
        return "project-tab-\(tab.projectID ?? tab.id.uuidString)"
    }

    private var tabAccessibilityLabel: String {
        if tab.utilityKind != nil {
            return "\(displayTitle)，工作区标签页"
        }
        if case .launcher = tab.state {
            if workspace.currentWorkspace?.kind == .personal {
                return "\(personalWorkspaceTitle)，个人空间主页"
            }
            return "\(tab.projectName)，项目启动器"
        }
        if let message = tab.state.errorMessage {
            return "\(tab.projectName)，\(tab.state.title)，\(message)"
        }
        if let githubLine {
            return "\(tab.projectName)，\(githubLine)"
        }
        return "\(tab.projectName)，\(tab.state.title)"
    }
}
