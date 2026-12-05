#if os(macOS)
import AppKit
import KshiftPresentation
import SwiftUI
import XCTest
@testable import KshiftUI

@MainActor
final class WorkflowBindingVisualTests: XCTestCase {
    private struct Wire: Decodable { let preview: WorkflowBindingPreview }

    func testNativeFixtureRendersCockpitEntryAndPreview() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let fixture = root.appendingPathComponent("capabilities/fixtures/workflow.binding.preview.ffi.output.json")
        let preview = try JSONDecoder().decode(Wire.self, from: Data(contentsOf: fixture)).preview
        let shell = WorkflowCockpitLiveView(projectID: preview.command.project_id, provider: NoNetwork())
        let before = try await capture(shell.frame(width: 720, height: 510), "304-before")
        let after = try await capture(shell.environment(\.kshiftWorkflowRepositoryBindingProvider, NoNetwork())
            .frame(width: 720, height: 510), "304-after")
        _ = try await capture(WorkflowBindingPreviewPanel(preview: preview, onBack: {}, onConfirm: {})
            .padding(28).frame(width: 580, height: 440), "304-preview")
        let legacyData = String(decoding: try Data(contentsOf: fixture), as: UTF8.self)
            .replacingOccurrences(of: "register_workflow_requirements_intake_only", with: "bind_existing_workflow_preserve_state")
        let legacy = try JSONDecoder().decode(Wire.self, from: Data(legacyData.utf8)).preview
        XCTAssertTrue(legacy.bindsExistingWorkflow)
        _ = try await capture(WorkflowBindingPreviewPanel(preview: legacy, onBack: {}, onConfirm: {})
            .padding(28).frame(width: 580, height: 440), "304-preview-existing")
        XCTAssertNotEqual(before, after)
    }

    private func capture<V: View>(_ view: V, _ name: String) async throws -> Data {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view.background(.background).preferredColorScheme(.light))
        let window = NSWindow(contentRect: NSRect(x: -2000, y: 0, width: 720, height: 510),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        window.setContentSize(host.fittingSize)
        window.orderBack(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(90))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let native = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: native)
        let png = try XCTUnwrap(native.representation(using: .png, properties: [:]))
        if let output = ProcessInfo.processInfo.environment["KSHIFT_BINDING_VISUAL_DIR"] {
            let directory = URL(fileURLWithPath: output, isDirectory: true)
            try png.write(to: directory.appendingPathComponent("\(name).png"))
        }
        return png
    }

}

private struct NoNetwork: WorkflowCockpitProviding, WorkflowRepositoryBindingProviding {
    let workflowBindingServerScope: String? = nil
    func workflowCockpit(projectID: String, workflowID: UUID) -> any WorkflowCockpitLiveBoundary { fatalError("render only") }
    func workflowBindingSources(project: String, page: String?, session: String) async throws -> WorkflowBindingPage { fatalError("render only") }
    func previewWorkflowBinding(_ command: WorkflowBindingCommand, session: String) async throws -> WorkflowBindingPreview { fatalError("render only") }
    func commitWorkflowBinding(_ preview: WorkflowBindingPreview, session: String, reconcileExpired: Bool) async throws -> WorkflowBindingCommitOutcome { fatalError("no confirmation or submit in visual evidence") }
}
#endif
