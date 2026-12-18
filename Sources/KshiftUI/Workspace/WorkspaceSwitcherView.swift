import KshiftCore
import SwiftUI

enum WorkspaceSwitcherStyle: Equatable {
    case sidebar
    case macSidebar
    case compact
}

struct WorkspaceSwitcherButton: View {
    @ObservedObject var workspace: WorkspaceModel
    var style: WorkspaceSwitcherStyle = .sidebar
    @State private var isPresentingMenu = false
    @State private var isPresentingCreate = false
    @State private var isPresentingManagement = false

    var body: some View {
        Button {
            isPresentingMenu = true
        } label: {
            label
        }
        .buttonStyle(.plain)
        .accessibilityLabel(switcherAccessibilityLabel)
        .accessibilityValue(switcherAccessibilityValue)
        .accessibilityHint("打开工作区菜单")
        .accessibilityIdentifier("workspace-switcher")
        .popover(isPresented: $isPresentingMenu, arrowEdge: .bottom) {
            WorkspaceSwitcherMenuContent(
                workspace: workspace,
                rowHeight: workspace.platform.platform == .iOS ? 44 : 36,
                onSelect: { selectedID in
                    isPresentingMenu = false
                    Swift.Task { _ = await workspace.selectWorkspace(selectedID) }
                },
                onCreate: {
                    isPresentingMenu = false
                    Swift.Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(120))
                        isPresentingCreate = true
                    }
                },
                onManage: {
                    isPresentingMenu = false
                    Swift.Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(120))
                        isPresentingManagement = true
                    }
                }
            )
            .frame(width: 300)
            .presentationCompactAdaptation(.popover)
            .accessibilityIdentifier("workspace-switcher-menu")
        }
        .sheet(isPresented: $isPresentingCreate) {
            NewWorkspaceSheet(workspace: workspace)
        }
        .sheet(isPresented: $isPresentingManagement) {
            WorkspaceManagementView(workspace: workspace)
        }
    }

    @ViewBuilder
    private var label: some View {
        HStack(spacing: style == .macSidebar ? 10 : 8) {
            Circle()
                .fill(Color(hex: currentColorHex))
                .frame(width: 8, height: 8)
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    nameText
                    semanticText
                }
                VStack(alignment: .leading, spacing: 0) {
                    nameText
                    semanticText
                }
            }

            Spacer(minLength: 4)

            Image(systemName: "chevron.up.chevron.down")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, style == .compact ? 2 : 10)
        .frame(
            maxWidth: style == .compact ? nil : .infinity,
            minHeight: 44,
            alignment: .leading
        )
        .contentShape(Rectangle())
    }

    private var nameText: some View {
        Text(workspace.currentWorkspace?.name ?? "选择工作区")
            .font((style == .compact ? Font.subheadline : Font.callout).weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }

    private var semanticText: some View {
        Text(currentSemanticText)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }

    private var currentColorHex: String {
        let value = workspace.currentWorkspace?.colorHex ?? "#8E8E93"
        return WorkspaceInputValidation.normalizedColorHex(value) ?? "#8E8E93"
    }

    private var currentSemanticText: String {
        guard let current = workspace.currentWorkspace else { return "不可用" }
        return workspaceRoleSemantic(current)
    }

    private var switcherAccessibilityLabel: String {
        guard let current = workspace.currentWorkspace else { return "切换工作区，暂无可访问工作区" }
        return "切换工作区，当前 \(current.name)，\(current.kind.title)，\(workspaceRoleSemantic(current))"
    }

    private var switcherAccessibilityValue: String {
        guard let current = workspace.currentWorkspace else { return "未选择" }
        return current.id == workspace.currentWorkspaceID ? "已激活" : "未激活"
    }
}

private struct WorkspaceSwitcherMenuContent: View {
    @ObservedObject var workspace: WorkspaceModel
    let rowHeight: CGFloat
    let onSelect: (String) -> Void
    let onCreate: () -> Void
    let onManage: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if workspace.workspaces.isEmpty {
                Text("暂无可访问工作区")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(minHeight: rowHeight, alignment: .leading)
                    .padding(.horizontal, 10)
            } else {
                ForEach(workspace.workspaces) { item in
                    Button {
                        onSelect(item.id)
                    } label: {
                        HStack(spacing: 9) {
                            Circle()
                                .fill(Color(hex: normalizedColor(item.colorHex)))
                                .frame(width: 10, height: 10)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.name)
                                    .font(.callout.weight(.semibold))
                                    .lineLimit(1)
                                Text(workspaceRoleSemantic(item))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            if item.id == workspace.currentWorkspaceID {
                                Image(systemName: "checkmark")
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                                    .accessibilityHidden(true)
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(itemAccessibilityLabel(item))
                    .accessibilityValue(item.id == workspace.currentWorkspaceID ? "已激活" : workspaceRoleSemantic(item))
                    .accessibilityIdentifier("workspace-switcher-item-\(item.id)")
                }
            }

            Divider()
                .padding(.vertical, 4)

            Button(action: onCreate) {
                Label("新建工作区…", systemImage: "plus")
                    .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .accessibilityIdentifier("workspace-create-entry")

            Button(action: onManage) {
                Label("管理工作区…", systemImage: "slider.horizontal.3")
                    .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(workspace.currentWorkspace == nil)
            .padding(.horizontal, 10)
            .accessibilityIdentifier("workspace-manage-entry")
        }
        .padding(6)
        .accessibilityElement(children: .contain)
    }

    private func normalizedColor(_ value: String) -> String {
        WorkspaceInputValidation.normalizedColorHex(value) ?? "#8E8E93"
    }

    private func itemAccessibilityLabel(_ item: Workspace) -> String {
        "\(item.name)，\(item.kind.title)，\(item.role?.title ?? "角色未知")"
    }
}

private func workspaceRoleSemantic(_ item: Workspace) -> String {
    if item.isLegacyCompatibility {
        return item.kind == .personal ? "个人 · 兼容模式" : "兼容模式"
    }
    let role = item.role?.title ?? "角色未知"
    return "\(item.kind.title) · \(role)"
}

struct NewWorkspaceSheet: View {
    @ObservedObject var workspace: WorkspaceModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var colorHex = "#5E5CE6"
    @State private var errorMessage: String?
    @State private var isSubmitting = false

    private var minimumHitTarget: CGFloat {
        workspace.platform.platform == .iOS ? 44 : 32
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("团队工作区") {
                    TextField("名称（1–120 个字符）", text: $name)
                        .accessibilityLabel("工作区名称")
                        .accessibilityIdentifier("workspace-create-name")

                    LabeledContent("颜色") {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(Color(hex: colorHex))
                                .frame(width: 16, height: 16)
                                .accessibilityHidden(true)
                            TextField("", text: $colorHex)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 100)
                                .help("使用 #RRGGBB 格式")
                                .accessibilityLabel("工作区颜色")
                                .accessibilityValue(colorHex)
                                .accessibilityIdentifier("workspace-create-color")
                        }
                    }
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("workspace-create-error")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("新建工作区")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Text("取消")
                            .frame(minWidth: minimumHitTarget, minHeight: minimumHitTarget)
                    }
                    .controlSize(.large)
                    .disabled(isSubmitting)
                    .accessibilityIdentifier("workspace-create-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        submit()
                    } label: {
                        if isSubmitting {
                            ProgressView().controlSize(.small)
                                .frame(minWidth: minimumHitTarget, minHeight: minimumHitTarget)
                        } else {
                            Text("创建")
                                .frame(minWidth: minimumHitTarget, minHeight: minimumHitTarget)
                        }
                    }
                    .controlSize(.large)
                    .disabled(isSubmitting)
                    .accessibilityIdentifier("workspace-create-submit")
                }
            }
        }
        .frame(minWidth: 420, minHeight: 280)
        .presentationSizing(.fitted)
        .presentationDetents([.medium])
    }

    private func submit() {
        guard !isSubmitting else { return }
        guard WorkspaceInputValidation.normalizedName(name) != nil else {
            errorMessage = "工作区名称去除首尾空格后必须为 1–120 个字符。"
            return
        }
        guard WorkspaceInputValidation.normalizedColorHex(colorHex) != nil else {
            errorMessage = "工作区颜色必须是 #RRGGBB，例如 #5E5CE6。"
            return
        }
        errorMessage = nil
        isSubmitting = true
        Swift.Task {
            do {
                _ = try await workspace.createTeamWorkspace(
                    name: name,
                    colorHex: colorHex
                )
                isSubmitting = false
                dismiss()
            } catch {
                isSubmitting = false
                errorMessage = error.localizedDescription
            }
        }
    }
}
