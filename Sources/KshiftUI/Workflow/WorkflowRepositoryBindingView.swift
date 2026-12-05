import KshiftPresentation
import SwiftUI

struct WorkflowRepositoryBindingView: View {
    let projectID: String
    let provider: any WorkflowRepositoryBindingProviding
    let onOpen: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var session = ""
    @State private var sources: WorkflowBindingPage?
    @State private var preview: WorkflowBindingPreview?
    @State private var hasPending = false
    @State private var receipt: WorkflowBindingReceipt?
    @State private var notice: String?
    @State private var showingConfirmation = false
    @State private var busy = false
    @State private var storageFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("绑定已导入仓库与 Discussion", systemImage: "link").font(.title2.weight(.semibold))
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
            }
            Divider()
            if receipt == nil {
                SecureField("macOS 绑定会话密钥", text: $session)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("workflow-binding-session")
                    .disabled(busy)
                    .onChange(of: session) { _, _ in
                        sources = nil
                        preview = nil
                        if !hasPending && !storageFailed { notice = nil }
                    }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let receipt { receiptView(receipt) }
                    else if hasPending {
                        Label("提交结果未知", systemImage: "questionmark.circle").font(.headline)
                        Text("请使用原操作者和原绑定会话核对同一命令。若服务端确认过期命令未提交，将封存原命令并允许重新选择；其他情况下保留原记录。")
                        Button("核对原提交") { run { await recover() } }
                            .disabled(!hasSession)
                            .accessibilityIdentifier("workflow-binding-recover")
                    } else if let preview {
                        WorkflowBindingPreviewPanel(preview: preview, onBack: { self.preview = nil; notice = nil },
                                                    onConfirm: { showingConfirmation = true })
                    }
                    else if let sources { sourcesView(sources) }
                    else {
                        Text("从当前项目已导入的仓库选择。需要单独的绑定会话；不会导入新仓库或写入 GitHub。")
                        Button("读取已导入仓库") { run { await load() } }
                            .disabled(!hasSession || storageFailed)
                            .accessibilityIdentifier("workflow-binding-load")
                    }
                    if let notice {
                        Label(notice, systemImage: "exclamationmark.circle").foregroundStyle(.secondary)
                            .accessibilityIdentifier("workflow-binding-status")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .disabled(busy)
                .padding(.vertical, 2)
            }
            if busy { ProgressView("正在读取或提交…").controlSize(.small) }
        }
        .padding(24)
        .frame(width: 580, height: 500)
        .interactiveDismissDisabled(busy)
        .task { restore() }
        .confirmationDialog("确认绑定到当前项目？", isPresented: $showingConfirmation, titleVisibility: .visible) {
            Button("确认绑定") {
                if let preview { run { await commit(preview, recovering: false) } }
            }.accessibilityIdentifier("workflow-binding-commit")
            Button("取消", role: .cancel) {}
        } message: {
            if let preview {
                Text("\(preview.repository.repository_name) · \(preview.discussion.label)\n" +
                     (preview.bindsExistingWorkflow ? "绑定已有工作流，不改动现有状态与历史。" : "注册本地工作流，并保留审计回执。") + "不会写入 GitHub。")
            }
        }
    }

    private var hasSession: Bool {
        session.utf8.count == 64 && session.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private func sourcesView(_ page: WorkflowBindingPage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(page.repository.repository_name).font(.headline)
            Text("请选择可见的 Discussion。来源过期时无法继续。")
                .foregroundStyle(.secondary)
            if page.discussions.isEmpty { Text("暂无可见的 Discussion。") }
            ForEach(page.discussions) { source in
                HStack {
                    VStack(alignment: .leading) {
                        Text(source.label)
                        Text(source.isFresh ? "来源最新" : "过期或未知").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("预览绑定") {
                        run {
                            let command = WorkflowBindingCommand(project: projectID, repository: page.repository, discussion: source)
                            do { preview = try await provider.previewWorkflowBinding(command, session: session) }
                            catch { notice = error.localizedDescription }
                        }
                    }
                    .disabled(!source.isFresh)
                    .accessibilityLabel("预览绑定：\(source.label)")
                    .accessibilityIdentifier("workflow-binding-preview-\(source.id)")
                }
                Divider()
            }
            HStack {
                Button("刷新来源") { run { await load() } }
                if let next = page.next_page_token { Button("下一页") { run { await load(page: next) } } }
            }
        }
    }

    private func receiptView(_ receipt: WorkflowBindingReceipt) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("已绑定 · Core 审计回执", systemImage: "checkmark.circle").font(.headline)
                .accessibilityIdentifier("workflow-binding-receipt")
            bindingDetail("回执", receipt.receipt_id)
            bindingDetail("工作流", receipt.workflow_id)
            bindingDetail("操作者", receipt.actor_id)
            bindingDetail("仓库", receipt.repository.repository_name)
            WorkflowBindingDiscussionDetails(discussion: receipt.discussion)
            bindingDetail("绑定时间", bindingDate(receipt.bound_at_unix_seconds))
            if let workflow = UUID(uuidString: receipt.workflow_id) {
                Button("打开工作流") { dismiss(); onOpen(workflow) }.buttonStyle(.borderedProminent)
            }
        }
    }

    private func run(_ operation: @escaping @MainActor () async -> Void) {
        guard !busy else { return }
        busy = true
        notice = nil
        Task { await operation(); busy = false }
    }

    private func load(page: String? = nil) async {
        do { sources = try await provider.workflowBindingSources(project: projectID, page: page, session: session) }
        catch { sources = nil; notice = error.localizedDescription }
    }

    private var journal: WorkflowBindingJournal? {
        guard let scope = provider.workflowBindingServerScope else { return nil }
        return WorkflowBindingJournal(scope: scope, project: projectID)
    }

    private func restore() {
        guard let journal else { storageProblem(); return }
        do { hasPending = try journal.hasPending() }
        catch { storageProblem() }
    }

    private func storageProblem() {
        storageFailed = true
        notice = "无法读取或保存本地提交恢复记录。未发送新命令。"
    }

    private func recover() async {
        guard let journal, !storageFailed else { storageProblem(); return }
        do {
            guard let original = try journal.load(session: session) else {
                notice = WorkflowBindingFailure.unresolved.localizedDescription
                return
            }
            await commit(original, recovering: true)
        } catch { storageProblem() }
    }

    private func commit(_ input: WorkflowBindingPreview, recovering: Bool) async {
        guard let journal, !storageFailed else { storageProblem(); return }
        if !recovering {
            do { try journal.save(input, session: session) }
            catch { restore(); storageProblem(); return }
        }
        defer { preview = nil }
        let outcome: Result<WorkflowBindingCommitOutcome, WorkflowBindingFailure>
        do { outcome = .success(try await provider.commitWorkflowBinding(input, session: session, reconcileExpired: recovering)) }
        catch { outcome = .failure(error as? WorkflowBindingFailure ?? .unresolved) }
        do {
            let resolved = try journal.resolve(outcome, for: input, session: session, recovering: recovering)
            switch outcome {
            case let .success(.committed(value)) where resolved:
                receipt = value
                hasPending = false
                session = ""
            case let .success(.closedUncommitted(value)) where resolved:
                hasPending = try journal.hasPending()
                sources = nil
                notice = "Core 已确认原命令未提交并封存。可重新选择。对账回执：\(value.terminal_id)"
            case .failure(.recoveryPending):
                hasPending = true
                notice = WorkflowBindingFailure.recoveryPending.localizedDescription
            case let .failure(failure) where resolved:
                hasPending = try journal.hasPending()
                notice = failure.localizedDescription
            default:
                hasPending = true
                notice = WorkflowBindingFailure.unresolved.localizedDescription
            }
        } catch {
            hasPending = true
            notice = WorkflowBindingFailure.unresolved.localizedDescription
        }
    }
}

struct WorkflowBindingPreviewPanel: View {
    let preview: WorkflowBindingPreview
    let onBack: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("核对绑定影响", systemImage: "checklist").font(.headline)
            bindingDetail("项目", preview.command.project_id)
            bindingDetail("仓库", preview.repository.repository_name)
            WorkflowBindingDiscussionDetails(discussion: preview.discussion)
            bindingDetail("当前授权", "项目管理员 · Workflow Owner · GitHub：\(preview.repositoryAccessLabel)")
            bindingDetail("操作者", preview.actor_id)
            bindingDetail("预览有效至", bindingDate(preview.expires_at_unix_seconds))
            if preview.bindsExistingWorkflow {
                bindingDetail("已有工作流", preview.workflow_id)
                Text("为已有工作流保存 GUI 绑定回执。不会重建实例，也不改动其阶段、修订或历史。不会写入 GitHub。")
            } else {
                Text("在当前项目注册一个新工作流，初始阶段为「需求补充」，并保存审计回执。不修改 GitHub、Project Status 或任何交付阶段状态。")
            }
            HStack {
                Button("返回选择", action: onBack)
                Button("继续确认…", action: onConfirm)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("workflow-binding-confirm")
            }
        }
    }
}

private struct WorkflowBindingDiscussionDetails: View {
    let discussion: WorkflowBindingDiscussion
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            bindingDetail("Discussion", discussion.label)
            bindingDetail("来源版本", discussion.source_version)
            bindingDetail("来源新鲜度", discussion.isFresh ? "最新" : "过期或未知")
            bindingDetail("观测时间", bindingDate(discussion.observed_at_unix_seconds))
        }
    }
}

private func bindingDetail(_ title: String, _ value: String) -> some View {
    LabeledContent(title) { Text(value).textSelection(.enabled) }
}

private func bindingDate(_ seconds: Int64) -> String {
    Date(timeIntervalSince1970: TimeInterval(seconds)).formatted(date: .abbreviated, time: .standard)
}
