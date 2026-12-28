import KshiftCore
import KshiftPresentation
import SwiftUI

private struct PersonalWorkspaceColorOption: Identifiable, Equatable {
    let title: String
    let hex: String

    var id: String { hex }
}

struct PersonalWorkspaceOnboardingView: View {
    @ObservedObject var workspace: WorkspaceModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.kshiftAdaptiveLayoutMode) private var adaptiveLayoutMode
    @AppStorage(KshiftAppearancePreferences.themeModeKey)
    private var themeModeRaw = KshiftThemeMode.system.rawValue
    @State private var name: String
    @State private var colorHex: String
    @State private var errorMessage: String?
    @State private var isSubmitting = false

    private static let palette: [PersonalWorkspaceColorOption] = [
        .init(title: "蓝色", hex: "#0A84FF"),
        .init(title: "紫色", hex: "#5E5CE6"),
        .init(title: "粉色", hex: "#FF375F"),
        .init(title: "橙色", hex: "#FF9F0A"),
        .init(title: "绿色", hex: "#30D158"),
        .init(title: "石墨", hex: "#8E8E93"),
    ]

    init(workspace: WorkspaceModel) {
        self.workspace = workspace
        let current = workspace.currentWorkspace
        _name = State(initialValue: current?.name ?? "")
        _colorHex = State(
            initialValue: WorkspaceInputValidation.normalizedColorHex(current?.colorHex ?? "")
                ?? "#0A84FF"
        )
    }

    private var minimumHitTarget: CGFloat {
        adaptiveLayoutMode == .mobile || workspace.platform.platform == .iOS ? 44 : 32
    }

    private var usesCenteredLayout: Bool {
        adaptiveLayoutMode == .desktop && horizontalSizeClass == .regular
    }

    private var colorOptions: [PersonalWorkspaceColorOption] {
        let normalized = WorkspaceInputValidation.normalizedColorHex(colorHex) ?? "#0A84FF"
        if Self.palette.contains(where: { $0.hex == normalized }) {
            return Self.palette
        }
        return Self.palette + [.init(title: "当前颜色", hex: normalized)]
    }

    var body: some View {
        VStack(spacing: 0) {
            if usesCenteredLayout {
                Spacer(minLength: 20)
            }

            Form {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 40, weight: .regular))
                            .foregroundStyle(.tint)
                            .accessibilityHidden(true)

                        Text("设置你的个人空间")
                            .font(.title2.weight(.semibold))
                            .accessibilityIdentifier("personal-onboarding-title")

                        Text("集中管理你的待办、日历和笔记。先确认名称与外观，之后可以随时在个人设置中修改。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 8)
                }

                Section("个人空间") {
                    LabeledContent("名称") {
                        TextField("", text: $name, prompt: Text("例如：Mia 的个人空间"))
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .accessibilityLabel("个人空间名称")
                            .accessibilityIdentifier("personal-onboarding-name")
                            .onChange(of: name) { _, _ in clearError() }
                    }

                    LabeledContent("标识颜色") {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(Color(hex: colorHex))
                                .frame(width: 16, height: 16)
                                .accessibilityHidden(true)

                            Picker("个人空间标识颜色", selection: $colorHex) {
                                ForEach(colorOptions) { option in
                                    Text(option.title).tag(option.hex)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .accessibilityLabel("个人空间标识颜色")
                            .accessibilityIdentifier("personal-onboarding-color")
                            .onChange(of: colorHex) { _, _ in clearError() }
                        }
                    }
                }

                Section {
                    Picker("主题", selection: $themeModeRaw) {
                        ForEach(KshiftThemeMode.allCases) { mode in
                            Text(mode.title).tag(mode.rawValue)
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityLabel("外观主题")
                    .accessibilityIdentifier("personal-onboarding-theme")
                } header: {
                    Text("外观")
                } footer: {
                    Text("主题会立即应用；之后也可以在个人设置中修改名称、颜色与外观。")
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("personal-onboarding-error")
                    }
                }
            }
            .formStyle(.grouped)
            .frame(
                maxWidth: 620,
                maxHeight: usesCenteredLayout ? 430 : .infinity
            )
            .frame(maxWidth: .infinity)

            if usesCenteredLayout {
                actionBar
                    .frame(maxWidth: 620)
                    .padding(.top, 12)
                Spacer(minLength: 20)
            } else {
                Divider()
                actionBar
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(.bar)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("personal-onboarding")
    }

    private var actionBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                skipButton
                Spacer(minLength: 12)
                submitButton
            }
            VStack(spacing: 10) {
                submitButton
                skipButton
            }
        }
    }

    private var skipButton: some View {
        Button("稍后设置") {
            workspace.skipPersonalWorkspaceOnboarding()
        }
        .buttonStyle(.bordered)
        .frame(minHeight: minimumHitTarget)
        .disabled(isSubmitting)
        .keyboardShortcut(.cancelAction)
        .accessibilityHint("先进入个人空间主页，之后可在个人设置中修改")
        .accessibilityIdentifier("personal-onboarding-skip")
    }

    private var submitButton: some View {
        Button {
            submit()
        } label: {
            if isSubmitting {
                ProgressView()
                    .controlSize(.small)
            } else {
                Text("开始使用")
            }
        }
        .buttonStyle(.borderedProminent)
        .tint(.accentColor)
        .frame(minHeight: minimumHitTarget)
        .disabled(isSubmitting)
        .keyboardShortcut(.defaultAction)
        .accessibilityIdentifier("personal-onboarding-submit")
    }

    private func clearError() {
        if errorMessage != nil {
            errorMessage = nil
        }
    }

    private func submit() {
        guard !isSubmitting else { return }
        guard let normalizedName = WorkspaceInputValidation.normalizedName(name) else {
            errorMessage = "名称去除首尾空格后必须为 1–120 个字符。"
            return
        }
        guard let normalizedColor = WorkspaceInputValidation.normalizedColorHex(colorHex) else {
            errorMessage = "请选择有效的个人空间标识颜色。"
            return
        }
        errorMessage = nil
        isSubmitting = true
        Swift.Task { @MainActor in
            do {
                try await workspace.completePersonalWorkspaceOnboarding(
                    name: normalizedName,
                    colorHex: normalizedColor
                )
                isSubmitting = false
            } catch {
                isSubmitting = false
                errorMessage = WorkspaceManagementModel.userFacingMessage(for: error)
            }
        }
    }
}
