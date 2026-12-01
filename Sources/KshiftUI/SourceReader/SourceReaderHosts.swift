import KshiftCore
import SwiftUI

public typealias KshiftSourceReaderIdentityResolver = @MainActor (KshiftOpenSourceRequest) -> SourceReaderIdentity?

public struct KshiftSourceReaderDesktopHost<Content: View>: View {
    @ObservedObject private var controller: KshiftSourceReaderController
    private let evidenceWindows: [SourceReaderWindowValue]
    private let sourceIdentityResolver: KshiftSourceReaderIdentityResolver
    private let content: Content
    @Environment(\.openWindow) private var openWindow

    public init(
        controller: KshiftSourceReaderController,
        evidenceWindows: [SourceReaderWindowValue] = [],
        sourceIdentityResolver: @escaping KshiftSourceReaderIdentityResolver,
        @ViewBuilder content: () -> Content
    ) {
        self.controller = controller
        self.evidenceWindows = evidenceWindows
        self.sourceIdentityResolver = sourceIdentityResolver
        self.content = content()
    }

    public var body: some View {
        content
            .environment(\.kshiftOpenSourceAction) { request in
                guard let identity = sourceIdentityResolver(request) else { return }
                let value = controller.windowValue(for: identity, mode: .focusExisting)
                openWindow(value: value)
            }
            .onChange(of: controller.commandRequest) { _, request in
                guard let request else { return }
                openWindow(value: request.value)
                controller.consume(request)
            }
            .task {
                guard !evidenceWindows.isEmpty else { return }
                try? await Task.sleep(for: .milliseconds(650))
                for value in evidenceWindows {
                    controller.registry.register(value)
                    openWindow(value: value)
                    try? await Task.sleep(for: .milliseconds(180))
                }
            }
    }
}

public struct KshiftSourceReaderCommands: Commands {
    @ObservedObject private var controller: KshiftSourceReaderController

    public init(controller: KshiftSourceReaderController) {
        self.controller = controller
    }

    public var body: some Commands {
        CommandMenu("原文") {
            Button("打开/聚焦原文窗口") {
                controller.requestCommandOpen(mode: .focusExisting)
            }
            .keyboardShortcut("o", modifiers: .command)
            .disabled(controller.selectedIdentity == nil)

            Button("复制原文窗口") {
                controller.requestCommandOpen(mode: .duplicate)
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])
            .disabled(controller.selectedIdentity == nil)
        }
    }
}
