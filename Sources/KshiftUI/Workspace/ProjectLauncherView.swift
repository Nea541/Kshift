import KshiftCore
import SwiftUI

enum ProjectLauncherContext {
    case tab
    case switcher
}

struct ProjectLauncherView: View {
    @ObservedObject var workspace: WorkspaceModel
    let context: ProjectLauncherContext
    var onFinished: (() -> Void)? = nil

    @State private var section: LauncherSection = .existing
    @State private var searchText = ""
    @State private var projectName = ""
    @State private var timeZone = TimeZone.current.identifier
    @State private var openInNewTab = false
    @State private var repositoryID = ""
    @State private var repositoryName = ""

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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(context == .tab ? "打开项目" : "切换当前 Tab 的项目")
                        .font(.title2.weight(.bold))
                    Text("每个 Tab 固定追踪一个项目。已有项目、创建项目和 GitHub 导入使用同一入口。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Picker("项目入口", selection: $section) {
                    ForEach(LauncherSection.allCases) { section in
                        Text(section.title).tag(section)
                    }
                }
                .pickerStyle(.segmented)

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
        HStack(spacing: 12) {
            Circle()
                .fill(Color(hex: project.colorHex))
                .frame(width: 12, height: 12)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(project.name)
                    .font(.body.weight(.semibold))
                Text("\(project.code) · 本地项目")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if workspace.activeTab?.projectID == project.id {
                Text("当前")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            Button("打开") {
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
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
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
        VStack(alignment: .leading, spacing: 14) {
            Label("GitHub 是当前唯一外部导入源", systemImage: "github")
                .font(.body.weight(.semibold))

            Text("导入使用 GitHub 的稳定 repository ID 和连接映射。实际授权、backfill 与周期对账由 GitHub 连接器完成；在当前边界未接通时，界面只显示 pending，不会创建伪造项目。")
                .font(.callout)
                .foregroundStyle(.secondary)

            TextField("GitHub repository ID（数字）", text: $repositoryID)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("github-import-repository-id")
            TextField("owner/repository", text: $repositoryName)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("github-import-repository-name")

            if let message = gitHubImportMessage {
                Label(message, systemImage: gitHubImportSymbol)
                    .font(.callout)
                    .foregroundStyle(gitHubImportColor)
                    .accessibilityIdentifier("github-import-status")
            }

            Button {
                Swift.Task {
                    await workspace.importFromGitHub(
                        GitHubRepositoryImportRequest(
                            repositoryID: repositoryID,
                            fullName: repositoryName
                        )
                    )
                }
            } label: {
                if workspace.gitHubImportState == .submitting {
                    ProgressView().controlSize(.small)
                } else {
                    Label("开始导入", systemImage: "arrow.down.circle")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(workspace.gitHubImportState == .submitting)
            .accessibilityIdentifier("github-import-submit")
        }
        .padding(16)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
    }

    private var gitHubImportMessage: String? {
        switch workspace.gitHubImportState {
        case .idle: nil
        case .submitting: "正在提交 GitHub 导入请求…"
        case let .pending(message), let .unauthorized(message), let .failed(message): message
        }
    }

    private var gitHubImportSymbol: String {
        switch workspace.gitHubImportState {
        case .failed, .unauthorized: "exclamationmark.triangle"
        case .pending, .submitting: "clock"
        case .idle: "info.circle"
        }
    }

    private var gitHubImportColor: Color {
        switch workspace.gitHubImportState {
        case .failed, .unauthorized: .red
        case .pending, .submitting: .secondary
        case .idle: .secondary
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
