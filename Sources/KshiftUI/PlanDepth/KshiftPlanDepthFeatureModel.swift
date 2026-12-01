import Foundation
import KshiftPresentation
import Observation

public enum KshiftPlanDepthPhase: Equatable, Sendable {
    case idle
    case loading
    case loaded
    case failed(String)
}

@MainActor
@Observable
public final class KshiftPlanDepthFeatureModel {
    public private(set) var phase: KshiftPlanDepthPhase = .idle
    public private(set) var snapshot: KshiftPlanDepthSnapshot?
    public private(set) var presentation: KshiftPlanDepthPresentation?
    public private(set) var report: KshiftWorkReport?
    public private(set) var reportPresentation: KshiftReportPresentation?
    public private(set) var pendingTaskID: UUID?
    public private(set) var predictions: [UUID: KshiftTaskPrediction.Outcome] = [:]
    public private(set) var predictionAsOfDate: String?
    public private(set) var isReporting = false
    public private(set) var exportStatus: String?
    public var selectedMode: KshiftPlanDepthViewMode = .board
    public var filter = KshiftPlanDepthFilter() {
        didSet { rebuildPresentation() }
    }
    public var reportRange: KshiftReportRange {
        didSet { report = nil; reportPresentation = nil; exportStatus = nil }
    }
    public var rollbackCandidate: KshiftPlanHistoryEntry?

    public private(set) var viewerRole: KshiftPlanRole

    @ObservationIgnored private let boundary: any KshiftPlanDepthBoundary
    @ObservationIgnored private let capabilities: any KshiftPlatformCapabilities
    @ObservationIgnored private let projectID: UUID
    @ObservationIgnored private let mapper: KshiftPlanDepthPresentationMapper

    public init(
        boundary: any KshiftPlanDepthBoundary,
        capabilities: any KshiftPlatformCapabilities,
        projectID: UUID = KshiftPlanSampleData.projectID,
        viewerRole: KshiftPlanRole = .admin,
        locale: Locale = .current,
        timeZone: TimeZone = .current
    ) {
        self.boundary = boundary
        self.capabilities = capabilities
        self.projectID = projectID
        self.viewerRole = viewerRole
        mapper = KshiftPlanDepthPresentationMapper(locale: locale, timeZone: timeZone)

        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: .now)
        reportRange = KshiftReportRange(
            startsOn: calendar.date(byAdding: .day, value: -3, to: today)!,
            endsOn: calendar.date(byAdding: .day, value: 7, to: today)!
        )
    }

    public func loadIfNeeded() async {
        guard phase == .idle || isFailure else { return }
        await load()
    }

    public func load() async {
        phase = .loading
        exportStatus = nil
        do {
            let session = try await boundary.fetchPlanDepth(projectID: projectID)
            viewerRole = session.viewerRole
            apply(session.snapshot)
            phase = .loaded
        } catch {
            phase = .failed(errorMessage(error))
        }
    }

    public func previewLinked(taskID: UUID, startsOn: Date, dueOn: Date) async throws -> KshiftLinkedPreview {
        guard pendingTaskID == nil, let snapshot, viewerRole.canWrite else {
            throw KshiftPlanDepthError.unavailable
        }
        pendingTaskID = taskID
        defer { pendingTaskID = nil }
        return try await boundary.previewLinkedReschedule(
            projectID: projectID, rootTaskID: taskID, expectedRevision: snapshot.revision,
            startsOn: startsOn, dueOn: dueOn
        )
    }

    public func confirmLinked(_ preview: KshiftLinkedPreview, reason: String, commandID: UUID) async throws {
        guard pendingTaskID == nil else { throw KshiftPlanDepthError.unavailable }
        pendingTaskID = preview.rootTaskID
        defer { pendingTaskID = nil }
        let committed = try await boundary.executeLinkedReschedule(preview, reason: reason, commandID: commandID)
        // Reload is separate from the confirmed write: a read failure must not prompt a second command.
        await load()
        #if DEBUG
        recordLiveSchedule(reason: reason, operation: "linked", revision: committed.committedRevision,
                           ids: committed.changes.map(\.taskID), commandID: commandID)
        #endif
        capabilities.perform(.success)
    }

    #if DEBUG
    func recordLiveStalePreview(reason: String, preview: KshiftLinkedPreview, commandID: UUID) {
        let environment = ProcessInfo.processInfo.environment
        guard reason == environment["KSHIFT_R3_LIVE_REASON"],
              let path = environment["KSHIFT_R3_LIVE_RECEIPT"], !path.isEmpty,
              phase == .loaded, let snapshot, snapshot.revision > preview.sourceRevision else { return }
        let result: [String: Any] = ["command_id": commandID.uuidString.lowercased(),
                                     "code": "conflict", "preview_revision": preview.sourceRevision,
                                     "refreshed_revision": snapshot.revision]
        do {
            try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
                .write(to: path.hasPrefix("/") ? URL(fileURLWithPath: path)
                    : FileManager.default.temporaryDirectory.appendingPathComponent(path), options: .atomic)
        } catch { print("Cannot record R3 GUI conflict: \(error.localizedDescription)") }
    }

    /// Record only the opt-in synthetic fixture, never its confirmation token or task notes.
    private func recordLiveSchedule(reason: String, operation: String, revision: UInt64, ids: [UUID], commandID: UUID? = nil) {
        let environment = ProcessInfo.processInfo.environment
        guard reason == environment["KSHIFT_R3_LIVE_REASON"],
              let name = environment["KSHIFT_R3_LIVE_RECEIPT"], !name.isEmpty,
              phase == .loaded, let snapshot, snapshot.revision == revision else { return }
        let selected = Set(ids)
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        // The Swift FFI adapter represents wire civil dates at local midnight.
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        let rows: [[String: Any]] = snapshot.tasks.filter { selected.contains($0.id) }.map { task in
            ["id": task.id.uuidString.lowercased(), "title": task.title,
             "starts_on": formatter.string(from: task.startsOn), "due_on": formatter.string(from: task.dueOn),
             "status": task.status.rawValue, "version": task.version]
        }
        let destination = name.hasPrefix("/")
            ? URL(fileURLWithPath: name)
            : FileManager.default.temporaryDirectory.appendingPathComponent(name)
        var data: [String: Any] = ["operation": operation, "project_id": projectID.uuidString.lowercased(),
                                  "revision": revision, "tasks": rows]
        if let commandID { data["command_id"] = commandID.uuidString.lowercased() }
        do {
            try JSONSerialization.data(withJSONObject: data, options: [.sortedKeys, .prettyPrinted])
                .write(to: destination, options: .atomic)
        } catch {
            print("R3 live GUI receipt could not be saved: \(error.localizedDescription)")
        }
    }
    #endif

    public func refreshPredictions(taskIDs: [UUID]) async {
        guard let revision = snapshot?.revision, !taskIDs.isEmpty else { return }
        var results: [UUID: KshiftTaskPrediction.Outcome] = [:]
        var asOf: String?
        var algorithm: String?
        do {
            for offset in stride(from: 0, to: taskIDs.count, by: 50) {
                let batch = Array(taskIDs[offset..<min(offset + 50, taskIDs.count)])
                let read = try await boundary.fetchPredictions(projectID: projectID, expectedRevision: revision, taskIDs: batch)
                guard read.sourceRevision == revision, asOf == nil || asOf == read.asOfDate,
                    algorithm == nil || algorithm == read.algorithmVersion else { return }
                asOf = read.asOfDate
                algorithm = read.algorithmVersion
                for row in read.predictions { results[row.taskID] = row.outcome }
            }
            guard !Task.isCancelled, snapshot?.revision == revision else { return }
            if predictionAsOfDate != asOf { predictions = [:] }
            predictionAsOfDate = asOf
            predictions.merge(results) { _, fresh in fresh }
        } catch {
            guard !Task.isCancelled, snapshot?.revision == revision else { return }
            for id in taskIDs { predictions[id] = nil }
        }
    }

    public func schedulingError(_ error: Error) -> String {
        if let error = error as? KshiftPlanDepthError {
            switch error {
            case .revisionConflict, .versionConflict: return "项目或预览已变化。请刷新后重新预览并确认。"
            case .invalidSchedule: return "无法联动：须整段平移，所有受影响任务须有起止日期，最多 50 个任务。"
            default: break
            }
        }
        return errorMessage(error)
    }

    public func toggle(_ task: KshiftPlanTaskPresentation) async {
        guard pendingTaskID == nil, let snapshot else { return }
        let nextStatus: KshiftPlanTaskStatus = task.isCompleted ? .todo : .done
        pendingTaskID = task.id
        defer { pendingTaskID = nil }
        do {
            let updated = try await boundary.execute(
                projectID: projectID,
                .setTaskStatus(
                    taskID: task.id,
                    status: nextStatus,
                    expectedTaskVersion: currentTaskVersion(id: task.id) ?? 1,
                    expectedRevision: snapshot.revision
                )
            )
            apply(updated)
            phase = .loaded
            capabilities.perform(nextStatus == .done ? .success : .selection)
        } catch {
            phase = .failed(errorMessage(error))
            capabilities.perform(.error)
        }
    }

    @discardableResult
    public func reschedule(
        taskID: UUID,
        startsOn: Date,
        dueOn: Date,
        reason: String
    ) async -> Bool {
        guard pendingTaskID == nil, let snapshot else { return false }
        pendingTaskID = taskID
        defer { pendingTaskID = nil }
        do {
            let updated = try await boundary.execute(
                projectID: projectID,
                .rescheduleTask(
                    taskID: taskID,
                    startsOn: startsOn,
                    dueOn: dueOn,
                    reason: reason,
                    expectedTaskVersion: currentTaskVersion(id: taskID) ?? 1,
                    expectedRevision: snapshot.revision
                )
            )
            apply(updated)
            phase = .loaded
            #if DEBUG
            recordLiveSchedule(reason: reason, operation: "single", revision: updated.revision, ids: [taskID])
            #endif
            capabilities.perform(.success)
            return true
        } catch {
            phase = .failed(errorMessage(error))
            capabilities.perform(.error)
            return false
        }
    }

    public func requestRollback(to revision: UInt64) {
        guard viewerRole.canRollback else { return }
        rollbackCandidate = snapshot?.history.first(where: { $0.revision == revision })
    }

    public func confirmRollback() async {
        guard let candidate = rollbackCandidate, let snapshot else { return }
        rollbackCandidate = nil
        do {
            let updated = try await boundary.execute(
                projectID: projectID,
                .rollback(
                    targetRevision: candidate.revision,
                    reason: "恢复版本 r\(candidate.revision)",
                    expectedRevision: snapshot.revision
                )
            )
            apply(updated)
            phase = .loaded
            capabilities.perform(.success)
        } catch {
            phase = .failed(errorMessage(error))
            capabilities.perform(.error)
        }
    }

    public func cancelRollback() {
        rollbackCandidate = nil
    }

    public func makeReport() async {
        guard !isReporting else { return }
        isReporting = true
        defer { isReporting = false }
        do {
            let report = try await boundary.fetchReport(projectID: projectID, range: reportRange)
            self.report = report
            reportPresentation = mapper.makeReportPresentation(report)
            exportStatus = nil
            phase = .loaded
        } catch {
            phase = .failed(errorMessage(error))
        }
    }

    public func printReport() async {
        guard let reportPresentation else { return }
        let completed = await capabilities.printHTML(reportPresentation.html, jobName: "Kshift 工作报告")
        exportStatus = completed ? "打印面板已关闭。" : "无法打开打印面板。"
    }

    public func exportReportImage() async {
        guard let report else { return }
        guard let data = KshiftReportExporter.renderPNG(report: report) else {
            exportStatus = "无法生成报告图片。"
            return
        }
        let completed = await capabilities.exportImage(
            data,
            suggestedFilename: "kshift-report-r\(report.sourceRevision).png"
        )
        exportStatus = completed ? "报告图片已导出。" : "已取消图片导出。"
    }

    public func dismissError() {
        phase = .loaded
    }

    private var isFailure: Bool {
        if case .failed = phase { true } else { false }
    }

    private func apply(_ snapshot: KshiftPlanDepthSnapshot) {
        if self.snapshot?.revision != snapshot.revision {
            predictions = [:]
            predictionAsOfDate = nil
        }
        self.snapshot = snapshot
        rebuildPresentation()
    }

    private func rebuildPresentation() {
        guard let snapshot else {
            presentation = nil
            return
        }
        presentation = mapper.makePresentation(
            snapshot: snapshot,
            filter: filter,
            viewerRole: viewerRole
        )
    }

    private func currentTaskVersion(id: UUID) -> UInt64? {
        snapshot?.tasks.first(where: { $0.id == id })?.version
    }

    private func errorMessage(_ error: Error) -> String {
        guard let error = error as? KshiftPlanDepthError else {
            return "无法读取计划深度。请稍后重试。"
        }
        switch error {
        case .legacyCommandRecovery:
            return "升级前的请求可能已经保存。请刷新并核对任务排期和改期历史，再决定是否提交新的改期。"
        case .schedulingUnsupported:
            return "当前服务不支持此排期功能。不会改用单任务保存。"
        case .unavailable:
            return "共享服务不可用。请检查内网连接。"
        case .unauthorized:
            return "当前账号无权执行此操作。"
        case .notFound:
            return "找不到当前项目或任务。"
        case let .revisionConflict(currentRevision):
            return "项目已更新到 r\(currentRevision)。请刷新后重试。"
        case let .versionConflict(currentVersion):
            return "任务已更新到版本 \(currentVersion)。请刷新后重试。"
        case .dependencyCycle:
            return "任务依赖形成循环。请调整依赖。"
        case .rollbackUnavailable:
            return "目标版本不在回退窗口内。"
        case .invalidAttachment:
            return "附件类型或大小不符合规则。"
        case .invalidSchedule:
            return "改期日期或原因无效。请检查后重试。"
        case .invalidResponse:
            return "共享服务返回了无法识别的数据。"
        case .released:
            return "客户端已释放。请重新打开页面。"
        }
    }
}
