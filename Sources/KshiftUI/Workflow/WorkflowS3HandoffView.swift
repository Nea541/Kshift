import KshiftPresentation
import SwiftUI

/// Hosted only by macOS. The shared view has no key, bearer or direct transport.
public struct WorkflowS3HandoffView: View {
    private let boundary: any WorkflowS3Boundary
    @State private var draft = ""
    @State private var project = ""
    @State private var preview: WorkflowS3Review?
    @State private var status = ""
    @State private var enrollment: WorkflowS3Enrollment?
    @State private var busy = false

    public init(boundary: any WorkflowS3Boundary) { self.boundary = boundary }

    // Deterministic rendering of the exact production view with inert fixture data.
    init(boundary: any WorkflowS3Boundary, evidenceDraft: String, evidencePreview: WorkflowS3Review) {
        self.boundary = boundary
        _draft = State(initialValue: evidenceDraft)
        _preview = State(initialValue: evidencePreview)
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("工作流命令确认").font(.title)
                Text("MCP 草稿不授予权限。Core 预检通过后，请检查影响；只有本机验证成功才会提交。")
                    .foregroundStyle(.secondary)
                Text("命令草稿 JSON").font(.headline)
                TextEditor(text: $draft)
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: 160)
                    .accessibilityLabel("命令草稿 JSON")
                    .onChange(of: draft) { _, _ in preview = nil }
                Button("从 Core 重新预检") {
                    let input = draft
                    run {
                        preview = nil
                        preview = try await boundary.review(draft: input)
                    }
                }.disabled(draft.isEmpty).accessibilityIdentifier("workflow-s3-preview")
                if let preview {
                    GroupBox(preview.allowed ? "请核对 Core 计算的影响" : "Core 拒绝预检") {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(preview.lines.indices, id: \.self) { Text(preview.lines[$0]) }
                        }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    }
                    if preview.allowed {
                        Button("确认所示影响并验证身份") {
                            run {
                                self.preview = nil
                                status = try await boundary.confirm()
                            }
                        }.buttonStyle(.borderedProminent).accessibilityIdentifier("workflow-s3-confirm")
                    }
                }
                HStack {
                    Button("只查询原命令回执") { run { status = try await boundary.recoverReceipt() } }
                        .accessibilityIdentifier("workflow-s3-receipt")
                    Button("查询 Discussion 写回") { run { status = try await boundary.delivery() } }
                }
                if !status.isEmpty { Text(status).textSelection(.enabled).accessibilityIdentifier("workflow-s3-status") }
                Divider()
                DisclosureGroup("部署管理员登记") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("仅生成本机密钥和公钥登记材料。管理员必须独立核验设备及构建后，在服务端授权。")
                        TextField("项目 UUID", text: $project)
                        Button("获取本机登记公钥") { run { enrollment = try await boundary.enrollment(project: project) } }
                            .disabled(project.isEmpty)
                        if let enrollment {
                            Text("凭据 ID：\(enrollment.credentialID)")
                            Text(enrollment.publicKeyHex).font(.system(.caption, design: .monospaced))
                        }
                    }.textSelection(.enabled)
                }
            }.padding(22).disabled(busy)
        }.frame(minWidth: 590, minHeight: 510)
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true; status = ""
        Task { @MainActor in
            defer { busy = false }
            do { try await work() } catch { status = error.localizedDescription }
        }
    }
}
