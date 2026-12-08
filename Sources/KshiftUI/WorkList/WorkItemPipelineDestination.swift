import KshiftPresentation

struct WorkItemPipelineDestination: Equatable {
    let projectID: String
    let anchorObjectID: String
    let anchorTitle: String

    init?(item: WorkItem) {
        guard [WorkItemKind.discussion, .issue, .pullRequest].contains(item.kind) else {
            return nil
        }
        projectID = item.id.projectID
        anchorObjectID = item.source.objectID ?? item.id.objectID
        anchorTitle = item.title
    }
}
