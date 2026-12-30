import SwiftUI

struct WorkspaceGuideButton: View {
    @ObservedObject var workspace: WorkspaceModel
    @State private var isHovering = false

    private var hitTarget: CGFloat {
        workspace.platform.platform == .iOS ? 44 : 32
    }

    var body: some View {
        Button {
            workspace.openWorkspaceGuide()
        } label: {
            Image(systemName: "questionmark.circle")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: hitTarget, height: hitTarget)
                .background {
                    if isHovering {
                        Circle().fill(Color.primary.opacity(0.08))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help("操作指南")
        .accessibilityLabel("操作指南")
        .accessibilityHint("查看如何切换视图、新建与完成 Todo")
        .accessibilityIdentifier("workspace-guide-button")
        .popover(
            isPresented: Binding(
                get: { workspace.isWorkspaceGuidePresented },
                set: { presented in
                    if presented {
                        workspace.openWorkspaceGuide()
                    } else {
                        workspace.dismissWorkspaceGuide()
                    }
                }
            ),
            arrowEdge: .bottom
        ) {
            WorkspaceGuidePopover(workspace: workspace)
        }
    }
}

struct WorkspaceGuidePopover: View {
    @ObservedObject var workspace: WorkspaceModel

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var topics: [WorkspaceGuideTopic] { WorkspaceGuideTopic.allCases }
    private var completedCount: Int {
        topics.filter { workspace.guideCompletedTopics.contains($0) }.count
    }
    private var minimumHitTarget: CGFloat {
        workspace.platform.platform == .iOS || horizontalSizeClass == .compact ? 44 : 32
    }

    var body: some View {
        if horizontalSizeClass == .compact {
            MobileUtilityPage(
                title: "操作指南", isMac: workspace.platform.platform == .macOS,
                trailing: MobileBarAction(title: "完成", identifier: "workspace-guide-dismiss") {
                    workspace.dismissWorkspaceGuide()
                }
            ) {
                List {
                    Section { header }
                    Section {
                        ForEach(topics, id: \.self) { topic in
                            topicRow(topic)
                        }
                    }
                }
                .accessibilityIdentifier("workspace-guide-popover")
            }
        } else {
            desktopGuide
        }
    }

    private var desktopGuide: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 12)

            Divider()

            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(topics.enumerated()), id: \.element) { index, topic in
                        topicRow(topic)
                        if index < topics.count - 1 {
                            Divider()
                                .padding(.leading, 38)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
            .frame(maxHeight: 500)

            Divider()

            HStack(spacing: 12) {
                Text("之后可从工具栏 ? 再次打开")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 8)

                Button("完成") {
                    workspace.dismissWorkspaceGuide()
                }
                .buttonStyle(.bordered)
                .frame(minHeight: minimumHitTarget)
                .accessibilityIdentifier("workspace-guide-dismiss")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(minWidth: 300, idealWidth: 420, maxWidth: 420)
        .background(.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workspace-guide-popover")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("快速上手 Kshift")
                    .font(.headline)
                    .accessibilityIdentifier("workspace-guide-title")

                Spacer(minLength: 8)

                Text("已完成 \(completedCount)/\(topics.count)")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("workspace-guide-progress-value")
            }

            ProgressView(value: Double(completedCount), total: Double(topics.count))
                .accessibilityLabel("快速上手进度")
                .accessibilityValue("已完成 \(completedCount) 项，共 \(topics.count) 项")
                .accessibilityIdentifier("workspace-guide-progress")

            Text("按自己的节奏完成。真实操作会自动打勾，也可以手动标记。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func instructions(for topic: WorkspaceGuideTopic) -> String {
        guard horizontalSizeClass == .compact else { return topic.detail }
        switch topic {
        case .switchViews:
            return "打开项目后，轻点底部的待办、日历、看板或排期，查看同一批任务。"
        case .openProject:
            return "轻点左上角的工作区或项目名称，选择项目。也可以进入项目列表创建或导入项目。"
        case .createTodo:
            return "在项目里轻点右上角的加号，输入标题，再点蓝色向上箭头保存。"
        case .completeTodo:
            return "轻点任务左边的状态图标标记完成，再点一次恢复为待处理。"
        case .quickEdit:
            return "轻点任务就能编辑。要查看完整属性，点标题，再点更多按钮和双箭头。"
        }
    }

    private func topicRow(_ topic: WorkspaceGuideTopic) -> some View {
        let completed = workspace.guideCompletedTopics.contains(topic)
        return HStack(alignment: .top, spacing: 8) {
            Button {
                workspace.toggleWorkspaceGuideTopic(topic)
            } label: {
                Image(systemName: completed ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18, weight: .semibold))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(completed ? Color.green : Color.secondary)
                    .frame(width: minimumHitTarget, height: minimumHitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                completed ? "标记 \(topic.title) 为未完成" : "标记 \(topic.title) 为已完成"
            )
            .accessibilityValue(completed ? "已完成" : "未完成")
            .accessibilityIdentifier("workspace-guide-checkbox-\(topic.rawValue)")

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: topic.systemImage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(completed ? Color.secondary : Color.accentColor)
                        .accessibilityHidden(true)
                    Text(topic.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(completed ? Color.secondary : Color.primary)
                        .strikethrough(completed)
                }

                Text(instructions(for: topic))
                    .font(horizontalSizeClass == .compact ? .subheadline : .caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let actionTitle = topic.actionTitle {
                    Button {
                        Swift.Task { await workspace.performWorkspaceGuideAction(topic) }
                    } label: {
                        Text(actionTitle)
                            .frame(minHeight: horizontalSizeClass == .compact ? 44 : 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .accessibilityLabel("\(actionTitle)：\(topic.title)")
                    .accessibilityIdentifier("workspace-guide-action-\(topic.rawValue)")
                }
            }
            .padding(.top, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workspace-guide-topic-\(topic.rawValue)")
    }
}

struct WorkspaceGuideTipBar: View {
    @ObservedObject var workspace: WorkspaceModel
    let surface: WorkspaceGuideSurface

    private var hitTarget: CGFloat {
        workspace.platform.platform == .iOS ? 44 : 28
    }

    var body: some View {
        if workspace.isWorkspaceGuideTipVisible(surface) {
            let tip = surface.tip
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: tip.systemImage)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(tip.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .accessibilityIdentifier("workspace-guide-tip-title")

                    Text(tip.message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let action = tip.action {
                    Button(action.title) {
                        Swift.Task {
                            await workspace.performWorkspaceGuideTipAction(action, surface: surface)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minHeight: hitTarget)
                    .accessibilityIdentifier("workspace-guide-tip-action")
                }

                Button {
                    workspace.dismissWorkspaceGuideTip(surface)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: hitTarget, height: hitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("关闭提示")
                .accessibilityLabel("关闭操作提示")
                .accessibilityIdentifier("workspace-guide-tip-dismiss")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background)
            .overlay(alignment: .bottom) {
                Divider()
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("workspace-guide-tip-\(surface.rawValue)")
        }
    }
}
