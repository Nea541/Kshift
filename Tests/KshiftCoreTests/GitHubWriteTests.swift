import KshiftCore
@testable import KshiftUI
import XCTest

final class GitHubWriteContractTests: XCTestCase {
    func testOperationJSONDecodesAllStatesAndActorEvidence() throws {
        for state in GitHubWriteOperationState.allCases {
            let data = Data(
                """
                {
                  "operation_id": "operation-\(state.rawValue)",
                  "command_id": "command-1",
                  "project_id": "project-1",
                  "binding_id": "binding-1",
                  "kind": "add_comment",
                  "state": "\(state.rawValue)",
                  "target_object_id": "object-1",
                  "expected_projection_revision": 7,
                  "expected_source_version": "source-v1",
                  "request_summary": {"kind": "add_comment", "body_sha256": "abc"},
                  "attempt_count": 1,
                  "retryable": false,
                  "requires_reconciliation": \(state == .unknown),
                  "error_class": \(state == .unknown ? "\"ambiguous\"" : "null"),
                  "error_message": \(state == .unknown ? "\"ambiguous result\"" : "null"),
                  "result": null,
                  "created_at": "2026-12-02T00:00:00Z",
                  "updated_at": "2026-12-02T00:00:01Z",
                  "completed_at": null,
                  "github_actor_id": 9001,
                  "github_actor_login": "octocat"
                }
                """.utf8
            )
            let operation = try JSONDecoder().decode(GitHubWriteOperation.self, from: data)
            XCTAssertEqual(operation.state, state)
            XCTAssertEqual(operation.githubActorLogin, "octocat")
            XCTAssertEqual(operation.requestSummary["kind"]?.stringValue, "add_comment")
        }
    }

    func testMutationEncodesContractShapeWithoutUIOnlyFields() throws {
        let mutation = GitHubWriteMutation.setLabels(
            targetObjectID: "object-1",
            expectedSourceVersion: "source-v1",
            labels: ["type:task", "area:ui"]
        )
        let data = try JSONEncoder().encode(mutation)
        let value = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(value["kind"] as? String, "set_labels")
        XCTAssertEqual(value["target_object_id"] as? String, "object-1")
        XCTAssertEqual(value["expected_source_version"] as? String, "source-v1")
        XCTAssertEqual(value["labels"] as? [String], ["type:task", "area:ui"])
        XCTAssertNil(value["summary"])
    }
}

final class DemoGitHubWriteTests: XCTestCase {
    private func submission(_ body: String = "Demo comment") -> GitHubWriteSubmission {
        GitHubWriteSubmission(
            projectID: "project-focus",
            bindingID: "demo-github-binding",
            commandID: "command-\(UUID().uuidString)",
            mutation: .addComment(
                targetObjectID: "projection-issue-230",
                expectedSourceVersion: "demo-source-v1",
                bodyMarkdown: body
            )
        )
    }

    func testDemoClientCoversPendingConfirmedFailedAndUnknown() async throws {
        let client = DemoKshiftClient(
            githubOperationScenarios: [
                DemoGitHubOperationScenario(followUpStates: [.confirmed]),
                DemoGitHubOperationScenario(
                    followUpStates: [.failed],
                    errorClass: .permissionDenied,
                    retryable: true
                ),
                DemoGitHubOperationScenario(
                    followUpStates: [.unknown],
                    errorClass: .ambiguous
                ),
                DemoGitHubOperationScenario(followUpStates: []),
            ]
        )

        let confirmedPending = try await client.submitGitHubMutation(submission("confirmed"))
        XCTAssertEqual(confirmedPending.state, .pending)
        let confirmed = try await client.getGitHubOperation(
            projectID: confirmedPending.projectID,
            operationID: confirmedPending.operationID
        )
        XCTAssertEqual(confirmed.state, .confirmed)
        XCTAssertNotNil(confirmed.result)

        let failedPending = try await client.submitGitHubMutation(submission("failed"))
        let failed = try await client.getGitHubOperation(
            projectID: failedPending.projectID,
            operationID: failedPending.operationID
        )
        XCTAssertEqual(failed.state, .failed)
        XCTAssertEqual(failed.errorClass, .permissionDenied)
        XCTAssertTrue(failed.retryable)

        let unknownPending = try await client.submitGitHubMutation(submission("unknown"))
        let unknown = try await client.getGitHubOperation(
            projectID: unknownPending.projectID,
            operationID: unknownPending.operationID
        )
        XCTAssertEqual(unknown.state, .unknown)
        XCTAssertTrue(unknown.requiresReconciliation)

        let stillPending = try await client.submitGitHubMutation(submission("pending"))
        let pending = try await client.getGitHubOperation(
            projectID: stillPending.projectID,
            operationID: stillPending.operationID
        )
        XCTAssertEqual(pending.state, .pending)
    }

    func testUnknownCanBeReconciledAndFailedCanBeAbandoned() async throws {
        let client = DemoKshiftClient(
            githubOperationScenarios: [
                DemoGitHubOperationScenario(followUpStates: [.unknown], errorClass: .ambiguous),
            ]
        )
        let submitted = try await client.submitGitHubMutation(submission())
        _ = try await client.getGitHubOperation(
            projectID: submitted.projectID,
            operationID: submitted.operationID
        )
        let queued = try await client.reconcileGitHubOperation(
            projectID: submitted.projectID,
            operationID: submitted.operationID
        )
        XCTAssertEqual(queued.state, .pending)
        let resolved = try await client.getGitHubOperation(
            projectID: submitted.projectID,
            operationID: submitted.operationID
        )
        XCTAssertEqual(resolved.state, .confirmed)

        let failedClient = DemoKshiftClient(
            githubOperationScenarios: [
                DemoGitHubOperationScenario(
                    followUpStates: [.failed],
                    errorClass: .permissionDenied,
                    retryable: true
                )
            ]
        )
        let failedSubmission = try await failedClient.submitGitHubMutation(submission("abandon"))
        _ = try await failedClient.getGitHubOperation(
            projectID: failedSubmission.projectID,
            operationID: failedSubmission.operationID
        )
        let abandoned = try await failedClient.abandonGitHubOperation(
            projectID: failedSubmission.projectID,
            operationID: failedSubmission.operationID,
            reason: "Verified as not needed"
        )
        XCTAssertEqual(abandoned.state, .failed)
        XCTAssertEqual(abandoned.errorClass, .abandoned)
    }
}

@MainActor
final class GitHubWriteControllerTests: XCTestCase {
    func testConfirmationCancelDoesNotSubmitAndConfirmSubmitsOnce() async {
        let boundary = GitHubWriteSpy()
        let controller = GitHubWriteController(projectID: "project-1", boundary: boundary)
        controller.prepare(confirmation())

        controller.cancelConfirmation()
        let cancelledCount = await boundary.submitCount()
        XCTAssertEqual(cancelledCount, 0)
        XCTAssertEqual(controller.cancelledConfirmationCount, 1)

        controller.prepare(confirmation())
        await controller.submitConfirmed()
        let submittedCount = await boundary.submitCount()
        XCTAssertEqual(submittedCount, 1)
        XCTAssertEqual(controller.operation?.state, .pending)
    }

    func testControllerMapsUnknownOperationToReconcileActions() async {
        let boundary = GitHubWriteSpy()
        let controller = GitHubWriteController(projectID: "project-1", boundary: boundary)
        let confirmation = confirmation()
        await boundary.seedUnknown(confirmation.submission)
        controller.loadEvidence(confirmation: confirmation, state: .unknown)
        XCTAssertTrue(controller.canReconcile)
        XCTAssertFalse(controller.canRetry)
        await controller.reconcile()
        XCTAssertEqual(controller.operation?.state, .pending)
    }

    private func confirmation() -> GitHubWriteConfirmation {
        GitHubWriteConfirmation(
            submission: GitHubWriteSubmission(
                projectID: "project-1",
                bindingID: "binding-1",
                commandID: "command-1",
                mutation: .addComment(
                    targetObjectID: "object-1",
                    expectedSourceVersion: "source-v1",
                    bodyMarkdown: "comment"
                )
            ),
            targetTitle: "Issue · Test",
            targetKind: "Issue",
            repository: "wyz541/Kshift",
            projectRole: "编辑者",
            githubAccess: "可写",
            sourceVersion: "source-v1",
            targetWebURL: URL(string: "https://github.com/wyz541/Kshift/issues/230"),
            targetObjectID: "object-1"
        )
    }
}

private actor GitHubWriteSpy: KshiftGitHubWriteBoundary {
    private var submissions = 0
    private var operation: GitHubWriteOperation?

    func submitCount() -> Int { submissions }

    func seedUnknown(_ submission: GitHubWriteSubmission) {
        operation = makeOperation(state: .unknown, submission: submission)
    }

    func submitGitHubMutation(_ submission: GitHubWriteSubmission) async throws -> GitHubWriteOperation {
        submissions += 1
        let value = makeOperation(state: .pending, submission: submission)
        operation = value
        return value
    }

    func getGitHubOperation(projectID: String, operationID: String) async throws -> GitHubWriteOperation {
        guard let operation else { throw GitHubWriteBoundaryError.notFound("missing") }
        return operation
    }

    func listGitHubOperations(
        projectID: String,
        bindingID: String?,
        pageSize: UInt32,
        pageToken: String?
    ) async throws -> GitHubWriteOperationPage {
        GitHubWriteOperationPage(operations: operation.map { [$0] } ?? [], nextPageToken: nil)
    }

    func reconcileGitHubOperation(projectID: String, operationID: String) async throws -> GitHubWriteOperation {
        guard var operation else { throw GitHubWriteBoundaryError.notFound("missing") }
        operation.state = .pending
        self.operation = operation
        return operation
    }

    func retryGitHubOperation(projectID: String, operationID: String) async throws -> GitHubWriteOperation {
        guard var operation else { throw GitHubWriteBoundaryError.notFound("missing") }
        operation.state = .pending
        self.operation = operation
        return operation
    }

    func abandonGitHubOperation(
        projectID: String,
        operationID: String,
        reason: String
    ) async throws -> GitHubWriteOperation {
        guard var operation else { throw GitHubWriteBoundaryError.notFound("missing") }
        operation.state = .failed
        operation.errorClass = .abandoned
        self.operation = operation
        return operation
    }

    private func makeOperation(
        state: GitHubWriteOperationState,
        submission: GitHubWriteSubmission
    ) -> GitHubWriteOperation {
        GitHubWriteOperation(
            operationID: "operation-1",
            commandID: submission.commandID,
            projectID: submission.projectID,
            bindingID: submission.bindingID,
            kind: submission.mutation.kind,
            state: state,
            targetObjectID: submission.mutation.targetObjectID,
            expectedProjectionRevision: nil,
            expectedSourceVersion: submission.mutation.expectedSourceVersion,
            requestSummary: .object(["summary": .string(submission.mutation.summary)]),
            attemptCount: 0,
            retryable: false,
            requiresReconciliation: state == .unknown,
            errorClass: state == .unknown ? .ambiguous : nil,
            errorMessage: nil,
            result: nil,
            createdAt: "2026-12-02T00:00:00Z",
            updatedAt: "2026-12-02T00:00:00Z",
            completedAt: nil,
            githubActorID: 9001,
            githubActorLogin: "octocat"
        )
    }
}
