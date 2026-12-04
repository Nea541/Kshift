import Foundation
import KshiftFFI
import KshiftPresentation

extension RustClient {
    func workflowSource(projectID: String, reference: WorkflowSourceReference) async -> WorkflowProviderSource {
        func source(_ state: WorkflowSourceState, metadata: [String] = []) -> WorkflowProviderSource {
            .init(label: reference.title, state: state, metadata: metadata)
        }
        let kinds: [Int: SourceReaderKind] = [2: .issue, 3: .discussion, 4: .pullRequest, 5: .commit, 6: .review, 7: .checkRun]
        guard let kind = kinds[reference.kind] else { return source(.missing) }
        do {
            let ffi = try requireClient()
            let data = try await Task.detached { [deadlineMilliseconds] in
                try ffi.githubWorkItems(projectID: projectID, deadlineMilliseconds: deadlineMilliseconds)
            }.value
            let projection = try Self.decodeGitHubWorkItems(data, projectID: projectID)
            try Task.checkCancellation()
            guard let item = projection.items.first(where: {
                $0.source.provider == .github && $0.kind.rawValue == kind.rawValue &&
                $0.source.bindingID == reference.bindingID && $0.source.externalObjectID == reference.externalID
            }) else {
                return source(projection.githubAccess == .none ? .unauthorized : .missing)
            }
            if item.source.freshness == .unauthorized { return source(.unauthorized) }
            switch item.source.visibility {
            case .inaccessible: return source(.permissionDenied)
            case .deleted: return source(.missing)
            case .unknown: return source(.unknown("提供方可见性未知；不显示原文。"))
            case .visible: break
            }
            guard let objectID = item.source.objectID else { return source(.missing) }
            let identity = SourceReaderIdentity(
                project: .init(projectID: projectID, projectName: "", repositoryFullName: nil),
                bindingID: reference.bindingID, objectID: objectID, kind: kind, externalObjectID: reference.externalID,
                title: item.title, sourceURL: item.source.webURL ?? "", sourceVersion: item.source.sourceVersion ?? ""
            )
            let page = try await loadSourceDocument(identity: identity, commentPageToken: nil, commentPageSize: 20)
            try Task.checkCancellation()
            let object = page.object
            guard object.bindingID == reference.bindingID, object.externalObjectID == reference.externalID,
                  object.kind == kind, object.objectID == objectID else {
                return source(.error("返回的原文与工作流引用不一致。"))
            }
            if object.freshness == .unauthorized { return source(.unauthorized) }
            if !page.permission.allowed {
                switch page.permission.reason {
                case .authorizationMissing, .connectionUnauthorized: return source(.unauthorized)
                case .permissionUnverified, .unknown: return source(.unknown("提供方权限尚未验证；不显示原文。"))
                default: return source(.permissionDenied)
                }
            }
            guard object.visibility == .visible else { return source(object.visibility == .deleted ? .missing : .permissionDenied) }
            var metadata = ["观察版本：\(object.sourceVersion)"]
            if let expected = reference.evidenceVersion { metadata.append("证据引用版本：\(expected)") }
            if let synced = object.lastSyncedAt { metadata.append("上次同步：\(synced)") }
            if page.bodyIsTruncated || object.isTruncated { metadata.append("正文已截断。") }
            if page.nextCommentPageToken != nil || page.commentsAreTruncated == true || page.comments.contains(where: \.isTruncated) {
                metadata.append("评论仅展示提供方投影的首批或截断内容。")
            }
            let document = WorkflowSourceDocument(body: .init(id: objectID, author: object.authorLogin ?? "作者未知",
                                                               time: object.externalUpdatedAt ?? "时间未知", text: page.bodyMarkdown, deepLink: object.sourceURL),
                                                  comments: page.comments.map { comment in
                .init(id: comment.commentID, author: comment.authorLogin ?? "作者未知", time: comment.sourceCreatedAt ?? "时间未知",
                      text: comment.bodyMarkdown, deepLink: comment.sourceURL ?? "")
            })
            let state: WorkflowSourceState
            switch object.freshness {
            case .fresh where reference.evidenceVersion.map({ $0 != object.sourceVersion }) == true:
                state = .stale(document, explanation: "当前原文与证据引用版本不同，不代表旧版本证据。")
            case .fresh: state = .fresh(document)
            case .stale: state = .stale(document, explanation: "当前缓存已过期；请刷新后核对。")
            case .unauthorized: state = .unauthorized
            case .error: state = .error("提供方同步失败。请刷新后重试。")
            case .disabled, .unknown, .backfilling: state = .unknown("\(object.freshness.title)；不能确认原文为最新。")
            }
            let kindLabel: String
            if kind == .issue && object.parentExternalObjectID != nil { kindLabel = "Sub-issue" }
            else if kind == .issue && item.labels.contains("type:feature") { kindLabel = "Feature" }
            else { kindLabel = reference.title }
            let label = object.title.map { "\(kindLabel) · \($0)" } ?? kindLabel
            return .init(label: label, state: state, metadata: metadata)
        } catch let error as SourceReaderError {
            switch error {
            case .unauthorized: return source(.unauthorized)
            case .permissionDenied: return source(.permissionDenied)
            case .notFound: return source(.missing)
            default: return source(.error("无法读取提供方原文；请刷新后重试。"))
            }
        } catch let error as KshiftCFFIError {
            switch error.status {
            case KshiftFFIStatus.unauthenticated: return source(.unauthorized)
            case KshiftFFIStatus.permissionDenied: return source(.permissionDenied)
            case KshiftFFIStatus.notFound: return source(.missing)
            default: return source(.error("无法读取提供方投影；请刷新后重试。"))
            }
        } catch { return source(.error("无法读取提供方投影；请刷新后重试。")) }
    }
}
