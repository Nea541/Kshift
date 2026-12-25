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

private struct DemoWorkspaceState {
    let legacyProjects: [ProjectSummary]
    let allProjects: [ProjectSummary]
    let snapshots: [String: ProjectSnapshot]
    let workspaces: [Workspace]
    let members: [String: [WorkspaceMember]]
    let projectIDs: [String: [String]]
    let users: [WorkspaceUserSummary]
}

public actor DemoKshiftClient:
    KshiftClientProtocol,
    KshiftGitHubWriteBoundary
{
    public nonisolated let actorID: String

    static let personalWorkspaceID = "11111111-1111-4111-8111-111111111111"
    static let teamWorkspaceID = "22222222-2222-4222-8222-222222222222"
    static let memberWorkspaceID = "33333333-3333-4333-8333-333333333333"

    private var legacyProjects: [ProjectSummary]
    private var allProjects: [ProjectSummary]
    private var snapshots: [String: ProjectSnapshot]
    private var workspaces: [Workspace]
    private var workspaceMembers: [String: [WorkspaceMember]]
    private var workspaceProjectIDs: [String: [String]]
    private var appUsers: [WorkspaceUserSummary]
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
        let state = Self.makeState(actorID: actorID)
        self.legacyProjects = state.legacyProjects
        self.allProjects = state.allProjects
        self.snapshots = state.snapshots
        self.workspaces = state.workspaces
        self.workspaceMembers = state.members
        self.workspaceProjectIDs = state.projectIDs
        self.appUsers = state.users
    }

    public func projects() async throws -> [ProjectSummary] {
        legacyProjects
    }

    public func listWorkspaces() async throws -> [Workspace] {
        let visible = workspaces.compactMap { workspace -> Workspace? in
            guard let role = memberRole(actorID, workspaceID: workspace.id) else { return nil }
            var value = workspace
            value.role = role
            return value
        }
        return Self.sortedWorkspaces(visible)
    }

    public func listWorkspaceProjects(workspaceID: String) async throws -> [ProjectSummary] {
        guard workspace(id: workspaceID) != nil,
              let actorRole = memberRole(actorID, workspaceID: workspaceID)
        else {
            throw workspaceFailure(
                code: "permission_denied",
                message: "当前账户无权访问该工作区。",
                workspaceID: workspaceID
            )
        }
        let projectIDs = workspaceProjectIDs[workspaceID] ?? []
        let visible = projectIDs.compactMap { id -> ProjectSummary? in
            guard let project = allProjects.first(where: { $0.id == id }) else { return nil }
            let role: ProjectRole?
            if actorRole == .owner || actorRole == .admin {
                role = project.memberIDs.contains(actorID) ? (project.role ?? .viewer) : nil
            } else {
                guard project.memberIDs.contains(actorID) else { return nil }
                role = project.role
            }
            var value = project
            value.workspaceID = workspaceID
            value.role = role
            value.githubBinding = role == nil ? nil : project.githubBinding
            return value
        }
        return visible
    }

    public func getWorkspaceSnapshot(workspaceID: String) async throws -> WorkspaceSnapshot {
        guard let workspace = workspace(id: workspaceID),
              let actorRole = memberRole(actorID, workspaceID: workspaceID)
        else {
            throw workspaceFailure(
                code: "permission_denied",
                message: "当前账户无权访问该工作区。",
                workspaceID: workspaceID
            )
        }
        var nested = workspace
        nested.role = nil
        let canSeeMembers = actorRole == .owner || actorRole == .admin
        let members = canSeeMembers ? (workspaceMembers[workspaceID] ?? []) : []
        let memberIDs = Set(members.map(\.userID))
        let users = canSeeMembers
            ? appUsers.filter { memberIDs.contains($0.id) }.sorted {
                let order = $0.displayName.localizedCaseInsensitiveCompare($1.displayName)
                if order != .orderedSame { return order == .orderedAscending }
                return $0.id < $1.id
            }
            : []
        return WorkspaceSnapshot(
            schemaVersion: "1",
            workspace: nested,
            actorRole: actorRole,
            users: users,
            members: members,
            generatedAt: Self.timestamp
        )
    }

    public func searchWorkspaceMemberCandidates(
        workspaceID: String,
        query: String,
        limit: UInt32? = nil
    ) async throws -> [WorkspaceMemberCandidate] {
        guard let workspace = workspace(id: workspaceID) else {
            throw workspaceFailure(
                code: "permission_denied",
                message: "当前账户无权访问该工作区。",
                workspaceID: workspaceID
            )
        }
        guard workspace.kind == .team else {
            throw workspaceFailure(
                code: "failed_precondition",
                message: "个人工作区不支持添加成员。",
                workspaceID: workspaceID
            )
        }
        guard let actorRole = memberRole(actorID, workspaceID: workspaceID),
              actorRole == .owner || actorRole == .admin
        else {
            throw workspaceFailure(
                code: "permission_denied",
                message: "只有工作区所有者或管理员可以搜索成员。",
                workspaceID: workspaceID
            )
        }
        let resolvedLimit = limit ?? 20
        guard (1...50).contains(resolvedLimit) else {
            throw workspaceFailure(
                code: "invalid_argument",
                message: "成员搜索 limit 必须在 1 到 50 之间。",
                workspaceID: workspaceID
            )
        }
        let existing = Set((workspaceMembers[workspaceID] ?? []).map(\.userID))
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return appUsers
            .filter { !existing.contains($0.id) }
            .filter { candidate in
                normalizedQuery.isEmpty
                    || candidate.displayName.lowercased().contains(normalizedQuery)
                    || candidate.id.lowercased().contains(normalizedQuery)
            }
            .sorted {
                let order = $0.displayName.localizedCaseInsensitiveCompare($1.displayName)
                if order != .orderedSame { return order == .orderedAscending }
                return $0.id < $1.id
            }
            .prefix(Int(resolvedLimit))
            .map { $0 }
    }

    public func executeWorkspaceCommand(
        _ request: WorkspaceCommandRequest
    ) async throws -> WorkspaceCommandResult {
        switch request.command {
        case let .createWorkspace(name, colorHex):
            return try createWorkspace(
                request: request,
                name: name,
                colorHex: colorHex
            )
        case let .updateWorkspace(name, colorHex):
            return try updateWorkspace(
                request: request,
                name: name,
                colorHex: colorHex
            )
        case let .upsertWorkspaceMember(userID, role):
            return try upsertWorkspaceMember(
                request: request,
                userID: userID,
                role: role
            )
        case let .removeWorkspaceMember(userID):
            return try removeWorkspaceMember(request: request, userID: userID)
        }
    }

    public func createProject(name: String, timeZone: String) async throws -> ProjectSummary {
        let workspace = try requireWorkspace(Self.personalWorkspaceID)
        return try await createProject(
            name: name,
            timeZone: timeZone,
            workspaceID: workspace.id
        )
    }

    public func createProject(
        name: String,
        timeZone: String,
        workspaceID: String
    ) async throws -> ProjectSummary {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw KshiftClientError.invalidResponse("项目名称不能为空。")
        }
        guard TimeZone(identifier: timeZone) != nil else {
            throw KshiftClientError.invalidResponse("项目时区无效。")
        }
        let workspace = try requireWorkspace(workspaceID)
        guard let actorRole = memberRole(actorID, workspaceID: workspaceID),
              workspace.kind == .personal || actorRole == .owner || actorRole == .admin
        else {
            throw workspaceFailure(
                code: "permission_denied",
                message: "只有工作区所有者或管理员可以创建项目。",
                workspaceID: workspaceID
            )
        }

        let id = "project-\(UUID().uuidString.lowercased())"
        let candidatePeople = snapshots.values.flatMap(\.people)
        let project = ProjectSummary(
            id: id,
            name: trimmedName,
            code: Self.projectCode(from: trimmedName),
            colorHex: "#5E5CE6",
            timeZone: timeZone,
            memberIDs: [actorID],
            revision: 1,
            workspaceID: workspaceID,
            role: .admin
        )
        allProjects.append(project)
        if workspaceID == Self.personalWorkspaceID {
            legacyProjects.append(project)
        }
        workspaceProjectIDs[workspaceID, default: []].append(id)
        snapshots[id] = ProjectSnapshot(
            project: project,
            people: scopedPeople(candidatePeople, project: project),
            tasks: [],
            audit: []
        )
        return project
    }

    public func registerGitHubImportedProject(_ project: ProjectSummary) async {
        var mapped = project
        let workspaceID = mapped.workspaceID ?? Self.personalWorkspaceID
        mapped.workspaceID = workspaceID
        if mapped.role == nil {
            mapped.role = .admin
        }
        if let index = allProjects.firstIndex(where: { $0.id == mapped.id }) {
            allProjects[index] = mapped
        } else {
            allProjects.append(mapped)
        }
        if workspaceID == Self.personalWorkspaceID,
           !legacyProjects.contains(where: { $0.id == mapped.id }) {
            legacyProjects.append(mapped)
        }
        if !(workspaceProjectIDs[workspaceID] ?? []).contains(mapped.id) {
            workspaceProjectIDs[workspaceID, default: []].append(mapped.id)
        }
        if let existing = snapshots[mapped.id] {
            snapshots[mapped.id] = ProjectSnapshot(
                project: mapped,
                people: scopedPeople(existing.people, project: mapped),
                tasks: existing.tasks,
                audit: existing.audit
            )
        } else {
            snapshots[mapped.id] = ProjectSnapshot(
                project: mapped,
                people: scopedPeople(snapshots.values.flatMap(\.people), project: mapped),
                tasks: [],
                audit: []
            )
        }
    }

    public func snapshot(projectID: String) async throws -> ProjectSnapshot {
        guard var snapshot = snapshots[projectID],
              let project = allProjects.first(where: { $0.id == projectID })
        else {
            throw KshiftClientError.invalidResponse("项目不存在：\(projectID)")
        }
        if let workspaceID = project.workspaceID {
            guard let actorRole = memberRole(actorID, workspaceID: workspaceID) else {
                throw workspaceFailure(
                    code: "permission_denied",
                    message: "当前账户无权访问该工作区。",
                    workspaceID: workspaceID
                )
            }
            guard project.memberIDs.contains(actorID) else {
                throw workspaceFailure(
                    code: "permission_denied",
                    message: actorRole == .owner || actorRole == .admin
                        ? "工作区所有者或管理员未加入项目时只能查看项目元数据。"
                        : "当前账户不是项目成员。",
                    workspaceID: workspaceID
                )
            }
        }
        snapshot = ProjectSnapshot(
            project: project,
            people: scopedPeople(snapshot.people, project: project),
            tasks: snapshot.tasks,
            audit: snapshot.audit
        )
        return snapshot
    }

    private func workspaceMemberIDs(_ workspaceID: String?) -> Set<String> {
        guard let workspaceID else { return [] }
        return Set((workspaceMembers[workspaceID] ?? []).map(\.userID))
    }

    private func scopedPeople(_ candidates: [Person], project: ProjectSummary) -> [Person] {
        let allowed = Set(project.memberIDs).intersection(workspaceMemberIDs(project.workspaceID))
        var seen = Set<String>()
        return candidates.filter { person in
            allowed.contains(person.id) && seen.insert(person.id).inserted
        }
    }

    private func validateDemoAssignees(projectID: String, command: TaskCommand) throws {
        let assigneeIDs: [String]
        switch command {
        case let .create(value):
            assigneeIDs = value.assigneeIDs
        case let .update(value):
            assigneeIDs = value.assigneeIDs
        case let .move(value):
            assigneeIDs = value.assigneeIDs
        case let .reassign(_, values):
            assigneeIDs = values
        case .delete, .setStatus:
            return
        }
        guard let project = allProjects.first(where: { $0.id == projectID }) else {
            throw KshiftClientError.invalidResponse("项目不存在：\(projectID)")
        }
        let allowed = Set(project.memberIDs).intersection(workspaceMemberIDs(project.workspaceID))
        guard Set(assigneeIDs).isSubset(of: allowed) else {
            throw workspaceFailure(
                code: "invalid_argument",
                message: "assignee_ids contains an inactive user or a non-project member",
                workspaceID: project.workspaceID
            )
        }
    }

    public func execute(
        projectID: String,
        envelope: CommandEnvelope
    ) async throws -> CommandResponse {
        guard var snapshot = snapshots[projectID] else {
            throw KshiftClientError.invalidResponse("项目不存在：\(projectID)")
        }
        try validateDemoAssignees(projectID: projectID, command: envelope.command)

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
                plannedOn: command.plannedDate ?? command.startDate ?? command.dueDate,
                tags: command.tags,
                parentID: command.parentTaskID,
                dependencyTaskIDs: command.dependencyTaskIDs,
                position: command.position ?? 1_024,
                version: 1,
                updatedAt: Self.timestamp,
                updatedBy: envelope.actorID,
                history: [],
                timeBlock: command.timeBlock,
                reminderMinutesBefore: command.reminderMinutesBefore,
                repeatRule: command.repeatRule,
                travelMinutesBefore: command.travelMinutesBefore
            )
            snapshot = replacing(snapshot, tasks: snapshot.tasks + [task], revision: nextRevision)
            affected = [task.id]
        case let .update(command):
            var generated: [TaskItem] = []
            let tasks = snapshot.tasks.map { task in
                guard task.id == command.taskID else { return task }
                let repeatRule = command.clearRepeat
                    ? nil
                    : (command.repeatRule ?? task.repeatRule)
                let travelMinutesBefore = command.clearTravel
                    ? nil
                    : (command.travelMinutesBefore ?? task.travelMinutesBefore)
                let updated = TaskItem(
                    id: task.id,
                    projectID: task.projectID,
                    title: command.title,
                    notes: command.notes,
                    status: command.status,
                    priority: command.priority,
                    assigneeIDs: command.assigneeIDs,
                    dueDate: command.dueDate,
                    startsOn: command.startDate,
                    plannedOn: command.plannedDate ?? command.startDate ?? command.dueDate,
                    tags: command.tags ?? task.tags,
                    parentID: command.parentTaskID ?? task.parentID,
                    dependencyTaskIDs: command.dependencyTaskIDs ?? task.dependencyTaskIDs,
                    position: command.position,
                    version: task.version + 1,
                    updatedAt: Self.timestamp,
                    updatedBy: envelope.actorID,
                    history: task.history,
                    timeBlock: command.clearTimeBlock ? nil : (command.timeBlock ?? task.timeBlock),
                    reminderMinutesBefore: command.clearReminder
                        ? nil
                        : (command.reminderMinutesBefore ?? task.reminderMinutesBefore),
                    repeatRule: repeatRule,
                    travelMinutesBefore: travelMinutesBefore
                )
                if task.status != .done, updated.status == .done,
                   let next = Self.recurringNextTask(from: updated, actorID: envelope.actorID) {
                    generated.append(next)
                }
                return updated
            }
            let combined = tasks + generated.filter { next in
                !snapshot.tasks.contains(where: { $0.id == next.id })
            }
            snapshot = replacing(snapshot, tasks: combined, revision: nextRevision)
            affected = [command.taskID] + generated.map(\.id)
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
                    plannedOn: command.startDate ?? command.dueDate,
                    tags: task.tags,
                    parentID: task.parentID,
                    dependencyTaskIDs: task.dependencyTaskIDs,
                    position: command.position,
                    version: task.version + 1,
                    updatedAt: Self.timestamp,
                    updatedBy: envelope.actorID,
                    history: task.history,
                    timeBlock: task.timeBlock,
                    reminderMinutesBefore: task.reminderMinutesBefore,
                    repeatRule: task.repeatRule,
                    travelMinutesBefore: task.travelMinutesBefore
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
                    plannedOn: task.plannedOn,
                    tags: task.tags,
                    parentID: task.parentID,
                    dependencyTaskIDs: task.dependencyTaskIDs,
                    position: task.position,
                    version: task.version + 1,
                    updatedAt: Self.timestamp,
                    updatedBy: envelope.actorID,
                    history: task.history,
                    timeBlock: task.timeBlock,
                    reminderMinutesBefore: task.reminderMinutesBefore,
                    repeatRule: task.repeatRule,
                    travelMinutesBefore: task.travelMinutesBefore
                )
            }
            snapshot = replacing(snapshot, tasks: tasks, revision: nextRevision)
            affected = [ref.taskID]
        case let .setStatus(command):
            let items = Dictionary(uniqueKeysWithValues: command.items.map { ($0.taskID, $0.expectedTaskVersion) })
            var generated: [TaskItem] = []
            let tasks = snapshot.tasks.map { task in
                guard items[task.id] != nil else { return task }
                let updated = TaskItem(
                    id: task.id,
                    projectID: task.projectID,
                    title: task.title,
                    notes: task.notes,
                    status: command.status,
                    priority: task.priority,
                    assigneeIDs: task.assigneeIDs,
                    dueDate: task.dueDate,
                    startsOn: task.startsOn,
                    plannedOn: task.plannedOn,
                    tags: task.tags,
                    parentID: task.parentID,
                    dependencyTaskIDs: task.dependencyTaskIDs,
                    position: task.position,
                    version: task.version + 1,
                    updatedAt: Self.timestamp,
                    updatedBy: envelope.actorID,
                    history: task.history,
                    timeBlock: task.timeBlock,
                    reminderMinutesBefore: task.reminderMinutesBefore,
                    repeatRule: task.repeatRule,
                    travelMinutesBefore: task.travelMinutesBefore
                )
                if task.status != .done, updated.status == .done,
                   let next = Self.recurringNextTask(from: updated, actorID: envelope.actorID) {
                    generated.append(next)
                }
                return updated
            }
            let newOccurrences = generated.filter { next in
                !snapshot.tasks.contains(where: { $0.id == next.id })
                    && !tasks.contains(where: { $0.id == next.id })
            }
            snapshot = replacing(
                snapshot,
                tasks: tasks + newOccurrences,
                revision: nextRevision
            )
            affected = command.items.map(\.taskID) + newOccurrences.map(\.id)
        }

        snapshots[projectID] = snapshot
        if let index = legacyProjects.firstIndex(where: { $0.id == projectID }) {
            legacyProjects[index] = snapshot.project
        }
        if let index = allProjects.firstIndex(where: { $0.id == projectID }) {
            allProjects[index] = snapshot.project
        }
        return CommandResponse(
            ok: true,
            requestID: envelope.requestID,
            snapshot: snapshot,
            affectedTaskIDs: affected,
            error: nil
        )
    }

    private func workspace(id: String) -> Workspace? {
        workspaces.first(where: { $0.id == id })
    }

    private func requireWorkspace(_ id: String) throws -> Workspace {
        guard let workspace = workspace(id: id) else {
            throw workspaceFailure(
                code: "permission_denied",
                message: "当前账户无权访问该工作区。",
                workspaceID: id
            )
        }
        return workspace
    }

    private func memberRole(_ userID: String, workspaceID: String) -> WorkspaceRole? {
        workspaceMembers[workspaceID]?.first(where: { $0.userID == userID })?.role
    }

    private static func sortedWorkspaces(_ values: [Workspace]) -> [Workspace] {
        let personal = values.filter { $0.kind == .personal }.sorted(by: workspaceOrder)
        let team = values.filter { $0.kind == .team }.sorted(by: workspaceOrder)
        return personal + team
    }

    private static func workspaceOrder(_ lhs: Workspace, _ rhs: Workspace) -> Bool {
        if lhs.name != rhs.name { return lhs.name < rhs.name }
        return lhs.id < rhs.id
    }

    private func workspaceFailure(
        code: String,
        message: String,
        workspaceID: String? = nil,
        currentWorkspaceVersion: UInt64? = nil
    ) -> KshiftClientError {
        .remote(
            KshiftRemoteError(
                code: code,
                message: message,
                workspaceID: workspaceID,
                currentWorkspaceVersion: currentWorkspaceVersion
            )
        )
    }

    private func requireExpectedVersion(
        _ requested: UInt64?,
        workspace: Workspace
    ) throws {
        guard let requested, requested >= 1 else {
            throw workspaceFailure(
                code: "invalid_argument",
                message: "工作区命令必须提供有效的 expected_workspace_version。",
                workspaceID: workspace.id
            )
        }
        guard requested == workspace.version else {
            throw workspaceFailure(
                code: "workspace_conflict",
                message: "工作区版本已过期，请刷新后重试。",
                workspaceID: workspace.id,
                currentWorkspaceVersion: workspace.version
            )
        }
    }

    private func requireManager(
        _ workspaceID: String,
        teamOnly: Bool = false
    ) throws -> (Workspace, WorkspaceRole) {
        let workspace = try requireWorkspace(workspaceID)
        if teamOnly, workspace.kind != .team {
            throw workspaceFailure(
                code: "failed_precondition",
                message: "个人工作区不支持成员管理。",
                workspaceID: workspaceID
            )
        }
        guard let actorRole = memberRole(actorID, workspaceID: workspaceID),
              actorRole == .owner || actorRole == .admin
        else {
            throw workspaceFailure(
                code: "permission_denied",
                message: "只有工作区所有者或管理员可以执行此操作。",
                workspaceID: workspaceID
            )
        }
        return (workspace, actorRole)
    }

    private func createWorkspace(
        request: WorkspaceCommandRequest,
        name: String,
        colorHex: String
    ) throws -> WorkspaceCommandResult {
        guard request.expectedWorkspaceVersion == nil || request.expectedWorkspaceVersion == 0 else {
            throw workspaceFailure(
                code: "invalid_argument",
                message: "创建工作区时 expected_workspace_version 必须缺省或为 0。",
                workspaceID: request.workspaceID
            )
        }
        guard let normalizedName = WorkspaceInputValidation.normalizedName(name),
              let normalizedColor = WorkspaceInputValidation.normalizedColorHex(colorHex)
        else {
            throw workspaceFailure(
                code: "invalid_argument",
                message: "工作区名称必须为 1–120 个字符，颜色必须是 #RRGGBB。",
                workspaceID: request.workspaceID
            )
        }
        if workspaces.contains(where: { $0.id == request.workspaceID }) {
            throw workspaceFailure(
                code: "already_exists",
                message: "工作区 ID 已被占用。",
                workspaceID: request.workspaceID
            )
        }
        var workspace = Workspace(
            id: request.workspaceID,
            name: normalizedName,
            kind: .team,
            colorHex: normalizedColor,
            version: 1,
            role: nil,
            createdAt: Self.timestamp,
            updatedAt: Self.timestamp
        )
        workspaces.append(workspace)
        workspaceMembers[workspace.id] = [WorkspaceMember(userID: actorID, role: .owner)]
        workspaceProjectIDs[workspace.id] = []
        workspace.role = nil
        return WorkspaceCommandResult(
            commandID: UUID().uuidString.lowercased(),
            workspaceVersion: workspace.version,
            workspace: workspace
        )
    }

    private func updateWorkspace(
        request: WorkspaceCommandRequest,
        name: String?,
        colorHex: String?
    ) throws -> WorkspaceCommandResult {
        let (existing, _) = try requireManager(request.workspaceID)
        try requireExpectedVersion(request.expectedWorkspaceVersion, workspace: existing)
        guard name != nil || colorHex != nil else {
            throw workspaceFailure(
                code: "invalid_argument",
                message: "更新工作区至少需要名称或颜色中的一项。",
                workspaceID: request.workspaceID
            )
        }
        var workspace = existing
        if let name {
            guard let normalizedName = WorkspaceInputValidation.normalizedName(name) else {
                throw workspaceFailure(
                    code: "invalid_argument",
                    message: "工作区名称必须为 1–120 个字符。",
                    workspaceID: request.workspaceID
                )
            }
            workspace.name = normalizedName
        }
        if let colorHex {
            guard let normalizedColor = WorkspaceInputValidation.normalizedColorHex(colorHex) else {
                throw workspaceFailure(
                    code: "invalid_argument",
                    message: "工作区颜色必须是 #RRGGBB。",
                    workspaceID: request.workspaceID
                )
            }
            workspace.colorHex = normalizedColor
        }
        workspace.version += 1
        workspace.updatedAt = Self.timestamp
        if let index = workspaces.firstIndex(where: { $0.id == workspace.id }) {
            workspaces[index] = workspace
        }
        var nested = workspace
        nested.role = nil
        return WorkspaceCommandResult(
            commandID: UUID().uuidString.lowercased(),
            workspaceVersion: workspace.version,
            workspace: nested
        )
    }

    private func upsertWorkspaceMember(
        request: WorkspaceCommandRequest,
        userID: String,
        role: WorkspaceRole
    ) throws -> WorkspaceCommandResult {
        let (workspace, actorRole) = try requireManager(request.workspaceID, teamOnly: true)
        try requireExpectedVersion(request.expectedWorkspaceVersion, workspace: workspace)
        guard let user = appUsers.first(where: { $0.id == userID }) else {
            throw workspaceFailure(
                code: "failed_precondition",
                message: "目标用户不是可用的 active app_user。",
                workspaceID: request.workspaceID
            )
        }
        var members = workspaceMembers[request.workspaceID] ?? []
        let existing = members.first(where: { $0.userID == userID })
        if actorRole == .admin {
            if existing?.role == .owner || existing?.role == .admin
                || role == .owner || role == .admin {
                throw workspaceFailure(
                    code: "permission_denied",
                    message: "管理员不能添加或修改所有者/管理员。",
                    workspaceID: request.workspaceID
                )
            }
        }
        if existing?.role == .owner, role != .owner {
            let ownerCount = members.filter { $0.role == .owner }.count
            guard ownerCount > 1 else {
                throw workspaceFailure(
                    code: "failed_precondition",
                    message: "工作区必须至少保留一名所有者。",
                    workspaceID: request.workspaceID
                )
            }
        }
        if let index = members.firstIndex(where: { $0.userID == userID }) {
            members[index] = WorkspaceMember(userID: userID, role: role)
        } else {
            members.append(WorkspaceMember(userID: userID, role: role))
        }
        workspaceMembers[request.workspaceID] = members
        var updated = workspace
        updated.version += 1
        updated.updatedAt = Self.timestamp
        if let index = workspaces.firstIndex(where: { $0.id == updated.id }) {
            workspaces[index] = updated
        }
        var nested = updated
        nested.role = nil
        return WorkspaceCommandResult(
            commandID: UUID().uuidString.lowercased(),
            workspaceVersion: updated.version,
            workspace: nested,
            member: WorkspaceMember(userID: user.id, role: role)
        )
    }

    private func removeWorkspaceMember(
        request: WorkspaceCommandRequest,
        userID: String
    ) throws -> WorkspaceCommandResult {
        let (workspace, actorRole) = try requireManager(request.workspaceID, teamOnly: true)
        try requireExpectedVersion(request.expectedWorkspaceVersion, workspace: workspace)
        var members = workspaceMembers[request.workspaceID] ?? []
        guard let existing = members.first(where: { $0.userID == userID }) else {
            throw workspaceFailure(
                code: "failed_precondition",
                message: "目标用户不在当前工作区。",
                workspaceID: request.workspaceID
            )
        }
        if actorRole == .admin, existing.role == .owner || existing.role == .admin {
            throw workspaceFailure(
                code: "permission_denied",
                message: "管理员不能移除所有者或其他管理员。",
                workspaceID: request.workspaceID
            )
        }
        if existing.role == .owner, members.filter({ $0.role == .owner }).count <= 1 {
            throw workspaceFailure(
                code: "failed_precondition",
                message: "工作区必须至少保留一名所有者，最后一名所有者不能移除。",
                workspaceID: request.workspaceID
            )
        }
        let hasActiveAssignment = (workspaceProjectIDs[request.workspaceID] ?? []).contains { projectID in
            snapshots[projectID]?.tasks.contains { task in
                task.status != .done && task.assigneeIDs.contains(userID)
            } ?? false
        }
        if hasActiveAssignment {
            throw workspaceFailure(
                code: "failed_precondition",
                message: "该成员仍有活跃任务指派，不能移除；请先重新分配任务。",
                workspaceID: request.workspaceID
            )
        }
        members.removeAll { $0.userID == userID }
        workspaceMembers[request.workspaceID] = members
        for id in workspaceProjectIDs[request.workspaceID] ?? [] {
            guard let index = allProjects.firstIndex(where: { $0.id == id }) else { continue }
            allProjects[index].memberIDs.removeAll { $0 == userID }
            if let snapshot = snapshots[id] {
                snapshots[id] = ProjectSnapshot(
                    project: allProjects[index],
                    people: scopedPeople(snapshot.people, project: allProjects[index]),
                    tasks: snapshot.tasks,
                    audit: snapshot.audit
                )
            }
        }
        var updated = workspace
        updated.version += 1
        updated.updatedAt = Self.timestamp
        if let index = workspaces.firstIndex(where: { $0.id == updated.id }) {
            workspaces[index] = updated
        }
        var nested = updated
        nested.role = nil
        return WorkspaceCommandResult(
            commandID: UUID().uuidString.lowercased(),
            workspaceVersion: updated.version,
            workspace: nested,
            removedUserID: userID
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
            revision: revision,
            workspaceID: snapshot.project.workspaceID,
            role: snapshot.project.role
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

    private static func makeState(actorID: String) -> DemoWorkspaceState {
        var projectCalendar = Calendar(identifier: .gregorian)
        projectCalendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .gmt
        let today = KshiftDate.isoString(from: .now, calendar: projectCalendar)
        let tomorrow = KshiftDate.isoString(
            from: KshiftDate.addingDays(1, to: .now, calendar: projectCalendar),
            calendar: projectCalendar
        )
        let users = [
            WorkspaceUserSummary(id: "person-mia", displayName: "Mia Chen"),
            WorkspaceUserSummary(id: "person-noah", displayName: "Noah Li"),
            WorkspaceUserSummary(id: "person-ada", displayName: "Ada Lin"),
            WorkspaceUserSummary(id: "person-lin", displayName: "Lin Zhou"),
        ]
        var peopleByID: [String: Person] = [
            "person-mia": Person(
                id: "person-mia", name: "Mia Chen", initials: "MC",
                colorHex: "#0A84FF", role: .editor
            ),
            "person-noah": Person(
                id: "person-noah", name: "Noah Li", initials: "NL",
                colorHex: "#30D158", role: .editor
            ),
            "person-ada": Person(
                id: "person-ada", name: "Ada Lin", initials: "AL",
                colorHex: "#FF9F0A", role: .editor
            ),
            "person-lin": Person(
                id: "person-lin", name: "Lin Zhou", initials: "LZ",
                colorHex: "#BF5AF2", role: .viewer
            ),
        ]
        if peopleByID[actorID] == nil {
            let displayName = users.first(where: { $0.id == actorID })?.displayName ?? "当前用户"
            peopleByID[actorID] = Person(
                id: actorID,
                name: displayName,
                initials: "我",
                colorHex: "#0A84FF",
                role: .editor
            )
        }

        let personalID = Self.personalWorkspaceID
        let teamID = Self.teamWorkspaceID
        let memberID = Self.memberWorkspaceID
        let rawMembers: [String: [WorkspaceMember]] = [
            personalID: [WorkspaceMember(userID: actorID, role: .owner)],
            teamID: [
                WorkspaceMember(userID: actorID, role: .owner),
                WorkspaceMember(userID: "person-noah", role: .admin),
                WorkspaceMember(userID: "person-ada", role: .member),
            ],
            memberID: [
                WorkspaceMember(userID: actorID, role: .member),
                WorkspaceMember(userID: "person-noah", role: .owner),
            ],
        ]
        let members = rawMembers.mapValues { values in
            var seen = Set<String>()
            return values.filter { seen.insert($0.userID).inserted }
        }
        let workspaces = [
            Workspace(
                id: personalID,
                name: "个人空间",
                kind: .personal,
                colorHex: "#0A84FF",
                version: 1,
                role: .owner,
                createdAt: timestamp,
                updatedAt: timestamp
            ),
            Workspace(
                id: teamID,
                name: "Launch Team",
                kind: .team,
                colorHex: "#5E5CE6",
                version: 2,
                role: .owner,
                createdAt: timestamp,
                updatedAt: timestamp
            ),
            Workspace(
                id: memberID,
                name: "Client Review",
                kind: .team,
                colorHex: "#30D158",
                version: 1,
                role: .member,
                createdAt: timestamp,
                updatedAt: timestamp
            ),
        ]

        func workspacePeople(_ workspaceID: String) -> [Person] {
            (members[workspaceID] ?? []).compactMap { peopleByID[$0.userID] }
        }

        let personalPeople = workspacePeople(personalID)
        let teamPeople = workspacePeople(teamID)
        let memberPeople = workspacePeople(memberID)
        let personalMemberIDs = personalPeople.map(\.id)
        let teamProjectMemberIDs = teamPeople.map(\.id).filter {
            $0 == actorID || $0 == "person-noah"
        }
        let reviewProjectMemberIDs = memberPeople.map(\.id).filter {
            $0 == actorID || $0 == "person-noah"
        }

        let focus = ProjectSummary(
            id: "project-focus",
            name: "Launch Room",
            code: "FOCUS",
            colorHex: "#0A84FF",
            timeZone: "Asia/Shanghai",
            memberIDs: personalMemberIDs,
            revision: 8,
            workspaceID: personalID,
            role: .admin
        )
        let customer = ProjectSummary(
            id: "project-customer",
            name: "Customer Follow-up",
            code: "CUSTOMER",
            colorHex: "#FF9F0A",
            timeZone: "Asia/Shanghai",
            memberIDs: personalMemberIDs,
            revision: 3,
            workspaceID: personalID,
            role: .admin
        )
        let roadmap = ProjectSummary(
            id: "project-team-roadmap",
            name: "Roadmap",
            code: "ROADMAP",
            colorHex: "#BF5AF2",
            timeZone: "Asia/Shanghai",
            memberIDs: teamProjectMemberIDs,
            revision: 2,
            workspaceID: teamID,
            role: .admin
        )
        let website = ProjectSummary(
            id: "project-team-website",
            name: "Website Refresh",
            code: "WEBSITE",
            colorHex: "#64D2FF",
            timeZone: "Asia/Shanghai",
            memberIDs: [actorID],
            revision: 1,
            workspaceID: teamID,
            role: .admin
        )
        let archive = ProjectSummary(
            id: "project-team-archive",
            name: "Archive",
            code: "ARCHIVE",
            colorHex: "#8E8E93",
            timeZone: "Asia/Shanghai",
            memberIDs: [],
            revision: 1,
            workspaceID: teamID,
            role: nil
        )
        let review = ProjectSummary(
            id: "project-client-review",
            name: "Client Review",
            code: "REVIEW",
            colorHex: "#30D158",
            timeZone: "Asia/Shanghai",
            memberIDs: reviewProjectMemberIDs,
            revision: 1,
            workspaceID: memberID,
            role: .viewer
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
                assigneeIDs: [actorID],
                date: today,
                startsOn: today,
                notes: """
                ## 发布准备

                - 确认舞台与音响
                - 完成最终彩排

                **负责人：** Mia
                """,
                tags: ["launch"],
                timeBlock: TaskTimeBlock(startMinute: 540, durationMinutes: 90)
            ),
            task(id: "task-voiceover", projectID: focus.id, title: "VoiceOver", status: .blocked, assigneeIDs: [actorID], date: today, startsOn: today, position: 2_048, tags: ["review"], parentID: "task-launch-brief", dependencyTaskIDs: ["task-schedule"], timeBlock: TaskTimeBlock(startMinute: 615, durationMinutes: 75), reminderMinutesBefore: 15),
            task(id: "task-done", projectID: focus.id, title: "Done item", status: .done, assigneeIDs: [actorID], date: today, position: 3_072, tags: ["launch"], timeBlock: TaskTimeBlock(startMinute: 840, durationMinutes: 60)),
            task(id: "task-tomorrow", projectID: focus.id, title: "Tomorrow", assigneeIDs: [], date: tomorrow),
            task(id: "task-schedule", projectID: focus.id, title: "Schedule launch window", status: .inProgress, priority: .urgent, assigneeIDs: [actorID], date: threeDaysLater, startsOn: today, position: 4_096, tags: ["launch", "schedule"], timeBlock: TaskTimeBlock(startMinute: 1_380, durationMinutes: 150)),
            task(id: "task-review-window", projectID: focus.id, title: "Review window", status: .inProgress, priority: .high, assigneeIDs: [actorID], date: yesterday, startsOn: threeDaysEarlier, position: 5_120, tags: ["review"], parentID: "task-launch-brief"),
        ]
        let customerTasks = [
            task(id: "customer-task", projectID: customer.id, title: "Call customer", assigneeIDs: [actorID], date: today),
        ]
        let roadmapTasks = [
            task(id: "task-roadmap-plan", projectID: roadmap.id, title: "Plan next release", assigneeIDs: [actorID], date: today),
            task(id: "task-roadmap-review", projectID: roadmap.id, title: "Review launch plan", status: .inProgress, assigneeIDs: ["person-noah"], date: today),
        ]
        let websiteTasks = [
            task(id: "task-website-refresh", projectID: website.id, title: "Refresh homepage", assigneeIDs: [actorID], date: today),
        ]
        let reviewTasks = [
            task(id: "task-client-review", projectID: review.id, title: "Review launch copy", assigneeIDs: [actorID], date: today),
        ]
        // Shared by the demo apps so both platforms can verify the same audit snapshot.
        let focusAudit = [
            ProjectAuditEntry(
                id: "demo-audit-create-brief", revision: 7, action: "create_task",
                summary: "创建任务 Ship brief", taskID: "task-launch-brief",
                actorID: actorID, occurredAt: "2026-01-19T08:00:00Z"
            ),
            ProjectAuditEntry(
                id: "demo-audit-update-brief", revision: 8, action: "update_task",
                summary: "更新任务 Ship brief", taskID: "task-launch-brief",
                actorID: actorID, occurredAt: "2026-01-19T09:30:00Z"
            ),
        ]

        let projectIDs: [String: [String]] = [
            personalID: [focus.id, customer.id],
            teamID: [roadmap.id, website.id, archive.id],
            memberID: [review.id],
        ]
        let allProjects = [focus, customer, roadmap, website, archive, review]

        func projectPeople(_ project: ProjectSummary) -> [Person] {
            guard let workspaceID = project.workspaceID else { return [] }
            let allowedWorkspaceMemberIDs = Set(
                (members[workspaceID] ?? []).map(\.userID)
            )
            let allowedProjectMemberIDs = Set(project.memberIDs)
                .intersection(allowedWorkspaceMemberIDs)
            return workspacePeople(workspaceID).filter {
                allowedProjectMemberIDs.contains($0.id)
            }
        }

        let snapshots = [
            focus.id: ProjectSnapshot(
                project: focus, people: projectPeople(focus), tasks: focusTasks, audit: focusAudit
            ),
            customer.id: ProjectSnapshot(
                project: customer, people: projectPeople(customer), tasks: customerTasks, audit: []
            ),
            roadmap.id: ProjectSnapshot(
                project: roadmap, people: projectPeople(roadmap), tasks: roadmapTasks, audit: []
            ),
            website.id: ProjectSnapshot(
                project: website, people: projectPeople(website), tasks: websiteTasks, audit: []
            ),
            review.id: ProjectSnapshot(
                project: review, people: projectPeople(review), tasks: reviewTasks, audit: []
            ),
        ]
        return DemoWorkspaceState(
            legacyProjects: [focus, customer],
            allProjects: allProjects,
            snapshots: snapshots,
            workspaces: workspaces,
            members: members,
            projectIDs: projectIDs,
            users: users
        )
    }

    private static func task(
        id: String,
        projectID: String,
        title: String,
        status: TaskStatus = .todo,
        priority: TaskPriority = .medium,
        assigneeIDs: [String] = [],
        date: String,
        startsOn: String? = nil,
        position: Int64 = 1_024,
        notes: String = "",
        tags: [String] = [],
        parentID: String? = nil,
        dependencyTaskIDs: [String] = [],
        plannedOn: String? = nil,
        timeBlock: TaskTimeBlock? = nil,
        reminderMinutesBefore: Int? = nil,
        repeatRule: TaskRepeatRule? = nil,
        travelMinutesBefore: Int? = nil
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
            plannedOn: plannedOn ?? startsOn ?? date,
            tags: tags,
            parentID: parentID,
            dependencyTaskIDs: dependencyTaskIDs,
            position: position,
            version: 1,
            updatedAt: timestamp,
            updatedBy: "person-mia",
            history: [],
            timeBlock: timeBlock,
            reminderMinutesBefore: reminderMinutesBefore,
            repeatRule: repeatRule,
            travelMinutesBefore: travelMinutesBefore
        )
    }

    private static func recurringNextTask(
        from task: TaskItem,
        actorID: String
    ) -> TaskItem? {
        guard let rule = task.repeatRule else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let plannedString = task.plannedOn ?? task.startsOn ?? task.dueDate
        guard let plannedDate = KshiftDate.date(from: plannedString, calendar: calendar),
              let nextPlanned = rule.nextDate(after: plannedDate, calendar: calendar)
        else {
            return nil
        }
        let nextStarts = task.startsOn
            .flatMap { KshiftDate.date(from: $0, calendar: calendar) }
            .flatMap { rule.nextDate(after: $0, calendar: calendar) }
            .map { KshiftDate.isoString(from: $0, calendar: calendar) }
        let nextDue = KshiftDate.date(from: task.dueDate, calendar: calendar)
            .flatMap { rule.nextDate(after: $0, calendar: calendar) }
            .map { KshiftDate.isoString(from: $0, calendar: calendar) }
        let nextPlannedString = KshiftDate.isoString(from: nextPlanned, calendar: calendar)
        return TaskItem(
            id: recurringTaskID(sourceID: task.id, plannedOn: nextPlannedString),
            projectID: task.projectID,
            title: task.title,
            notes: task.notes,
            status: .todo,
            priority: task.priority,
            assigneeIDs: task.assigneeIDs,
            dueDate: nextDue ?? nextPlannedString,
            startsOn: nextStarts,
            plannedOn: nextPlannedString,
            tags: task.tags,
            parentID: task.parentID,
            dependencyTaskIDs: [],
            position: task.position,
            version: 1,
            updatedAt: timestamp,
            updatedBy: actorID,
            history: [],
            timeBlock: task.timeBlock,
            reminderMinutesBefore: task.reminderMinutesBefore,
            repeatRule: rule,
            travelMinutesBefore: task.travelMinutesBefore
        )
    }

    private static func recurringTaskID(sourceID: String, plannedOn: String) -> String {
        let input = Array("\(sourceID):\(plannedOn)".utf8)
        var first: UInt64 = 14_695_981_039_346_656_037
        var second: UInt64 = 10_995_116_282_111
        for byte in input {
            first = (first ^ UInt64(byte)) &* 1_099_511_628_211
            second = (second ^ UInt64(byte)) &* 1_099_511_628_211
        }
        var bytes = [UInt8](repeating: 0, count: 16)
        for index in 0..<8 {
            bytes[index] = UInt8(truncatingIfNeeded: first >> (index * 8))
            bytes[index + 8] = UInt8(truncatingIfNeeded: second >> (index * 8))
        }
        bytes[6] = (bytes[6] & 0x0f) | 0x40
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        return [
            String(hex.prefix(8)),
            String(hex.dropFirst(8).prefix(4)),
            String(hex.dropFirst(12).prefix(4)),
            String(hex.dropFirst(16).prefix(4)),
            String(hex.dropFirst(20).prefix(12)),
        ].joined(separator: "-")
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
        guard projectID == legacyProjects.first?.id else {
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
