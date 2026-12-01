import Foundation

public enum KshiftSourceReaderDemo {
    public static let launchProject = SourceReaderProjectContext(
        projectID: "project-focus",
        projectName: "Launch Room",
        repositoryFullName: "wyz541/Kshift"
    )

    public static let customerProject = SourceReaderProjectContext(
        projectID: "project-customer",
        projectName: "Customer Follow-up",
        repositoryFullName: "wyz541/kustomer-notes"
    )

    public static let issue = SourceReaderIdentity(
        project: launchProject,
        bindingID: "binding-kshift",
        objectID: "github-object-211",
        kind: .discussion,
        externalObjectID: "211",
        title: "RFC：Kshift GitHub 项目中枢",
        sourceURL: "https://github.com/wyz541/Kshift/discussions/211",
        sourceVersion: "2026-12-01T14:20:00Z"
    )

    public static let pullRequest = SourceReaderIdentity(
        project: customerProject,
        bindingID: "binding-customer",
        objectID: "github-object-241",
        kind: .pullRequest,
        externalObjectID: "241",
        title: "feat(github): implement controlled write actions",
        sourceURL: "https://github.com/wyz541/kustomer-notes/pull/241",
        sourceVersion: "2026-12-01T15:46:21Z"
    )

    public static let staleIssue = SourceReaderIdentity(
        project: launchProject,
        bindingID: "binding-kshift",
        objectID: "github-object-229",
        kind: .issue,
        externalObjectID: "229",
        title: "[Task] 实现独立多实例原文 Source Reader",
        sourceURL: "https://github.com/wyz541/Kshift/issues/229",
        sourceVersion: "2026-12-01T12:00:00Z"
    )

    public static var evidenceWindows: [SourceReaderWindowValue] {
        [
            SourceReaderWindowValue(identity: issue),
            SourceReaderWindowValue(identity: pullRequest),
            SourceReaderWindowValue(identity: staleIssue),
        ]
    }
}

public actor DemoSourceReaderBoundary: KshiftSourceReaderBoundary {
    public init() {}

    public func loadSourceDocument(
        identity: SourceReaderIdentity,
        commentPageToken: String?,
        commentPageSize: UInt32
    ) async throws -> SourceReaderPage {
        try await Task.sleep(for: .milliseconds(220))
        let stale = identity == KshiftSourceReaderDemo.staleIssue
        let freshness: SourceReaderFreshness = stale ? .stale : .fresh
        let comments: [SourceReaderComment]
        if identity == KshiftSourceReaderDemo.issue, commentPageToken == "comments-page-2" {
            comments = [comment(position: 3, author: "noah", body: "分页加载后仍保持 provider order。")]
        } else if identity == KshiftSourceReaderDemo.issue {
            comments = [
                comment(position: 2, author: "noah", body: "多窗口可以同时看不同项目，`⌘⇧O` 再复制当前窗口。"),
                comment(position: 1, author: "mia", body: "右侧 Peek 只承载 Kshift context，原文窗口保持只读。"),
            ]
        } else if identity == KshiftSourceReaderDemo.pullRequest {
            comments = [
                comment(position: 1, author: "noah", body: "写操作结果必须区分 `pending`、`confirmed` 和 `unknown`。"),
            ]
        } else {
            comments = []
        }

        return SourceReaderPage(
            object: SourceReaderObject(
                objectID: identity.objectID,
                bindingID: identity.bindingID,
                kind: identity.kind,
                externalObjectID: identity.externalObjectID,
                parentExternalObjectID: nil,
                sourceVersion: identity.sourceVersion,
                title: identity.title,
                workflowState: stale ? "open" : "active",
                authorLogin: "wyz541",
                sourceURL: identity.sourceURL,
                externalUpdatedAt: identity.sourceVersion,
                lastSyncedAt: "2026-12-01T14:55:00Z",
                freshness: freshness,
                metadata: .object(["labels": .array([.string("area:ui"), .string("type:task")])]),
                isTruncated: false,
                visibility: .visible,
                tombstonedAt: nil
            ),
            bodyMarkdown: body(for: identity),
            bodyIsTruncated: false,
            comments: comments,
            nextCommentPageToken: identity == KshiftSourceReaderDemo.issue && commentPageToken == nil
                ? "comments-page-2"
                : nil,
            permission: SourceReaderPermissionInfo(
                allowed: true,
                effectiveAccess: .read,
                reason: .allowed,
                checkedAt: "2026-12-01T14:56:00Z",
                sourceVersion: identity.sourceVersion,
                githubUserID: 5_415
            )
        )
    }

    private func body(for identity: SourceReaderIdentity) -> String {
        switch identity.kind {
        case .discussion:
            """
            ## RFC：Kshift GitHub 项目中枢

            Kshift 将 GitHub Discussion、Issue、PR 和 Commit 作为来源事实，并把这些对象接入项目的计划、关系、决策与证据闭环。

            - GitHub 继续拥有 Issue、Discussion、PR、comment 和 commit 的原文。
            - Kshift 拥有工作流、项目关系、本地优先级和项目上下文。
            - 原文窗口不注入摘要、AI 结论或进度推断。

            > 来源内容必须始终与 Kshift 加工内容分区显示。
            """
        case .pullRequest:
            """
            ## Summary

            Adds controlled GitHub write operations with an explicit `unknown` state and provider reconciliation.

            ## Verification

            - operation idempotency
            - ambiguous write reconciliation
            - permission intersection

            This is immutable GitHub source content for preview only.
            """
        default:
            """
            ## 目标

            实现独立 modeless Source Reader window，用于查看 GitHub Issue/Discussion 的原文正文、评论和来源元数据。

            ## 约束

            - 右侧 Peek 只展示 Kshift context。
            - 原文窗口保持 GitHub 来源顺序。
            - stale、unauthorized 和 deleted 必须显式呈现。
            """
        }
    }

    private func comment(position: Int64, author: String, body: String) -> SourceReaderComment {
        SourceReaderComment(
            commentID: "comment-\(position)",
            externalCommentID: "IC_\(position)",
            parentExternalCommentID: nil,
            authorLogin: author,
            bodyMarkdown: body,
            isTruncated: false,
            sourceCreatedAt: "2026-12-01T13:0\(position):00Z",
            sourceUpdatedAt: nil,
            providerPosition: position
        )
    }
}
