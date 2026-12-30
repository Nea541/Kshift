#if os(macOS)
  import AppKit
  import Darwin
  import KshiftAppKitAdapter
  import KshiftCore
  import KshiftPresentation
  import KshiftUI
  import SwiftUI

  @main
  struct KshiftMacOSApp: App {
    @StateObject private var model: WorkspaceModel
    @StateObject private var sourceReaderController: KshiftSourceReaderController
    @StateObject private var responsiveWindowCoordinator: AppKitResponsiveWindowCoordinator
    private let sourceReaderBoundary: any KshiftSourceReaderBoundary
    private let sourceReaderEvidenceWindows: [SourceReaderWindowValue]
    private let launchUptime: TimeInterval
    private let workflowClient: RustClient?
    private let workflowS3: (any WorkflowS3Boundary)?
    private let pipelineFixtureProvider: (any DeliveryPipelineProviding)?
    private let pipelineFixtureSnapshot: DeliveryPipelineSnapshot?
    private let pipelineProvider: (any DeliveryPipelineProviding)?

    init() {
      launchUptime = ProcessInfo.processInfo.systemUptime
      let idleDelay = ProcessInfo.processInfo.environment["KSHIFT_UPDATE_IDLE_INSTALL_DELAY"]
        .flatMap(Double.init) ?? 60
      let platform = AppKitPlatformCapabilities(automaticInstallIdleDelay: idleDelay)
      platform.installScrollWheelRouting()
      let client = KshiftClientFactory.makeDefault()
      let rust = client as? RustClient
      workflowClient = rust
      if let rust, let scope = rust.workflowBindingServerScope {
        workflowS3 = rust.workflowS3Handoff(key: SecureWorkflowS3Key(authority: scope))
      } else {
        workflowS3 = nil
      }
      sourceReaderBoundary = KshiftRuntimeEnvironment.makeSourceReaderBoundary(client: client)
      sourceReaderEvidenceWindows = KshiftRuntimeEnvironment.makeSourceReaderEvidenceWindows()
      #if DEBUG
        let fixtureProvider = DeliveryPipelineFileFixtureProvider(
          environment: ProcessInfo.processInfo.environment
        )
        if fixtureProvider.snapshot != nil {
          pipelineFixtureProvider = fixtureProvider
          pipelineFixtureSnapshot = fixtureProvider.snapshot
        } else {
          pipelineFixtureProvider = nil
          pipelineFixtureSnapshot = nil
        }
      #else
        pipelineFixtureProvider = nil
        pipelineFixtureSnapshot = nil
      #endif
      if let pipelineFixtureProvider {
        pipelineProvider = pipelineFixtureProvider
      } else {
        pipelineProvider = client as? any DeliveryPipelineProviding
      }
      _sourceReaderController = StateObject(
        wrappedValue: KshiftRuntimeEnvironment.makeSourceReaderController()
      )
      _responsiveWindowCoordinator = StateObject(
        wrappedValue: AppKitResponsiveWindowCoordinator()
      )
      _model = StateObject(
        wrappedValue: KshiftRuntimeEnvironment.makeModel(
          client: client,
          platform: platform
        )
      )
    }

    private var showsWorkflowCockpitDemo: Bool {
      #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        return environment["KSHIFT_DEMO_MODE"] == "1" && environment["KSHIFT_USE_FFI"] != "1"
      #else
        return false
      #endif
    }

    @ViewBuilder
    private var rootContent: some View {
      #if DEBUG
        if let snapshot = pipelineFixtureSnapshot, let pipelineProvider {
          DeliveryPipelineHostView(
            projectID: snapshot.projectID,
            anchorObjectID: snapshot.anchorObjectID,
            anchorTitle: "统一交付工单流水线验收样例",
            provider: pipelineProvider
          )
        } else {
          standardRootContent
        }
      #else
        standardRootContent
      #endif
    }

    private var standardRootContent: some View {
      KshiftSourceReaderDesktopHost(
        controller: sourceReaderController,
        evidenceWindows: sourceReaderEvidenceWindows,
        sourceIdentityResolver: { request in
          KshiftRuntimeEnvironment.makeSourceReaderIdentity(
            from: request,
            project: model.project(withID: request.projectID)
          )
        }
      ) {
        KshiftRootView(
          model: model,
          onAdaptiveLayoutModeChange: { mode in
            responsiveWindowCoordinator.update(layoutMode: mode)
          }
        )
          .environment(\.kshiftWorkflowCockpitDemoEnabled, showsWorkflowCockpitDemo && workflowClient == nil)
          .environment(\.kshiftWorkflowCockpitLiveProvider, workflowClient)
          .environment(\.kshiftWorkflowRepositoryBindingProvider, workflowClient)
          .environment(\.kshiftDeliveryPipelineProvider, pipelineProvider)
      }
    }

    var body: some Scene {
      WindowGroup {
        rootContent
          .modifier(
            KshiftEvidenceEnvironmentModifier(
              environment: ProcessInfo.processInfo.environment
            )
          )
          .environment(\.kshiftScheduleHoverPresenter, { isPresented, preview in
            AnyView(AppKitScheduleHoverPopover(isPresented: isPresented, preview: preview))
          })
          .environment(
            \.kshiftForceReduceTransparency,
            ProcessInfo.processInfo.environment["KSHIFT_FORCE_REDUCE_TRANSPARENCY"] == "1"
          )
          .frame(
            minWidth: CGFloat(KshiftAdaptiveViewportMetrics.minimumWindowWidth),
            minHeight: CGFloat(KshiftAdaptiveViewportMetrics.minimumWindowHeight)
          )
          .tint(.accentColor)
          .background {
            AppKitWindowAccessor { window in
              window?.isMovableByWindowBackground = true
              responsiveWindowCoordinator.attach(to: window)
            }
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
          }
          .background {
            let environment = ProcessInfo.processInfo.environment
            let capturePath = environment["KSHIFT_CAPTURE_PNG"]
            let metricsPath = environment["KSHIFT_CAPTURE_METRICS_PATH"]
            if capturePath != nil || metricsPath != nil {
              MacReleaseEvidenceCoordinator(
                model: model,
                launchUptime: launchUptime,
                screenshotPath: capturePath,
                metricsPath: metricsPath,
                gitHubImportEvidenceMode: environment["KSHIFT_GITHUB_IMPORT_EVIDENCE_MODE"]
              )
            }
          }
      }
      .defaultSize(width: 1_180, height: 800)
      .windowStyle(.hiddenTitleBar)
      .windowToolbarStyle(.unifiedCompact)
      .commands {
        KshiftPlannerCommands(model: model)
        KshiftSourceReaderCommands(controller: sourceReaderController)
      }

      Window("工作流命令确认", id: "workflow-s3") {
        if let workflowS3 {
          WorkflowS3HandoffView(boundary: workflowS3)
        } else {
          ContentUnavailableView("工作流命令确认不可用", systemImage: "lock", description: Text("需要配置远端授权的 macOS 会话。"))
        }
      }.defaultSize(width: 710, height: 700)

      WindowGroup(
        "原文详情",
        id: "source-reader",
        for: SourceReaderWindowValue.self
      ) { $value in
        if let value {
          MacSourceReaderWindowHost(
            value: value,
            boundary: sourceReaderBoundary,
            registry: sourceReaderController.registry,
            controller: sourceReaderController
          )
          .modifier(
            KshiftEvidenceEnvironmentModifier(
              environment: ProcessInfo.processInfo.environment
            )
          )
        }
      }
      .defaultSize(width: 1_080, height: 720)
    }
  }

  private struct MacSourceReaderWindowHost: View {
    let value: SourceReaderWindowValue
    let boundary: any KshiftSourceReaderBoundary
    let registry: KshiftSourceReaderWindowRegistry
    let controller: KshiftSourceReaderController

    var body: some View {
      KshiftSourceReaderWindowRoot(
        value: value,
        boundary: boundary,
        registry: registry,
        controller: controller
      )
      .onExitCommand {
        NSApp.keyWindow?.performClose(nil)
      }
    }
  }

  private struct KshiftPlannerCommands: Commands {
    @ObservedObject var model: WorkspaceModel

    @FocusedValue(\.kshiftMobilePanelPresented) private var mobilePanelPresented
    @FocusedValue(\.kshiftMobileEditorPresented) private var mobileEditorPresented

    private var isCovered: Bool {
      mobilePanelPresented == true || mobileEditorPresented == true
    }

    var body: some Commands {
      CommandGroup(replacing: .newItem) {
        Button("新建任务") {
          model.activeModel?.presentNewTask(assigneeIDs: [])
        }
        .keyboardShortcut("n", modifiers: .command)
        .disabled(model.activeModel == nil || isCovered)

        Button("新建项目 Tab") {
          model.openLauncherInNewTab()
        }
        .keyboardShortcut("t", modifiers: .command)
        .disabled(isCovered)
      }

      CommandMenu("规划") {
        Button("刷新共享快照") {
          Swift.Task { await model.activeModel?.refresh() }
        }
        .keyboardShortcut("r", modifiers: .command)
        .disabled(model.activeModel == nil || isCovered)

        Divider()

        Button("人员排期") { model.activeModel?.viewMode = .peopleSchedule }
          .keyboardShortcut("1", modifiers: .command)
          .disabled(model.activeModel == nil || isCovered)
        Button("工作列表") { model.activeModel?.viewMode = .workList }
          .keyboardShortcut("2", modifiers: .command)
          .disabled(model.activeModel == nil || isCovered)
        Button("看板") { model.activeModel?.viewMode = .board }
          .keyboardShortcut("3", modifiers: .command)
          .disabled(model.activeModel == nil || isCovered)
        Button("日历") { model.activeModel?.viewMode = .calendar }
          .keyboardShortcut("4", modifiers: .command)
          .disabled(model.activeModel == nil || isCovered)
      }
    }
  }
  #if DEBUG
    private struct DeliveryPipelineFileFixtureProvider: DeliveryPipelineProviding {
      let snapshot: DeliveryPipelineSnapshot?

      init(environment: [String: String]) {
        guard let path = environment["KSHIFT_PIPELINE_FIXTURE_PATH"],
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let response = try? JSONDecoder().decode(DeliveryPipelineResponse.self, from: data)
        else {
          snapshot = nil
          return
        }
        snapshot = response.snapshot
      }

      func deliveryPipeline(
        projectID: String,
        anchorObjectID: String,
        rulesetVersion: String?
      ) async throws -> DeliveryPipelineSnapshot {
        _ = rulesetVersion
        guard let snapshot,
              snapshot.projectID == projectID,
              snapshot.anchorObjectID == anchorObjectID
        else {
          throw DeliveryPipelineError.invalidAnchor("fixture 与当前工单不匹配。")
        }
        return snapshot
      }
    }
  #endif

#endif
