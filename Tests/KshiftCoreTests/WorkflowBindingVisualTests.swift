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
        let shell = WorkflowCockpitLiveView(projectID: preview.command.project_id, makeBoundary: { NoNetwork().workflowCockpit(projectID: $0, workflowID: $1) })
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

    func testNativeS3FixtureRendersPreviewWithoutSigningOrSubmitting() async throws {
        guard ProcessInfo.processInfo.environment["KSHIFT_S3_VISUAL_DIR"] != nil else {
            throw XCTSkip("Set KSHIFT_S3_VISUAL_DIR for native fixture renders.")
        }
        let before = try await capture(WorkflowCockpitLiveView(projectID: "11111111-1111-4111-8111-111111111111", makeBoundary: { NoNetwork().workflowCockpit(projectID: $0, workflowID: $1) })
            .frame(width: 720, height: 600), "294-before")
        let review = WorkflowS3Review(allowed: true, lines: [
            "测试预览：隔离样例，不是授权或真人验收。", "需求补充：未开始 → 进行中；无额外门禁。",
            "项目权限：编辑者 · 工作流角色：负责人 · r0 · 尝试 1", "下游和 Baseline 不变。",
            "将排队写回 Discussion（来源 v1，绑定 v1）。",
        ])
        let after = try await capture(WorkflowS3HandoffView(boundary: InertS3(), evidenceDraft: "{\n  \"schema_version\": 1\n}", evidencePreview: review)
            .frame(width: 720, height: 700), "294-after")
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
        let env = name.hasPrefix("294-") ? "KSHIFT_S3_VISUAL_DIR" : "KSHIFT_BINDING_VISUAL_DIR"
        if let output = ProcessInfo.processInfo.environment[env] {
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
private struct InertS3: WorkflowS3Boundary {
    func enrollment(project: String) async throws -> WorkflowS3Enrollment { fatalError("render only") }
    func review(draft: String) async throws -> WorkflowS3Review { fatalError("render only") }
    func confirm() async throws -> String { fatalError("never simulate confirmation") }
    func recoverReceipt() async throws -> String { fatalError("render only") }
    func delivery() async throws -> String { fatalError("render only") }
}
#endif
