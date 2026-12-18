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

    @State private var section: LauncherSection = .existing
    @State private var searchText = ""
    @State private var projectName = ""
    @State private var timeZone = TimeZone.current.identifier
    @State private var openInNewTab = false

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
        let canImportIntoExisting = workspace.projects.contains(where: { $0.role == .admin })
        if workspace.canCreateProject || canImportIntoExisting {
            sections.append(.github)
        }
        return sections
    }

    private var workspaceContextText: String {
        guard let current = workspace.currentWorkspace else { return "未选择工作区" }
        let role = current.isLegacyCompatibility
            ? "兼容模式"
            : (current.role?.title ?? "角色未知")
        return "\(current.name) · \(current.kind.title) · \(role)"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if workspace.platform.platform == .iOS {
                    WorkspaceSwitcherButton(workspace: workspace, style: .compact)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(context == .tab ? "打开项目" : "切换当前 Tab 的项目")
                        .font(.title2.weight(.bold))
                    Label("当前工作区：\(workspaceContextText)", systemImage: "square.stack.3d.up")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("project-launcher-workspace-context")
                    Text("每个 Tab 固定追踪一个项目。已有项目、创建项目和 GitHub 导入仅作用于当前工作区。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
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

                switch section {
                case .existing:
                    existingProjects
                case .create:
                    createProject
                case .github:
                    githubImport
                }
            }
            .padding(20)
            .frame(maxWidth: 720, alignment: .leading)
        }
        .accessibilityIdentifier("project-launcher")
    }

    private var existingProjects: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("搜索项目名称或 Key", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("project-search")

            if filteredProjects.isEmpty {
                ContentUnavailableView(
                    "没有匹配项目",
                    systemImage: "magnifyingglass",
                    description: Text("修改搜索条件，或创建自定义项目。")
                )
                .frame(minHeight: 180)
            } else {
                VStack(spacing: 8) {
                    ForEach(filteredProjects) { project in
                        projectRow(project)
                    }
                }
            }
        }
    }

    private func projectRow(_ project: ProjectSummary) -> some View {
        let restricted = workspace.isProjectRestricted(project)
        return HStack(spacing: 12) {
            Image(systemName: restricted ? "lock.fill" : "circle.fill")
                .font(.system(size: restricted ? 12 : 10, weight: .semibold))
                .foregroundStyle(restricted ? Color.secondary : Color(hex: project.colorHex))
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(project.name)
                    .font(.body.weight(.semibold))
                Text(projectSubtitle(project))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if workspace.activeTab?.projectID == project.id {
                Text("当前")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            Button(restricted ? "查看访问" : "打开") {
                open(project, behavior: .currentTab)
            }
            .buttonStyle(.borderedProminent)

            if context == .switcher {
                Button {
                    open(project, behavior: .newTab)
                } label: {
                    Image(systemName: "plus.rectangle.on.rectangle")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("在新 Tab 打开 \(project.name)")
            }
        }
        .padding(12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("launcher-project-\(project.id)")
    }

    private var createProject: some View {
        VStack(alignment: .leading, spacing: 14) {
            TextField("项目名称", text: $projectName)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("create-project-name")

            TextField("IANA 时区，例如 Asia/Shanghai", text: $timeZone)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("create-project-timezone")

            Toggle("在新 Tab 打开", isOn: $openInNewTab)

            if let error = workspace.errorMessage {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
            }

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
            .disabled(workspace.isCreatingProject || projectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("create-project-submit")
        }
        .padding(16)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
    }

    private var githubImport: some View {
        GitHubImportFlowView(
            flow: gitHubImport,
            projects: workspace.projects,
            onFinished: onFinished
        )
    }

    private func projectSubtitle(_ project: ProjectSummary) -> String {
        if workspace.isProjectRestricted(project) {
            return "未加入项目 · 仅可查看元数据"
        }
        if let binding = project.githubBinding {
            let repository = binding.repository?.fullName ?? "GitHub Repository"
            let health = binding.permissionAllowed
                ? bindingFreshnessTitle(binding.freshness)
                : "需重新授权"
            return "\(repository) · GitHub · \(health)"
        }
        return "\(project.code) · 本地项目"
    }

    private func bindingFreshnessTitle(_ freshness: GitHubSyncFreshness) -> String {
        switch freshness {
        case .backfilling: "首次回填中"
        case .fresh: "已同步"
        case .stale: "同步已过期"
        case .unauthorized: "需重新授权"
        case .error: "同步失败"
        case .disabled: "同步已停用"
        case .unknown: "状态未知"
        }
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
