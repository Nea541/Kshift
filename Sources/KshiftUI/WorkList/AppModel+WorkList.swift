import Foundation
import KshiftCore
import KshiftPresentation

extension AppModel {
    /// The one projection consumed by List, Table, Board and Timeline.
    public var workItems: [WorkItem] {
        guard let projectID = snapshot?.project.id else { return [] }
        let local = tasks.map { task in
            task.workItem(projectID: projectID, projectName: snapshot?.project.name ?? "Kshift")
        }
        let external = externalWorkItems.filter { $0.id.projectID == projectID }
        var seen: Set<WorkItemID> = []
        return (local + external).filter { seen.insert($0.id).inserted }
    }

    public var workItemHierarchyLinks: [WorkItemHierarchyLink] {
        guard let projectID = snapshot?.project.id else { return [] }
        let local = tasks.compactMap { task -> WorkItemHierarchyLink? in
            guard let parentID = task.parentID else { return nil }
            return WorkItemHierarchyLink(
                child: WorkItemID(
                    projectID: projectID,
                    provider: .kshift,
                    kind: .task,
                    objectID: task.id
                ),
                parent: WorkItemID(
                    projectID: projectID,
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
            task.dependencyTaskIDs.map { dependencyID in
                WorkItemLink(
                    source: WorkItemID(
                        projectID: projectID,
                        provider: .kshift,
                        kind: .task,
                        objectID: task.id
                    ),
                    target: WorkItemID(
                        projectID: projectID,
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

    public func localTaskID(for itemID: WorkItemID) -> String? {
        guard itemID.provider == .kshift, itemID.kind == .task else { return nil }
        return itemID.objectID
    }

    func refreshExternalWorkItems(projectID: String) async {
        if externalWorkItemRefreshInFlight {
            externalWorkItemRefreshQueuedProjectID = projectID
            return
        }
        guard let provider = client as? any WorkItemProjectionProviding else {
            externalWorkItems = []
            externalWorkItemHierarchyLinks = []
            externalWorkItemLinks = []
            externalGitHubAccess = .unknown
            workItemProjectionError = nil
            externalWorkItemProjectionTruncated = false
            return
        }

        externalWorkItemRefreshInFlight = true
        var requestedProjectID = projectID
        while true {
            externalWorkItemRefreshQueuedProjectID = nil
            externalWorkItemRefreshGeneration &+= 1
            let generation = externalWorkItemRefreshGeneration
            do {
                let projection = try await provider.workItemProjection(
                    projectID: requestedProjectID
                )
                if generation == externalWorkItemRefreshGeneration,
                   snapshot?.project.id == requestedProjectID {
                    externalWorkItems = projection.items
                    externalWorkItemHierarchyLinks = projection.hierarchyLinks
                    externalWorkItemLinks = projection.links
                    externalGitHubAccess = projection.githubAccess
                    workItemProjectionError = nil
                    externalWorkItemProjectionTruncated = projection.isTruncated
                }
            } catch {
                if generation == externalWorkItemRefreshGeneration,
                   snapshot?.project.id == requestedProjectID {
                    workItemProjectionError = error.localizedDescription
                }
            }
            guard let queuedProjectID = externalWorkItemRefreshQueuedProjectID else { break }
            requestedProjectID = queuedProjectID
        }
        externalWorkItemRefreshInFlight = false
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
