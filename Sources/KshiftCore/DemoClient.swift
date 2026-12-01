import Foundation
import KshiftPresentation

/// Deterministic local data for Debug builds, previews, and UI evidence.
///
/// The production app uses `RustClient`. This client keeps the shared UI
/// runnable without a server while the authentication and project-selection
/// flow is not part of the R2 slice.
public struct DemoGitHubOperationScenario: Sendable {
    public var followUpStates: [GitHubWriteOperationState]
    public var errorClass: GitHubWriteErrorClass?
    public var retryable: Bool

    public init(
        followUpStates: [GitHubWriteOperationState] = [.confirmed],
        errorClass: GitHubWriteErrorClass? = nil,
        retryable: Bool = false
    ) {
        self.followUpStates = followUpStates
        self.errorClass = errorClass
        self.retryable = retryable
    }
}

public actor DemoKshiftClient:
    KshiftClientProtocol,
    KshiftGitHubWriteBoundary
{
    public nonisolated let actorID: String

    private var projects: [ProjectSummary]
    private var snapshots: [String: ProjectSnapshot]
    private var githubOperations: [String: GitHubWriteOperation] = [:]
    private var githubOperationFollowUps: [String: [GitHubWriteOperationState]] = [:]
    private let githubOperationScenarios: [DemoGitHubOperationScenario]
    private var githubOperationScenarioIndex = 0

    public init(
        actorID: String = "person-mia",
        githubOperationScenarios: [DemoGitHubOperationScenario] = []
    ) {
        self.actorID = actorID
        self.githubOperationScenarios = githubOperationScenarios
        let state = Self.makeState()
        self.projects = state.projects
        self.snapshots = state.snapshots
    }

    public func projects() async throws -> [ProjectSummary] {
        projects
    }

    public func createProject(name: String, timeZone: String) async throws -> ProjectSummary {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw KshiftClientError.invalidResponse("项目名称不能为空。")
        }
        guard TimeZone(identifier: timeZone) != nil else {
            throw KshiftClientError.invalidResponse("项目时区无效。")
        }

        let id = "project-\(UUID().uuidString.lowercased())"
        let people = snapshots.values.first?.people ?? []
        let project = ProjectSummary(
            id: id,
            name: trimmedName,
            code: Self.projectCode(from: trimmedName),
            colorHex: "#5E5CE6",
            timeZone: timeZone,
            memberIDs: people.map(\.id),
            revision: 1
        )
        projects.append(project)
        snapshots[id] = ProjectSnapshot(
            project: project,
            people: people,
            tasks: [],
            audit: []
        )
        return project
    }

    public func registerGitHubImportedProject(_ project: ProjectSummary) async {
        if !projects.contains(where: { $0.id == project.id }) {
            projects.append(project)
        }
        if snapshots[project.id] == nil {
            snapshots[project.id] = ProjectSnapshot(
                project: project,
                people: snapshots.values.first?.people ?? [],
                tasks: [],
                audit: []
            )
        }
    }

    public func snapshot(projectID: String) async throws -> ProjectSnapshot {
        guard let snapshot = snapshots[projectID] else {
            throw KshiftClientError.invalidResponse("项目不存在：\(projectID)")
        }
        return snapshot
    }

    public func execute(
        projectID: String,
        envelope: CommandEnvelope
    ) async throws -> CommandResponse {
        guard var snapshot = snapshots[projectID] else {
            throw KshiftClientError.invalidResponse("项目不存在：\(projectID)")
        }

        let nextRevision = snapshot.project.revision + 1
        let affected: [String]
        switch envelope.command {
        case let .create(command):
            let task = TaskItem(
                id: "task-\(UUID().uuidString.lowercased())",
                projectID: projectID,
                title: command.title,
                notes: command.notes,
                status: command.status,
                priority: command.priority,
                assigneeIDs: command.assigneeIDs,
                dueDate: command.dueDate,
                startsOn: command.startDate,
                tags: command.tags,
                parentID: command.parentTaskID,
                dependencyTaskIDs: command.dependencyTaskIDs,
                position: command.position ?? 1_024,
                version: 1,
                updatedAt: Self.timestamp,
                updatedBy: envelope.actorID,
                history: []
            )
            snapshot = replacing(snapshot, tasks: snapshot.tasks + [task], revision: nextRevision)
            affected = [task.id]
        case let .update(command):
            let tasks = snapshot.tasks.map { task in
                guard task.id == command.taskID else { return task }
                return TaskItem(
                    id: task.id,
                    projectID: task.projectID,
                    title: command.title,
                    notes: command.notes,
                    status: command.status,
                    priority: command.priority,
                    assigneeIDs: command.assigneeIDs,
                    dueDate: command.dueDate,
                    startsOn: command.startDate,
                    tags: command.tags ?? task.tags,
                    parentID: command.parentTaskID ?? task.parentID,
                    dependencyTaskIDs: command.dependencyTaskIDs ?? task.dependencyTaskIDs,
                    position: command.position,
                    version: task.version + 1,
                    updatedAt: Self.timestamp,
                    updatedBy: envelope.actorID,
                    history: task.history
                )
            }
            snapshot = replacing(snapshot, tasks: tasks, revision: nextRevision)
            affected = [command.taskID]
        case let .delete(taskID, _):
            snapshot = replacing(
                snapshot,
                tasks: snapshot.tasks.filter { $0.id != taskID },
                revision: nextRevision
            )
            affected = [taskID]
        case let .move(command):
            let tasks = snapshot.tasks.map { task in
                guard task.id == command.taskID else { return task }
                return TaskItem(
                    id: task.id,
                    projectID: task.projectID,
                    title: task.title,
                    notes: task.notes,
                    status: task.status,
                    priority: task.priority,
                    assigneeIDs: command.assigneeIDs,
                    dueDate: command.dueDate,
                    startsOn: command.startDate,
                    tags: task.tags,
                    parentID: task.parentID,
                    dependencyTaskIDs: task.dependencyTaskIDs,
                    position: command.position,
                    version: task.version + 1,
                    updatedAt: Self.timestamp,
                    updatedBy: envelope.actorID,
                    history: task.history
                )
            }
            snapshot = replacing(snapshot, tasks: tasks, revision: nextRevision)
            affected = [command.taskID]
        case let .reassign(ref, assigneeIDs):
            let tasks = snapshot.tasks.map { task in
                guard task.id == ref.taskID else { return task }
                return TaskItem(
                    id: task.id,
                    projectID: task.projectID,
                    title: task.title,
                    notes: task.notes,
                    status: task.status,
                    priority: task.priority,
                    assigneeIDs: assigneeIDs,
                    dueDate: task.dueDate,
                    startsOn: task.startsOn,
                    tags: task.tags,
                    parentID: task.parentID,
                    dependencyTaskIDs: task.dependencyTaskIDs,
                    position: task.position,
                    version: task.version + 1,
                    updatedAt: Self.timestamp,
                    updatedBy: envelope.actorID,
                    history: task.history
                )
            }
            snapshot = replacing(snapshot, tasks: tasks, revision: nextRevision)
            affected = [ref.taskID]
        case let .setStatus(command):
            let items = Dictionary(uniqueKeysWithValues: command.items.map { ($0.taskID, $0.expectedTaskVersion) })
            let tasks = snapshot.tasks.map { task in
                guard items[task.id] != nil else { return task }
                return TaskItem(
                    id: task.id,
                    projectID: task.projectID,
                    title: task.title,
                    notes: task.notes,
                    status: command.status,
                    priority: task.priority,
                    assigneeIDs: task.assigneeIDs,
                    dueDate: task.dueDate,
                    startsOn: task.startsOn,
                    tags: task.tags,
                    parentID: task.parentID,
                    dependencyTaskIDs: task.dependencyTaskIDs,
                    position: task.position,
                    version: task.version + 1,
                    updatedAt: Self.timestamp,
                    updatedBy: envelope.actorID,
                    history: task.history
                )
            }
            snapshot = replacing(snapshot, tasks: tasks, revision: nextRevision)
            affected = command.items.map(\.taskID)
        }

        snapshots[projectID] = snapshot
        if let index = projects.firstIndex(where: { $0.id == projectID }) {
            projects[index] = snapshot.project
        }
        return CommandResponse(
            ok: true,
            requestID: envelope.requestID,
            snapshot: snapshot,
            affectedTaskIDs: affected,
            error: nil
        )
    }

    private func replacing(
        _ snapshot: ProjectSnapshot,
        tasks: [TaskItem],
        revision: UInt64
    ) -> ProjectSnapshot {
        let project = ProjectSummary(
            id: snapshot.project.id,
            name: snapshot.project.name,
            code: snapshot.project.code,
            colorHex: snapshot.project.colorHex,
            timeZone: snapshot.project.timeZone,
            memberIDs: snapshot.project.memberIDs,
            revision: revision
        )
        return ProjectSnapshot(
            project: project,
            people: snapshot.people,
            tasks: tasks,
            audit: snapshot.audit
        )
    }

    private static let timestamp = "2026-11-13T02:00:00Z"

    private static func projectCode(from name: String) -> String {
        let code = String(name.uppercased().filter { $0.isLetter || $0.isNumber }.prefix(8))
        return code.isEmpty ? "PROJECT" : code
    }

    private static func makeState() -> (projects: [ProjectSummary], snapshots: [String: ProjectSnapshot]) {
        var projectCalendar = Calendar(identifier: .gregorian)
        projectCalendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .gmt
        let today = KshiftDate.isoString(from: .now, calendar: projectCalendar)
        let tomorrow = KshiftDate.isoString(
            from: KshiftDate.addingDays(1, to: .now, calendar: projectCalendar),
            calendar: projectCalendar
        )
        let people = [
            Person(id: "person-mia", name: "Mia Chen", initials: "MC", colorHex: "#0A84FF", role: .editor),
            Person(id: "person-noah", name: "Noah Li", initials: "NL", colorHex: "#30D158", role: .editor),
        ]
        let focus = ProjectSummary(
            id: "project-focus",
            name: "Launch Room",
            code: "FOCUS",
            colorHex: "#0A84FF",
            timeZone: "Asia/Shanghai",
            memberIDs: people.map(\.id),
            revision: 8
        )
        let customer = ProjectSummary(
            id: "project-customer",
            name: "Customer Follow-up",
            code: "CUSTOMER",
            colorHex: "#FF9F0A",
            timeZone: "Asia/Shanghai",
            memberIDs: people.map(\.id),
            revision: 3
        )
        let threeDaysLater = KshiftDate.isoString(
            from: KshiftDate.addingDays(3, to: .now, calendar: projectCalendar),
            calendar: projectCalendar
        )
        let threeDaysEarlier = KshiftDate.isoString(
            from: KshiftDate.addingDays(-3, to: .now, calendar: projectCalendar),
            calendar: projectCalendar
        )
        let yesterday = KshiftDate.isoString(
            from: KshiftDate.addingDays(-1, to: .now, calendar: projectCalendar),
            calendar: projectCalendar
        )
        let focusTasks = [
            task(
                id: "task-launch-brief",
                projectID: focus.id,
                title: "Ship brief",
                priority: .high,
                date: today,
                startsOn: today,
                notes: """
                ## 发布准备

                - 确认舞台与音响
                - 完成最终彩排

                **负责人：** Mia
                """,
                tags: ["launch"]
            ),
            task(id: "task-voiceover", projectID: focus.id, title: "VoiceOver", status: .blocked, assigneeIDs: ["person-noah"], date: today, startsOn: today, position: 2_048, tags: ["review"], parentID: "task-launch-brief", dependencyTaskIDs: ["task-schedule"]),
            task(id: "task-done", projectID: focus.id, title: "Done item", status: .done, date: today, position: 3_072, tags: ["launch"]),
            task(id: "task-tomorrow", projectID: focus.id, title: "Tomorrow", assigneeIDs: [], date: tomorrow),
            task(id: "task-schedule", projectID: focus.id, title: "Schedule launch window", status: .inProgress, priority: .urgent, date: threeDaysLater, startsOn: today, position: 4_096, tags: ["launch", "schedule"]),
            task(id: "task-review-window", projectID: focus.id, title: "Review window", status: .inProgress, priority: .high, assigneeIDs: ["person-noah"], date: yesterday, startsOn: threeDaysEarlier, position: 5_120, tags: ["review"], parentID: "task-launch-brief"),
        ]
        let customerTasks = [
            task(id: "customer-task", projectID: customer.id, title: "Call customer", date: today),
        ]
        // Shared by the demo apps so both platforms can verify the same audit snapshot.
        let focusAudit = [
            ProjectAuditEntry(
                id: "demo-audit-create-brief", revision: 7, action: "create_task",
                summary: "创建任务 Ship brief", taskID: "task-launch-brief",
                actorID: "person-mia", occurredAt: "2026-01-19T08:00:00Z"
            ),
            ProjectAuditEntry(
                id: "demo-audit-update-brief", revision: 8, action: "update_task",
                summary: "更新任务 Ship brief", taskID: "task-launch-brief",
                actorID: "person-noah", occurredAt: "2026-01-19T09:30:00Z"
            ),
        ]
        return (
            [focus, customer],
            [
                focus.id: ProjectSnapshot(project: focus, people: people, tasks: focusTasks, audit: focusAudit),
                customer.id: ProjectSnapshot(project: customer, people: people, tasks: customerTasks, audit: []),
            ]
        )
    }

    private static func task(
        id: String,
        projectID: String,
        title: String,
        status: TaskStatus = .todo,
        priority: TaskPriority = .medium,
        assigneeIDs: [String] = ["person-mia"],
        date: String,
        startsOn: String? = nil,
        position: Int64 = 1_024,
        notes: String = "",
        tags: [String] = [],
        parentID: String? = nil,
        dependencyTaskIDs: [String] = []
    ) -> TaskItem {
        TaskItem(
            id: id,
            projectID: projectID,
            title: title,
            notes: notes,
            status: status,
            priority: priority,
            assigneeIDs: assigneeIDs,
            dueDate: date,
            startsOn: startsOn,
            tags: tags,
            parentID: parentID,
            dependencyTaskIDs: dependencyTaskIDs,
            position: position,
            version: 1,
            updatedAt: timestamp,
            updatedBy: "person-mia",
            history: []
        )
    }
}

extension DemoKshiftClient {
    public func submitGitHubMutation(
        _ submission: GitHubWriteSubmission
    ) async throws -> GitHubWriteOperation {
        if let message = submission.mutation.validationMessage {
            throw GitHubWriteBoundaryError.invalidArgument(message)
        }
        guard !submission.projectID.isEmpty, !submission.bindingID.isEmpty else {
            throw GitHubWriteBoundaryError.invalidArgument("项目和仓库 binding 不能为空。")
        }
        let scenario = nextGitHubScenario()
        let operationID = UUID().uuidString.lowercased()
        let now = ISO8601DateFormatter().string(from: Date())
        let operation = GitHubWriteOperation(
            operationID: operationID,
            commandID: submission.commandID,
            projectID: submission.projectID,
            bindingID: submission.bindingID,
            kind: submission.mutation.kind,
            state: .pending,
            targetObjectID: submission.mutation.targetObjectID,
            expectedProjectionRevision: submission.expectedProjectionRevision,
            expectedSourceVersion: submission.mutation.expectedSourceVersion,
            requestSummary: demoSummary(for: submission.mutation),
            attemptCount: 0,
            retryable: scenario.retryable,
            requiresReconciliation: false,
            errorClass: nil,
            errorMessage: nil,
            result: nil,
            createdAt: now,
            updatedAt: now,
            completedAt: nil,
            githubActorID: 9001,
            githubActorLogin: "octocat"
        )
        githubOperations[operationID] = operation
        githubOperationFollowUps[operationID] = scenario.followUpStates
        return operation
    }

    public func getGitHubOperation(
        projectID: String,
        operationID: String
    ) async throws -> GitHubWriteOperation {
        guard var operation = githubOperations[operationID], operation.projectID == projectID else {
            throw GitHubWriteBoundaryError.notFound("GitHub operation 不存在。")
        }
        if operation.state == .pending,
           var followUps = githubOperationFollowUps[operationID],
           !followUps.isEmpty {
            let next = followUps.removeFirst()
            githubOperationFollowUps[operationID] = followUps
            operation = applyDemoState(next, to: operation)
            githubOperations[operationID] = operation
        }
        return operation
    }

    public func listGitHubOperations(
        projectID: String,
        bindingID: String?,
        pageSize: UInt32,
        pageToken: String?
    ) async throws -> GitHubWriteOperationPage {
        let offset = Int(pageToken ?? "0") ?? 0
        let limit = Int(pageSize == 0 ? 50 : min(pageSize, 100))
        let values = githubOperations.values
            .filter { $0.projectID == projectID }
            .filter { bindingID == nil || $0.bindingID == bindingID }
            .sorted { ($0.updatedAt ?? "") > ($1.updatedAt ?? "") }
        let page = Array(values.dropFirst(offset).prefix(limit))
        let next = offset + page.count < values.count ? String(offset + page.count) : nil
        return GitHubWriteOperationPage(operations: page, nextPageToken: next)
    }

    public func reconcileGitHubOperation(
        projectID: String,
        operationID: String
    ) async throws -> GitHubWriteOperation {
        guard var operation = githubOperations[operationID],
              operation.projectID == projectID,
              operation.state == .unknown else {
            throw GitHubWriteBoundaryError.conflict("只有 unknown operation 可以 reconcile。")
        }
        operation.state = .pending
        operation.requiresReconciliation = true
        operation.errorMessage = "正在只读核对 GitHub 状态。"
        operation.updatedAt = ISO8601DateFormatter().string(from: Date())
        githubOperations[operationID] = operation
        githubOperationFollowUps[operationID] = [.confirmed]
        return operation
    }

    public func retryGitHubOperation(
        projectID: String,
        operationID: String
    ) async throws -> GitHubWriteOperation {
        guard var operation = githubOperations[operationID],
              operation.projectID == projectID,
              operation.state == .failed,
              operation.retryable else {
            throw GitHubWriteBoundaryError.conflict("该 operation 不允许 retry。")
        }
        operation.state = .pending
        operation.retryable = false
        operation.errorClass = nil
        operation.errorMessage = nil
        operation.updatedAt = ISO8601DateFormatter().string(from: Date())
        githubOperations[operationID] = operation
        githubOperationFollowUps[operationID] = [.confirmed]
        return operation
    }

    public func abandonGitHubOperation(
        projectID: String,
        operationID: String,
        reason: String
    ) async throws -> GitHubWriteOperation {
        guard var operation = githubOperations[operationID],
              operation.projectID == projectID,
              operation.state == .unknown || operation.state == .failed else {
            throw GitHubWriteBoundaryError.conflict("只有 unknown 或 failed operation 可以 abandon。")
        }
        guard !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw GitHubWriteBoundaryError.invalidArgument("人工解决说明不能为空。")
        }
        operation.state = .failed
        operation.requiresReconciliation = false
        operation.retryable = false
        operation.errorClass = .abandoned
        operation.errorMessage = "已由用户人工结束。"
        operation.completedAt = ISO8601DateFormatter().string(from: Date())
        operation.updatedAt = operation.completedAt
        githubOperations[operationID] = operation
        githubOperationFollowUps[operationID] = []
        return operation
    }

    private func nextGitHubScenario() -> DemoGitHubOperationScenario {
        guard !githubOperationScenarios.isEmpty else {
            return DemoGitHubOperationScenario()
        }
        let scenario = githubOperationScenarios[
            min(githubOperationScenarioIndex, githubOperationScenarios.count - 1)
        ]
        githubOperationScenarioIndex += 1
        return scenario
    }

    private func applyDemoState(
        _ state: GitHubWriteOperationState,
        to original: GitHubWriteOperation
    ) -> GitHubWriteOperation {
        var operation = original
        let now = ISO8601DateFormatter().string(from: Date())
        operation.state = state
        operation.updatedAt = now
        switch state {
        case .pending:
            operation.requiresReconciliation = false
        case .confirmed:
            operation.requiresReconciliation = false
            operation.retryable = false
            operation.errorClass = nil
            operation.errorMessage = nil
            operation.completedAt = now
            operation.result = GitHubWriteOperationResult(
                externalObjectID: "I_demo_230",
                externalNumber: 230,
                sourceURL: "https://github.com/wyz541/Kshift/issues/230",
                sourceVersion: "demo-write-v1",
                summary: .object(["title": .string(original.requestSummary["title"]?.stringValue ?? "GitHub write")]),
                responseSHA256: String(repeating: "a", count: 64)
            )
        case .failed:
            operation.requiresReconciliation = false
            operation.retryable = original.retryable
            operation.errorClass = original.errorClass ?? .permissionDenied
            operation.errorMessage = "GitHub 拒绝写入；请检查权限或来源版本。"
            operation.completedAt = now
        case .unknown:
            operation.requiresReconciliation = true
            operation.retryable = false
            operation.errorClass = .ambiguous
            operation.errorMessage = "请求可能已到达 GitHub，但结果无法确认。"
            operation.completedAt = nil
        }
        return operation
    }

    private func demoSummary(for mutation: GitHubWriteMutation) -> GitHubJSONValue {
        var values: [String: GitHubJSONValue] = [
            "kind": .string(mutation.kind.rawValue),
            "summary": .string(mutation.summary),
        ]
        if let title = mutation.title {
            values["title"] = .string(title)
        }
        if let target = mutation.targetObjectID {
            values["target_object_id"] = .string(target)
        }
        return .object(values)
    }
}

public enum KshiftClientFactory {
    private static func demoGitHubScenarios(
        _ environment: [String: String]
    ) -> [DemoGitHubOperationScenario] {
        switch environment["KSHIFT_GITHUB_WRITE_SCENARIO"] {
        case "confirmed":
            [DemoGitHubOperationScenario(followUpStates: [.confirmed])]
        case "failed":
            [DemoGitHubOperationScenario(
                followUpStates: [.failed],
                errorClass: .permissionDenied,
                retryable: true
            )]
        case "unknown":
            [DemoGitHubOperationScenario(
                followUpStates: [.unknown],
                errorClass: .ambiguous
            )]
        case "pending":
            [DemoGitHubOperationScenario(followUpStates: [])]
        default:
            []
        }
    }

    public static func makeDefault(
        actorID: String? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> any KshiftClientProtocol {
        let resolvedActorID = actorID ?? environment["KSHIFT_ACTOR_ID"] ?? "person-mia"
        if environment["KSHIFT_DEMO_MODE"] == "1", environment["KSHIFT_USE_FFI"] != "1" {
            return DemoKshiftClient(
                actorID: resolvedActorID,
                githubOperationScenarios: demoGitHubScenarios(environment)
            )
        }
        return RustClient(actorID: resolvedActorID, environment: environment)
    }
}

extension DemoKshiftClient: WorkItemProjectionProviding {
    private static let githubFixtureUpdatedAt: Date = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar.date(
            from: DateComponents(year: 2026, month: 12, day: 6, hour: 13, minute: 46)
        ) ?? .distantPast
    }()

    public func workItemProjection(projectID: String) async throws -> WorkItemExternalProjection {
        guard projectID == projects.first?.id else {
            return WorkItemExternalProjection()
        }
        return Self.githubFixture(projectID: projectID)
    }

    private static func githubFixture(projectID: String) -> WorkItemExternalProjection {
        func payload(
            _ objectID: String,
            kind: WorkItemKind,
            title: String,
            summary: String,
            status: WorkItemStatus,
            priority: WorkItemPriority = .none,
            labels: [String] = [],
            dueDate: String? = nil,
            number: Int? = nil,
            author: String? = "wyz541",
            branch: String? = nil,
            sha: String? = nil,
            review: WorkItemReviewState = .none,
            checks: WorkItemCheckState = .none,
            freshness: WorkItemFreshness = .fresh,
            rawState: String? = nil
        ) -> WorkItem {
            let workItemID = WorkItemID(
                projectID: projectID,
                provider: .github,
                kind: kind,
                objectID: objectID
            )
            let webPath = switch kind {
            case .issue: "issues/\(number ?? 0)"
            case .pullRequest: "pull/\(number ?? 0)"
            case .discussion: "discussions/\(number ?? 0)"
            case .commit: "commit/\(sha ?? objectID)"
            default: ""
            }
            return WorkItem(
                id: workItemID,
                kind: kind,
                title: title,
                summary: summary,
                status: status,
                priority: priority,
                assigneeIDs: number == 227 ? ["person-mia"] : [],
                labels: labels,
                startDate: nil,
                dueDate: dueDate,
                position: Int64(number ?? 10_000),
                updatedAt: githubFixtureUpdatedAt,
                source: WorkItemSource(
                    provider: .github,
                    displayName: "wyz541/Kshift",
                    bindingID: "demo-github-binding",
                    objectID: "projection-\(objectID)",
                    externalObjectID: objectID,
                    webURL: webPath.isEmpty ? nil : "https://github.com/wyz541/Kshift/\(webPath)",
                    sourceVersion: "demo-source-v1",
                    externalUpdatedAt: githubFixtureUpdatedAt,
                    lastSyncedAt: githubFixtureUpdatedAt.addingTimeInterval(120),
                    freshness: freshness,
                    isTruncated: false,
                    visibility: .visible,
                    metadata: WorkItemSourceMetadata(
                        number: number,
                        authorLogin: author,
                        branch: branch,
                        shortSHA: sha,
                        rawState: rawState,
                        isDraft: false,
                        reviewState: review,
                        checkState: checks
                    )
                )
            )
        }

        let issueParentID = WorkItemID(
            projectID: projectID,
            provider: .github,
            kind: .issue,
            objectID: "issue-224"
        )
        let issue228ID = WorkItemID(
            projectID: projectID,
            provider: .github,
            kind: .issue,
            objectID: "issue-228"
        )
        let items: [WorkItem] = [
            payload(
                "issue-224",
                kind: .issue,
                title: "GitHub 项目操作层",
                summary: "统一项目视图、同步、原文和受控写入。",
                status: .inProgress,
                priority: .high,
                labels: ["feature", "area:client", "area:ui"],
                dueDate: "2026-12-20",
                number: 224,
                author: "wyz541"
            ),
            payload(
                "issue-225",
                kind: .issue,
                title: "确定 GitHub 认证、同步与权限边界",
                summary: "GitHub App、用户授权、轮询对账和事实源决策。",
                status: .done,
                priority: .high,
                labels: ["research"],
                dueDate: "2026-12-01",
                number: 225
            ),
            payload(
                "issue-226",
                kind: .issue,
                title: "项目 Tabs 与 GitHub import",
                summary: "每个 Tab 绑定一个项目，并提供项目切换与导入入口。",
                status: .inProgress,
                priority: .high,
                labels: ["task", "area:ui"],
                dueDate: "2026-12-08",
                number: 226
            ),
            payload(
                "issue-227",
                kind: .issue,
                title: "共享 Work List 与父子事项层级",
                summary: "List、Table、Board、Timeline 复用同一 Work Item。",
                status: .review,
                priority: .high,
                labels: ["task", "area:ui", "needs:evidence"],
                dueDate: "2026-12-10",
                number: 227,
                review: .pending
            ),
            payload(
                "issue-228",
                kind: .issue,
                title: "GitHub 同步与轮询对账",
                summary: "GitHub App 出站轮询、回填、freshness 和 Source 原文。",
                status: .done,
                priority: .high,
                labels: ["task", "area:server"],
                dueDate: "2026-12-03",
                number: 228,
                checks: .passing
            ),
            payload(
                "issue-229",
                kind: .issue,
                title: "原文 Source Reader",
                summary: "多实例 modeless window 与原文字段隔离。",
                status: .todo,
                priority: .medium,
                labels: ["task", "area:macos"],
                dueDate: "2026-12-12",
                number: 229
            ),
            payload(
                "issue-230",
                kind: .issue,
                title: "受控 GitHub 写入",
                summary: "权限交集、幂等、unknown 和审计。",
                status: .blocked,
                priority: .medium,
                labels: ["task", "area:security"],
                dueDate: "2026-11-28",
                number: 230,
                freshness: .fresh
            ),
            payload(
                "issue-231",
                kind: .issue,
                title: "验收 GitHub 项目操作层",
                summary: "端到端验证项目 Tabs、Work List、同步和原文窗口。",
                status: .todo,
                priority: .high,
                labels: ["acceptance"],
                dueDate: "2026-12-24",
                number: 231
            ),
            payload(
                "discussion-211",
                kind: .discussion,
                title: "RFC：Kshift GitHub 项目中枢",
                summary: "围绕终局画像、Tabs、List 和 Source Reader 形成共识。",
                status: .review,
                priority: .medium,
                labels: ["rfc", "discussion"],
                number: 211,
                review: .pending
            ),
            payload(
                "pull-239",
                kind: .pullRequest,
                title: "feat(github): read-only sync and reconciliation",
                summary: "GitHub Issue、PR、Discussion、Commit 和 Check 投影。",
                status: .done,
                priority: .high,
                labels: ["pull-request"],
                number: 239,
                branch: "issue/228-github-sync",
                review: .approved,
                checks: .passing,
                rawState: "merged"
            ),
            payload(
                "commit-dd121bf",
                kind: .commit,
                title: "Merge pull request #234 from issue/225",
                summary: "记录 GitHub 集成事实源和权限边界决策。",
                status: .done,
                priority: .none,
                labels: ["commit"],
                sha: "dd121bf",
                rawState: "included"
            ),
            payload(
                "issue-233",
                kind: .issue,
                title: "历史 Work List 数据待对账",
                summary: "演示 stale 状态不会伪装为 fresh。",
                status: .inProgress,
                priority: .low,
                labels: ["stale"],
                dueDate: "2026-12-05",
                number: 233,
                freshness: .stale
            ),
        ]

        let hierarchyLinks = [225, 226, 227, 228, 229, 230, 231].map { number in
            WorkItemHierarchyLink(
                child: WorkItemID(
                    projectID: projectID,
                    provider: .github,
                    kind: .issue,
                    objectID: "issue-\(number)"
                ),
                parent: issueParentID,
                kind: .nativeSubIssue
            )
        }
        let links: [WorkItemLink] = [
            WorkItemLink(
                source: WorkItemID(projectID: projectID, provider: .github, kind: .discussion, objectID: "discussion-211"),
                target: issueParentID,
                kind: .relatesTo
            ),
            WorkItemLink(
                source: WorkItemID(projectID: projectID, provider: .github, kind: .pullRequest, objectID: "pull-239"),
                target: issue228ID,
                kind: .relatesTo
            ),
            WorkItemLink(
                source: WorkItemID(projectID: projectID, provider: .github, kind: .commit, objectID: "commit-dd121bf"),
                target: issue228ID,
                kind: .relatesTo
            ),
            WorkItemLink(
                source: WorkItemID(projectID: projectID, provider: .github, kind: .issue, objectID: "issue-230"),
                target: WorkItemID(projectID: projectID, provider: .github, kind: .issue, objectID: "issue-229"),
                kind: .blockedBy
            ),
            WorkItemLink(
                source: WorkItemID(projectID: projectID, provider: .github, kind: .issue, objectID: "issue-229"),
                target: WorkItemID(projectID: projectID, provider: .github, kind: .issue, objectID: "issue-230"),
                kind: .blocks
            ),
        ]
        return WorkItemExternalProjection(
            items: items,
            hierarchyLinks: hierarchyLinks,
            links: links,
            githubAccess: .write
        )
    }
}
