import SwiftUI
import KshiftPresentation

enum KshiftSettingsCategory: String, CaseIterable, Identifiable, Hashable {
    case more
    case schedule
    case updates
    case appearance
    case accessibility
    case about

    static let workCategories: [Self] = [.schedule, .updates]
    static let configurationCategories: [Self] = [.appearance, .accessibility]
    static let otherCategories: [Self] = [.more, .about]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .more: "更多"
        case .schedule: "排期"
        case .updates: "更新"
        case .appearance: "外观"
        case .accessibility: "辅助功能"
        case .about: "关于"
        }
    }

    var subtitle: String {
        switch self {
        case .more: "所有设置入口"
        case .schedule: "人员列、日期列与显示密度"
        case .updates: "自动更新、下载与安装"
        case .appearance: "语言、主题与强调色"
        case .accessibility: "系统辅助功能与显示适配"
        case .about: "版本、当前项目与时区"
        }
    }

    var systemImage: String {
        switch self {
        case .more: "ellipsis.circle.fill"
        case .schedule: "calendar"
        case .updates: "arrow.down.circle.fill"
        case .appearance: "paintbrush.fill"
        case .accessibility: "accessibility"
        case .about: "info.circle.fill"
        }
    }

    var tileColor: Color {
        switch self {
        case .more: .gray
        case .schedule: .blue
        case .updates: .green
        case .appearance: .purple
        case .accessibility: .indigo
        case .about: .teal
        }
    }

    var accessibilityIdentifier: String {
        "settings-category-\(rawValue)"
    }

    var paneAccessibilityIdentifier: String {
        "settings-pane-\(rawValue)"
    }
}

struct KshiftAppSettingsView: View {
    private let model: AppModel?
    private let workspace: WorkspaceModel?
    private let title: String
    private let embeddedInTab: Bool
    private let onOpenWorkspaceManagement: (() -> Void)?
    @ObservedObject private var updateController: KshiftUpdateController
    @MobileDismiss private var dismiss
    @Environment(\.kshiftAdaptiveLayoutMode) private var adaptiveLayoutMode
    @State private var selection: KshiftSettingsCategory
    @State private var compactPath: [KshiftSettingsCategory]
    @State private var isShowingUpdateConfirmation = false
    @State private var isShowingWorkspaceManagement = false

    init(
        model: AppModel,
        initialCategory: KshiftSettingsCategory? = nil,
        title: String = "设置",
        embeddedInTab: Bool = false,
        onOpenWorkspaceManagement: (() -> Void)? = nil
    ) {
        self.model = model
        self.workspace = nil
        self.title = title
        self.embeddedInTab = embeddedInTab
        self.onOpenWorkspaceManagement = onOpenWorkspaceManagement
        _updateController = ObservedObject(wrappedValue: model.updateController)
        let resolved = initialCategory ?? .more
        _selection = State(initialValue: resolved)
        _compactPath = State(initialValue: initialCategory.map { [$0] } ?? [])
    }

    init(
        workspace: WorkspaceModel,
        initialCategory: KshiftSettingsCategory? = nil,
        title: String = "个人设置",
        embeddedInTab: Bool = false,
        onOpenWorkspaceManagement: (() -> Void)? = nil
    ) {
        self.model = workspace.settingsContextModel
        self.workspace = workspace
        self.title = title
        self.embeddedInTab = embeddedInTab
        self.onOpenWorkspaceManagement = onOpenWorkspaceManagement
        _updateController = ObservedObject(wrappedValue: workspace.updateController)
        let resolved = initialCategory ?? .more
        _selection = State(initialValue: resolved)
        _compactPath = State(initialValue: initialCategory.map { [$0] } ?? [])
    }

    var body: some View {
        Group {
            if usesSplitLayout {
                splitSettings
            } else {
                compactSettings
            }
        }
        .frame(
            minWidth: embeddedInTab ? nil : (usesSplitLayout ? 760 : nil),
            idealWidth: embeddedInTab ? nil : (usesSplitLayout ? 920 : nil),
            minHeight: embeddedInTab ? nil : (usesSplitLayout ? 560 : nil),
            idealHeight: embeddedInTab ? nil : (usesSplitLayout ? 680 : nil)
        )
        .mobileConfirmationDialog(
            updateConfirmationTitle,
            isPresented: $isShowingUpdateConfirmation,
            titleVisibility: .visible
        ) {
            MobileActionButton(updateConfirmationActionTitle) {
                Swift.Task { await updateController.installAvailableUpdate() }
            }
            .accessibilityIdentifier("confirm-install-update")
            MobileActionButton("取消", role: .cancel) {}
        } message: {
            Text(updateConfirmationMessage)
        }
        .mobileSheet(isPresented: $isShowingWorkspaceManagement) {
            if let workspace {
                WorkspaceManagementView(workspace: workspace)
            }
        }
        .onChange(of: adaptiveLayoutMode) { _, newMode in
            if newMode == .mobile {
                compactPath = selection == .more ? [] : [selection]
            } else {
                selection = compactPath.last ?? .more
            }
        }
        .onChange(of: compactPath) { _, path in
            if let last = path.last {
                if selection != last { selection = last }
            } else if adaptiveLayoutMode == .mobile, selection != .more {
                selection = .more
            }
        }
        .onChange(of: selection) { _, newSelection in
            guard adaptiveLayoutMode == .mobile, newSelection != .more else { return }
            if compactPath.last == newSelection { return }
            if compactPath.last == .more {
                compactPath.append(newSelection)
            } else if compactPath.isEmpty {
                compactPath = [newSelection]
            }
        }
    }

    private var usesSplitLayout: Bool {
        updateController.platform.platform == .macOS && adaptiveLayoutMode == .desktop
    }

    private var splitSettings: some View {
        Group {
            if embeddedInTab {
                HStack(spacing: 0) {
                    settingsSidebarList
                        .frame(width: 204)
                    Divider()
                    settingsPage(for: selection)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                NavigationSplitView {
                    settingsSidebarList
                        .navigationTitle(title)
                        .navigationSplitViewColumnWidth(min: 180, ideal: 204, max: 228)
                } detail: {
                    settingsPage(for: selection)
                }
                .navigationSplitViewStyle(.balanced)
            }
        }
    }

    private var settingsSidebarList: some View {
        List(selection: splitSelection) {
            Section("工作") {
                ForEach(KshiftSettingsCategory.workCategories) { category in
                    sidebarRow(category)
                }
            }
            Section("配置") {
                ForEach(KshiftSettingsCategory.configurationCategories) { category in
                    sidebarRow(category)
                }
            }
            Section("其他") {
                ForEach(KshiftSettingsCategory.otherCategories) { category in
                    sidebarRow(category)
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func sidebarRow(_ category: KshiftSettingsCategory) -> some View {
        Label(category.title, systemImage: category.systemImage)
            .tag(category)
            .accessibilityIdentifier(category.accessibilityIdentifier)
    }

    @ViewBuilder
    private var compactSettings: some View {
        if isIOS {
            NavigationStack(path: $compactPath) {
                compactDirectory
                    .navigationTitle(embeddedInTab ? "" : title)
                    .toolbarTitleDisplayMode(.inline)
                    .toolbar { closeToolbar }
                    .navigationDestination(for: KshiftSettingsCategory.self) { category in
                        settingsPage(for: category)
                            .toolbarTitleDisplayMode(.inline)
                    }
            }
        } else {
            VStack(spacing: 0) {
                if !embeddedInTab {
                    MobileUtilityBar(
                        title: compactPath.last?.title ?? title,
                        leading: compactPath.isEmpty ? nil : compactBackAction,
                        trailing: MobileBarAction(title: "完成", identifier: "close-settings") { dismiss() }
                    )
                }
                if let category = compactPath.last {
                    if embeddedInTab {
                        HStack {
                            compactBackAction
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.accentColor)
                            Text(category.title).font(.headline)
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                    }
                    settingsPage(for: category)
                } else {
                    compactDirectory
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var compactBackAction: MobileBarAction {
        MobileBarAction(title: "返回", identifier: "settings-compact-back") {
            if !compactPath.isEmpty { compactPath.removeLast() }
        }
    }

    private var compactDirectory: some View {
        Form {
            if let current = workspace?.currentWorkspace {
                Section {
                    Button {
                        if let onOpenWorkspaceManagement {
                            onOpenWorkspaceManagement()
                        } else {
                            isShowingWorkspaceManagement = true
                        }
                    } label: {
                        HStack {
                            MobileWorkspaceIdentity(workspace: current, role: current.role)
                            Spacer(minLength: 6)
                            Image(systemName: "chevron.forward")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("管理工作区，\(current.name)")
                    .accessibilityValue(current.role?.title ?? "角色未知")
                    .accessibilityIdentifier("settings-manage-workspace")
                }
            }
            Section("工作") {
                compactRow(.schedule)
            }
            Section("偏好设置") {
                compactRow(.appearance)
                compactRow(.accessibility)
            }
            Section("应用") {
                compactRow(.updates)
                compactRow(.about)
            }
        }
        .formStyle(.grouped)
    }

    private func compactSubtitle(_ category: KshiftSettingsCategory) -> String {
        switch category {
        case .updates where isIOS:
            return "检查版本，前往 App Store 或 TestFlight 更新"
        case .schedule where model == nil:
            return "打开项目后可调整排期布局"
        case .about where workspace != nil:
            return "版本、当前空间与时区"
        default:
            return category.subtitle
        }
    }

    @ViewBuilder
    private func compactRow(_ category: KshiftSettingsCategory) -> some View {
        if isIOS {
            NavigationLink(value: category) {
                KshiftSettingsRowContent(category: category, showsChevron: false, subtitle: compactSubtitle(category))
            }
            .accessibilityIdentifier(category.accessibilityIdentifier)
        } else {
            Button {
                compactPath = [category]
            } label: {
                KshiftSettingsRowContent(category: category, showsChevron: true, subtitle: compactSubtitle(category))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(category.accessibilityIdentifier)
        }
    }

    private var splitSelection: Binding<KshiftSettingsCategory?> {
        Binding(
            get: { selection },
            set: { newValue in
                if let newValue {
                    selection = newValue
                }
            }
        )
    }

    @ToolbarContentBuilder
    private var closeToolbar: some ToolbarContent {
        if !embeddedInTab && (isIOS || usesSplitLayout) {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") {
                    dismiss()
                }
                .accessibilityIdentifier("close-settings")
            }
        }
    }

    @ToolbarContentBuilder
    private func detailToolbar(for category: KshiftSettingsCategory) -> some ToolbarContent {
        if usesSplitLayout && !embeddedInTab && category != .more {
            ToolbarItem(placement: .navigation) {
                Button {
                    selection = .more
                } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.borderless)
                .help("返回更多")
                .accessibilityLabel("返回更多")
                .accessibilityIdentifier("settings-back-to-more")
            }
        }
        if !embeddedInTab && (isIOS || usesSplitLayout) {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") {
                    dismiss()
                }
                .accessibilityIdentifier("close-settings")
            }
        }
    }

    @ViewBuilder
    private func settingsPage(for category: KshiftSettingsCategory) -> some View {
        switch category {
        case .more:
            SettingsPage(
                title: category.title,
                identifier: category.paneAccessibilityIdentifier
            ) {
                if let workspace, let current = workspace.currentWorkspace {
                    Section(current.kind == .personal ? "个人空间" : "当前工作区") {
                        LabeledContent("名称", value: current.name)
                        LabeledContent(
                            "当前角色",
                            value: current.role?.title ?? "角色未知"
                        )
                        Button(current.kind == .personal ? "管理个人空间…" : "管理工作区…") {
                            if let onOpenWorkspaceManagement {
                                onOpenWorkspaceManagement()
                            } else {
                                isShowingWorkspaceManagement = true
                            }
                        }
                        .accessibilityIdentifier("settings-manage-workspace")
                    }
                }
                KshiftSettingsOverviewSections(selection: $selection)
            }
            .toolbar { detailToolbar(for: category) }

        case .schedule:
            SettingsPage(
                title: category.title,
                identifier: category.paneAccessibilityIdentifier
            ) {
                Section {
                    if let model {
                        KshiftScheduleLayoutSettingsRows(model: model)
                    } else {
                        Text("排期布局按项目保存；打开项目后可调整。")
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("settings-schedule-requires-project")
                    }
                } header: {
                    Text("排期布局")
                } footer: {
                    Text("布局设置按项目保存。")
                }
            }
            .toolbar { detailToolbar(for: category) }

        case .updates:
            SettingsPage(
                title: category.title,
                identifier: category.paneAccessibilityIdentifier
            ) {
                KshiftUpdateSettingsSection(
                    updateController: updateController,
                    isShowingConfirmation: $isShowingUpdateConfirmation
                )
            }
            .toolbar { detailToolbar(for: category) }

        case .appearance:
            SettingsPage(
                title: category.title,
                identifier: category.paneAccessibilityIdentifier
            ) {
                KshiftAppearanceSettingsContent()
            }
            .toolbar { detailToolbar(for: category) }

        case .accessibility:
            SettingsPage(
                title: category.title,
                identifier: category.paneAccessibilityIdentifier
            ) {
                Section {
                    Button {
                        Swift.Task { await openAccessibilitySettings() }
                    } label: {
                        LabeledContent(isIOS ? "打开 Kshift 设置" : "打开系统辅助功能设置") {
                            Image(systemName: "arrow.up.right.square")
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: usesSplitLayout ? 24 : 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("open-accessibility-settings")
                } header: {
                    Text("系统辅助功能")
                } footer: {
                    Text(isIOS
                        ? "可在 iPhone 或 iPad 的“设置”中打开“辅助功能”，调整对比度、透明度和动态效果。"
                        : "打开系统设置以管理降低透明度、增强对比度和减弱动态效果。")
                }
            }
            .toolbar { detailToolbar(for: category) }

        case .about:
            SettingsPage(
                title: category.title,
                identifier: category.paneAccessibilityIdentifier
            ) {
                Section("应用") {
                    LabeledContent("名称", value: "Kshift")
                    LabeledContent("版本", value: updateController.installed.version.description)
                    LabeledContent("Build", value: updateController.installed.build)
                }

                if let workspace, let current = workspace.currentWorkspace {
                    Section("当前空间") {
                        LabeledContent("空间", value: current.name)
                        LabeledContent("类型", value: current.kind.title)
                        LabeledContent("角色", value: current.role?.title ?? "角色未知")
                        LabeledContent(
                            "时区",
                            value: model?.projectTimeZone.identifier ?? TimeZone.current.identifier
                        )
                    }
                } else if let model {
                    Section("当前项目") {
                        LabeledContent("项目", value: model.selectedProject?.name ?? "未选择")
                        LabeledContent("时区", value: model.projectTimeZone.identifier)
                    }
                }
            }
            .toolbar { detailToolbar(for: category) }
        }
    }

    private func openAccessibilitySettings() async {
        if let model {
            await model.openAccessibilitySettings()
            return
        }
        let urlString = updateController.platform.platform == .macOS
            ? "x-apple.systempreferences:com.apple.Accessibility-Settings.extension"
            : "app-settings:"
        guard let url = URL(string: urlString) else { return }
        _ = await updateController.platform.openExternalURL(url)
    }

    private var isIOS: Bool {
        updateController.platform.platform == .iOS
    }

    private var updateConfirmationTitle: String {
        if isIOS {
            return "前往 App Store / TestFlight？"
        }
        if updateController.automaticInstallScheduled {
            return "立即重启并安装更新？"
        }
        if updateController.automaticInstallUnavailableReason != nil {
            return "继续更新？"
        }
        return "安装更新并重新启动？"
    }

    private var updateConfirmationActionTitle: String {
        if isIOS {
            return "前往 App Store / TestFlight"
        }
        if updateController.automaticInstallScheduled {
            return "立即重启安装"
        }
        if updateController.automaticInstallUnavailableReason != nil {
            return "继续更新"
        }
        return "安装并重新启动"
    }

    private var updateConfirmationMessage: String {
        if isIOS {
            return "将在 App Store 或 TestFlight 中打开更新页面。"
        }
        if updateController.automaticInstallScheduled {
            return "Kshift 将退出并安装已下载的更新，完成后会自动重新启动。未保存的更改可能会丢失。"
        }
        if updateController.automaticInstallUnavailableReason != nil {
            return "Kshift 将打开已批准的安装程序或更新页面。当前构建不会在退出时自动替换应用。"
        }
        return "Kshift 将安装已通过校验的更新包并重新启动。未保存的更改可能会丢失。"
    }
}

private struct SettingsPage<Content: View>: View {
    let title: String
    let identifier: String
    private let content: Content

    init(
        title: String,
        identifier: String,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.identifier = identifier
        self.content = content()
    }

    var body: some View {
        Form {
            content
        }
        .formStyle(.grouped)
        .navigationTitle(title)
        .accessibilityIdentifier(identifier)
    }
}

private struct KshiftUpdateSettingsSection: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject var updateController: KshiftUpdateController
    @Binding var isShowingConfirmation: Bool

    var body: some View {
        updateSettingsSections
    }

    @ViewBuilder
    private var updateSettingsSections: some View {
        Section("版本") {
            LabeledContent("当前版本", value: updateController.installed.version.description)
            LabeledContent("Build", value: updateController.installed.build)
        }

        Section {
            Toggle(automaticUpdateToggleTitle, isOn: $updateController.automaticallyChecksForUpdates)
                .toggleStyle(.switch)
                .controlSize(.regular)
                .accessibilityLabel(automaticUpdateToggleTitle)
                .accessibilityIdentifier("auto-check-updates")

            if let lastCheckedAt = updateController.lastCheckedAt {
                LabeledContent(
                    "上次检查",
                    value: lastCheckedAt.formatted(date: .abbreviated, time: .shortened)
                )
            }
        } header: {
            Text(automaticUpdateToggleTitle)
        } footer: {
            Text(automaticUpdateFooter)
        }

        Section("状态") {
            updateStateRows

            if showsManualCheckButton {
                HStack {
                    Spacer(minLength: 12)
                    Button("检查更新") {
                        Swift.Task { await updateController.checkForUpdates() }
                    }
                    .disabled(updateController.state.isBusy)
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .accessibilityIdentifier("check-for-updates")
                }
            }
        }
    }

    @ViewBuilder
    private var updateStateRows: some View {
        switch updateController.state {
        case .idle:
            KshiftUpdateStatusRow(
                title: "尚未检查更新",
                systemImage: "circle",
                identifier: "update-idle"
            )
        case .checking:
            KshiftUpdateStatusRow(
                title: "正在检查更新…",
                systemImage: "arrow.triangle.2.circlepath",
                showsProgress: true,
                identifier: "update-checking"
            )
        case let .available(candidate):
            KshiftUpdateStatusRow(
                title: "发现新版本 \(candidate.version.description)",
                systemImage: "arrow.down.circle.fill",
                tint: .accentColor,
                identifier: "update-available"
            )

            if let notes = candidate.releaseNotes, !notes.isEmpty {
                Text(notes)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            let stacksActions = horizontalSizeClass == .compact || dynamicTypeSize.isAccessibilitySize
            let layout = stacksActions
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                if let notesURL = candidate.releaseNotesURL {
                    Button("查看发布说明") {
                        Swift.Task { _ = await updateController.platform.openExternalURL(notesURL) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .accessibilityIdentifier("view-release-notes")
                }

                if !stacksActions { Spacer(minLength: 12) }

                Button(updateController.platform.platform == .iOS ? "前往 App Store / TestFlight" : "下载更新") {
                    if updateController.platform.platform == .iOS {
                        isShowingConfirmation = true
                    } else {
                        Swift.Task { await updateController.prepareDownload() }
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .accessibilityIdentifier("install-update")
            }

        case let .downloading(candidate, progress):
            KshiftUpdateStatusRow(
                title: downloadingTitle(for: candidate, progress: progress),
                systemImage: "arrow.down.circle",
                showsProgress: progress.fraction == nil,
                progress: progress.fraction,
                identifier: "update-downloading"
            )

        case let .ready(candidate):
            KshiftUpdateStatusRow(
                title: "版本 \(candidate.version.description) 已下载并验证",
                systemImage: "checkmark.circle.fill",
                tint: .green,
                identifier: "update-ready"
            )

            Text(
                readyDescription
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("update-ready-description")

            HStack {
                Spacer(minLength: 12)
                Button(readyActionTitle) {
                    isShowingConfirmation = true
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .accessibilityIdentifier("install-update")
            }

        case .noUpdate:
            KshiftUpdateStatusRow(
                title: "已是最新版本",
                systemImage: "checkmark.circle",
                identifier: "update-no-update"
            )

        case let .incompatible(version, reason):
            KshiftUpdateStatusRow(
                title: "版本 \(version.description) 不可用",
                systemImage: "exclamationmark.triangle",
                tint: .orange,
                identifier: "update-incompatible"
            )

            Text(reason)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

        case let .failed(message):
            KshiftUpdateStatusRow(
                title: "更新失败",
                systemImage: "wifi.exclamationmark",
                tint: .red,
                identifier: "update-failed"
            )

            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack {
                Spacer(minLength: 12)
                Button("重试") {
                    Swift.Task { await updateController.checkForUpdates() }
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .accessibilityIdentifier("retry-update-check")
            }

        case .installing:
            KshiftUpdateStatusRow(
                title: "正在准备更新…",
                systemImage: "arrow.triangle.2.circlepath",
                showsProgress: true,
                identifier: "update-installing"
            )

        case .opened:
            KshiftUpdateStatusRow(
                title: updateController.platform.platform == .iOS
                    ? "已打开 App Store / TestFlight"
                    : "已打开安装程序或更新页面",
                systemImage: "checkmark.circle.fill",
                tint: .green,
                identifier: "update-opened"
            )

        case .installed:
            KshiftUpdateStatusRow(
                title: "更新已就绪，正在重新启动…",
                systemImage: "checkmark.circle.fill",
                tint: .green,
                identifier: "update-installed"
            )
        }
    }

    private var showsManualCheckButton: Bool {
        switch updateController.state {
        case .idle, .noUpdate, .incompatible, .opened, .installed: true
        default: false
        }
    }

    private var automaticUpdateToggleTitle: String {
        updateController.platform.platform == .macOS ? "自动更新" : "自动检查更新"
    }

    private var automaticUpdateFooter: String {
        updateController.platform.platform == .macOS
            ? "启动、回到前台及每 50 分钟检查 Stable 发布；发现更新后直接后台下载验证，退出或 60 秒无窗口空闲时自动安装。"
            : "启动应用、回到前台以及每隔 50 分钟时检查新版本。你可以在 App Store 或 TestFlight 中完成更新。"
    }

    private func downloadingTitle(
        for candidate: KshiftUpdateCandidate,
        progress: KshiftUpdateDownloadProgress
    ) -> String {
        let quiet = updateController.platform.platform == .macOS
            && updateController.automaticallyChecksForUpdates
        let prefix = quiet ? "正在后台下载并验证" : "正在下载并验证"
        guard let percent = progress.percent else {
            return "\(prefix) \(candidate.version.description)…"
        }
        if percent >= 100 {
            return "正在校验 \(candidate.version.description)…"
        }
        return "\(prefix) \(candidate.version.description)… \(percent)%"
    }

    private var readyDescription: String {
        if updateController.platform.platform == .iOS {
            return "前往 App Store 或 TestFlight 完成更新。"
        }
        if updateController.automaticInstallScheduled {
            return "退出 Kshift 后将自动安装；最后一个窗口关闭且 60 秒内没有重新打开窗口时也会自动安装。重新打开窗口会取消空闲安装；替换或启动失败时会自动恢复当前版本。"
        }
        if let reason = updateController.automaticInstallUnavailableReason {
            return reason
        }
        return "重新启动 Kshift 即可完成安装；替换或启动失败时会自动回退旧版本。"
    }

    private var readyActionTitle: String {
        if updateController.platform.platform == .iOS {
            return "前往 App Store / TestFlight"
        }
        if updateController.automaticInstallScheduled {
            return "立即重启安装"
        }
        if updateController.automaticInstallUnavailableReason != nil {
            return "继续更新"
        }
        return "安装并重新启动"
    }
}

struct KshiftSettingsOverviewSections: View {
    @Binding var selection: KshiftSettingsCategory

    var body: some View {
        Section {
            KshiftSettingsDestinationRow(category: .schedule) { selection = .schedule }
            KshiftSettingsDestinationRow(category: .updates) { selection = .updates }
        } header: {
            Text("工作与规划")
        }

        Section {
            KshiftSettingsDestinationRow(category: .appearance) { selection = .appearance }
            KshiftSettingsDestinationRow(category: .accessibility) { selection = .accessibility }
        } header: {
            Text("应用设置")
        }

        Section {
            KshiftSettingsDestinationRow(category: .about) { selection = .about }
        } header: {
            Text("数据与资源")
        }
    }
}

struct KshiftSettingsDestinationRow: View {
    let category: KshiftSettingsCategory
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            KshiftSettingsRowContent(category: category, showsChevron: true)
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .accessibilityLabel(category.title)
        .accessibilityHint(category.subtitle)
        .accessibilityIdentifier("settings-destination-\(category.rawValue)")
    }
}

struct KshiftSettingsRowContent: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    let category: KshiftSettingsCategory
    var showsChevron: Bool
    var subtitle: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: category.systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(category.tileColor, in: Circle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(category.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle ?? category.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: horizontalSizeClass == .compact ? 44 : 32, alignment: .leading)
    }
}

struct KshiftAppearanceSettingsContent: View {
    @AppStorage(KshiftAppearancePreferences.languageKey)
    private var languageRaw = KshiftAppLanguage.system.rawValue
    @AppStorage(KshiftAppearancePreferences.themeModeKey)
    private var themeModeRaw = KshiftThemeMode.system.rawValue
    @AppStorage(KshiftAppearancePreferences.accentColorKey)
    private var accentColorRaw = KshiftAccentColor.system.rawValue

    var body: some View {
        Section {
            MobilePicker("语言", selection: $languageRaw) {
                ForEach(KshiftAppLanguage.allCases) { language in
                    Text(language.title).tag(language.rawValue)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("settings-language")
        } footer: {
            Text("跟随系统时使用设备语言。更改语言后，下次启动时生效。")
        }

        Section {
            MobilePicker("主题模式", selection: $themeModeRaw) {
                ForEach(KshiftThemeMode.allCases) { mode in
                    Text(mode.title).tag(mode.rawValue)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("settings-theme-mode")

            MobilePicker("强调色", selection: $accentColorRaw) {
                ForEach(KshiftAccentColor.allCases) { accent in
                    Text(accent.title).tag(accent.rawValue)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("settings-accent-color")
        } header: {
            Text("主题")
        } footer: {
            Text("选择“系统动态”会跟随系统强调色。")
        }

        Section {
            Label("文字大小跟随系统文本大小与辅助功能设置。", systemImage: "info.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
                .accessibilityIdentifier("settings-appearance-text-size-note")
        }
    }
}

private struct KshiftUpdateStatusRow: View {
    let title: String
    let systemImage: String
    var tint: Color?
    var showsProgress = false
    var progress: Double?
    let identifier: String

    @ViewBuilder
    var body: some View {
        if let progress {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: systemImage)
                        .foregroundStyle(.secondary)
                    Text(title)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .accessibilityHidden(true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(identifier)
        } else {
            HStack(spacing: 6) {
                if showsProgress {
                    ProgressView()
                        .controlSize(.small)
                } else if let tint {
                    Image(systemName: systemImage)
                        .foregroundStyle(tint)
                } else {
                    Image(systemName: systemImage)
                        .foregroundStyle(.secondary)
                }

                Text(title)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(identifier)
        }
    }
}

private struct KshiftSettingsSliderRow: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let valueLabel: String
    let identifier: String

    var body: some View {
        if horizontalSizeClass == .compact {
            VStack(spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title)
                    Spacer()
                    valueText
                }
                slider.frame(minHeight: 44)
            }
        } else {
            LabeledContent(title) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        slider
                            .frame(minWidth: 120, idealWidth: 200, maxWidth: 260)
                        valueText
                    }

                    VStack(alignment: .trailing, spacing: 6) {
                        valueText
                        slider
                            .frame(maxWidth: 260)
                    }
                }
            }
        }
    }

    private var slider: some View {
        Slider(
            value: Binding(
                get: { value },
                set: { newValue in
                    let clamped = min(max(newValue, range.lowerBound), range.upperBound)
                    value = (clamped / step).rounded() * step
                }
            ),
            in: range
        )
        .controlSize(.large)
        .frame(minHeight: 24)
        .accessibilityLabel(title)
        .accessibilityValue(valueLabel)
        .accessibilityIdentifier(identifier)
    }

    private var valueText: some View {
        Text(valueLabel)
            .font(.callout.monospacedDigit())
            .foregroundStyle(.secondary)
            .frame(minWidth: 46, alignment: .trailing)
            .accessibilityHidden(true)
    }
}

struct KshiftScheduleLayoutSettingsRows: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ObservedObject var model: AppModel

    var body: some View {
        KshiftSettingsSliderRow(
            title: "人员列宽度",
            value: Binding(
                get: { Double(model.schedulePeopleColumnWidth) },
                set: { model.setSchedulePeopleColumnWidth(CGFloat($0)) }
            ),
            range: 168...320,
            step: 4,
            valueLabel: "\(Int(model.schedulePeopleColumnWidth)) pt",
            identifier: "settings-people-column-width"
        )

        KshiftSettingsSliderRow(
            title: "日期列宽度",
            value: Binding(
                get: { Double(model.scheduleDateColumnWidth) },
                set: { model.setScheduleDateColumnWidth(CGFloat($0)) }
            ),
            range: 96...360,
            step: 8,
            valueLabel: "\(Int(model.scheduleDateColumnWidth)) pt",
            identifier: "settings-date-column-width"
        )

        let density = MobilePicker("显示密度", selection: $model.scheduleDensity) {
            ForEach(ScheduleDensity.allCases) { density in
                Text(density.title).tag(density)
            }
        }
        if horizontalSizeClass == .compact {
            density
                .pickerStyle(.menu)
                .frame(minHeight: 44)
                .accessibilityIdentifier("settings-schedule-density")
        } else {
            LabeledContent("显示密度") {
                density
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.regular)
                    .frame(minWidth: 180, idealWidth: 240, maxWidth: 280)
                    .accessibilityIdentifier("settings-schedule-density")
            }
        }
    }
}

struct ScheduleLayoutSettingsSection: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section {
                KshiftScheduleLayoutSettingsRows(model: model)
            } header: {
                Text("排期布局")
            } footer: {
                Text("布局设置按项目保存。")
            }
        }
        .formStyle(.grouped)
        .frame(width: 360, height: 300)
    }
}
