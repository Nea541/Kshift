import KshiftCore
import KshiftPresentation
import SwiftUI

struct GitHubBindingOption: Identifiable, Hashable {
    let id: String
    let repository: String
    let repositoryURL: URL?

    static func options(from items: [WorkItem]) -> [GitHubBindingOption] {
        var values: [String: GitHubBindingOption] = [:]
        for item in items where item.source.provider == .github {
            guard let bindingID = item.source.bindingID else { continue }
            values[bindingID] = GitHubBindingOption(
                id: bindingID,
                repository: item.source.displayName,
                repositoryURL: repositoryURL(from: item.source.webURL)
            )
        }
        return values.values.sorted { $0.repository < $1.repository }
    }

    private static func repositoryURL(from sourceURL: String?) -> URL? {
        guard let sourceURL, let url = URL(string: sourceURL) else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return url }
        return URL(string: "https://\(url.host ?? "github.com")/\(parts[0])/\(parts[1])")
    }
}

enum GitHubWriteAction: String, CaseIterable, Identifiable {
    case comment
    case labels
    case assignees
    case milestone
    case state

    var id: String { rawValue }

    var title: String {
        switch self {
        case .comment: "添加评论"
        case .labels: "设置 Label"
        case .assignees: "设置 Assignee"
        case .milestone: "设置 Milestone"
        case .state: "关闭或重开"
        }
    }

    var symbol: String {
        switch self {
        case .comment: "text.bubble"
        case .labels: "tag"
        case .assignees: "person.crop.circle.badge.checkmark"
        case .milestone: "flag.checkered"
        case .state: "checkmark.circle"
        }
    }

    func isAvailable(for kind: WorkItemKind) -> Bool {
        switch self {
        case .comment:
            kind == .issue || kind == .pullRequest || kind == .discussion
        case .labels, .assignees, .milestone:
            kind == .issue || kind == .pullRequest
        case .state:
            kind == .issue
        }
    }
}

struct GitHubWriteActionMenu: View {
    let item: WorkItem
    let onSelect: (GitHubWriteAction) -> Void

    var body: some View {
        Menu {
            ForEach(GitHubWriteAction.allCases.filter { $0.isAvailable(for: item.kind) }) { action in
                Button {
                    onSelect(action)
                } label: {
                    Label(action.title, systemImage: action.symbol)
                }
            }
        } label: {
            Label("GitHub 写入…", systemImage: "square.and.pencil")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glass)
        .accessibilityIdentifier("work-item-github-write-menu")
    }
}

struct GitHubWriteConfirmationView: View {
    @ObservedObject var controller: GitHubWriteController
    let confirmation: GitHubWriteConfirmation
    let onCancel: () -> Void
    let onConfirm: () -> Void
    var showsCancel = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center) {
                Label("确认 GitHub 写入", systemImage: "checkmark.shield")
                    .font(.headline)
                Spacer()
                confirmationActions
            }
            VStack(alignment: .leading, spacing: 9) {
                confirmationLine("目标对象", confirmation.targetTitle)
                confirmationLine("对象类型", confirmation.targetKind)
                confirmationLine("仓库", confirmation.repository)
                confirmationLine("操作", confirmation.submission.mutation.summary)
                confirmationLine("Kshift 权限", confirmation.projectRole)
                confirmationLine("GitHub 权限", confirmation.githubAccess)
                confirmationLine("来源版本", confirmation.sourceVersion ?? "未提供")
                if isPullRequestCreation {
                    confirmationLine("Head branch", confirmation.submission.mutation.headRef ?? "未提供")
                    confirmationLine("Base branch", confirmation.submission.mutation.baseRef ?? "未提供")
                }
            }
            .padding(12)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))

            if isPullRequestCreation {
                Label(
                    "仅使用已存在 branch；Kshift 不创建、改写或合并 branch。",
                    systemImage: "arrow.triangle.branch"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
                .accessibilityIdentifier("github-create-pr-branch-safety")
            }

            Label("提交后会创建持久 operation；pending 不等于成功，unknown 必须先核对。", systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let error = controller.errorMessage {
                GitHubWriteErrorBanner(
                    message: error,
                    recovery: controller.recoverySuggestion
                )
            }

        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("github-write-confirmation")
    }

    private var isPullRequestCreation: Bool {
        confirmation.submission.mutation.kind == .createPullRequest
    }

    @ViewBuilder
    private var confirmationActions: some View {
        if showsCancel {
            Button("取消", role: .cancel, action: onCancel)
                .buttonStyle(.glass)
                .accessibilityIdentifier("github-write-confirm-cancel")
        }
        Button {
            onConfirm()
        } label: {
            if controller.isSubmitting {
                ProgressView()
                    .controlSize(.small)
            } else {
                Label("确认并提交", systemImage: "paperplane.fill")
            }
        }
        .buttonStyle(.glassProminent)
        .disabled(controller.isSubmitting)
        .accessibilityIdentifier("github-write-confirm-submit")
    }

    private func confirmationLine(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .font(.caption)
    }
}

struct GitHubWriteErrorBanner: View {
    let message: String
    let recovery: String?

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color(hex: "#FF9F0A"))
            VStack(alignment: .leading, spacing: 3) {
                Text(message)
                    .font(.caption.weight(.semibold))
                if let recovery {
                    Text(recovery)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: "#FF9F0A").opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityIdentifier("github-write-recovery-banner")
    }
}

struct GitHubOperationStatusView: View {
    @ObservedObject var controller: GitHubWriteController
    let onClose: () -> Void
    let onRefreshProjection: () -> Void

    @Environment(\.openURL) private var openURL
    @State private var showsAbandon = false
    @State private var abandonReason = ""

    var body: some View {
        if let operation = controller.operation {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    GitHubOperationStateBadge(state: operation.state)
                    Spacer()
                    Text("#\(operation.operationID.prefix(8))")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }

                if operation.state == .unknown {
                    unknownActions
                }

                VStack(alignment: .leading, spacing: 7) {
                    Text(operation.requestSummary["title"]?.stringValue ?? operation.kind.title)
                        .font(.headline)
                    Text(operation.requestSummary["summary"]?.stringValue ?? operation.kind.title)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("尝试 \(operation.attemptCount) 次")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                    if let actor = operation.githubActorLogin {
                        Text("GitHub actor: @\(actor)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                switch operation.state {
                case .pending:
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("operation 已持久化，正在轮询 GitHub 确认。")
                    }
                    .font(.caption)
                    .accessibilityIdentifier("github-operation-pending")
                case .confirmed:
                    Label("GitHub 已确认。没有使用本地乐观成功。", systemImage: "checkmark.seal.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                    if let sourceURL = controller.actionWebURL {
                        Button {
                            openURL(sourceURL)
                        } label: {
                            Label("打开 GitHub", systemImage: "arrow.up.right.square")
                        }
                        .buttonStyle(.glass)
                        .accessibilityIdentifier("github-operation-open-confirmed")
                    }
                case .failed:
                    GitHubWriteErrorBanner(
                        message: operation.errorMessage ?? "GitHub 已明确拒绝写入。",
                        recovery: failureRecovery(for: operation)
                    )
                    if controller.canRetry {
                        Button {
                            Task { await controller.retry() }
                        } label: {
                            Label("重试明确失败", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.glass)
                        .accessibilityIdentifier("github-operation-retry")
                    }
                case .unknown:
                    EmptyView()
                }

                if let error = controller.errorMessage {
                    GitHubWriteErrorBanner(
                        message: error,
                        recovery: controller.recoverySuggestion
                    )
                }

                HStack {
                    Button("刷新 operation") {
                        Task { await controller.refreshOperation() }
                    }
                    .buttonStyle(.glass)
                    .disabled(controller.isRefreshing)
                    Spacer()
                    if operation.state == .failed || operation.state == .confirmed {
                        Button("完成", action: onClose)
                            .buttonStyle(.glassProminent)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("github-operation-status")
            .alert("人工解决 unknown operation", isPresented: $showsAbandon) {
                TextField("核对结论", text: $abandonReason)
                Button("取消", role: .cancel) {}
                Button("确认结束", role: .destructive) {
                    Task {
                        await controller.abandon(reason: abandonReason)
                        abandonReason = ""
                    }
                }
                .disabled(abandonReason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } message: {
                Text("该操作不会再次提交到 GitHub。请先确认已在 GitHub 或审计中找到结论。")
            }
        }
    }

    @ViewBuilder
    private var unknownActions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(
                "请求可能已生效。禁止自动重复创建；请先只读核对。",
                systemImage: "questionmark.diamond.fill"
            )
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color(hex: "#FF9F0A"))
            .accessibilityIdentifier("github-operation-unknown-warning")

            if let URL = controller.actionWebURL {
                Button {
                    openURL(URL)
                } label: {
                    Label("打开 GitHub 核对", systemImage: "arrow.up.right.square")
                }
                .buttonStyle(.glass)
                .accessibilityIdentifier("github-operation-open-unknown")
            }

            Button {
                Task { await controller.reconcile() }
            } label: {
                Label("Reconcile 只读核对", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.glassProminent)
            .disabled(controller.isRefreshing)
            .accessibilityIdentifier("github-operation-reconcile")

            Button {
                showsAbandon = true
            } label: {
                Label("人工解决并结束", systemImage: "hand.raised.square")
            }
            .buttonStyle(.glass)
            .accessibilityIdentifier("github-operation-abandon")
        }
    }

    private func failureRecovery(for operation: GitHubWriteOperation) -> String {
        switch operation.errorClass {
        case .permissionDenied, .authorizationRequired:
            "重新授权或补齐仓库写权限后再创建新的确认操作。"
        case .rateLimited:
            "等待 rate limit 恢复；不得连续手工重试。"
        case .conflict:
            "刷新来源版本后重新确认。"
        default:
            operation.retryable ? "确认失败可恢复后可手动重试。" : "该失败不可自动重试。"
        }
    }
}

struct GitHubOperationStateBadge: View {
    let state: GitHubWriteOperationState

    var body: some View {
        Label(state.title, systemImage: symbol)
            .font(.caption.weight(.bold))
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(tint.opacity(0.12), in: Capsule())
            .accessibilityIdentifier("github-operation-state-\(state.rawValue)")
    }

    private var symbol: String {
        switch state {
        case .pending: "clock.arrow.circlepath"
        case .confirmed: "checkmark.seal.fill"
        case .failed: "xmark.octagon.fill"
        case .unknown: "questionmark.diamond.fill"
        }
    }

    private var tint: Color {
        switch state {
        case .pending: .orange
        case .confirmed: .green
        case .failed: .red
        case .unknown: .purple
        }
    }
}

struct GitHubMutationComposerSheet: View {
    @ObservedObject var model: AppModel
    @ObservedObject var controller: GitHubWriteController
    let item: WorkItem
    let binding: GitHubBindingOption
    let initialAction: GitHubWriteAction
    let onDismiss: () -> Void
    let onRefreshProjection: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var stage: Stage = .form
    @State private var action: GitHubWriteAction
    @State private var comment = ""
    @State private var labels = ""
    @State private var assignees = ""
    @State private var milestone = ""
    @State private var issueState: GitHubWriteMutation.IssueState = .closed
    @FocusState private var focusedField: Field?

    private enum Field {
        case comment
        case labels
        case assignees
        case milestone
    }

    private enum Stage {
        case form
        case confirmation
        case status
    }

    init(
        model: AppModel,
        controller: GitHubWriteController,
        item: WorkItem,
        binding: GitHubBindingOption,
        initialAction: GitHubWriteAction,
        onDismiss: @escaping () -> Void,
        onRefreshProjection: @escaping () -> Void
    ) {
        self.model = model
        self.controller = controller
        self.item = item
        self.binding = binding
        self.initialAction = initialAction
        self.onDismiss = onDismiss
        self.onRefreshProjection = onRefreshProjection
        _action = State(initialValue: initialAction)
    }

    var body: some View {
        VStack(spacing: 0) {
            sheetHeader
            Divider()
            ScrollView {
                switch stage {
                case .form:
                    form
                case .confirmation:
                    if let confirmation = controller.confirmation {
                        GitHubWriteConfirmationView(
                            controller: controller,
                            confirmation: confirmation,
                            onCancel: cancel,
                            onConfirm: {
                                Task {
                                    await controller.submitConfirmed()
                                    if controller.operation != nil {
                                        stage = .status
                                    }
                                }
                            }
                        )
                    }
                case .status:
                    GitHubOperationStatusView(
                        controller: controller,
                        onClose: close,
                        onRefreshProjection: onRefreshProjection
                    )
                }
            }
            .padding(18)
        }
        .frame(idealWidth: 520, maxWidth: 620)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("github-write-composer-sheet")
        .onChange(of: controller.operation?.operationID) { _, value in
            if value != nil, stage != .form { stage = .status }
        }
    }

    private var sheetHeader: some View {
        HStack {
            Label(action.title, systemImage: action.symbol)
                .font(.headline)
            Spacer()
            Button(action: close) {
                Image(systemName: "xmark")
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("github-write-sheet-close")
        }
        .padding(14)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("操作", selection: $action) {
                ForEach(GitHubWriteAction.allCases.filter { $0.isAvailable(for: item.kind) }) { value in
                    Label(value.title, systemImage: value.symbol).tag(value)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("github-write-action-picker")

            VStack(alignment: .leading, spacing: 7) {
                info("目标", "\(item.kind.title) · \(item.title)")
                info("仓库", binding.repository)
                info("Kshift 权限", projectRole)
                info("GitHub 权限", model.externalGitHubAccess.title)
                info("来源版本", item.source.sourceVersion ?? "未提供")
            }
            .padding(12)
            .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 12))

            actionFields

            if let message = draftMutation.validationMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("github-write-validation")
            }

            HStack {
                if focusedField != nil {
                    Button("收起键盘") {
                        focusedField = nil
                    }
                    .buttonStyle(.glass)
                    .accessibilityIdentifier("github-write-dismiss-keyboard")
                }
                Spacer()
                Button("预览确认", action: prepareConfirmation)
                    .buttonStyle(.glassProminent)
                    .disabled(draftMutation.validationMessage != nil)
                    .accessibilityIdentifier("github-write-preview-confirm")
            }
        }
    }

    @ViewBuilder
    private var actionFields: some View {
        switch action {
        case .comment:
            VStack(alignment: .leading, spacing: 6) {
                Text("评论")
                    .font(.caption.weight(.semibold))
                TextEditor(text: $comment)
                    .frame(minHeight: 110)
                    .focused($focusedField, equals: .comment)
                    .accessibilityIdentifier("github-write-comment")
            }
        case .labels:
            VStack(alignment: .leading, spacing: 6) {
                Text("Label，逗号分隔")
                    .font(.caption.weight(.semibold))
                TextField("type:task, area:ui", text: $labels)
                    .textFieldStyle(.roundedBorder)
                    .focused($focusedField, equals: .labels)
                    .accessibilityIdentifier("github-write-labels")
            }
        case .assignees:
            VStack(alignment: .leading, spacing: 6) {
                Text("Assignee GitHub login，逗号分隔")
                    .font(.caption.weight(.semibold))
                TextField("octocat, wyz541", text: $assignees)
                    .textFieldStyle(.roundedBorder)
                    .focused($focusedField, equals: .assignees)
                    .accessibilityIdentifier("github-write-assignees")
            }
        case .milestone:
            VStack(alignment: .leading, spacing: 6) {
                Text("Milestone 编号；留空表示清除")
                    .font(.caption.weight(.semibold))
                TextField("3", text: $milestone)
                    .textFieldStyle(.roundedBorder)
                    .focused($focusedField, equals: .milestone)
                    .accessibilityIdentifier("github-write-milestone")
            }
        case .state:
            Picker("目标状态", selection: $issueState) {
                ForEach(GitHubWriteMutation.IssueState.allCases) { state in
                    Text(state.title).tag(state)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("github-write-state")
        }
    }

    private var draftMutation: GitHubWriteMutation {
        guard let objectID = item.source.objectID,
              let sourceVersion = item.source.sourceVersion else {
            return .addComment(
                targetObjectID: "",
                expectedSourceVersion: "",
                bodyMarkdown: comment
            )
        }
        switch action {
        case .comment:
            return .addComment(
                targetObjectID: objectID,
                expectedSourceVersion: sourceVersion,
                bodyMarkdown: comment
            )
        case .labels:
            return .setLabels(
                targetObjectID: objectID,
                expectedSourceVersion: sourceVersion,
                labels: csv(labels)
            )
        case .assignees:
            return .setAssignees(
                targetObjectID: objectID,
                expectedSourceVersion: sourceVersion,
                assigneeLogins: csv(assignees)
            )
        case .milestone:
            return .setMilestone(
                targetObjectID: objectID,
                expectedSourceVersion: sourceVersion,
                milestoneNumber: Int64(milestone.trimmingCharacters(in: .whitespacesAndNewlines))
            )
        case .state:
            return .setState(
                targetObjectID: objectID,
                expectedSourceVersion: sourceVersion,
                state: issueState
            )
        }
    }

    private var projectRole: String {
        model.people.first(where: { $0.id == model.client.actorID })?.role.title ?? "未知"
    }

    private func prepareConfirmation() {
        focusedField = nil
        let mutation = draftMutation
        guard mutation.validationMessage == nil else { return }
        controller.prepare(
            GitHubWriteConfirmation(
                submission: GitHubWriteSubmission(
                    projectID: model.selectedProjectID ?? item.id.projectID,
                    bindingID: binding.id,
                    mutation: mutation
                ),
                targetTitle: "\(item.kind.title) · \(item.title)",
                targetKind: item.kind.title,
                repository: binding.repository,
                projectRole: projectRole,
                githubAccess: model.externalGitHubAccess.title,
                sourceVersion: item.source.sourceVersion,
                targetWebURL: item.source.webURL.flatMap(URL.init(string:)),
                targetObjectID: item.source.objectID
            )
        )
        stage = .confirmation
    }

    private func cancel() {
        controller.cancelConfirmation()
        dismiss()
        onDismiss()
    }

    private func close() {
        if stage == .confirmation {
            controller.cancelConfirmation()
        }
        dismiss()
        onDismiss()
    }

    private func csv(_ value: String) -> [String] {
        value.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func info(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.caption)
    }
}

struct GitHubCreateWorkItemSheet: View {
    @ObservedObject var model: AppModel
    @ObservedObject var controller: GitHubWriteController
    let bindings: [GitHubBindingOption]
    let onDismiss: () -> Void
    let onRefreshProjection: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var stage: Stage = .form
    @State private var createKind: GitHubWriteMutation.Kind = .createIssue
    @State private var selectedBindingID: String
    @State private var title = ""
    @State private var bodyMarkdown = ""
    @State private var labels = ""
    @State private var assignees = ""
    @State private var milestone = ""
    @State private var categoryID = ""
    @State private var headRef = ""
    @State private var baseRef = "main"
    @State private var draftPR = false

    private enum Stage {
        case form
        case confirmation
        case status
    }

    init(
        model: AppModel,
        controller: GitHubWriteController,
        bindings: [GitHubBindingOption],
        onDismiss: @escaping () -> Void,
        onRefreshProjection: @escaping () -> Void
    ) {
        self.model = model
        self.controller = controller
        self.bindings = bindings
        self.onDismiss = onDismiss
        self.onRefreshProjection = onRefreshProjection
        _selectedBindingID = State(initialValue: bindings.first?.id ?? "")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("创建 GitHub 事项", systemImage: "plus.bubble")
                    .font(.headline)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("github-create-sheet-close")
            }
            .padding(14)
            Divider()
            ScrollView {
                switch stage {
                case .form:
                    form
                case .confirmation:
                    if let confirmation = controller.confirmation {
                        GitHubWriteConfirmationView(
                            controller: controller,
                            confirmation: confirmation,
                            onCancel: cancel,
                            onConfirm: {
                                Task {
                                    await controller.submitConfirmed()
                                    if controller.operation != nil {
                                        stage = .status
                                    }
                                }
                            }
                        )
                    }
                case .status:
                    GitHubOperationStatusView(
                        controller: controller,
                        onClose: close,
                        onRefreshProjection: onRefreshProjection
                    )
                }
            }
            .padding(18)
        }
        .frame(idealWidth: 560, maxWidth: 660)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("github-create-item-sheet")
        .onChange(of: bindings.map(\.id)) { _, values in
            if selectedBindingID.isEmpty || !values.contains(selectedBindingID) {
                selectedBindingID = values.first ?? ""
            }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("类型", selection: $createKind) {
                Text("Issue")
                    .tag(GitHubWriteMutation.Kind.createIssue)
                    .accessibilityIdentifier("github-issue-create")
                Text("Discussion")
                    .tag(GitHubWriteMutation.Kind.createDiscussion)
                    .accessibilityIdentifier("github-discussion-create")
                Text("Pull Request")
                    .tag(GitHubWriteMutation.Kind.createPullRequest)
                    .accessibilityIdentifier("github-pull-request-create")
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("github-create-kind")

            VStack(alignment: .leading, spacing: 6) {
                Text("当前 binding / repository")
                    .font(.caption.weight(.semibold))
                if bindings.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在等待当前项目的 GitHub projection / binding。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityIdentifier("github-create-binding-pending")
                } else {
                    Picker("Repository", selection: $selectedBindingID) {
                        ForEach(bindings) { binding in
                            Text(binding.repository).tag(binding.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("github-create-binding")
                }
            }

            TextField("标题", text: $title)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("github-create-title")
            TextEditor(text: $bodyMarkdown)
                .frame(minHeight: 130)
                .overlay(alignment: .topLeading) {
                    if bodyMarkdown.isEmpty {
                        Text("正文 Markdown")
                            .foregroundStyle(.tertiary)
                            .padding(.top, 8)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityIdentifier("github-create-body")

            if createKind == .createIssue {
                TextField("Label，逗号分隔", text: $labels)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("github-create-labels")
                TextField("Assignee GitHub login，逗号分隔", text: $assignees)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("github-create-assignees")
                TextField("Milestone 编号（可选）", text: $milestone)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("github-create-milestone")
            } else if createKind == .createDiscussion {
                TextField("Discussion category ID", text: $categoryID)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("github-create-category")
            } else {
                TextField("已存在的 head branch", text: $headRef)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("github-create-head-ref")
                TextField("已存在的 base branch", text: $baseRef)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("github-create-base-ref")
                Toggle("Draft Pull Request", isOn: $draftPR)
                    .accessibilityIdentifier("github-create-draft-pr")
                Label("只引用已有 branch；Kshift 不创建、改写或合并 branch。", systemImage: "arrow.triangle.pull")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 7) {
                info("Kshift 权限", projectRole)
                info("GitHub 权限", model.externalGitHubAccess.title)
                info("来源版本", "新建对象（无既有来源版本）")
            }
            .padding(12)
            .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 12))

            if let message = draftMutation.validationMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("github-create-validation")
            }

            HStack {
                Spacer()
                Button("预览确认", action: prepareConfirmation)
                    .buttonStyle(.glassProminent)
                    .disabled(selectedBinding == nil || draftMutation.validationMessage != nil)
                    .accessibilityIdentifier("github-create-preview-confirm")
            }
        }
    }

    private var selectedBinding: GitHubBindingOption? {
        bindings.first(where: { $0.id == selectedBindingID })
    }

    private var draftMutation: GitHubWriteMutation {
        if createKind == .createDiscussion {
            return .createDiscussion(
                categoryID: categoryID,
                title: title,
                bodyMarkdown: bodyMarkdown
            )
        }
        if createKind == .createPullRequest {
            return .createPullRequest(
                title: title,
                bodyMarkdown: bodyMarkdown,
                headRef: headRef.trimmingCharacters(in: .whitespacesAndNewlines),
                baseRef: baseRef.trimmingCharacters(in: .whitespacesAndNewlines),
                draft: draftPR
            )
        }
        return .createIssue(
            title: title,
            bodyMarkdown: bodyMarkdown,
            labels: csv(labels),
            assigneeLogins: csv(assignees),
            milestoneNumber: Int64(milestone.trimmingCharacters(in: .whitespacesAndNewlines))
        )
    }

    private var projectRole: String {
        model.people.first(where: { $0.id == model.client.actorID })?.role.title ?? "未知"
    }

    private func prepareConfirmation() {
        guard let selectedBinding, draftMutation.validationMessage == nil else { return }
        let targetKind: String = switch createKind {
        case .createIssue: "新 Issue"
        case .createDiscussion: "新 Discussion"
        case .createPullRequest: "新 Pull Request"
        default: "新 GitHub 事项"
        }
        controller.prepare(
            GitHubWriteConfirmation(
                submission: GitHubWriteSubmission(
                    projectID: model.selectedProjectID ?? "",
                    bindingID: selectedBinding.id,
                    mutation: draftMutation
                ),
                targetTitle: title,
                targetKind: targetKind,
                repository: selectedBinding.repository,
                projectRole: projectRole,
                githubAccess: model.externalGitHubAccess.title,
                sourceVersion: nil,
                targetWebURL: selectedBinding.repositoryURL,
                targetObjectID: nil
            )
        )
        stage = .confirmation
    }

    private func cancel() {
        controller.cancelConfirmation()
        dismiss()
        onDismiss()
    }

    private func close() {
        if stage == .confirmation {
            controller.cancelConfirmation()
        }
        dismiss()
        onDismiss()
    }

    private func csv(_ value: String) -> [String] {
        value.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func info(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.caption)
    }
}

struct GitHubCreateWorkItemEntry: View {
    @ObservedObject var model: AppModel
    let bindings: [GitHubBindingOption]
    let onDismiss: () -> Void
    let onRefreshProjection: () -> Void
    @StateObject private var controller: GitHubWriteController

    init(
        model: AppModel,
        bindings: [GitHubBindingOption],
        onDismiss: @escaping () -> Void,
        onRefreshProjection: @escaping () -> Void
    ) {
        self.model = model
        self.bindings = bindings
        self.onDismiss = onDismiss
        self.onRefreshProjection = onRefreshProjection
        _controller = StateObject(
            wrappedValue: GitHubWriteController(
                projectID: model.selectedProjectID ?? "",
                boundary: model.client as? any KshiftGitHubWriteBoundary
            )
        )
    }

    var body: some View {
        GitHubCreateWorkItemSheet(
            model: model,
            controller: controller,
            bindings: bindings,
            onDismiss: onDismiss,
            onRefreshProjection: onRefreshProjection
        )
    }
}

struct GitHubWritePeekSection: View {
    @ObservedObject var model: AppModel
    let item: WorkItem

    @StateObject private var controller: GitHubWriteController
    @State private var selectedAction: GitHubWriteAction?
    @State private var isShowingSheet = false

    init(model: AppModel, item: WorkItem) {
        self.model = model
        self.item = item
        _controller = StateObject(
            wrappedValue: GitHubWriteController(
                projectID: item.id.projectID,
                boundary: model.client as? any KshiftGitHubWriteBoundary
            )
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if item.source.provider == .github, binding != nil {
                GitHubWriteActionMenu(item: item) { action in
                    selectedAction = action
                    isShowingSheet = true
                }
                .disabled(!controller.isAvailable || !model.externalGitHubAccess.canWrite)
                .help(
                    model.externalGitHubAccess.canWrite
                        ? "为当前对象创建受控 GitHub operation"
                        : "当前用户没有 GitHub repository 写权限"
                )
            }

            if controller.operation != nil {
                Divider()
                GitHubOperationStatusView(
                    controller: controller,
                    onClose: {
                        controller.cancelConfirmation()
                    },
                    onRefreshProjection: {
                        Task { await model.refresh() }
                    }
                )
            } else if let confirmation = controller.confirmation {
                Divider()
                GitHubWriteConfirmationView(
                    controller: controller,
                    confirmation: confirmation,
                    onCancel: {
                        controller.cancelConfirmation()
                    },
                    onConfirm: {
                        Task { await controller.submitConfirmed() }
                    }
                )
            }
        }
        .sheet(isPresented: $isShowingSheet) {
            composer
                .presentationDetents([.large])
                .presentationCompactAdaptation(.fullScreenCover)
        }
        .task {
            applyEvidenceModeIfNeeded()
        }
    }

    @ViewBuilder
    private var composer: some View {
        if let selectedAction, let binding {
            GitHubMutationComposerSheet(
                model: model,
                controller: controller,
                item: item,
                binding: binding,
                initialAction: selectedAction,
                onDismiss: {
                    isShowingSheet = false
                    self.selectedAction = nil
                },
                onRefreshProjection: {
                    Task { await model.refresh() }
                }
            )
        }
    }

    private var binding: GitHubBindingOption? {
        guard let bindingID = item.source.bindingID else { return nil }
        return GitHubBindingOption.options(from: [item]).first(where: { $0.id == bindingID })
    }

    private var projectRole: String {
        model.people.first(where: { $0.id == model.client.actorID })?.role.title ?? "未知"
    }

    private func evidenceConfirmation(binding: GitHubBindingOption) -> GitHubWriteConfirmation {
        let mutation = GitHubWriteMutation.addComment(
            targetObjectID: item.source.objectID ?? "",
            expectedSourceVersion: item.source.sourceVersion ?? "",
            bodyMarkdown: "请基于最新实现补充验收截图。"
        )
        return GitHubWriteConfirmation(
            submission: GitHubWriteSubmission(
                projectID: item.id.projectID,
                bindingID: binding.id,
                mutation: mutation
            ),
            targetTitle: "\(item.kind.title) · \(item.title)",
            targetKind: item.kind.title,
            repository: binding.repository,
            projectRole: projectRole,
            githubAccess: model.externalGitHubAccess.title,
            sourceVersion: item.source.sourceVersion,
            targetWebURL: item.source.webURL.flatMap(URL.init(string:)),
            targetObjectID: item.source.objectID
        )
    }

    private func applyEvidenceModeIfNeeded() {
        guard item.source.provider == .github, let binding else { return }
        let environment = ProcessInfo.processInfo.environment
        guard let value = environment["KSHIFT_GITHUB_WRITE_EVIDENCE_STATE"] else { return }
        let confirmation = evidenceConfirmation(binding: binding)
        if value == "confirm" {
            controller.loadEvidenceConfirmation(confirmation)
        } else if let state = GitHubWriteOperationState(rawValue: value) {
            controller.loadEvidence(confirmation: confirmation, state: state)
        }
    }
}
