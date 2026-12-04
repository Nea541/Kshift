import KshiftPresentation
import SwiftUI

public extension EnvironmentValues {
    @Entry var kshiftWorkflowCockpitDemoEnabled = false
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

private struct WorkflowCockpitView: View {
    let boundary: any WorkflowCockpitBoundary
    @State private var snapshot: WorkflowCockpitSnapshot?
    @State private var selection: WorkflowStage?
    @State private var loadError: String?
    @State private var actionError: String?
    @State private var isPerforming = false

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
                    Button("重试") { Task { await load() } }
                }
            } else {
                ProgressView("正在载入交付链路…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await load() }
    }

    private func workspace(_ snapshot: WorkflowCockpitSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(snapshot.title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(snapshot.reference).font(.callout).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 10)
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
                switch node.action {
                case let .allowed(action):
                    Button(action.title, systemImage: "arrow.right") {
                        isPerforming = true
                        actionError = nil
                        Task { await perform(action, from: node.id, revision: snapshot.revision) }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(isPerforming)
                    .accessibilityIdentifier("workflow-perform")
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
            WorkflowSourcePanel(source: node.source)
                .frame(maxWidth: .infinity, alignment: .leading)
            WorkflowTimelineView(events: snapshot.events, latestWriteback: snapshot.latestWriteback)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func load() async {
        loadError = nil
        do {
            let loaded = try await boundary.load()
            guard !Task.isCancelled else { return }
            snapshot = loaded
            selection = loaded.initialSelection
        } catch {
            guard !Task.isCancelled else { return }
            loadError = error.localizedDescription
        }
    }

    private func perform(_ action: WorkflowAction, from stage: WorkflowStage, revision: Int) async {
        defer { isPerforming = false }
        do {
            let updated = try await boundary.perform(WorkflowActionRequest(actionID: action.id, expectedRevision: revision))
            snapshot = updated
            if selection == stage || updated.node(for: selection)?.railState.isSelectable != true {
                selection = updated.initialSelection
            }
        } catch {
            actionError = error.localizedDescription
        }
    }
}
