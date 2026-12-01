import KshiftCore
import SwiftUI

struct GitHubImportFlowView: View {
    @ObservedObject var flow: GitHubImportFlowModel
    let projects: [ProjectSummary]
    var onFinished: (() -> Void)?

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("GitHub 是当前唯一外部导入源", systemImage: "github")
                .font(.body.weight(.semibold))

            Text("授权、Repository 选择、binding 与首次回填全部由 Kshift server 执行。UI 不直接访问 GitHub。")
                .font(.callout)
                .foregroundStyle(.secondary)

            switch flow.phase {
            case .loading:
                loadingView
            case .authorization:
                authorizationView
            case .repositorySelection:
                repositorySelectionView
            case .importing:
                importingView
            case .error:
                errorView
            }
        }
        .onAppear {
            guard flow.phase == .loading, flow.connections.isEmpty else { return }
            Swift.Task { await flow.start(projects: projects) }
        }
        .onChange(of: flow.importCompleted) { _, completed in
            if completed { onFinished?() }
        }
    }

    private var loadingView: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("正在检查 GitHub App、用户授权与可访问 Repository…")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityIdentifier("github-import-loading")
    }

    private var authorizationView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(authorizationTitle, systemImage: authorizationSymbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(authorizationColor)
            if let status = flow.authorization {
                Text(status.message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if let login = status.login {
                    Text("GitHub 身份：@\(login)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            if let message = flow.errorMessage {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.red)
            }
            HStack {
                if let actionURL = flow.authorization?.actionURL {
                    Button {
                        openURL(actionURL)
                    } label: {
                        Label("打开 GitHub 授权设置", systemImage: "arrow.up.right.square")
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("github-import-open-authorization")
                }
                Button("重新检查授权") {
                    Swift.Task { await flow.recheckAuthorization() }
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("github-import-recheck-authorization")
            }
            Text("授权完成后回到 Kshift。没有有效用户授权时不会列出私有仓库，也不会展示 GitHub-derived 内容。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.orange.opacity(0.25), lineWidth: 1)
        }
    }

    private var repositorySelectionView: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                TextField("搜索 Repository", text: $flow.searchText)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("github-import-repository-search")
                if flow.phase == .repositorySelection {
                    Button {
                        Swift.Task { await flow.recheckAuthorization() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("刷新 Repository 列表")
                }
            }

            if flow.repositories.isEmpty {
                ContentUnavailableView(
                    "没有可访问的 Repository",
                    systemImage: "shippingbox",
                    description: Text("检查 GitHub App installation、用户授权和 Repository permission 交集。")
                )
                .frame(minHeight: 160)
            } else {
                VStack(spacing: 6) {
                    ForEach(flow.filteredRepositories) { repository in
                        repositoryRow(repository)
                    }
                }
                .frame(maxHeight: 240)
                .clipped()
            }

            if flow.selectedRepository != nil {
                configurationView
            }
        }
        .padding(16)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
    }

    private func repositoryRow(_ repository: GitHubRepositorySummary) -> some View {
        Button {
            flow.selectRepository(repository)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: flow.selectedRepository?.repositoryID == repository.repositoryID
                    ? "largecircle.fill.circle"
                    : "circle")
                    .foregroundStyle(flow.selectedRepository?.repositoryID == repository.repositoryID
                        ? Color.accentColor
                        : Color.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(repository.fullName)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(repositorySubtitle(repository))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if repository.archived {
                    Text("Archived")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.16), in: Capsule())
                }
            }
            .padding(10)
            .contentShape(Rectangle())
            .background(
                flow.selectedRepository?.repositoryID == repository.repositoryID
                    ? Color.accentColor.opacity(0.10)
                    : Color.clear,
                in: RoundedRectangle(cornerRadius: 10)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("github-repository-\(repository.repositoryID)")
        .accessibilityValue(
            flow.selectedRepository?.repositoryID == repository.repositoryID ? "已选择" : "未选择"
        )
    }

    private var configurationView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            Text("导入目标")
                .font(.headline)
            Picker("导入目标", selection: $flow.target) {
                ForEach(GitHubImportFlowModel.Target.allCases) { target in
                    Text(target.title).tag(target)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("github-import-target")

            switch flow.target {
            case .newProject:
                TextField("项目名称", text: $flow.projectName)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("github-import-project-name")
                TextField("IANA 时区，例如 Asia/Shanghai", text: $flow.timeZone)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("github-import-timezone")
            case .existingProject:
                if projects.isEmpty {
                    Text("暂无可导入的已有项目。请先创建自定义项目。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    Picker("目标项目", selection: $flow.targetProjectID) {
                        ForEach(projects) { project in
                            Text(project.name).tag(Optional(project.id))
                        }
                    }
                    .accessibilityIdentifier("github-import-target-project")
                }
            }

            if let message = flow.errorMessage {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            HStack {
                if let repository = flow.selectedRepository {
                    Text("\(repository.fullName) · Repository ID \(repository.repositoryID)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Swift.Task { await flow.importSelectedRepository() }
                } label: {
                    Label("建立 binding 并开始回填", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!flow.canImport)
                .accessibilityIdentifier("github-import-submit")
            }
        }
    }

    private var importingView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("正在建立 Repository binding 并启动首次回填…")
                    .font(.body.weight(.semibold))
            }
            Text("Kshift 会先提交项目与 binding，再显示真实 sync checkpoint。不会把 accepted 状态伪报为已同步。")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
    }

    private var errorView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("GitHub 导入失败", systemImage: "exclamationmark.triangle")
                .font(.body.weight(.semibold))
                .foregroundStyle(.red)
            Text(flow.errorMessage ?? "未知错误")
                .font(.callout)
            Text("现有项目、binding 和远端 GitHub 对象不会被删除。可以重试，或返回项目继续查看已保留状态。")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Button("重试") {
                    Swift.Task { await flow.retry() }
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("github-import-retry")
                if let actionURL = flow.authorization?.actionURL {
                    Button("检查 GitHub 授权") {
                        openURL(actionURL)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(16)
        .background(Color.red.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
    }

    private var authorizationTitle: String {
        switch flow.authorization?.state {
        case .active: "GitHub 用户授权有效"
        case .reauthRequired: "GitHub 授权需要更新"
        case .revoked: "GitHub 授权已撤销"
        case .missing: "需要 GitHub 用户授权"
        case .unknown, .none: "无法确认 GitHub 用户授权"
        }
    }

    private var authorizationSymbol: String {
        flow.authorization?.state == .active ? "checkmark.shield" : "person.badge.key"
    }

    private var authorizationColor: Color {
        flow.authorization?.state == .active ? .green : .orange
    }

    private func repositorySubtitle(_ repository: GitHubRepositorySummary) -> String {
        let updated = repository.externalUpdatedAt?.formatted(date: .abbreviated, time: .shortened)
            ?? "未提供更新时间"
        return "\(repository.visibility) · \(repository.defaultBranch) · \(updated)"
    }
}
