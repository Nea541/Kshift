import KshiftCore
import SwiftUI

struct ProjectTabBar: View {
    @ObservedObject var workspace: WorkspaceModel

    var body: some View {
        HStack(spacing: 8) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(workspace.tabs) { tab in
                            ProjectTabChip(
                                workspace: workspace,
                                tab: tab,
                                isActive: workspace.activeTabID == tab.id
                            )
                            .id(tab.id)
                        }
                    }
                    .padding(.vertical, 6)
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

            Button {
                workspace.openLauncherInNewTab()
            } label: {
                Image(systemName: "plus")
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(KshiftCompactGlassButtonStyle())
            .accessibilityLabel("新建项目 Tab")
            .accessibilityIdentifier("new-project-tab")
        }
        .padding(.horizontal, 10)
        .background(.bar)
        .overlay(alignment: .bottom) {
            Divider()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("project-tabs")
    }
}

private struct ProjectTabChip: View {
    @ObservedObject var workspace: WorkspaceModel
    @ObservedObject var tab: ProjectTabSession
    let isActive: Bool

    var body: some View {
        HStack(spacing: 4) {
            Button {
                Swift.Task { await workspace.activateTab(tab.id) }
            } label: {
                HStack(spacing: 7) {
                    statusIndicator
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tab.projectName)
                            .lineLimit(1)
                            .font(.callout.weight(isActive ? .semibold : .regular))
                        if let githubLine = githubLine {
                            Text(githubLine)
                                .font(.caption2)
                                .foregroundStyle(githubLineColor)
                                .lineLimit(1)
                        } else if !tab.state.isReady {
                            Text(tab.state.title)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .frame(minHeight: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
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
            .accessibilityLabel(tabAccessibilityLabel)
            .accessibilityValue(isActive ? "已激活" : "未激活")
            .accessibilityIdentifier("project-tab-\(tab.projectID ?? tab.id.uuidString)")

            if tab.canClose {
                Button {
                    Swift.Task { await workspace.closeTab(tab.id) }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("关闭 \(tab.projectName) Tab")
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 5)
        .padding(.vertical, 3)
        .background(
            Capsule().fill(isActive ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.08))
        )
        .overlay {
            if isActive {
                Capsule().stroke(Color.accentColor.opacity(0.42), lineWidth: 1)
            }
        }
    }

    @ViewBuilder
    private var statusIndicator: some View {
        if tab.githubStatusError != nil {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption2)
                .foregroundStyle(.orange)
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
        guard let repository = tab.repositoryFullName else { return nil }
        let health = tab.githubStatusError == nil
            ? tab.githubHealthTitle ?? "GitHub"
            : "状态更新失败"
        let pending = tab.githubPendingCount > 0 ? " · \(tab.githubPendingCount) pending" : ""
        let progress = tab.githubProgressDetail.map { " · \($0)" } ?? ""
        return "\(repository) · \(health)\(pending)\(progress)"
    }

    private var githubLineColor: Color {
        guard let freshness = effectiveGitHubFreshness else { return .secondary }
        return githubStatusColor(freshness)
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

    private var tabAccessibilityLabel: String {
        if let message = tab.state.errorMessage {
            return "\(tab.projectName)，\(tab.state.title)，\(message)"
        }
        if let githubLine {
            return "\(tab.projectName)，\(githubLine)"
        }
        return "\(tab.projectName)，\(tab.state.title)"
    }
}
