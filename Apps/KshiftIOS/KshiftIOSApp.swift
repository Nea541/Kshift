#if os(iOS)
  import KshiftCore
  import KshiftPresentation
  import KshiftUI
  import KshiftUIKitAdapter
  import SwiftUI

  private struct SourceReaderCompactHost<Content: View>: View {
    @ObservedObject var controller: KshiftSourceReaderController
    let boundary: any KshiftSourceReaderBoundary
    let evidenceIdentity: SourceReaderIdentity?
    let sourceIdentityResolver: KshiftSourceReaderIdentityResolver
    let content: Content

    init(
      controller: KshiftSourceReaderController,
      boundary: any KshiftSourceReaderBoundary,
      evidenceIdentity: SourceReaderIdentity?,
      sourceIdentityResolver: @escaping KshiftSourceReaderIdentityResolver,
      @ViewBuilder content: () -> Content
    ) {
      self.controller = controller
      self.boundary = boundary
      self.evidenceIdentity = evidenceIdentity
      self.sourceIdentityResolver = sourceIdentityResolver
      self.content = content()
    }

    var body: some View {
      content
        .environment(\.kshiftOpenSourceAction) { request in
          guard let identity = sourceIdentityResolver(request) else { return }
          controller.presentCompact(identity)
        }
        .fullScreenCover(
          item: Binding(
            get: { controller.compactPresentation },
            set: { value in
              if value == nil {
                controller.dismissCompact()
              } else {
                controller.compactPresentation = value
              }
            }
          )
        ) { value in
          KshiftSourceReaderCompactRoot(value: value, boundary: boundary)
            .onDisappear { controller.dismissCompact() }
        }
        .task {
          guard let evidenceIdentity else { return }
          try? await Task.sleep(for: .milliseconds(650))
          controller.presentCompact(evidenceIdentity)
        }
    }
  }

  @main
  struct KshiftIOSApp: App {
    @StateObject private var model: WorkspaceModel
    @StateObject private var sourceReaderController: KshiftSourceReaderController
    private let sourceReaderBoundary: any KshiftSourceReaderBoundary
    private let sourceReaderEvidenceIdentity: SourceReaderIdentity?
    private let workflowReadProvider: (any WorkflowCockpitReadProviding)?
    private let workflowDemoEnabled: Bool

    init() {
      let client = KshiftClientFactory.makeDefault()
      workflowReadProvider = KshiftRuntimeEnvironment.makeReadOnlyWorkflowProvider(client: client)
      workflowDemoEnabled = KshiftRuntimeEnvironment.isWorkflowCockpitDemo(client: client)
      sourceReaderBoundary = KshiftRuntimeEnvironment.makeSourceReaderBoundary(client: client)
      sourceReaderEvidenceIdentity = KshiftRuntimeEnvironment.makeSourceReaderEvidenceIdentity()
      _sourceReaderController = StateObject(
        wrappedValue: KshiftRuntimeEnvironment.makeSourceReaderController()
      )
      _model = StateObject(
        wrappedValue: KshiftRuntimeEnvironment.makeModel(
          client: client,
          platform: UIKitPlatformCapabilities()
        )
      )
    }

    var body: some Scene {
      WindowGroup {
        SourceReaderCompactHost(
          controller: sourceReaderController,
          boundary: sourceReaderBoundary,
          evidenceIdentity: sourceReaderEvidenceIdentity,
          sourceIdentityResolver: { request in
            KshiftRuntimeEnvironment.makeSourceReaderIdentity(
              from: request,
              project: model.project(withID: request.projectID)
            )
          }
        ) {
          KshiftRootView(model: model)
            .environment(\.kshiftWorkflowCockpitReadProvider, workflowReadProvider)
            .environment(\.kshiftWorkflowCockpitDemoEnabled, workflowDemoEnabled)
        }
          .environment(
            \.kshiftForceReduceTransparency,
            ProcessInfo.processInfo.environment["KSHIFT_FORCE_REDUCE_TRANSPARENCY"] == "1"
          )
          .tint(.accentColor)
          .background {
            UIKitSceneAccessor { _ in }
              .frame(width: 0, height: 0)
              .accessibilityHidden(true)
          }
      }
    }
  }
#endif
