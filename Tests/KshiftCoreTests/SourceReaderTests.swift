import KshiftCore
import KshiftPresentation
import KshiftUI
import XCTest

@MainActor
final class SourceReaderTests: XCTestCase {
    func testSourceDocumentJSONDecodesBoundedProjection() throws {
        let data = Data(
            """
            {
              "object": {
                "object_id": "github-object-211",
                "binding_id": "binding-kshift",
                "kind": "discussion",
                "external_object_id": "211",
                "source_version": "2026-12-01T14:20:00Z",
                "title": "RFC",
                "source_url": "https://github.com/wyz541/Kshift/discussions/211",
                "last_synced_at": "2026-12-01T14:55:00Z",
                "freshness": "stale",
                "metadata": {"labels": ["area:ui"]},
                "is_truncated": false,
                "visibility": "visible"
              },
              "body_markdown": "## GitHub original\\n\\nRaw body",
              "body_is_truncated": true,
              "comments": [{
                "comment_id": "comment-1",
                "external_comment_id": "IC_1",
                "body_markdown": "provider ordered comment",
                "is_truncated": false,
                "provider_position": 1,
                "source_url": "https://github.com/wyz541/Kshift/discussions/211#discussioncomment-1"
              }],
              "next_comment_page_token": "comments-page-2",
              "comments_are_truncated": true,
              "permission": {
                "allowed": true,
                "effective_access": "read",
                "reason": "allowed",
                "github_user_id": 5415
              }
            }
            """.utf8
        )

        let page = try JSONDecoder().decode(SourceReaderPage.self, from: data)

        XCTAssertEqual(page.object.kind, .discussion)
        XCTAssertEqual(page.object.freshness, .stale)
        XCTAssertEqual(page.bodyMarkdown, "## GitHub original\n\nRaw body")
        XCTAssertTrue(page.bodyIsTruncated)
        XCTAssertEqual(page.comments.first?.providerPosition, 1)
        XCTAssertEqual(page.comments.first?.sourceURL, "https://github.com/wyz541/Kshift/discussions/211#discussioncomment-1")
        XCTAssertEqual(page.commentsAreTruncated, true)
        XCTAssertEqual(page.nextCommentPageToken, "comments-page-2")
        XCTAssertEqual(page.availability, .stale)
    }

    func testUnauthorizedAndDeletedPagesHideSource() throws {
        let identity = KshiftSourceReaderDemo.issue
        let base = try makePage(
            identity: identity,
            freshness: .fresh,
            visibility: .visible,
            allowed: true,
            reason: .allowed,
            comments: []
        )
        let unauthorized = SourceReaderPage(
            object: SourceReaderObject(
                objectID: base.object.objectID,
                bindingID: base.object.bindingID,
                kind: base.object.kind,
                externalObjectID: base.object.externalObjectID,
                parentExternalObjectID: nil,
                sourceVersion: base.object.sourceVersion,
                title: base.object.title,
                workflowState: nil,
                authorLogin: nil,
                sourceURL: base.object.sourceURL,
                externalUpdatedAt: nil,
                lastSyncedAt: nil,
                freshness: .fresh,
                metadata: nil,
                isTruncated: false,
                visibility: .visible,
                tombstonedAt: nil
            ),
            bodyMarkdown: "hidden",
            bodyIsTruncated: false,
            comments: [],
            nextCommentPageToken: nil,
            permission: SourceReaderPermissionInfo(
                allowed: false,
                effectiveAccess: .none,
                reason: .permissionUnverified,
                checkedAt: nil,
                sourceVersion: nil,
                githubUserID: nil
            )
        )
        let deleted = SourceReaderPage(
            object: SourceReaderObject(
                objectID: base.object.objectID,
                bindingID: base.object.bindingID,
                kind: base.object.kind,
                externalObjectID: base.object.externalObjectID,
                parentExternalObjectID: nil,
                sourceVersion: base.object.sourceVersion,
                title: base.object.title,
                workflowState: nil,
                authorLogin: nil,
                sourceURL: base.object.sourceURL,
                externalUpdatedAt: nil,
                lastSyncedAt: nil,
                freshness: .fresh,
                metadata: nil,
                isTruncated: false,
                visibility: .deleted,
                tombstonedAt: nil
            ),
            bodyMarkdown: "hidden",
            bodyIsTruncated: false,
            comments: [],
            nextCommentPageToken: nil,
            permission: base.permission
        )

        XCTAssertEqual(unauthorized.availability, .unauthorized)
        XCTAssertEqual(deleted.availability, .deleted)
    }

    func testViewModelMaintainsProviderOrderAcrossPagination() async throws {
        let identity = KshiftSourceReaderDemo.issue
        let first = try makePage(
            identity: identity,
            freshness: .fresh,
            visibility: .visible,
            allowed: true,
            reason: .allowed,
            comments: [
                comment(id: "2", position: 2),
                comment(id: "1", position: 1),
            ],
            nextToken: "page-2"
        )
        let second = try makePage(
            identity: identity,
            freshness: .fresh,
            visibility: .visible,
            allowed: true,
            reason: .allowed,
            comments: [
                comment(id: "2", position: 2),
                comment(id: "3", position: 3),
            ]
        )
        let boundary = StubSourceReaderBoundary(identity: identity, pages: [first, second])
        let model = KshiftSourceReaderViewModel(identity: identity, boundary: boundary)

        await model.loadInitialIfNeeded()
        XCTAssertEqual(model.comments.map(\.externalCommentID), ["IC_1", "IC_2"])
        await model.loadMoreComments()
        XCTAssertEqual(model.comments.map(\.externalCommentID), ["IC_1", "IC_2", "IC_3"])
    }

    func testRegistryFocusesDefaultAndAllowsExplicitCopies() {
        let registry = KshiftSourceReaderWindowRegistry()
        let identity = KshiftSourceReaderDemo.issue

        let first = registry.windowValue(for: identity, mode: .focusExisting)
        let focused = registry.windowValue(for: identity, mode: .focusExisting)
        let duplicate = registry.windowValue(for: identity, mode: .duplicate)

        XCTAssertEqual(first.instanceID, focused.instanceID)
        XCTAssertNotEqual(first.instanceID, duplicate.instanceID)
        XCTAssertEqual(registry.activeWindowCount, 2)

        registry.unregister(instanceID: first.instanceID)
        let nextDefault = registry.windowValue(for: identity, mode: .focusExisting)
        XCTAssertEqual(nextDefault.instanceID, duplicate.instanceID)
    }

    func testRegistryRestoresPersistedWindowValue() {
        let identity = KshiftSourceReaderDemo.pullRequest
        let persisted = SourceReaderWindowValue(identity: identity)
        let regenerated = KshiftSourceReaderWindowRegistry()

        regenerated.register(persisted)

        XCTAssertEqual(
            regenerated.windowValue(for: identity, mode: .focusExisting),
            persisted
        )
        XCTAssertEqual(regenerated.activeWindowCount, 1)
    }

    func testWorkItemPeekRequestMapsToStableSourceIdentity() throws {
        let request = KshiftOpenSourceRequest(
            itemID: WorkItemID(
                projectID: "project-focus",
                provider: .github,
                kind: .pullRequest,
                objectID: "work-item-241"
            ),
            projectID: "project-focus",
            bindingID: "binding-kshift",
            objectID: "github-object-241",
            webURL: "https://github.com/wyz541/Kshift/pull/241",
            sourceVersion: "2026-12-01T15:46:21Z",
            freshness: .fresh
        )
        let project = ProjectSummary(
            id: "project-focus",
            name: "Launch Room",
            code: "FOCUS",
            colorHex: "#0A84FF",
            timeZone: "Asia/Shanghai",
            memberIDs: [],
            revision: 1
        )

        let identity = try XCTUnwrap(
            KshiftRuntimeEnvironment.makeSourceReaderIdentity(from: request, project: project)
        )

        XCTAssertEqual(identity.project.projectName, "Launch Room")
        XCTAssertEqual(identity.project.repositoryFullName, "wyz541/Kshift")
        XCTAssertEqual(identity.project.host, "github.com")
        XCTAssertEqual(identity.bindingID, "binding-kshift")
        XCTAssertEqual(identity.objectID, "github-object-241")
        XCTAssertEqual(identity.externalObjectID, "241")
        XCTAssertEqual(identity.kind, .pullRequest)
    }

    private func makePage(
        identity: SourceReaderIdentity,
        freshness: SourceReaderFreshness,
        visibility: SourceReaderVisibility,
        allowed: Bool,
        reason: SourceReaderPermissionReason,
        comments: [SourceReaderComment],
        nextToken: String? = nil
    ) throws -> SourceReaderPage {
        SourceReaderPage(
            object: SourceReaderObject(
                objectID: identity.objectID,
                bindingID: identity.bindingID,
                kind: identity.kind,
                externalObjectID: identity.externalObjectID,
                parentExternalObjectID: nil,
                sourceVersion: identity.sourceVersion,
                title: identity.title,
                workflowState: "open",
                authorLogin: "wyz541",
                sourceURL: identity.sourceURL,
                externalUpdatedAt: identity.sourceVersion,
                lastSyncedAt: "2026-12-01T14:55:00Z",
                freshness: freshness,
                metadata: nil,
                isTruncated: false,
                visibility: visibility,
                tombstonedAt: nil
            ),
            bodyMarkdown: "GitHub original",
            bodyIsTruncated: false,
            comments: comments,
            nextCommentPageToken: nextToken,
            permission: SourceReaderPermissionInfo(
                allowed: allowed,
                effectiveAccess: allowed ? .read : .none,
                reason: reason,
                checkedAt: nil,
                sourceVersion: identity.sourceVersion,
                githubUserID: 5415
            )
        )
    }

    private func comment(id: String, position: Int64) -> SourceReaderComment {
        SourceReaderComment(
            commentID: "comment-\(id)",
            externalCommentID: "IC_\(id)",
            parentExternalCommentID: nil,
            authorLogin: "author",
            bodyMarkdown: "comment \(id)",
            isTruncated: false,
            sourceCreatedAt: nil,
            sourceUpdatedAt: nil,
            providerPosition: position
        )
    }
}

private actor StubSourceReaderBoundary: KshiftSourceReaderBoundary {
    let identity: SourceReaderIdentity
    let pages: [SourceReaderPage]
    private var callCount = 0

    init(identity: SourceReaderIdentity, pages: [SourceReaderPage]) {
        self.identity = identity
        self.pages = pages
    }

    func loadSourceDocument(
        identity: SourceReaderIdentity,
        commentPageToken: String?,
        commentPageSize: UInt32
    ) async throws -> SourceReaderPage {
        defer { callCount += 1 }
        return pages[min(callCount, pages.count - 1)]
    }
}
