import KshiftCore
import KshiftPresentation
import SwiftUI

enum ProjectLauncherContext {
    case tab
    case switcher
}

enum ProjectLauncherSection: String, CaseIterable, Identifiable {
    case existing
    case create
    case github

    var id: String { rawValue }

    var title: String {
        switch self {
        case .existing: "已有项目"
        case .create: "创建项目"
        case .github: "GitHub 导入"
        }
    }
}

@MainActor
final class ProjectLauncherState: ObservableObject {
    let workspace: WorkspaceModel

    @Published var section: ProjectLauncherSection
    @Published var selectedProjectID: String?
    @Published var searchText = "" {
        didSet {
            guard searchText != oldValue else { return }
            ensureSelection()
        }
    }
    @Published var projectName = ""
    @Published var timeZone = TimeZone.current.identifier
    @Published var openInNewTab = false

    private var lastSelectedProjectID: String?

    init(workspace: WorkspaceModel) {
        self.workspace = workspace
        let evidenceMode = ProcessInfo.processInfo.environment["KSHIFT_GITHUB_IMPORT_EVIDENCE_MODE"]
        self.section = evidenceMode == nil ? .existing : .github
        ensureSelection()
    }

    var filteredProjects: [ProjectSummary] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return workspace.projects }
        return workspace.projects.filter {
            $0.name.localizedStandardContains(query)
                || $0.code.localizedStandardContains(query)
        }
    }

    var selectedProject: ProjectSummary? {
        guard let selectedProjectID else { return nil }
        return filteredProjects.first(where: { $0.id == selectedProjectID })
    }

    var canImportGitHub: Bool {
        workspace.canCreateProject
            || workspace.projects.contains(where: { $0.role == .admin })
    }

    var availableSections: [ProjectLauncherSection] {
        var sections: [ProjectLauncherSection] = [.existing]
        if workspace.canCreateProject {
            sections.append(.create)
        }
        if canImportGitHub {
            sections.append(.github)
        }
        return sections
    }

    var workspaceContextText: String {
        workspace.currentWorkspace?.name ?? "未选择工作区"
    }

    var workspaceAccessibilityContextText: String {
        guard let current = workspace.currentWorkspace else { return "未选择工作区" }
        let role = current.isLegacyCompatibility
            ? "兼容模式"
            : (current.role?.title ?? "角色未知")
        return "\(current.name)，\(current.kind.title)，\(role)"
    }

    func projectSubtitle(_ project: ProjectSummary) -> String {
        if workspace.isProjectRestricted(project) {
            return "未加入项目 · 仅可查看元数据"
        }
        if let binding = project.githubBinding {
            let repository = binding.repository?.fullName ?? "GitHub Repository"
            return "\(repository) · GitHub · \(bindingFreshnessTitle(binding))"
        }
        return "\(project.code) · 本地项目"
    }

    func projectRoleTitle(_ project: ProjectSummary) -> String {
        if workspace.isProjectRestricted(project) {
            return "未加入项目"
        }
        if let role = project.role {
            return role.title
        }
        if workspace.currentWorkspace?.isLegacyCompatibility == true {
            return "兼容模式"
        }
        return "未加入项目"
    }

    func bindingFreshnessTitle(_ binding: GitHubBindingSummary) -> String {
        guard binding.permissionAllowed else { return "需重新授权" }
        switch binding.freshness {
        case .backfilling: return "首次回填中"
        case .fresh: return "已同步"
        case .stale: return "同步已过期"
        case .unauthorized: return "需重新授权"
        case .error: return "同步失败"
        case .disabled: return "同步已停用"
        case .unknown: return "状态未知"
        }
    }

    func isProjectOpen(_ project: ProjectSummary) -> Bool {
        workspace.tabs.contains(where: { $0.projectID == project.id })
    }

    func primaryOpenTitle(_ project: ProjectSummary) -> String {
        if workspace.isProjectRestricted(project) { return "查看访问" }
        return isProjectOpen(project) ? "切换到项目" : "打开项目"
    }

    func projectAccessibilityLabel(_ project: ProjectSummary) -> String {
        let openText = isProjectOpen(project) ? "，已打开" : ""
        return "\(project.name)，\(projectSubtitle(project))\(openText)"
    }

    func ensureSelection() {
        guard section == .existing else { return }
        if let selectedProjectID,
           filteredProjects.contains(where: { $0.id == selectedProjectID }) {
            return
        }
        selectedProjectID = filteredProjects.first?.id
    }

    func resetForWorkspace() {
        lastSelectedProjectID = nil
        selectedProjectID = nil
        searchText = ""
        projectName = ""
        timeZone = TimeZone.current.identifier
        openInNewTab = false
        section = .existing
        ensureSelection()
    }

    func selectProject(_ project: ProjectSummary) {
        lastSelectedProjectID = project.id
        selectedProjectID = project.id
        if section != .existing {
            section = .existing
        }
    }

    func showExistingProjects() {
        workspace.clearError()
        section = .existing
        if let lastSelectedProjectID,
           filteredProjects.contains(where: { $0.id == lastSelectedProjectID }) {
            selectedProjectID = lastSelectedProjectID
        } else {
            ensureSelection()
        }
    }

    func showCreateProject() {
        workspace.clearError()
        selectedProjectID = nil
        section = .create
    }

    func showGitHubImport() {
        workspace.clearError()
        selectedProjectID = nil
        section = .github
    }

    func open(
        _ project: ProjectSummary,
        behavior: ProjectOpenBehavior,
        onFinished: (() -> Void)? = nil
    ) {
        Swift.Task {
            await workspace.openProject(project, behavior: behavior)
            if workspace.activeTab?.projectID == project.id {
                onFinished?()
            }
        }
    }
}

struct ProjectLauncherView: View {
    @ObservedObject var workspace: WorkspaceModel
    @ObservedObject var launcherState: ProjectLauncherState
    @ObservedObject private var gitHubImport: GitHubImportFlowModel
    let context: ProjectLauncherContext
    let showsWorkspaceSwitcher: Bool
    var onFinished: (() -> Void)? = nil
    @Environment(\.kshiftAdaptiveLayoutMode) private var adaptiveLayoutMode

    init(
        workspace: WorkspaceModel,
        launcherState: ProjectLauncherState,
        context: ProjectLauncherContext,
        showsWorkspaceSwitcher: Bool = true,
        onFinished: (() -> Void)? = nil
    ) {
        self.workspace = workspace
        _launcherState = ObservedObject(wrappedValue: launcherState)
        _gitHubImport = ObservedObject(wrappedValue: workspace.gitHubImportFlow)
        self.context = context
        self.showsWorkspaceSwitcher = showsWorkspaceSwitcher
        self.onFinished = onFinished
    }

    @FocusState private var projectNameFocused: Bool
    @FocusState private var searchFocused: Bool

    private var usesMacProjectBrowser: Bool {
        workspace.platform.platform == .macOS
            && context == .tab
            && adaptiveLayoutMode == .desktop
    }

    var body: some View {
        launcherSurface
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(context == .switcher ? "project-switcher-list" : "project-launcher")
            .onAppear { launcherState.ensureSelection() }
        .onChange(of: workspace.projects.map(\.id)) { _, _ in
            launcherState.ensureSelection()
        }
        .onChange(of: launcherState.section) { _, section in
            if section == .existing {
                launcherState.ensureSelection()
            }
        }
        .onChange(of: workspace.currentWorkspaceID) { _, _ in
            launcherState.resetForWorkspace()
        }
    }

    @ViewBuilder
    private var launcherSurface: some View {
        if usesMacProjectBrowser {
            macOSProjectBrowser
        } else {
            compactLauncher
        }
    }

    // MARK: - macOS project browser

    private var macOSProjectBrowser: some View {
        VStack(spacing: 0) {
            macContentHeader
            Divider()
            macContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("project-browser")
    }

    private var macContentHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            if launcherState.section != .existing {
                Button {
                    launcherState.showExistingProjects()
                } label: {
                    Label("项目", systemImage: "chevron.left")
                        .frame(minHeight: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回项目列表")
                .accessibilityIdentifier("launcher-back-to-projects")

                Divider()
                    .frame(height: 16)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(macHeaderTitle)
                    .font(
                        launcherState.section == .existing
                            ? .title2.weight(.semibold)
                            : .headline
                    )
                Text(launcherState.workspaceContextText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(macHeaderTitle)，当前工作区 \(launcherState.workspaceAccessibilityContextText)")
            .accessibilityIdentifier("project-launcher-workspace-context")

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    private var macHeaderTitle: String {
        switch launcherState.section {
        case .existing: "打开项目"
        case .create: "新建项目"
        case .github: "GitHub 导入"
        }
    }

    @ViewBuilder
    private var macContent: some View {
        switch launcherState.section {
        case .existing:
            macExistingContent
        case .create:
            macCreateDetail
        case .github:
            macGitHubDetail
        }
    }

    @ViewBuilder
    private var macExistingContent: some View {
        if let project = launcherState.selectedProject {
            macProjectHero(project)
        } else if workspace.projects.isEmpty {
            macEmptyProjects
        } else {
            macEmptySearch
        }
    }

    private func macProjectHero(_ project: ProjectSummary) -> some View {
        let restricted = workspace.isProjectRestricted(project)
        return GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 18) {
                    projectIcon(project, size: 72, cornerRadius: 16)

                    VStack(spacing: 5) {
                        Text(project.name)
                            .font(.title.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)

                        Text(heroSubtitle(project, restricted: restricted))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                    }

                    if restricted {
                        Label(
                            "未加入项目，仅可查看元数据",
                            systemImage: "lock.fill"
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    }

                    Button(launcherState.primaryOpenTitle(project)) {
                        launcherState.open(
                            project,
                            behavior: .currentTab,
                            onFinished: onFinished
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("launcher-open-project")

                    Divider()
                        .frame(maxWidth: 420)
                        .padding(.vertical, 2)

                    VStack(alignment: .leading, spacing: 10) {
                        Text("项目信息")
                            .font(.headline)

                        Grid(
                            alignment: .leading,
                            horizontalSpacing: 16,
                            verticalSpacing: 8
                        ) {
                            projectDetailRow(
                                "项目 Key",
                                project.code.isEmpty ? "未设置" : project.code
                            )
                            projectDetailRow(
                                "权限",
                                launcherState.projectRoleTitle(project)
                            )
                            projectDetailRow("时区", project.timeZone)

                            if let binding = project.githubBinding {
                                projectDetailRow(
                                    "GitHub",
                                    binding.repository?.fullName ?? "已绑定 Repository"
                                )
                                projectDetailRow(
                                    "同步状态",
                                    launcherState.bindingFreshnessTitle(binding)
                                )
                            }
                        }
                    }
                    .frame(maxWidth: 420, alignment: .leading)
                }
                .padding(.horizontal, 40)
                .padding(.vertical, 24)
                .frame(
                    maxWidth: .infinity,
                    minHeight: proxy.size.height,
                    alignment: .center
                )
            }
            .accessibilityIdentifier("project-browser-detail")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func heroSubtitle(_ project: ProjectSummary, restricted: Bool) -> String {
        let base = launcherState.projectSubtitle(project)
        guard !restricted, launcherState.isProjectOpen(project) else { return base }
        return "\(base) · 已打开"
    }

    @ViewBuilder
    private func projectDetailRow(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
            Text(value)
                .font(.callout)
                .textSelection(.enabled)
        }
    }

    private var macEmptyProjects: some View {
        ContentUnavailableView {
            Label("还没有项目", systemImage: "square.stack.3d.up")
        } description: {
            Text("创建项目，或从 GitHub 导入。")
        } actions: {
            if workspace.canCreateProject {
                Button("新建项目") { launcherState.showCreateProject() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("project-empty-create")
            }
            if launcherState.canImportGitHub {
                Button("GitHub 导入") { launcherState.showGitHubImport() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("project-empty-github")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var macEmptySearch: some View {
        ContentUnavailableView {
            Label("没有匹配项目", systemImage: "magnifyingglass")
        } description: {
            Text("修改搜索条件，或创建新项目。")
        } actions: {
            Button("清除搜索") { launcherState.searchText = "" }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("project-search-clear")
            if workspace.canCreateProject {
                Button("新建项目") { launcherState.showCreateProject() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("project-empty-create")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var macCreateDetail: some View {
        VStack(spacing: 0) {
            createProjectForm
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider()

            HStack {
                Spacer()
                createProjectSubmitButton
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.bar)
        }
    }

    private var macGitHubDetail: some View {
        ScrollView {
            GitHubImportFlowView(
                flow: gitHubImport,
                projects: workspace.projects,
                onFinished: onFinished
            )
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("project-browser-github")
    }

    private var createProjectForm: some View {
        Form {
            Section("项目信息") {
                TextField("项目名称", text: $launcherState.projectName)
                    .focused($projectNameFocused)
                    .frame(minHeight: usesMacProjectBrowser ? nil : 44)
                    .accessibilityLabel("项目名称")
                    .accessibilityIdentifier("create-project-name")

                if usesMacProjectBrowser {
                    TextField("IANA 时区，例如 Asia/Shanghai", text: $launcherState.timeZone)
                        .accessibilityLabel("IANA 时区")
                        .accessibilityIdentifier("create-project-timezone")
                } else {
                    MobileProjectTimeZonePicker(
                        value: $launcherState.timeZone,
                        isMac: workspace.platform.platform == .macOS,
                        identifier: "create-project-timezone"
                    )
                }
            }

            if usesMacProjectBrowser {
                Section {
                    LabeledContent("工作区") {
                        Text(launcherState.workspaceContextText)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Section {
                    LabeledContent("工作区", value: launcherState.workspaceContextText)
                    Toggle("在新标签页打开", isOn: $launcherState.openInNewTab)
                        .accessibilityLabel("在新 Tab 打开")
                        .accessibilityIdentifier("create-project-open-in-new-tab")
                } footer: {
                    Text("项目的日期与日程按所选时区计算。")
                }
            }

            if let error = workspace.errorMessage {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("create-project-error")
                }
            }
        }
        .formStyle(.grouped)
        .accessibilityIdentifier("project-browser-create")
        .frame(
            maxWidth: usesMacProjectBrowser ? 640 : .infinity,
            alignment: .leading
        )
        .padding(.horizontal, usesMacProjectBrowser ? 24 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var createProjectSubmitButton: some View {
        Button {
            Swift.Task {
                let project = await workspace.createProject(
                    name: launcherState.projectName,
                    timeZone: launcherState.timeZone,
                    behavior: launcherState.openInNewTab ? .newTab : .currentTab
                )
                if project != nil {
                    onFinished?()
                }
            }
        } label: {
            if workspace.isCreatingProject {
                ProgressView().controlSize(.small)
            } else {
                Label("创建项目", systemImage: "plus")
                    .frame(
                        maxWidth: usesMacProjectBrowser ? nil : .infinity,
                        minHeight: usesMacProjectBrowser ? nil : 44
                    )
            }
        }
        .buttonStyle(.borderedProminent)
        .disabled(
            workspace.isCreatingProject
                || launcherState.projectName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .isEmpty
        )
        .accessibilityIdentifier("create-project-submit")
    }

    // MARK: - Compact / iOS / Project Switcher fallback

    private var compactLauncher: some View {
        VStack(spacing: 0) {
            if showsWorkspaceSwitcher,
               workspace.platform.platform == .iOS || adaptiveLayoutMode == .mobile {
                WorkspaceSwitcherButton(workspace: workspace, style: .compact)
                    .padding(.horizontal, 16)
            }
            switch launcherState.section {
            case .existing:
                compactExistingProjects
            case .create:
                compactBackButton
                createProjectForm
                    .scrollDismissesKeyboard(.interactively)
                    .disabled(workspace.isCreatingProject)
                    .onAppear { projectNameFocused = true }
                    .safeAreaInset(edge: .bottom) {
                        createProjectSubmitButton
                            .disabled(TimeZone(identifier: launcherState.timeZone) == nil)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 8)
                            .background(.background)
                    }
            case .github:
                compactBackButton
                GitHubImportFlowView(
                    flow: gitHubImport,
                    projects: workspace.projects,
                    onFinished: onFinished,
                    compact: true,
                    isMac: workspace.platform.platform == .macOS
                )
            }
        }
        .background(MobileGroupedPageBackground())
        .onChange(of: launcherState.availableSections) { _, sections in
            if !sections.contains(launcherState.section) {
                launcherState.showExistingProjects()
            }
        }
    }

    private var compactBackButton: some View {
        HStack(spacing: 8) {
            Button {
                projectNameFocused = false
                launcherState.showExistingProjects()
            } label: {
                Image(systemName: "chevron.backward")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .disabled(
                workspace.isCreatingProject
                    || (launcherState.section == .github && gitHubImport.phase == .importing && !gitHubImport.importCompleted)
            )
            .accessibilityLabel("返回项目列表")
            .accessibilityIdentifier("launcher-back-to-projects")
            Text(launcherState.section.title)
                .font(.headline)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
        }
        .padding(.horizontal, 8)
    }

    private var compactExistingProjects: some View {
        let projects = launcherState.filteredProjects
        return List {
            Section {
                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    TextField("搜索项目", text: $launcherState.searchText)
                        .textFieldStyle(.plain)
                        .focused($searchFocused)
                        .disableAutocorrection(true)
                        .submitLabel(.search)
                        .onSubmit { searchFocused = false }
                        .accessibilityIdentifier("project-search")
                    if !launcherState.searchText.isEmpty {
                        Button {
                            launcherState.searchText = ""
                            searchFocused = true
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清除搜索")
                        .accessibilityIdentifier("project-search-clear")
                    }
                }
                .frame(minHeight: 44)
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 8))
            } header: {
                Text(context == .tab ? "项目" : "切换项目")
                    .font(.largeTitle.bold())
                    .foregroundStyle(Color.primary)
                    .accessibilityLabel("项目，当前工作区 \(launcherState.workspaceAccessibilityContextText)")
                    .accessibilityIdentifier(
                        context == .switcher
                            ? "project-switcher-workspace-context"
                            : "project-launcher-workspace-context"
                    )
            }

            if workspace.canCreateProject || launcherState.canImportGitHub {
                Section {
                    if workspace.canCreateProject {
                        Button {
                            searchFocused = false
                            launcherState.showCreateProject()
                        } label: {
                            Label("创建项目", systemImage: "plus")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("launcher-create-project")
                    }
                    if launcherState.canImportGitHub {
                        Button {
                            searchFocused = false
                            launcherState.showGitHubImport()
                        } label: {
                            Label("从 GitHub 导入", systemImage: "square.and.arrow.down")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("launcher-import-github")
                        .accessibilityHint("GitHub 是当前唯一的外部导入来源")
                    }
                }
                .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 16))
            }

            Section {
                if projects.isEmpty {
                    if launcherState.searchText.isEmpty {
                        ContentUnavailableView("暂无项目", systemImage: "folder")
                    } else {
                        ContentUnavailableView {
                            Label("没有匹配的项目", systemImage: "magnifyingglass")
                        } actions: {
                            Button("显示全部项目") {
                                searchFocused = false
                                launcherState.searchText = ""
                            }
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("launcher-show-all-projects")
                        }
                    }
                } else {
                    ForEach(projects) { project in
                        compactProjectRow(project)
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func compactProjectRow(_ project: ProjectSummary) -> some View {
        let restricted = workspace.isProjectRestricted(project)
        let isCurrent = workspace.activeTab?.projectID == project.id
        return HStack(spacing: 8) {
            Button {
                launcherState.open(project, behavior: .currentTab, onFinished: onFinished)
            } label: {
                HStack(spacing: 12) {
                    projectIcon(project, size: 36, cornerRadius: 9)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(project.name)
                            .font(.body.weight(.medium))
                        Text(launcherState.projectSubtitle(project))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Image(systemName: isCurrent ? "checkmark" : "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(isCurrent ? Color.accentColor : Color.secondary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(restricted ? "查看访问" : "打开") \(project.name)")
            .accessibilityValue(launcherState.projectSubtitle(project))
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
            .accessibilityIdentifier("launcher-open-\(project.id)")

            if context == .switcher {
                Button {
                    launcherState.open(project, behavior: .newTab, onFinished: onFinished)
                } label: {
                    Image(systemName: "plus.rectangle.on.rectangle")
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("在新 Tab 打开 \(project.name)")
                .accessibilityIdentifier("launcher-open-new-tab-\(project.id)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("launcher-project-\(project.id)")
    }

    private func projectIcon(
        _ project: ProjectSummary,
        size: CGFloat,
        cornerRadius: CGFloat
    ) -> some View {
        let restricted = workspace.isProjectRestricted(project)
        let color = restricted ? Color.secondary : Color(hex: project.colorHex)
        return ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(color.opacity(0.16))
            Image(systemName: restricted ? "lock.fill" : "folder.fill")
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(color)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Keep IANA identifiers as the stored value, while letting people search
/// both the local name and the identifier without typing an exact match.
struct MobileProjectTimeZonePicker: View {
    @Binding var value: String
    let isMac: Bool
    let identifier: String
    @State private var isPresented = false
    @State private var query = ""

    private static let zones = TimeZone.knownTimeZoneIdentifiers.sorted()
    private var matchingZones: [String] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return Self.zones }
        return Self.zones.filter { zone in
            zone.replacingOccurrences(of: "_", with: " ").localizedStandardContains(text)
                || zone.localizedStandardContains(text)
                || TimeZone(identifier: zone)?.localizedName(for: .generic, locale: .current)?
                    .localizedStandardContains(text) == true
        }
    }

    var body: some View {
        Button {
            query = ""
            isPresented = true
        } label: {
            HStack(spacing: 8) {
                Label("时区", systemImage: "globe").labelStyle(.titleAndIcon).fixedSize()
                Spacer(minLength: 0)
                Text(value).foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("项目时区")
        .accessibilityValue(value)
        .accessibilityIdentifier(identifier)
        .mobileSheet(isPresented: $isPresented) {
            MobileUtilityPage(
                title: "选择时区",
                isMac: isMac,
                trailing: MobileBarAction(title: "取消", identifier: "\(identifier)-cancel") {
                    isPresented = false
                }
            ) {
                let results = matchingZones
                List {
                    Section {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            TextField("搜索城市或时区", text: $query)
                                .textFieldStyle(.plain)
                                .disableAutocorrection(true)
                                .submitLabel(.search)
                                .frame(minHeight: 44)
                                .accessibilityIdentifier("\(identifier)-search")
                            if !query.isEmpty {
                                Button { query = "" } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("清除搜索")
                                .accessibilityIdentifier("\(identifier)-clear")
                            }
                        }
                        if query.isEmpty {
                            zoneButton(TimeZone.current.identifier, device: true)
                        }
                    }
                    Section {
                        if results.isEmpty {
                            Button("没有匹配的时区，清除搜索") { query = "" }
                                .frame(minHeight: 44)
                        } else {
                            ForEach(results, id: \.self) { zone in
                                zoneButton(zone, device: false)
                            }
                        }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
    }

    private func zoneButton(_ zone: String, device: Bool) -> some View {
        Button {
            value = zone
            isPresented = false
        } label: {
            HStack {
                Text(device ? "设备时区 · \(zone)" : zone)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                if zone == value {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(zone == value ? .isSelected : [])
        .accessibilityIdentifier("\(identifier)-\(device ? "device" : zone)")
    }
}
