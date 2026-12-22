import KshiftCore
import SwiftUI

enum ProjectLauncherContext {
    case tab
    case switcher
}

struct ProjectLauncherView: View {
    @ObservedObject var workspace: WorkspaceModel
    @ObservedObject private var gitHubImport: GitHubImportFlowModel
    let context: ProjectLauncherContext
    var onFinished: (() -> Void)? = nil

    @State private var section: LauncherSection
    @State private var selectedProjectID: String?
    @State private var lastSelectedProjectID: String?
    @State private var searchText = ""
    @State private var projectName = ""
    @State private var timeZone = TimeZone.current.identifier
    @State private var openInNewTab = false
    @Environment(\.colorScheme) private var colorScheme

    init(
        workspace: WorkspaceModel,
        context: ProjectLauncherContext,
        onFinished: (() -> Void)? = nil
    ) {
        self.workspace = workspace
        self._gitHubImport = ObservedObject(wrappedValue: workspace.gitHubImportFlow)
        self.context = context
        self.onFinished = onFinished
        let evidenceMode = ProcessInfo.processInfo.environment["KSHIFT_GITHUB_IMPORT_EVIDENCE_MODE"]
        self._section = State(initialValue: evidenceMode == nil ? .existing : .github)
    }

    private enum LauncherSection: String, CaseIterable, Identifiable {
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

    private var filteredProjects: [ProjectSummary] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return workspace.projects }
        return workspace.projects.filter {
            $0.name.localizedStandardContains(query)
                || $0.code.localizedStandardContains(query)
        }
    }

    private var availableSections: [LauncherSection] {
        var sections: [LauncherSection] = [.existing]
        if workspace.canCreateProject {
            sections.append(.create)
        }
        if canImportGitHub {
            sections.append(.github)
        }
        return sections
    }

    private var canImportGitHub: Bool {
        workspace.canCreateProject
            || workspace.projects.contains(where: { $0.role == .admin })
    }

    private var usesMacProjectBrowser: Bool {
        workspace.platform.platform == .macOS && context == .tab
    }

    private var selectedRowFill: Color {
        Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.085)
    }

    private var selectedProject: ProjectSummary? {
        guard let selectedProjectID else { return nil }
        return filteredProjects.first(where: { $0.id == selectedProjectID })
    }

    private var workspaceContextText: String {
        guard let current = workspace.currentWorkspace else { return "未选择工作区" }
        let role = current.isLegacyCompatibility
            ? "兼容模式"
            : (current.role?.title ?? "角色未知")
        return "\(current.name) · \(current.kind.title) · \(role)"
    }

    var body: some View {
        Group {
            if usesMacProjectBrowser {
                macOSProjectBrowser
            } else {
                compactLauncher
            }
        }
        .accessibilityIdentifier("project-launcher")
        .onAppear { ensureSelection() }
        .onChange(of: workspace.projects.map(\.id)) { _, _ in
            ensureSelection()
        }
        .onChange(of: searchText) { _, _ in
            ensureSelection()
        }
        .onChange(of: selectedProjectID) { _, selected in
            if let selected {
                lastSelectedProjectID = selected
            }
            if selected != nil, section != .existing {
                section = .existing
            }
        }
        .onChange(of: workspace.currentWorkspaceID) { _, _ in
            searchText = ""
            projectName = ""
            selectedProjectID = nil
            lastSelectedProjectID = nil
            section = .existing
            ensureSelection()
        }
    }

    // MARK: - macOS native project browser

    private var macOSProjectBrowser: some View {
        HStack(spacing: 0) {
            macProjectSidebar
                .frame(minWidth: 270, idealWidth: 300, maxWidth: 320)

            Divider()

            macDetailPane
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("project-browser")
    }

    private var macProjectSidebar: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("项目")
                        .font(.title3.weight(.semibold))
                    Spacer(minLength: 8)
                    Text("\(filteredProjects.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("\(filteredProjects.count) 个项目")
                }

                TextField("搜索项目", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("搜索项目")
                    .accessibilityIdentifier("project-search")
            }
            .padding(.horizontal, 14)
            .padding(.top, 16)
            .padding(.bottom, 10)

            Divider()

            Group {
                if workspace.projects.isEmpty {
                    macSidebarEmptyState(
                        title: "还没有项目",
                        description: "在右侧新建或导入项目。"
                    )
                } else if filteredProjects.isEmpty {
                    macSidebarEmptyState(
                        title: "没有匹配项目",
                        description: "修改搜索条件后重试。"
                    )
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(filteredProjects) { project in
                                let isSelected = selectedProjectID == project.id
                                Button {
                                    selectedProjectID = project.id
                                } label: {
                                    macProjectRow(project)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(
                                            isSelected ? selectedRowFill : Color.clear,
                                            in: RoundedRectangle(
                                                cornerRadius: 7,
                                                style: .continuous
                                            )
                                        )
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .simultaneousGesture(
                                    TapGesture(count: 2).onEnded {
                                        open(project, behavior: .currentTab)
                                    }
                                )
                                .contextMenu {
                                    projectContextMenu(project)
                                }
                                .accessibilityLabel(
                                    projectAccessibilityLabel(
                                        project,
                                        isOpen: isProjectOpen(project)
                                    )
                                )
                                .accessibilityValue(isSelected ? "已选择" : "未选择")
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                                .accessibilityAction(named: "在新 Tab 打开") {
                                    open(project, behavior: .newTab)
                                }
                                .accessibilityIdentifier("launcher-project-\(project.id)")
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 8)
                    }
                    .accessibilityIdentifier("project-browser-list")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
            macSidebarFooter
        }
        .background(.background)
    }

    private func macSidebarEmptyState(
        title: String,
        description: String
    ) -> some View {
        VStack(spacing: 7) {
            Image(systemName: "rectangle.stack")
                .font(.title3)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.callout.weight(.medium))
            Text(description)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var macEmptyProjects: some View {
        ContentUnavailableView {
            Label("还没有项目", systemImage: "square.stack.3d.up")
        } description: {
            Text("创建项目，或从 GitHub 导入。")
        } actions: {
            if workspace.canCreateProject {
                Button("新建项目") { showCreateProject() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("project-empty-create")
            }
            if canImportGitHub {
                Button("GitHub 导入") { showGitHubImport() }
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
            Button("清除搜索") { searchText = "" }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("project-search-clear")
            if workspace.canCreateProject {
                Button("新建项目") { showCreateProject() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("project-empty-create")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func macProjectRow(_ project: ProjectSummary) -> some View {
        let isOpen = isProjectOpen(project)
        return HStack(spacing: 10) {
            projectIcon(project, size: 30, cornerRadius: 7)

            VStack(alignment: .leading, spacing: 1) {
                Text(project.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(projectSubtitle(project))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if isOpen {
                Text("已打开")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private func projectContextMenu(_ project: ProjectSummary) -> some View {
        Button(workspace.isProjectRestricted(project) ? "查看访问" : "打开项目") {
            open(project, behavior: .currentTab)
        }
        Button("在新 Tab 打开") {
            open(project, behavior: .newTab)
        }
    }

    private var macSidebarFooter: some View {
        VStack(alignment: .leading, spacing: 9) {
            if workspace.canCreateProject || canImportGitHub {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        if workspace.canCreateProject {
                            createProjectEntryButton
                        }
                        if canImportGitHub {
                            githubImportEntryButton
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        if workspace.canCreateProject {
                            createProjectEntryButton
                        }
                        if canImportGitHub {
                            githubImportEntryButton
                        }
                    }
                }
            }

            Label(workspaceContextText, systemImage: "square.stack.3d.up")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .accessibilityLabel("当前工作区，\(workspaceContextText)")
                .accessibilityIdentifier("project-launcher-workspace-context")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var createProjectEntryButton: some View {
        Button {
            showCreateProject()
        } label: {
            Label("新建项目", systemImage: "plus")
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .accessibilityIdentifier("project-create-entry")
    }

    private var githubImportEntryButton: some View {
        Button {
            showGitHubImport()
        } label: {
            Label("GitHub 导入", systemImage: "square.and.arrow.down")
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .accessibilityIdentifier("project-github-import-entry")
    }

    @ViewBuilder
    private var macDetailPane: some View {
        switch section {
        case .existing:
            macExistingDetail
        case .create:
            macCreateDetail
        case .github:
            macGitHubDetail
        }
    }

    @ViewBuilder
    private var macExistingDetail: some View {
        if let project = selectedProject {
            macProjectPreview(project)
        } else if workspace.projects.isEmpty {
            macEmptyProjects
        } else {
            macEmptySearch
        }
    }

    private func macProjectPreview(_ project: ProjectSummary) -> some View {
        let restricted = workspace.isProjectRestricted(project)
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    HStack(alignment: .center, spacing: 16) {
                        projectIcon(project, size: 64, cornerRadius: 14)

                        VStack(alignment: .leading, spacing: 5) {
                            Text(project.name)
                                .font(.title2.weight(.semibold))
                                .lineLimit(2)
                            Text(projectSubtitle(project))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }

                        Spacer(minLength: 0)
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Text("项目信息")
                            .font(.headline)

                        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                            projectDetailRow("工作区", workspaceContextText)
                            projectDetailRow("项目 Key", project.code.isEmpty ? "未设置" : project.code)
                            projectDetailRow("权限", projectRoleTitle(project))
                            projectDetailRow("时区", project.timeZone)

                            if let binding = project.githubBinding {
                                projectDetailRow(
                                    "GitHub",
                                    binding.repository?.fullName ?? "已绑定 Repository"
                                )
                                projectDetailRow("同步状态", bindingFreshnessTitle(binding))
                            }
                        }
                    }

                    if restricted {
                        Label(
                            "你尚未加入此项目，只能查看元数据。",
                            systemImage: "lock.fill"
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 2)
                        .accessibilityIdentifier("launcher-project-restricted-note")
                    }
                }
                .padding(28)
                .frame(maxWidth: 760, alignment: .leading)
            }
            .accessibilityIdentifier("project-browser-detail")

            Divider()
            macProjectActionBar(project)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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

    private func macProjectActionBar(_ project: ProjectSummary) -> some View {
        let restricted = workspace.isProjectRestricted(project)
        return HStack(spacing: 10) {
            if restricted {
                Label("仅可查看元数据", systemImage: "lock.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            if context == .switcher {
                Button("在新 Tab 打开") {
                    open(project, behavior: .newTab)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("launcher-open-in-new-tab")
            }

            Button(primaryOpenTitle(project, restricted: restricted)) {
                open(project, behavior: .currentTab)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("launcher-open-project")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private var macCreateDetail: some View {
        VStack(spacing: 0) {
            macModeHeader(title: "新建项目")
            createProjectForm
            Divider()
            HStack {
                Spacer()
                createProjectSubmitButton
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.bar)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var macGitHubDetail: some View {
        VStack(spacing: 0) {
            macModeHeader(title: "GitHub 导入")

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
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func macModeHeader(title: String) -> some View {
        HStack(spacing: 10) {
            Button {
                showExistingProjects()
            } label: {
                Label("项目", systemImage: "chevron.left")
                    .frame(minHeight: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回项目列表")
            .accessibilityIdentifier("launcher-back-to-projects")

            Divider()
                .frame(height: 14)

            Text(title)
                .font(.headline)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private var createProjectForm: some View {
        Form {
            Section("项目信息") {
                TextField("项目名称", text: $projectName)
                    .accessibilityLabel("项目名称")
                    .accessibilityIdentifier("create-project-name")

                TextField("IANA 时区，例如 Asia/Shanghai", text: $timeZone)
                    .accessibilityLabel("IANA 时区")
                    .accessibilityIdentifier("create-project-timezone")
            }

            if usesMacProjectBrowser {
                Section {
                    LabeledContent("工作区") {
                        Text(workspaceContextText)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Section {
                    Toggle("在新 Tab 打开", isOn: $openInNewTab)
                        .accessibilityLabel("在新 Tab 打开")
                        .accessibilityIdentifier("create-project-open-in-new-tab")
                } footer: {
                    Text("项目将创建在当前工作区：\(workspaceContextText)。")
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
        .frame(maxWidth: 640, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("project-browser-create")
    }

    private var createProjectSubmitButton: some View {
        Button {
            Swift.Task {
                let project = await workspace.createProject(
                    name: projectName,
                    timeZone: timeZone,
                    behavior: openInNewTab ? .newTab : .currentTab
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
            }
        }
        .buttonStyle(.borderedProminent)
        .disabled(
            workspace.isCreatingProject
                || projectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
        .accessibilityIdentifier("create-project-submit")
    }

    // MARK: - Compact / iOS / Project Switcher fallback

    private var compactLauncher: some View {
        VStack(spacing: 0) {
            compactHeader
            Divider()

            Group {
                switch section {
                case .existing:
                    ScrollView {
                        compactExistingProjects
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                    }
                case .create:
                    VStack(spacing: 0) {
                        createProjectForm
                        Divider()
                        HStack {
                            Spacer()
                            createProjectSubmitButton
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.bar)
                    }
                case .github:
                    ScrollView {
                        GitHubImportFlowView(
                            flow: gitHubImport,
                            projects: workspace.projects,
                            onFinished: onFinished
                        )
                        .padding(16)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.background)
    }

    private var compactHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            if workspace.platform.platform == .iOS {
                WorkspaceSwitcherButton(workspace: workspace, style: .compact)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(context == .tab ? "打开项目" : "切换当前 Tab 的项目")
                    .font(.title2.weight(.semibold))
                Text(workspaceContextText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityIdentifier("project-launcher-workspace-context")
            }

            Picker("项目入口", selection: $section) {
                ForEach(availableSections) { section in
                    Text(section.title).tag(section)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: availableSections) { _, sections in
                if !sections.contains(section), let first = sections.first {
                    section = first
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private var compactExistingProjects: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("搜索项目名称或 Key", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("搜索项目名称或 Key")
                .accessibilityIdentifier("project-search")

            if filteredProjects.isEmpty {
                ContentUnavailableView(
                    "没有匹配项目",
                    systemImage: "magnifyingglass",
                    description: Text("修改搜索条件，或创建自定义项目。")
                )
                .frame(minHeight: 220)
            } else {
                VStack(spacing: 0) {
                    ForEach(filteredProjects) { project in
                        compactProjectRow(project)
                        if project.id != filteredProjects.last?.id {
                            Divider()
                                .padding(.leading, 44)
                        }
                    }
                }
            }
        }
    }

    private func compactProjectRow(_ project: ProjectSummary) -> some View {
        let restricted = workspace.isProjectRestricted(project)
        return HStack(spacing: 12) {
            projectIcon(project, size: 32, cornerRadius: 8)

            VStack(alignment: .leading, spacing: 2) {
                Text(project.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(projectSubtitle(project))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if workspace.activeTab?.projectID == project.id {
                Text("当前")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            Button(restricted ? "查看访问" : "打开") {
                open(project, behavior: .currentTab)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("\(restricted ? "查看访问" : "打开") \(project.name)")
            .accessibilityIdentifier("launcher-open-\(project.id)")

            if context == .switcher {
                Button {
                    open(project, behavior: .newTab)
                } label: {
                    Image(systemName: "plus.rectangle.on.rectangle")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("在新 Tab 打开 \(project.name)")
                .accessibilityIdentifier("launcher-open-new-tab-\(project.id)")
            }
        }
        .frame(minHeight: 50)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("launcher-project-\(project.id)")
    }

    // MARK: - Shared helpers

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

    private func projectSubtitle(_ project: ProjectSummary) -> String {
        if workspace.isProjectRestricted(project) {
            return "未加入项目 · 仅可查看元数据"
        }
        if let binding = project.githubBinding {
            let repository = binding.repository?.fullName ?? "GitHub Repository"
            return "\(repository) · GitHub · \(bindingFreshnessTitle(binding))"
        }
        return "\(project.code) · 本地项目"
    }

    private func projectRoleTitle(_ project: ProjectSummary) -> String {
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

    private func bindingFreshnessTitle(_ binding: GitHubBindingSummary) -> String {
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

    private func isProjectOpen(_ project: ProjectSummary) -> Bool {
        workspace.tabs.contains(where: { $0.projectID == project.id })
    }

    private func primaryOpenTitle(_ project: ProjectSummary, restricted: Bool) -> String {
        if restricted { return "查看访问" }
        return isProjectOpen(project) ? "切换到项目" : "打开项目"
    }

    private func projectAccessibilityLabel(_ project: ProjectSummary, isOpen: Bool) -> String {
        let openText = isOpen ? "，已打开" : ""
        return "\(project.name)，\(projectSubtitle(project))\(openText)"
    }

    private func ensureSelection() {
        guard section == .existing else { return }
        if let selectedProjectID,
           filteredProjects.contains(where: { $0.id == selectedProjectID }) {
            return
        }
        selectedProjectID = filteredProjects.first?.id
    }

    private func showExistingProjects() {
        workspace.clearError()
        section = .existing
        if let lastSelectedProjectID,
           filteredProjects.contains(where: { $0.id == lastSelectedProjectID }) {
            selectedProjectID = lastSelectedProjectID
        } else {
            ensureSelection()
        }
    }

    private func showCreateProject() {
        workspace.clearError()
        selectedProjectID = nil
        section = .create
    }

    private func showGitHubImport() {
        workspace.clearError()
        selectedProjectID = nil
        section = .github
    }

    private func open(_ project: ProjectSummary, behavior: ProjectOpenBehavior) {
        Swift.Task {
            await workspace.openProject(project, behavior: behavior)
            if workspace.activeTab?.projectID == project.id {
                onFinished?()
            }
        }
    }
}
