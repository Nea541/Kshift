import Foundation
import XCTest
@testable import KshiftCore

final class GitHubImportModelsTests: XCTestCase {
    func testAuthorizationStatusDecodesExplicitReauthorization() throws {
        let data = Data(
            """
            {
              "connection_id": "connection-1",
              "state": "reauth_required",
              "github_user_id": 9001,
              "login": "octocat",
              "checked_at": "2026-12-02T03:00:00Z",
              "action_url": "https://github.com/settings/connections/applications/client-1",
              "message": "renew authorization"
            }
            """.utf8
        )
        let status = try JSONDecoder().decode(GitHubAuthorizationStatus.self, from: data)
        XCTAssertEqual(status.state, .reauthRequired)
        XCTAssertEqual(status.githubUserID, 9001)
        XCTAssertEqual(status.login, "octocat")
        XCTAssertEqual(status.actionURL?.host, "github.com")
    }

    func testBindingAndSyncSnapshotDecodeBackfillCheckpoint() throws {
        let data = Data(
            """
            {
              "binding": {
                "binding_id": "binding-1",
                "project_id": "project-1",
                "connection_id": "connection-1",
                "repository": {
                  "repository_id": 42,
                  "full_name": "wyz541/Kshift",
                  "visibility": "private",
                  "default_branch": "main",
                  "archived": false,
                  "source_url": "https://github.com/wyz541/Kshift"
                },
                "freshness": "backfilling",
                "projection_revision": 3,
                "version": 1
              },
              "scan_generation": 1,
              "backfill_complete": false,
              "completed_streams": 2,
              "total_streams": 5,
              "pending_streams": 3,
              "run_state": "running",
              "pages_seen": 8,
              "objects_seen": 96,
              "objects_changed": 72
            }
            """.utf8
        )
        let snapshot = try JSONDecoder().decode(GitHubSyncSnapshot.self, from: data)
        XCTAssertEqual(snapshot.binding.repository?.fullName, "wyz541/Kshift")
        XCTAssertEqual(snapshot.binding.freshness, .backfilling)
        XCTAssertEqual(snapshot.completedStreams, 2)
        XCTAssertEqual(snapshot.pendingStreams, 3)
        XCTAssertEqual(snapshot.completionFraction, 2.0 / 5.0, accuracy: 0.0001)
    }

    func testProjectSummaryCarriesGitHubBindingThroughCodable() throws {
        let repository = GitHubRepositorySummary(
            repositoryID: 42,
            fullName: "wyz541/Kshift",
            visibility: "private",
            defaultBranch: "main",
            archived: false,
            sourceURL: URL(string: "https://github.com/wyz541/Kshift")!
        )
        let binding = GitHubBindingSummary(
            bindingID: "binding-1",
            projectID: "project-1",
            connectionID: "connection-1",
            repository: repository,
            freshness: .fresh,
            projectionRevision: 9,
            version: 2,
            permissionAllowed: true,
            permissionReason: "allowed"
        )
        let project = ProjectSummary(
            id: "project-1",
            name: "Kshift",
            code: "KSHIFT",
            colorHex: "#0A84FF",
            timeZone: "Asia/Shanghai",
            memberIDs: ["person-1"],
            revision: 3,
            githubBinding: binding
        )

        let data = try JSONEncoder().encode(project)
        let decoded = try JSONDecoder().decode(ProjectSummary.self, from: data)
        XCTAssertEqual(decoded.githubBinding?.repository?.fullName, "wyz541/Kshift")
        XCTAssertEqual(decoded.githubBinding?.freshness, .fresh)
    }
}
