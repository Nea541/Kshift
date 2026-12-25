import Foundation
import KshiftCore
import KshiftPresentation

extension AppModel {
    /// The one projection consumed by List, Table, Board and Timeline.
    public var workItems: [WorkItem] {
        guard let projectID = snapshot?.project.id else { return [] }
        let local = tasks.map { task in
            let scope = workItemProjectScope(for: task, fallbackID: projectID)
            return task.workItem(projectID: scope.id, projectName: scope.name)
        }
        let external = externalWorkItems.filter { $0.id.projectID == projectID }
        var seen: Set<WorkItemID> = []
        return (local + external).filter { seen.insert($0.id).inserted }
    }

    public var workItemHierarchyLinks: [WorkItemHierarchyLink] {
        guard let projectID = snapshot?.project.id else { return [] }
        let local = tasks.compactMap { task -> WorkItemHierarchyLink? in
            guard let parentID = task.parentID else { return nil }
            let scopeID = workItemProjectScope(for: task, fallbackID: projectID).id
            return WorkItemHierarchyLink(
                child: WorkItemID(
                    projectID: scopeID,
                    provider: .kshift,
                    kind: .task,
                    objectID: task.id
                ),
                parent: WorkItemID(
                    projectID: scopeID,
                    provider: .kshift,
                    kind: .task,
                    objectID: parentID
                ),
                kind: .localParentChild
            )
        }
        return local + externalWorkItemHierarchyLinks
    }

    public var workItemLinks: [WorkItemLink] {
        guard let projectID = snapshot?.project.id else { return [] }
        let local = tasks.flatMap { task in
            let scopeID = workItemProjectScope(for: task, fallbackID: projectID).id
            return task.dependencyTaskIDs.map { dependencyID in
                WorkItemLink(
                    source: WorkItemID(
                        projectID: scopeID,
                        provider: .kshift,
                        kind: .task,
                        objectID: task.id
                    ),
                    target: WorkItemID(
                        projectID: scopeID,
                        provider: .kshift,
                        kind: .task,
                        objectID: dependencyID
                    ),
                    kind: .blockedBy
                )
            }
        }
        return local + externalWorkItemLinks
    }

    public var workItemProjection: WorkItemProjection {
        WorkItemProjection(
            items: workItems,
            hierarchyLinks: workItemHierarchyLinks,
            links: workItemLinks
        )
    }

    public var workItemToday: String {
        KshiftDate.isoString(from: projectToday, calendar: projectCalendar)
    }

    private func workItemProjectScope(
        for task: TaskItem,
        fallbackID: String
    ) -> (id: String, name: String) {
        if isReadOnlyAggregate, let project = aggregateProjectLookup[task.projectID] {
            return (project.id, project.name)
        }
        return (fallbackID, snapshot?.project.name ?? "Kshift")
    }

    public func localTaskID(for itemID: WorkItemID) -> String? {
        guard itemID.provider == .kshift, itemID.kind == .task else { return nil }
        return itemID.objectID
    }

    func refreshExternalWorkItems(projectID: String) async {
        guard let provider = client as? any WorkItemProjectionProviding else {
            externalWorkItems = []
            externalWorkItemHierarchyLinks = []
            externalWorkItemLinks = []
            externalGitHubAccess = .unknown
            workItemProjectionError = nil
            return
        }
        do {
            let projection = try await provider.workItemProjection(projectID: projectID)
            guard snapshot?.project.id == projectID else { return }
            externalWorkItems = projection.items
            externalWorkItemHierarchyLinks = projection.hierarchyLinks
            externalWorkItemLinks = projection.links
            externalGitHubAccess = projection.githubAccess
            workItemProjectionError = nil
        } catch {
            guard snapshot?.project.id == projectID else { return }
            externalWorkItems = []
            externalWorkItemHierarchyLinks = []
            externalWorkItemLinks = []
            externalGitHubAccess = .unknown
            workItemProjectionError = error.localizedDescription
        }
    }
}

extension TaskItem {
    func workItem(projectID: String, projectName: String) -> WorkItem {
        let normalizedTags = tags.map { $0.lowercased() }
        let normalizedStatus: WorkItemStatus = {
            if status == .inProgress && normalizedTags.contains("review") {
                return .review
            }
            switch status {
            case .todo: return .todo
            case .inProgress: return .inProgress
            case .blocked: return .blocked
            case .done: return .done
            }
        }()
        let workPriority: WorkItemPriority = switch priority {
        case .low: .low
        case .medium: .medium
        case .high: .high
        case .urgent: .urgent
        }
        return WorkItem(
            id: WorkItemID(
                projectID: projectID,
                provider: .kshift,
                kind: .task,
                objectID: id
            ),
            kind: .task,
            title: title,
            summary: notes,
            status: normalizedStatus,
            priority: workPriority,
            assigneeIDs: assigneeIDs,
            labels: tags,
            startDate: startsOn ?? dueDate,
            dueDate: dueDate,
            position: position,
            updatedAt: ISO8601DateFormatter().date(from: updatedAt),
            source: WorkItemSource(
                provider: .kshift,
                displayName: projectName,
                objectID: id,
                externalObjectID: id,
                sourceVersion: "task-v\(version)",
                externalUpdatedAt: ISO8601DateFormatter().date(from: updatedAt),
                lastSyncedAt: Date(),
                freshness: .fresh,
                isTruncated: false,
                visibility: .visible,
                metadata: WorkItemSourceMetadata(
                    authorLogin: updatedBy,
                    rawState: status.rawValue
                )
            )
        )
    }
}
