import KshiftPresentation
import SwiftUI

public extension EnvironmentValues {
    @Entry var kshiftWorkflowCockpitReadProvider: (any WorkflowCockpitReadProviding)? = nil
    @Entry var kshiftWorkflowCockpitDemoEnabled = false
    @Entry var kshiftWorkflowRepositoryBindingProvider: (any WorkflowRepositoryBindingProviding)? = nil
    @Entry var kshiftWorkflowCockpitLiveProvider: (any WorkflowCockpitProviding)? = nil
}

/// The only place that chooses a fixture. The cockpit below does not know how a snapshot is produced.
struct WorkflowCockpitDemoView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var scenario = WorkflowFixtureScenario.fresh

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Label("本地样例", systemImage: "flask")
                    .font(.callout.weight(.semibold))
                Text("不读取实时数据，也不会写入 GitHub")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Menu {
                    Picker("来源状态", selection: $scenario) {
                        ForEach(WorkflowFixtureScenario.allCases) { scenario in
                            Text(scenario.rawValue).tag(scenario)
                        }
                    }
                } label: {
                    Label("样例场景：\(scenario.rawValue)", systemImage: "slider.horizontal.3")
                }
                .help("更换来源状态会重新载入样例")
                .accessibilityIdentifier("workflow-scenario")
                Button("关闭", systemImage: "xmark") { dismiss() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("workflow-close")
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            Divider()
            WorkflowFixtureSessionView(scenario: scenario)
                .id(scenario)
        }
        .background(.background)
    }
}

private struct WorkflowFixtureSessionView: View {
    @State private var fixture: WorkflowCockpitFixture

    init(scenario: WorkflowFixtureScenario) {
        _fixture = State(initialValue: WorkflowCockpitFixture(scenario: scenario))
    }

    var body: some View {
        WorkflowCockpitView(boundary: fixture)
    }
}

struct WorkflowCockpitLiveView: View {
    let projectID: String
    let makeBoundary: (String, UUID) -> any WorkflowCockpitReadBoundary
    var isReadOnly = false
    @Environment(\.dismiss) private var dismiss
    @State private var workflowID = ""
    @State private var boundary: (any WorkflowCockpitReadBoundary)?
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @Environment(\.kshiftWorkflowRepositoryBindingProvider) private var bindingProvider
    @State private var showsRepositoryBinding = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Label(liveTitle, systemImage: "point.3.connected.trianglepath.dotted")
                    .font(.callout.weight(.semibold))
                if horizontalSizeClass != .compact, boundary != nil {
                    Text(workflowID).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer()
                Button("关闭", systemImage: "xmark") { dismiss() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("workflow-close")
            }
            .padding(.horizontal, 24).padding(.vertical, 12)
            Divider()
            if let boundary {
                WorkflowCockpitView(boundary: boundary, onChooseAnother: { self.boundary = nil }, isReadOnly: isReadOnly)
            } else {
                ContentUnavailableView {
                    Label("打开已注册的交付链路", systemImage: "point.3.connected.trianglepath.dotted")
                } description: {
                    Text("输入此项目中已注册的 Workflow ID。不会创建实例或载入样例。")
                } actions: {
                    VStack(spacing: 12) {
                        HStack {
                            TextField("Workflow ID", text: $workflowID)
                                .autocorrectionDisabled()
                                .frame(minWidth: 150, maxWidth: 330)
                                .accessibilityIdentifier("workflow-live-id")
                                .onSubmit(open)
                            Button("载入", action: open)
                                .disabled(parsedID == nil)
                                .accessibilityIdentifier("workflow-live-load")
                        }
                        if !isReadOnly, bindingProvider != nil {
                            Button("绑定已导入仓库…", systemImage: "link") { showsRepositoryBinding = true }
                                .accessibilityIdentifier("workflow-binding-open")
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .sheet(isPresented: $showsRepositoryBinding) {
            if !isReadOnly, let bindingProvider {
                WorkflowRepositoryBindingView(projectID: projectID, provider: bindingProvider) { id in
                    workflowID = id.uuidString.lowercased()
                    open()
                }
            }
        }
    }

    private var liveTitle: String { isReadOnly ? "实时工作流 · 只读" : "实时工作流" }

    private var parsedID: UUID? {
        UUID(uuidString: workflowID.trimmingCharacters(in: .whitespacesAndNewlines))
            .flatMap { $0.uuidString == "00000000-0000-0000-0000-000000000000" ? nil : $0 }
    }

    private func open() {
        guard let parsedID else { return }
        workflowID = parsedID.uuidString.lowercased()
        boundary = makeBoundary(projectID, parsedID)
    }
}

private struct WorkflowCockpitView: View {
    let boundary: any WorkflowCockpitBoundary
    var onChooseAnother: (() -> Void)? = nil
    var isReadOnly = false
    @State private var snapshot: WorkflowCockpitSnapshot?
    @State private var selection: WorkflowStage?
    @State private var loadError: String?
    @State private var actionError: String?
    @State private var isPerforming = false
    @State private var requiresRefresh = false
    @State private var sourceEpoch = 0
    @State private var previewRequest: WorkflowAction?
    @State private var prepared: WorkflowTransitionPreview?
    @State private var unknownOutcome = false
    @State private var reason = ""
    private var sourceReader: (any WorkflowCockpitReadBoundary)? { boundary as? any WorkflowCockpitReadBoundary }
    private var live: (any WorkflowCockpitLiveBoundary)? {
        isReadOnly ? nil : (boundary as? any WorkflowCockpitLiveBoundary)
    }

    var body: some View {
        Group {
            if let snapshot {
                workspace(snapshot)
            } else if let loadError {
                ContentUnavailableView {
                    Label("无法载入交付链路", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(loadError)
                } actions: {
                    HStack {
                        Button("重试") { reload() }.disabled(isPerforming)
                        if let onChooseAnother { Button("更换 Workflow ID", action: onChooseAnother) }
                    }
                }
            } else {
                ProgressView("正在载入交付链路…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await load() }
        .sheet(item: $previewRequest, onDismiss: { if !unknownOutcome { prepared = nil } }) { option in
            transitionSheet(option)
                .interactiveDismissDisabled(isPerforming || unknownOutcome)
        }
    }

    private func workspace(_ snapshot: WorkflowCockpitSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(snapshot.title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(snapshot.reference).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    .accessibilityIdentifier("workflow-revision")
                if sourceReader != nil {
                    Button("刷新", systemImage: "arrow.clockwise", action: reload)
                        .disabled(isPerforming)
                        .accessibilityIdentifier("workflow-refresh")
                    if let onChooseAnother {
                        Button("更换 ID", action: onChooseAnother).disabled(isPerforming || unknownOutcome)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 10)
            if let template = snapshot.templateSummary {
                Text("模板：\(template) · 平台：\(snapshot.targetPlatforms.isEmpty ? "尚未锁定" : snapshot.targetPlatforms.joined(separator: "、"))\(snapshot.platformRevision.map { " · 继承 r\($0)" } ?? "")")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 24).padding(.bottom, 8)
                    .accessibilityIdentifier("workflow-template")
            }
            WorkflowRailView(snapshot: snapshot, selection: $selection)
            Divider()
            GeometryReader { geometry in
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            if let node = snapshot.node(for: selection) {
                                nodeHeader(node, snapshot: snapshot)
                                    .id("workspace-top")
                                WorkflowMatrixView(
                                    items: node.items, targetPlatforms: snapshot.targetPlatforms,
                                    availableWidth: max(0, geometry.size.width - 48)
                                )
                                if let binding = snapshot.repositoryBindingStatus {
                                    Text(binding.label)
                                        .accessibilityIdentifier("workflow-repository-binding-status")
                                }
                                if let baseline = snapshot.baselineSummary {
                                    Text(baseline).font(.callout).textSelection(.enabled)
                                        .accessibilityIdentifier("workflow-baseline")
                                }
                                if !node.gateExplanations.isEmpty {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text("服务端门禁解释").font(.headline).accessibilityAddTraits(.isHeader)
                                        ForEach(Array(node.gateExplanations.enumerated()), id: \.offset) { _, explanation in
                                            Text(explanation).font(.callout)
                                        }
                                    }
                                    .accessibilityElement(children: .contain)
                                    .accessibilityIdentifier("workflow-gates")
                                }
                                context(node, snapshot: snapshot, sideBySide: geometry.size.width >= 980)
                            } else {
                                ContentUnavailableView("没有可查看的节点", systemImage: "point.3.connected.trianglepath.dotted")
                            }
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onChange(of: selection) { _, _ in scroll.scrollTo("workspace-top", anchor: .top) }
                }
            }
        }
    }

    private func nodeHeader(_ node: WorkflowCockpitNode, snapshot: WorkflowCockpitSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 5) {
                    Label(node.railState.rawValue, systemImage: node.railState.symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(node.railState.tint)
                    Text(node.id.title)
                        .font(.title.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("workflow-selected-stage")
                    Text(node.summary)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                switch isReadOnly ? .none : node.action {
                case let .allowed(action):
                    Button(action.title, systemImage: "arrow.right") {
                        isPerforming = true
                        actionError = nil
                        Task { await perform(action, from: node.id, revision: snapshot.revision) }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(isPerforming)
                    .accessibilityIdentifier("workflow-perform")
                case let .previewOptions(options):
                    Menu("预览动作", systemImage: "list.bullet.rectangle") {
                        ForEach(options) { option in
                            Button(option.title) {
                                actionError = nil
                                reason = ""
                                prepared = nil
                                previewRequest = option
                            }
                            .accessibilityIdentifier("workflow-option-\(option.id)")
                        }
                    }
                    .disabled(isPerforming || requiresRefresh || unknownOutcome)
                    .accessibilityIdentifier("workflow-preview-menu")
                case let .unavailable(reason):
                    Label(reason, systemImage: "lock.shield")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("workflow-action-unavailable")
                case .none:
                    EmptyView()
                }
            }
            if let actionError {
                Label(actionError, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.red)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func context(_ node: WorkflowCockpitNode, snapshot: WorkflowCockpitSnapshot, sideBySide: Bool) -> some View {
        let layout = sideBySide
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
        return layout {
            Group {
                if let sourceReader {
                    WorkflowLiveSourceView(references: node.sourceReferences, reader: sourceReader)
                        .id("\(node.id.rawValue):\(sourceEpoch)")
                } else {
                    WorkflowSourcePanel(source: node.source)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            WorkflowTimelineView(events: snapshot.events, latestWriteback: snapshot.latestWriteback)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func transitionSheet(_ option: WorkflowAction) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("预览：\(option.title)").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            if prepared == nil && option.requiresReason {
                TextField("转换原因", text: $reason)
                    .accessibilityIdentifier("workflow-reason")
            }
            if let prepared {
                ScrollView {
                    VStack(alignment: .leading, spacing: 7) {
                        Label(prepared.allowed ? "服务端允许 · r\(prepared.revision)" : "服务端未允许 · r\(prepared.revision)",
                              systemImage: prepared.allowed ? "checkmark.circle" : "lock.shield")
                            .font(.headline).accessibilityIdentifier("workflow-preview-decision")
                        ForEach(Array((prepared.reasons + prepared.impacts + prepared.gates).enumerated()), id: \.offset) { _, detail in
                            Text(detail).textSelection(.enabled)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 270)
            } else {
                Text("预览不会提交，也不会改变版本。服务端将检查权限、门禁和影响。")
                    .foregroundStyle(.secondary)
            }
            if let actionError {
                Label(actionError, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    .accessibilityIdentifier("workflow-transition-error")
            }
            HStack {
                Spacer()
                Button(prepared?.allowed == true ? "取消" : "关闭") { previewRequest = nil }
                    .disabled(isPerforming || unknownOutcome)
                    .accessibilityIdentifier("workflow-preview-close")
                if let prepared, prepared.allowed {
                    Button(unknownOutcome ? "重试同一命令" : "确认执行") {
                        isPerforming = true
                        Task { await execute(prepared) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isPerforming || requiresRefresh)
                    .accessibilityIdentifier("workflow-execute")
                } else if prepared == nil {
                    Button("检查预览") {
                        isPerforming = true
                        Task { await preview(option) }
                    }
                    .disabled(isPerforming || requiresRefresh || (option.requiresReason && reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                    .accessibilityIdentifier("workflow-preview")
                }
            }
        }
        .padding(24)
        .frame(width: 490)
    }

    private func reload() {
        guard !isPerforming else { return }
        isPerforming = true
        Task { await load() }
    }

    private func load() async {
        isPerforming = true
        defer { isPerforming = false }
        loadError = nil
        do {
            let loaded = try await boundary.load()
            guard !Task.isCancelled else { return }
            snapshot = loaded
            if loaded.node(for: selection)?.railState.isSelectable != true { selection = loaded.initialSelection }
            if !unknownOutcome { actionError = nil }
            requiresRefresh = false
            sourceEpoch += 1
        } catch {
            guard !Task.isCancelled else { return }
            if sourceReader != nil { snapshot = nil }
            loadError = error.localizedDescription
        }
    }

    private func preview(_ option: WorkflowAction) async {
        defer { isPerforming = false }
        guard let live, let revision = snapshot?.revision else { return }
        actionError = nil
        do {
            prepared = try await live.preview(.init(actionID: option.id, expectedRevision: revision), reason: option.requiresReason ? reason : nil)
        } catch {
            actionError = error.localizedDescription
            if case .conflict? = error as? WorkflowCockpitError { requiresRefresh = true }
        }
    }

    private func execute(_ confirmed: WorkflowTransitionPreview) async {
        defer { isPerforming = false }
        guard let live else { return }
        actionError = nil
        do {
            try await live.execute(confirmed)
        } catch {
            actionError = error.localizedDescription
            if (error as? WorkflowCockpitError) == .outcomeUnknown {
                unknownOutcome = true
            } else {
                requiresRefresh = true
                prepared = nil
            }
            return
        }
        unknownOutcome = false
        prepared = nil
        previewRequest = nil
        selection = nil
        await load()
    }

    private func perform(_ action: WorkflowAction, from stage: WorkflowStage, revision: Int) async {
        defer { isPerforming = false }
        guard let demo = boundary as? any WorkflowCockpitDemoBoundary else { return }
        do {
            let updated = try await demo.perform(WorkflowActionRequest(actionID: action.id, expectedRevision: revision))
            snapshot = updated
            if selection == stage || updated.node(for: selection)?.railState.isSelectable != true {
                selection = updated.initialSelection
            }
        } catch {
            actionError = error.localizedDescription
        }
    }
}

private struct WorkflowLiveSourceView: View {
    let references: [WorkflowSourceReference]
    let reader: any WorkflowCockpitReadBoundary
    @State private var selected: WorkflowSourceReference?
    @State private var source: WorkflowProviderSource?

    private var reference: WorkflowSourceReference? { selected ?? references.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if references.count > 1 {
                Picker("来源记录", selection: $selected) {
                    ForEach(references) { value in
                        Text("\(value.title) · \(value.externalID)").tag(Optional(value))
                    }
                }
                .accessibilityIdentifier("workflow-source-picker")
            }
            WorkflowSourcePanel(source: source ?? .init(label: reference?.title ?? "GitHub", state: reference == nil ? .missing : .loading))
        }
        .task(id: reference) {
            if selected == nil { selected = reference }
            source = nil
            guard let reference else { return }
            let loaded = await reader.readSource(reference)
            if !Task.isCancelled { source = loaded }
        }
    }
}
