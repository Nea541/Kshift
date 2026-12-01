import Foundation
import KshiftCore
import KshiftPresentation
@testable import KshiftUI
import XCTest

@MainActor
final class Acceptance231SentinelTests: XCTestCase {
    func testRawSourceSentinelDoesNotEnterDerivedWorkItemOrPeekRequest() async throws {
        let rawSentinel = "RAW_GITHUB_SENTINEL_231"
        let derivedSentinel = "DERIVED_KSHIFT_SENTINEL_231"
        let identity = KshiftSourceReaderDemo.issue
        let page = try makePage(
            identity: identity,
            body: "## GitHub raw\n\n\(rawSentinel)",
            comments: [
                SourceReaderComment(
                    commentID: "raw-comment-231",
                    externalCommentID: "IC_RAW_231",
                    parentExternalCommentID: nil,
                    authorLogin: "wyz541",
                    bodyMarkdown: rawSentinel,
                    isTruncated: false,
                    sourceCreatedAt: "2026-12-02T00:00:00Z",
                    sourceUpdatedAt: nil,
                    providerPosition: 1
                )
            ]
        )
        let item = WorkItem(
            id: WorkItemID(
                projectID: identity.project.projectID,
                provider: .github,
                kind: .discussion,
                objectID: identity.objectID
            ),
            kind: .discussion,
            title: identity.title ?? "Discussion",
            summary: derivedSentinel,
            source: WorkItemSource(
                provider: .github,
                displayName: "wyz541/Kshift",
                bindingID: identity.bindingID,
                objectID: identity.objectID,
                externalObjectID: identity.externalObjectID,
                webURL: identity.sourceURL,
                sourceVersion: identity.sourceVersion,
                freshness: .fresh,
                visibility: .visible
            )
        )
        let request = KshiftOpenSourceRequest(
            itemID: item.id,
            projectID: identity.project.projectID,
            bindingID: identity.bindingID,
            objectID: identity.objectID,
            webURL: identity.sourceURL,
            sourceVersion: identity.sourceVersion,
            freshness: .fresh
        )

        let pageJSON = try XCTUnwrap(String(data: JSONEncoder().encode(page), encoding: .utf8))
        let itemJSON = try XCTUnwrap(String(data: JSONEncoder().encode(item), encoding: .utf8))
        let requestJSON = try XCTUnwrap(String(
            data: JSONSerialization.data(
                withJSONObject: [
                    "item_id": request.itemID.id,
                    "project_id": request.projectID,
                    "binding_id": request.bindingID ?? "",
                    "object_id": request.objectID,
                    "web_url": request.webURL ?? "",
                    "source_version": request.sourceVersion ?? "",
                    "freshness": request.freshness.rawValue,
                ],
                options: [.sortedKeys]
            ),
            encoding: .utf8
        ))

        XCTAssertTrue(pageJSON.contains(rawSentinel))
        XCTAssertTrue(itemJSON.contains(derivedSentinel))
        XCTAssertFalse(itemJSON.contains(rawSentinel))
        XCTAssertFalse(requestJSON.contains(rawSentinel))
        XCTAssertFalse(requestJSON.contains(derivedSentinel))

        let model = KshiftSourceReaderViewModel(
            identity: identity,
            boundary: AcceptanceSourceReaderBoundary(page: page)
        )
        await model.loadInitialIfNeeded()

        XCTAssertEqual(model.page?.bodyMarkdown, "## GitHub raw\n\n\(rawSentinel)")
        XCTAssertEqual(model.comments.map(\.bodyMarkdown), [rawSentinel])
        XCTAssertFalse(model.page?.bodyMarkdown.contains(derivedSentinel) ?? true)
    }

    func testUnknownWriteRequiresReconciliationAndCannotRetry() async throws {
        let client = DemoKshiftClient(
            githubOperationScenarios: [
                DemoGitHubOperationScenario(
                    followUpStates: [.unknown],
                    errorClass: .ambiguous
                )
            ]
        )
        let submission = GitHubWriteSubmission(
            projectID: "project-focus",
            bindingID: "demo-github-binding",
            commandID: "acceptance-231-unknown-command",
            mutation: .createIssue(
                title: "Acceptance unknown",
                bodyMarkdown: "Acceptance unknown sentinel"
            )
        )

        let pending = try await client.submitGitHubMutation(submission)
        let unknown = try await client.getGitHubOperation(
            projectID: pending.projectID,
            operationID: pending.operationID
        )
        XCTAssertEqual(unknown.state, .unknown)
        XCTAssertTrue(unknown.requiresReconciliation)

        do {
            _ = try await client.retryGitHubOperation(
                projectID: unknown.projectID,
                operationID: unknown.operationID
            )
            XCTFail("unknown operation must not be retryable")
        } catch let error as GitHubWriteBoundaryError {
            guard case .conflict = error else {
                return XCTFail("expected retry conflict, got \(error)")
            }
        }

        let reconciling = try await client.reconcileGitHubOperation(
            projectID: unknown.projectID,
            operationID: unknown.operationID
        )
        XCTAssertEqual(reconciling.state, .pending)
        XCTAssertTrue(reconciling.requiresReconciliation)
    }

    private func makePage(
        identity: SourceReaderIdentity,
        body: String,
        comments: [SourceReaderComment]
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
                lastSyncedAt: "2026-12-02T00:00:01Z",
                freshness: .fresh,
                metadata: nil,
                isTruncated: false,
                visibility: .visible,
                tombstonedAt: nil
            ),
            bodyMarkdown: body,
            bodyIsTruncated: false,
            comments: comments,
            nextCommentPageToken: nil,
            permission: SourceReaderPermissionInfo(
                allowed: true,
                effectiveAccess: .read,
                reason: .allowed,
                checkedAt: "2026-12-02T00:00:02Z",
                sourceVersion: identity.sourceVersion,
                githubUserID: 541
            )
        )
    }
}

private actor AcceptanceSourceReaderBoundary: KshiftSourceReaderBoundary {
    let page: SourceReaderPage

    init(page: SourceReaderPage) {
        self.page = page
    }

    func loadSourceDocument(
        identity: SourceReaderIdentity,
        commentPageToken: String?,
        commentPageSize: UInt32
    ) async throws -> SourceReaderPage {
        page
    }
}
