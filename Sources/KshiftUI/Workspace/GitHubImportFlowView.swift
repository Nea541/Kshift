import KshiftCore
import SwiftUI

struct GitHubImportFlowView: View {
    @ObservedObject var flow: GitHubImportFlowModel
    let projects: [ProjectSummary]
    var onFinished: (() -> Void)?
    var compact = false
    var isMac = false
    @State private var configuring = false

    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if compact {
                mobileImport
            } else {
                regularImport
            }
        }
        .onAppear {
            guard flow.phase == .loading, flow.connections.isEmpty else { return }
            Swift.Task { await flow.start(projects: projects) }
        }
        .onChange(of: flow.workspaceID) { _, _ in configuring = false }
        .onChange(of: flow.importCompleted) { _, completed in
            if completed { onFinished?() }
        }
    }

    private var regularImport: some View {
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
    }

    @ViewBuilder
    private var mobileImport: some View {
        switch flow.phase {
        case .loading:
            ProgressView("正在检查 GitHub 授权…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("github-import-loading")
        case .authorization:
            Form {
                Section {
                    Label(authorizationTitle, systemImage: authorizationSymbol).font(.headline)
                    if let login = flow.authorization?.login {
                        Text("@\(login)").foregroundStyle(.secondary)
                    }
                    if let message = flow.errorMessage ?? flow.authorization?.message {
                        Text(message).font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Section {
                    if let url = flow.authorization?.actionURL {
                        Button {
                            openURL(url)
                        } label: {
                            Label("前往 GitHub 授权", systemImage: "arrow.up.right.square")
                                .frame(minHeight: 44)
                        }
                        .accessibilityIdentifier("github-import-open-authorization")
                    }
                    Button {
                        Swift.Task { await flow.recheckAuthorization() }
                    } label: {
                        Label("重新检查授权", systemImage: "arrow.clockwise")
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("github-import-recheck-authorization")
                } footer: {
                    Text("授权完成后返回这里，重新检查可访问的仓库。")
                }
            }
            .formStyle(.grouped)
        case .repositorySelection:
            mobileRepositories
        case .importing:
            ProgressView("正在关联仓库并开始同步…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("github-import-progress")
        case .error:
            ContentUnavailableView {
                Label("导入失败", systemImage: "exclamationmark.triangle")
            } description: {
                Text(flow.errorMessage ?? "暂时无法导入，请稍后重试。")
            } actions: {
                Button("重新检查仓库") {
                    configuring = false
                    Swift.Task { await flow.start(projects: projects) }
                }
                .controlSize(.large)
                .accessibilityIdentifier("github-import-retry")
                if let url = flow.authorization?.actionURL {
                    Button("检查 GitHub 授权") { openURL(url) }
                        .frame(minHeight: 44)
                }
            }
        }
    }

    @ViewBuilder
    private var mobileRepositories: some View {
        if configuring, let selected = flow.selectedRepository,
           flow.repositories.contains(where: { $0.repositoryID == selected.repositoryID }) {
            Form {
                Section("来源仓库") {
                    Button {
                        configuring = false
                    } label: {
                        HStack {
                            Text(selected.fullName)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            Text("更换").fixedSize()
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("github-import-change-repository")
                }

                Section {
                    MobilePicker("导入目标", selection: $flow.target) {
                        ForEach(GitHubImportFlowModel.Target.allCases) { target in
                            Text(target.title).tag(target)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("github-import-target")

                    switch flow.target {
                    case .newProject:
                        TextField("项目名称", text: $flow.projectName)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("github-import-project-name")
                        MobileProjectTimeZonePicker(
                            value: $flow.timeZone,
                            isMac: isMac,
                            identifier: "github-import-timezone"
                        )
                    case .existingProject:
                        if projects.isEmpty {
                            Text("暂无可选项目。请先创建项目。")
                                .foregroundStyle(.secondary)
                        } else {
                            MobilePicker("目标项目", selection: $flow.targetProjectID) {
                                ForEach(projects) { project in
                                    Text(project.name).tag(Optional(project.id))
                                }
                            }
                            .pickerStyle(.menu)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("github-import-target-project")
                        }
                    }
                } footer: {
                    Text("关联后将开始首次同步，完成时间取决于仓库大小。")
                }
                if let message = flow.errorMessage {
                    Text(message).foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) {
                Button {
                    Swift.Task { await flow.importSelectedRepository() }
                } label: {
                    Text("开始导入")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .disabled(
                    !flow.canImport || (flow.target == .existingProject
                        && !projects.contains { $0.id == flow.targetProjectID })
                )
                .accessibilityIdentifier("github-import-submit")
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(.background)
            }
        } else {
            let results = flow.filteredRepositories
            List {
                Section {
                    HStack(spacing: 6) {
                        TextField("搜索仓库名称或编号", text: $flow.searchText)
                            .textFieldStyle(.plain)
                            .disableAutocorrection(true)
                            .submitLabel(.search)
                            .accessibilityIdentifier("github-import-repository-search")
                        if !flow.searchText.isEmpty {
                            Button {
                                flow.searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("清除搜索")
                            .accessibilityIdentifier("github-import-search-clear")
                        }
                        Button {
                            Swift.Task { await flow.recheckAuthorization() }
                        } label: {
                            Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("刷新仓库列表")
                        .accessibilityIdentifier("github-import-refresh")
                    }
                }
                Section("选择仓库 · \(results.count)") {
                    if flow.repositories.isEmpty {
                        ContentUnavailableView(
                            "没有可访问的仓库", systemImage: "shippingbox",
                            description: Text("请检查 GitHub App 的安装范围和你的仓库权限。")
                        )
                    } else if results.isEmpty {
                        Button("没有匹配的仓库，清除搜索") { flow.searchText = "" }
                            .frame(minHeight: 44)
                    }
                    ForEach(results) { repository in
                        Button {
                            let suggested = flow.selectedRepository?.fullName.split(separator: "/").last.map(String.init)
                            if flow.projectName == suggested { flow.projectName = "" }
                            flow.selectRepository(repository)
                            configuring = true
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: repository.archived ? "archivebox" : "folder")
                                    .foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(repository.fullName).font(.body.weight(.medium))
                                    Text(mobileRepositorySubtitle(repository))
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.forward")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("github-repository-\(repository.repositoryID)")
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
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

    private func mobileRepositorySubtitle(_ repository: GitHubRepositorySummary) -> String {
        let visibility = switch repository.visibility {
        case "public": "公开"
        case "private": "私有"
        case "internal": "内部"
        default: repository.visibility
        }
        var parts = [visibility, repository.defaultBranch]
        if repository.archived { parts.insert("已归档", at: 0) }
        if let date = repository.externalUpdatedAt {
            parts.append(date.formatted(date: .numeric, time: .omitted))
        }
        return parts.joined(separator: " · ")
    }

    private func repositorySubtitle(_ repository: GitHubRepositorySummary) -> String {
        let updated = repository.externalUpdatedAt?.formatted(date: .abbreviated, time: .shortened)
            ?? "未提供更新时间"
        return "\(repository.visibility) · \(repository.defaultBranch) · \(updated)"
    }
}
