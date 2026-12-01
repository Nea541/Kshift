#if os(macOS)
  import AppKit
  import Darwin
  import KshiftAppKitAdapter
  import KshiftCore
  import KshiftUI
  import SwiftUI

  @main
  struct KshiftMacOSApp: App {
    @StateObject private var model: WorkspaceModel
    private let launchUptime: TimeInterval

    init() {
      launchUptime = ProcessInfo.processInfo.systemUptime
      let platform = AppKitPlatformCapabilities()
      platform.installScrollWheelRouting()
      _model = StateObject(
        wrappedValue: KshiftRuntimeEnvironment.makeModel(
          client: KshiftClientFactory.makeDefault(),
          platform: platform
        )
      )
    }

    var body: some Scene {
      WindowGroup {
        KshiftRootView(model: model)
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
          .frame(minWidth: 940, minHeight: 620)
          .tint(.accentColor)
          .background {
            AppKitWindowAccessor { window in
              window?.isMovableByWindowBackground = true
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
                metricsPath: metricsPath
              )
            }
          }
      }
      .defaultSize(width: 1_180, height: 800)
      .windowToolbarStyle(.unifiedCompact)
      .commands {
        KshiftPlannerCommands(model: model)
      }
    }
  }

  private struct KshiftPlannerCommands: Commands {
    @ObservedObject var model: WorkspaceModel

    var body: some Commands {
      CommandGroup(replacing: .newItem) {
        Button("新建任务") {
          model.activeModel?.presentNewTask(assigneeIDs: [])
        }
        .keyboardShortcut("n", modifiers: .command)
        .disabled(model.activeModel == nil)

        Button("新建项目 Tab") {
          model.openLauncherInNewTab()
        }
        .keyboardShortcut("t", modifiers: .command)
      }

      CommandMenu("规划") {
        Button("刷新共享快照") {
          Swift.Task { await model.activeModel?.refresh() }
        }
        .keyboardShortcut("r", modifiers: .command)
        .disabled(model.activeModel == nil)

        Divider()

        Button("人员排期") { model.activeModel?.viewMode = .peopleSchedule }
          .keyboardShortcut("1", modifiers: .command)
          .disabled(model.activeModel == nil)
        Button("工作列表") { model.activeModel?.viewMode = .workList }
          .keyboardShortcut("2", modifiers: .command)
          .disabled(model.activeModel == nil)
        Button("看板") { model.activeModel?.viewMode = .board }
          .keyboardShortcut("3", modifiers: .command)
          .disabled(model.activeModel == nil)
        Button("日历") { model.activeModel?.viewMode = .calendar }
          .keyboardShortcut("4", modifiers: .command)
          .disabled(model.activeModel == nil)
        Button("表格") { model.activeModel?.viewMode = .table }
          .keyboardShortcut("5", modifiers: .command)
          .disabled(model.activeModel == nil)

        Divider()

        Button("删除选中任务") {
          if let activeModel = model.activeModel,
             let task = activeModel.selectedTasks.first {
            activeModel.requestDelete(task)
          }
        }
        .keyboardShortcut(.delete, modifiers: .command)
        .disabled(model.activeModel?.selectedTaskIDs.isEmpty ?? true)

        Button("清除选择") {
          model.activeModel?.clearSelection()
        }
        .keyboardShortcut(.escape, modifiers: [])
        .disabled(model.activeModel?.selectedTaskIDs.isEmpty ?? true)
      }
    }
  }
#endif
