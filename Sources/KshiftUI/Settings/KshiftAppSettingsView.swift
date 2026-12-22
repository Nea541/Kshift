import SwiftUI
import KshiftPresentation

struct KshiftAppSettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var updateController: KshiftUpdateController
    @Environment(\.dismiss) private var dismiss
    @State private var isShowingUpdateConfirmation = false

    init(model: AppModel) {
        self.model = model
        self.updateController = model.updateController
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("排期布局") {
                    ScheduleLayoutSettingsSection(model: model)
                }

                Section("更新") {
                    KshiftUpdateSettingsSection(
                        controller: updateController,
                        isShowingConfirmation: $isShowingUpdateConfirmation
                    )
                }

                Section("无障碍") {
                    Button {
                        Swift.Task { await model.openAccessibilitySettings() }
                    } label: {
                        Label("打开系统辅助功能设置", systemImage: "accessibility")
                    }
                    .accessibilityIdentifier("open-accessibility-settings")

                    Text("系统辅助功能设置控制 Reduce Transparency、Increase Contrast 和 Reduce Motion。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("关于") {
                    LabeledContent("应用", value: "Kshift")
                    LabeledContent("版本", value: updateController.installed.version.description)
                    LabeledContent("Build", value: updateController.installed.build)
                    LabeledContent("项目", value: model.selectedProject?.name ?? "未选择")
                    LabeledContent("时区", value: model.projectTimeZone.identifier)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("设置")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .accessibilityIdentifier("close-settings")
                }
            }
        }
        .frame(idealWidth: 560, idealHeight: 680)
        .confirmationDialog(
            updateConfirmationTitle,
            isPresented: $isShowingUpdateConfirmation,
            titleVisibility: .visible
        ) {
            Button(updateConfirmationActionTitle) {
                Swift.Task { await updateController.installAvailableUpdate() }
            }
            .accessibilityIdentifier("confirm-install-update")
            Button("取消", role: .cancel) {}
        } message: {
            Text(updateConfirmationMessage)
        }
    }

    private var isIOS: Bool {
        updateController.platform.platform == .iOS
    }

    private var updateConfirmationTitle: String {
        isIOS ? "前往更新？" : "安装更新并重新启动？"
    }

    private var updateConfirmationActionTitle: String {
        isIOS ? "前往更新" : "安装并重新启动"
    }

    private var updateConfirmationMessage: String {
        isIOS
            ? "将打开已批准的 App Store / TestFlight 更新页面。"
            : "Kshift 将安装已通过校验的更新包并重新启动。未保存的更改可能会丢失。"
    }
}

struct ScheduleLayoutSettingsSection: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Label(
                    "人员列宽度 \(Int(model.schedulePeopleColumnWidth))pt",
                    systemImage: "person.2"
                )
                .font(.caption.weight(.semibold))
                Slider(
                    value: Binding(
                        get: { Double(model.schedulePeopleColumnWidth) },
                        set: { model.setSchedulePeopleColumnWidth(CGFloat($0)) }
                    ),
                    in: 168...320,
                    step: 4
                )
                .controlSize(.large)
                .accessibilityLabel("人员列宽度")
            }

            VStack(alignment: .leading, spacing: 6) {
                Label(
                    "日期列宽度 \(Int(model.scheduleDateColumnWidth))pt",
                    systemImage: "calendar"
                )
                .font(.caption.weight(.semibold))
                Slider(
                    value: Binding(
                        get: { Double(model.scheduleDateColumnWidth) },
                        set: { model.setScheduleDateColumnWidth(CGFloat($0)) }
                    ),
                    in: 96...360,
                    step: 8
                )
                .controlSize(.large)
                .accessibilityLabel("日期列宽度")
            }

            Picker("显示密度", selection: $model.scheduleDensity) {
                ForEach(ScheduleDensity.allCases) { density in
                    Text(density.title).tag(density)
                }
            }
            .pickerStyle(.segmented)

            Text("布局设置按项目保存。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct KshiftUpdateSettingsSection: View {
    @ObservedObject var controller: KshiftUpdateController
    @Binding var isShowingConfirmation: Bool

    var body: some View {
        Group {
            LabeledContent("当前版本", value: controller.installed.version.description)
            LabeledContent("Build", value: controller.installed.build)

            Toggle("自动检查更新", isOn: $controller.automaticallyChecksForUpdates)
                .toggleStyle(.switch)
                .controlSize(.large)
                .accessibilityLabel("自动检查更新")
                .accessibilityIdentifier("auto-check-updates")

            Text("启动时及每 50 分钟检查 Stable 发布；发现更新后会在后台下载并验证。")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let lastCheckedAt = controller.lastCheckedAt {
                LabeledContent(
                    "上次检查",
                    value: lastCheckedAt.formatted(date: .abbreviated, time: .shortened)
                )
            }

            updateStateRows

            if showsManualCheckButton {
                Button("检查更新") {
                    Swift.Task { await controller.checkForUpdates() }
                }
                .disabled(controller.state.isBusy)
                .accessibilityIdentifier("check-for-updates")
            }
        }
    }

    @ViewBuilder
    private var updateStateRows: some View {
        switch controller.state {
        case .idle:
            Text("尚未检查更新。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("update-idle")
        case .checking:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在检查更新…")
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("update-checking")
        case let .available(candidate):
            VStack(alignment: .leading, spacing: 8) {
                Label("发现新版本 \(candidate.version.description)", systemImage: "arrow.down.circle.fill")
                    .foregroundStyle(.tint)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("update-available")
                if let notes = candidate.releaseNotes, !notes.isEmpty {
                    Text(notes)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                HStack(spacing: 8) {
                    if let notesURL = candidate.releaseNotesURL {
                        Button("查看发布说明") {
                            Swift.Task { _ = await controller.platform.openExternalURL(notesURL) }
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("view-release-notes")
                    }
                    Button(controller.platform.platform == .iOS ? "前往更新" : "下载更新") {
                        if controller.platform.platform == .iOS {
                            isShowingConfirmation = true
                        } else {
                            Swift.Task { await controller.prepareDownload() }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("install-update")
                }
            }
        case let .downloading(candidate):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在下载并验证 \(candidate.version.description)…")
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("update-downloading")
        case let .ready(candidate):
            VStack(alignment: .leading, spacing: 8) {
                Label("版本 \(candidate.version.description) 已下载并验证", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("update-ready")
                Text(controller.platform.platform == .iOS
                    ? "前往已批准的更新页面完成更新。"
                    : "重新启动 Kshift 即可完成安装；替换或启动失败时会自动回退旧版本。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(controller.platform.platform == .iOS ? "前往更新" : "安装并重新启动") {
                    isShowingConfirmation = true
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("install-update")
            }
        case .noUpdate:
            Label("已是最新版本", systemImage: "checkmark.circle")
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("update-no-update")
        case let .incompatible(version, reason):
            VStack(alignment: .leading, spacing: 4) {
                Label("版本 \(version.description) 不可用", systemImage: "exclamationmark.triangle")
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("update-incompatible")
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case let .failed(message):
            VStack(alignment: .leading, spacing: 8) {
                Label("更新失败", systemImage: "wifi.exclamationmark")
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("update-failed")
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("重试") {
                    Swift.Task { await controller.checkForUpdates() }
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("retry-update-check")
            }
        case .installing:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在准备更新…")
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("update-installing")
        case .opened:
            Label(
                controller.platform.platform == .iOS ? "已打开更新页面" : "已打开安装程序或更新页面",
                systemImage: "checkmark.circle.fill"
            )
            .foregroundStyle(.green)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("update-opened")
        case .installed:
            Label("更新已就绪，正在重新启动…", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("update-installed")
        }
    }

    private var showsManualCheckButton: Bool {
        switch controller.state {
        case .idle, .noUpdate, .incompatible, .opened, .installed: true
        default: false
        }
    }
}
