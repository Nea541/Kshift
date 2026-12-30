import KshiftCore
import SwiftUI

enum WorkspaceSwitcherStyle: Equatable {
    case sidebar
    case macSidebar
    case compact
}

struct WorkspaceSwitcherButton: View {
    private enum MenuAction {
        case select(String)
        case create
        case manage
    }

    @ObservedObject var workspace: WorkspaceModel
    var style: WorkspaceSwitcherStyle = .sidebar
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var isPresentingMenu = false
    @State private var isPresentingCreate = false
    @State private var pendingAction: MenuAction?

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
        .mobilePopover(isPresented: $isPresentingMenu, arrowEdge: .bottom) {
            Group {
                if horizontalSizeClass == .compact {
                    MobileUtilityPage(
                        title: "切换工作区",
                        isMac: workspace.platform.platform == .macOS,
                        trailing: MobileBarAction(title: "完成", identifier: "workspace-switcher-close") {
                            isPresentingMenu = false
                        }
                    ) {
                        ScrollView { menuContent }
                    }
                } else {
                    menuContent.frame(width: 300)
                }
            }
            .onDisappear { finishAction() }
        }
        .mobileSheet(isPresented: $isPresentingCreate) {
            NewWorkspaceSheet(workspace: workspace)
        }
    }

    private var menuContent: some View {
        WorkspaceSwitcherMenuContent(
            workspace: workspace,
            rowHeight: workspace.platform.platform == .iOS || horizontalSizeClass == .compact ? 44 : 36,
            onSelect: { selectAction(.select($0)) },
            onCreate: { selectAction(.create) },
            onManage: { selectAction(.manage) }
        )
        .accessibilityIdentifier("workspace-switcher-menu")
    }

    private func selectAction(_ action: MenuAction) {
        pendingAction = action
        isPresentingMenu = false
    }

    private func finishAction() {
        guard let action = pendingAction else { return }
        pendingAction = nil
        switch action {
        case let .select(id):
            Swift.Task { _ = await workspace.selectWorkspace(id) }
        case .create:
            isPresentingCreate = true
        case .manage:
            workspace.openUtilityTab(.workspaceManagement)
        }
    }

    private var label: some View {
        HStack(spacing: style == .macSidebar ? 10 : 8) {
            Circle()
                .fill(Color(hex: currentColorHex))
                .frame(width: 8, height: 8)
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)

            nameText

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
            .font((style == .compact ? Font.subheadline : Font.body).weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }

    private var currentColorHex: String {
        let value = workspace.currentWorkspace?.colorHex ?? "#8E8E93"
        return WorkspaceInputValidation.normalizedColorHex(value) ?? "#8E8E93"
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
                            Text(item.name)
                                .font(.body.weight(.semibold))
                                .lineLimit(1)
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
    let onCreated: ((Workspace) -> Void)?
    @MobileDismiss private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var name = ""
    @State private var colorHex = "#5E5CE6"
    @State private var errorMessage: String?
    @State private var isSubmitting = false

    init(
        workspace: WorkspaceModel,
        onCreated: ((Workspace) -> Void)? = nil
    ) {
        _workspace = ObservedObject(wrappedValue: workspace)
        self.onCreated = onCreated
    }

    private var minimumHitTarget: CGFloat {
        workspace.platform.platform == .iOS || horizontalSizeClass == .compact ? 44 : 32
    }

    private var isCompact: Bool { horizontalSizeClass == .compact }

    var body: some View {
        if isCompact {
            MobileUtilityPage(
                title: "新建团队工作区",
                isMac: workspace.platform.platform == .macOS,
                leading: MobileBarAction(
                    title: "取消", identifier: "workspace-create-cancel", disabled: isSubmitting
                ) { dismiss() },
                trailing: MobileBarAction(
                    title: isSubmitting ? "创建中" : "创建", identifier: "workspace-create-submit",
                    disabled: isSubmitting || WorkspaceInputValidation.normalizedName(name) == nil
                ) { submit() }
            ) {
                Form {
                    MobileWorkspaceFields(name: $name, color: $colorHex, creating: true)
                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("workspace-create-error")
                    }
                }
                .formStyle(.grouped)
                .disabled(isSubmitting)
            }
            .interactiveDismissDisabled(isSubmitting)
            .presentationDetents([.medium, .large])
        } else {
            regularSheet
        }
    }

    private var regularSheet: some View {
        NavigationStack {
            Form {
                Section("团队工作区") {
                    TextField("名称（1–120 个字符）", text: $name)
                        .accessibilityLabel("工作区名称")
                        .accessibilityIdentifier("workspace-create-name")

                    LabeledContent("标识颜色") {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(Color(hex: colorHex))
                                .frame(width: 16, height: 16)
                                .accessibilityHidden(true)
                            Picker("团队工作区标识颜色", selection: $colorHex) {
                                ForEach(WorkspaceColorOption.options(including: colorHex)) { option in
                                    Text(option.title).tag(option.hex)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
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
        .frame(minWidth: horizontalSizeClass == .regular ? 420 : nil, minHeight: 280)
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
                let created = try await workspace.createTeamWorkspace(
                    name: name,
                    colorHex: colorHex
                )
                isSubmitting = false
                onCreated?(created)
                dismiss()
            } catch {
                isSubmitting = false
                errorMessage = error.localizedDescription
            }
        }
    }
}

struct MobileWorkspaceFields: View {
    @Binding var name: String
    @Binding var color: String
    var creating = false
    @State private var originalColor: String?

    private var options: [WorkspaceColorOption] {
        WorkspaceColorOption.options(including: originalColor ?? color)
    }

    var body: some View {
        Section("工作区名称") {
            TextField("输入工作区名称", text: $name, axis: .vertical)
                .lineLimit(1...3)
                .textFieldStyle(.plain)
                .labelsHidden()
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .accessibilityLabel("工作区名称")
                .accessibilityIdentifier(creating ? "workspace-create-name" : "workspace-name-field")
            if !name.isEmpty && WorkspaceInputValidation.normalizedName(name) == nil {
                Text("名称需要包含 1 到 120 个字符，不能全是空格。")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }

        Section("标识颜色") {
            VStack(alignment: .leading, spacing: 6) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 4)], spacing: 4) {
                    ForEach(options) { option in
                        let selected = color.uppercased() == option.hex.uppercased()
                        Button {
                            color = option.hex
                        } label: {
                            Circle()
                                .fill(Color(hex: option.hex))
                                .frame(width: 30, height: 30)
                                .overlay {
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 15, weight: .bold))
                                            .foregroundStyle(.white)
                                            .shadow(color: .black.opacity(0.4), radius: 1)
                                    }
                                }
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(option.title)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("workspace-swatch-\(option.hex.dropFirst())")
                    }
                }
                Text(options.first(where: { $0.hex == color.uppercased() })?.title ?? "当前颜色")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(creating ? "workspace-create-color" : "workspace-color-picker")
        }
        .onAppear {
            if originalColor == nil { originalColor = color }
        }
    }
}
