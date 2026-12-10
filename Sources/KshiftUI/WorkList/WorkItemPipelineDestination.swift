import KshiftPresentation

struct WorkItemPipelineDestination: Equatable {
    let projectID: String
    let anchorObjectID: String
    let anchorTitle: String
    let initialNodeID: String

    init?(item: WorkItem) {
        let initialNodeID: String
        switch item.kind {
        case .discussion:
            initialNodeID = "requirements_intake"
        case .issue:
            initialNodeID = "issue_ticket"
        case .pullRequest:
            initialNodeID = "pr_review"
        default:
            return nil
        }
        projectID = item.id.projectID
        anchorObjectID = item.source.objectID ?? item.id.objectID
        anchorTitle = item.title
        self.initialNodeID = initialNodeID
    }
}
