import Foundation
import KshiftFFI
import KshiftPresentation

extension RustClient: WorkflowCockpitProviding, WorkflowCockpitReadProviding {
    public func readOnlyWorkflowCockpit(projectID: String, workflowID: UUID) -> any WorkflowCockpitReadBoundary {
        ReadOnlyWorkflowCockpit(cockpit: RustWorkflowCockpit(
            client: self,
            selector: .init(project_id: projectID, workflow_id: workflowID.uuidString.lowercased()),
            readOnly: true
        ))
    }

    public func workflowCockpit(projectID: String, workflowID: UUID) -> any WorkflowCockpitLiveBoundary {
        RustWorkflowCockpit(client: self, selector: .init(project_id: projectID, workflow_id: workflowID.uuidString.lowercased()))
    }

    func workflowRPC<Response: Decodable & Sendable>(
        _ operation: KshiftClient.WorkflowOperation, _ request: some Encodable
    ) async throws -> Response {
        let client = try requireClient()
        let input = try JSONEncoder().encode(request)
        let token = try KshiftCancelToken()
        return try await withTaskCancellationHandler {
            try await Task.detached { [deadlineMilliseconds] in
                let data = try client.workflow(operation, input: input, deadlineMilliseconds: deadlineMilliseconds, cancel: token)
                return try JSONDecoder().decode(Response.self, from: data)
            }.value
        } onCancel: {
            token.cancel()
        }
    }
}

// Do not expose the writable actor to callers, including via a downcast.
private struct ReadOnlyWorkflowCockpit: WorkflowCockpitReadBoundary {
    let cockpit: RustWorkflowCockpit

    func load() async throws -> WorkflowCockpitSnapshot { try await cockpit.load() }

    func readSource(_ reference: WorkflowSourceReference) async -> WorkflowProviderSource {
        await cockpit.readSource(reference)
    }
}

actor RustWorkflowCockpit: WorkflowCockpitLiveBoundary {
    private typealias Wire = WorkflowWire
    private let client: RustClient
    private let selector: Wire.Selector
    private let readOnly: Bool
    private var loaded: Loaded?
    private var prepared: Prepared?
    private var reading = false
    private var transitioning = false

    private struct Loaded {
        let revision: Int
        let frontier: Wire.Attempt
        let baseline: String
        let options: [WorkflowLiveProjection.Option]
        let references: Set<WorkflowSourceReference>
    }

    private struct Prepared {
        let id: UUID
        let command: Wire.Command
        var uncertain = false
    }

    init(client: RustClient, selector: WorkflowWire.Selector, readOnly: Bool = false) {
        self.client = client
        self.selector = selector
        self.readOnly = readOnly
    }

    func load() async throws -> WorkflowCockpitSnapshot {
        guard !reading, !transitioning else { throw WorkflowCockpitError.unavailable("正在读取或提交，请稍候。") }
        reading = true
        defer { reading = false }
        loaded = nil
        if prepared?.uncertain != true { prepared = nil }
        do {
            async let template: Wire.TemplateReply = client.workflowRPC(.template, Wire.Empty())
            async let instance: Wire.Instance = client.workflowRPC(.instance, Wire.Read(selector: selector))
            async let gates: Wire.Gates = client.workflowRPC(.gates, Wire.Explain(selector: selector))
            let (published, current, evaluated) = try await (template, instance, gates)
            guard current.state.workflow_id == selector.workflow_id,
                  published.pin == current.state.template,
                  published.template.key == published.pin.key,
                  published.template.version == published.pin.version,
                  let frontier = current.state.active_attempts.last else {
                throw WorkflowCockpitError.unavailable("工作流与已发布模板不一致，无法安全载入。")
            }
            guard current.state.revision == evaluated.revision else { throw WorkflowCockpitError.conflict(nil) }
            let options = readOnly ? [] : WorkflowLiveProjection.options(template: published.template, instance: current)
            let snapshot = WorkflowLiveProjection.snapshot(template: published.template, instance: current, gates: evaluated, options: options, readOnly: readOnly)
            try Task.checkCancellation()
            loaded = Loaded(revision: snapshot.revision, frontier: frontier.attempt,
                            baseline: snapshot.baselineSummary ?? "Baseline：未返回", options: options,
                            references: Set(snapshot.nodes.flatMap(\.sourceReferences)))
            return snapshot
        } catch { throw WorkflowLiveProjection.error(error) }
    }

    func preview(_ request: WorkflowActionRequest, reason: String?) async throws -> WorkflowTransitionPreview {
        guard !reading, !transitioning else { throw WorkflowCockpitError.unavailable("正在读取或提交，请稍候。") }
        guard prepared?.uncertain != true else { throw WorkflowCockpitError.outcomeUnknown }
        guard let loaded, loaded.revision == request.expectedRevision else { throw WorkflowCockpitError.conflict(loaded?.revision) }
        guard let option = loaded.options.first(where: { $0.action.id == request.actionID }) else {
            throw WorkflowCockpitError.denied(["此动作不在服务端模板的当前边中"])
        }
        transitioning = true
        defer { transitioning = false }
        prepared = nil
        let commandID = UUID()
        let command = Wire.Command(selector: selector, transition: .init(
            client_id: client.clientID.lowercased(), command_id: commandID.uuidString.lowercased(), expected_revision: loaded.revision,
            source: loaded.frontier, action: option.code, rollback_target: option.target, reason: reason
        ))
        do {
            let result: Wire.DecisionReply = try await client.workflowRPC(.preview, command)
            try Task.checkCancellation()
            let decision = result.decision
            guard decision.current_revision == loaded.revision, !decision.reasons.contains("revision_conflict") else {
                throw WorkflowCockpitError.conflict(decision.current_revision)
            }
            guard !decision.allowed || (decision.reasons.isEmpty && decision.edge?.action == option.code && decision.destination != nil) else {
                throw WorkflowCockpitError.unavailable("服务端返回了不完整的动作预览。请刷新后重试。")
            }
            if decision.allowed { prepared = Prepared(id: commandID, command: command) }
            return WorkflowLiveProjection.preview(id: commandID, option: option, decision: decision, baseline: loaded.baseline)
        } catch { throw WorkflowLiveProjection.error(error) }
    }

    func execute(_ preview: WorkflowTransitionPreview) async throws {
        guard !reading, !transitioning else { throw WorkflowCockpitError.unavailable("正在读取或提交，请稍候。") }
        guard preview.allowed, var pending = prepared, pending.id == preview.id else {
            throw WorkflowCockpitError.denied(["请先重新预览并确认此动作"])
        }
        transitioning = true
        defer { transitioning = false }
        let reply: Wire.ExecuteReply
        do {
            reply = try await client.workflowRPC(.execute, pending.command)
        } catch {
            let mapped = WorkflowLiveProjection.error(error)
            if !pending.uncertain, WorkflowLiveProjection.isDefinitiveRejection(error) {
                prepared = nil
                throw mapped
            }
            pending.uncertain = true
            prepared = pending
            throw WorkflowCockpitError.outcomeUnknown
        }
        if !reply.decision.allowed {
            if pending.uncertain {
                // A later denial cannot disprove a commit if the earlier response was lost
                // and the actor can no longer access the original replay receipt.
                throw WorkflowCockpitError.outcomeUnknown
            }
            prepared = nil
            throw WorkflowLiveProjection.denial(reply.decision)
        }
        guard reply.decision.reasons.isEmpty, let receipt = reply.record,
              UUID(uuidString: receipt.event_id) != nil,
              receipt.revision > pending.command.transition.expected_revision else {
            pending.uncertain = true
            prepared = pending
            throw WorkflowCockpitError.outcomeUnknown
        }
        prepared = nil
        loaded = nil
    }

    func readSource(_ reference: WorkflowSourceReference) async -> WorkflowProviderSource {
        guard loaded?.references.contains(reference) == true else {
            return .init(label: reference.title, state: .unknown("请先刷新工作流来源。"))
        }
        return await client.workflowSource(projectID: selector.project_id, reference: reference)
    }
}
