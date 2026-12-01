import KshiftCore
import KshiftPresentation
import SwiftUI

public struct KshiftRootView: View {
    @ObservedObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.kshiftForcedDynamicTypeSize) private var forcedDynamicTypeSize
    @State private var isShowingFilters = false
    @State private var isShowingProjectAudit = false
    @State private var isShowingPlanDepth = false

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        rootContent
        .modifier(KshiftPlannerDynamicTypeSizeModifier(forcedSize: forcedDynamicTypeSize))
        .searchable(text: $model.searchText, placement: .toolbar, prompt: "搜索任务")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Picker("视图", selection: $model.viewMode) {
                    ForEach(PlannerViewMode.allCases) { mode in
                        Label(mode.title, systemImage: mode.symbol)
                            .tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("规划视图")

                Button {
                    isShowingFilters.toggle()
                } label: {
                    Label("筛选", systemImage: model.filter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                .labelStyle(.iconOnly)
                .popover(isPresented: $isShowingFilters, arrowEdge: .bottom) {
                    FilterPopover(model: model)
                }
                .help("筛选任务")

                Button {
                    Swift.Task { await model.refresh() }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .labelStyle(.iconOnly)
                .help("刷新共享快照")

                Button {
                    isShowingProjectAudit = true
                } label: {
                    Label("审计", systemImage: "clock.arrow.circlepath")
                }
                .labelStyle(.iconOnly)
                .help("查看项目审计")
                .accessibilityIdentifier("project-audit")


                Button {
                    model.presentNewTask(assigneeIDs: [])
                } label: {
                    Label("新建任务", systemImage: "plus")
                        .foregroundStyle(Color.accentColor)
                }
                .labelStyle(.iconOnly)
                .tint(Color.accentColor)
                .popover(
                    item: newTaskDraftBinding,
                    attachmentAnchor: .rect(.bounds),
                    arrowEdge: .top
                ) { draft in
                    TaskEditorView(
                        model: model,
                        initialDraft: draft,
                        presentation: .popover
                    )
                }
                .accessibilityIdentifier(
                    dynamicTypeSize.isAccessibilitySize ? "add-task" : "toolbar-add-task"
                )
            }
        }
        .sheet(item: Binding(
            get: { model.task(withID: model.detailTaskID) },
            set: { if $0 == nil { model.detailTaskID = nil } }
        )) { task in
            TaskDetailView(model: model, taskID: task.id)
        }
        .sheet(isPresented: $isShowingProjectAudit) {
            ProjectAuditView(model: model, usesCompactLayout: usesCompactProjectAudit)
        }
        .sheet(isPresented: $isShowingPlanDepth) {
            if let projectID = planDepthProjectID {
                KshiftPlanDepthFeatureView(
                    capabilities: model.platformCapabilities,
                    boundary: planDepthBoundary,
                    projectID: projectID
                )
            } else {
                ContentUnavailableView(
                    "无法打开计划深度",
                    systemImage: "exclamationmark.triangle",
                    description: Text("当前项目尚未加载。")
                )
                .frame(minWidth: 420, minHeight: 320)
            }
        }
        .overlay(alignment: .top) {
            if let conflict = model.conflict {
                ConflictBanner(model: model, notice: conflict)
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .overlay(alignment: .bottom) {
            if !model.selectedTaskIDs.isEmpty {
                BulkActionBar(model: model)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.24), value: model.conflict?.id)
        .animation(.snappy(duration: 0.24), value: model.selectedTaskIDs.isEmpty)
        .confirmationDialog(
            "删除任务？",
            isPresented: Binding(
                get: { model.taskPendingDeletion != nil },
                set: { if !$0 { model.cancelDelete() } }
            ),
            presenting: model.taskPendingDeletion
        ) { task in
            Button("删除“\(task.title)”", role: .destructive) {
                Swift.Task { _ = await model.deleteTask(task) }
            }
            Button("取消", role: .cancel) { model.cancelDelete() }
        } message: { _ in
            Text("删除会写入项目审计记录。此操作不能静默撤销。")
        }
        .alert("操作失败", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.clearError() } }
        )) {
            Button("关闭", role: .cancel) { model.clearError() }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .task { await model.bootstrap() }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active, model.hasLoaded {
                Swift.Task { await model.refresh() }
            }
        }
    }

    private var newTaskDraftBinding: Binding<TaskDraft?> {
        Binding(
            get: {
                guard let draft = model.editorDraft, draft.isNew else { return nil }
                return draft
            },
            set: { draft in
                if draft == nil {
                    model.editorDraft = nil
                }
            }
        )
    }

    private var planDepthBoundary: any KshiftPlanDepthBoundary {
        if let boundary = model.client as? any KshiftPlanDepthBoundary {
            return boundary
        }
        return KshiftPlanSampleData.makeBoundary()
    }

    private var planDepthProjectID: UUID? {
        if model.client is any KshiftPlanDepthBoundary {
            return model.selectedProjectID.flatMap(UUID.init(uuidString:))
        }
        return KshiftPlanSampleData.projectID
    }

    @ViewBuilder
    private var rootContent: some View {
        if horizontalSizeClass == .compact {
            NavigationStack {
                // PlannerView draws its own project title, and the toolbar
                // items above are attached outside this stack, so the compact
                // navigation bar is an empty band. `.automatic` is the
                // navigation bar on iOS; search lives in the bottom toolbar
                // and stays visible with the bar hidden.
                planner
                    .toolbarVisibility(.hidden, for: .automatic)
            }
        } else {
            NavigationSplitView {
                SidebarView(model: model, usesNavigationLinks: false)
                    .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 310)
            } detail: {
                planner
            }
            .navigationSplitViewStyle(.balanced)
        }
    }

    private var usesCompactProjectAudit: Bool {
        model.platformCapabilities.platform == .iOS && horizontalSizeClass == .compact
    }

    private var planner: some View {
        PlannerView(
            model: model,
            onOpenPlanDepth: { isShowingPlanDepth = true },
            onOpenProjectAudit: usesCompactProjectAudit ? { isShowingProjectAudit = true } : nil
        )
    }

}
