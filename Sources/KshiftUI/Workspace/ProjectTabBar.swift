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
                    Text(tab.projectName)
                        .lineLimit(1)
                        .font(.callout.weight(isActive ? .semibold : .regular))
                    if !tab.state.isReady {
                        Text(tab.state.title)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(minHeight: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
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

    private var tabAccessibilityLabel: String {
        if let message = tab.state.errorMessage {
            return "\(tab.projectName)，\(tab.state.title)，\(message)"
        }
        return "\(tab.projectName)，\(tab.state.title)"
    }
}
