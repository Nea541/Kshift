import Foundation
import XCTest
@testable import KshiftCore

final class WorkspaceContractMappingTests: XCTestCase {
    func testProjectSummaryDecodesLegacyMissingAndEmptyWorkspaceIDs() throws {
        let json = """
        [
          {"id":"p-missing","name":"Missing","code":"MISS","color_hex":"#0A84FF","time_zone":"UTC","member_ids":[],"revision":1},
          {"id":"p-empty","name":"Empty","code":"EMPTY","color_hex":"#0A84FF","time_zone":"UTC","member_ids":[],"revision":2,"workspace_id":"","role":""},
          {"id":"p-null","name":"Null","code":"NULL","color_hex":"#0A84FF","time_zone":"UTC","member_ids":[],"revision":3,"workspace_id":null,"role":null},
          {"id":"p-team","name":"Team","code":"TEAM","color_hex":"#5E5CE6","time_zone":"Asia/Shanghai","member_ids":[],"revision":4,"workspace_id":"workspace-team","role":"admin"}
        ]
        """
        let projects = try JSONDecoder().decode([ProjectSummary].self, from: Data(json.utf8))
        XCTAssertEqual(projects.count, 4)
        XCTAssertNil(projects[0].workspaceID)
        XCTAssertNil(projects[1].workspaceID)
        XCTAssertNil(projects[1].role)
        XCTAssertNil(projects[2].workspaceID)
        XCTAssertNil(projects[2].role)
        XCTAssertEqual(projects[3].workspaceID, "workspace-team")
        XCTAssertEqual(projects[3].role, .admin)
    }

    func testRustWorkspaceListAndProjectMappingPreserveRolesAndOrdering() throws {
        let listJSON = """
        {
          "workspaces": [
            {
              "id": "workspace-team",
              "name": "Launch Team",
              "kind": "team",
              "color_hex": "#5e5ce6",
              "version": 2,
              "role": "admin",
              "created_at": "2026-12-18T00:00:00Z",
              "updated_at": "2026-12-18T00:01:00Z"
            },
            {
              "id": "workspace-personal",
              "name": "个人空间",
              "kind": "personal",
              "color_hex": "#0A84FF",
              "version": 1,
              "role": "owner",
              "created_at": "2026-12-18T00:00:00Z",
              "updated_at": "2026-12-18T00:00:00Z"
            }
          ]
        }
        """
        let workspaces = try RustClient.decodeWorkspaces(Data(listJSON.utf8))
        XCTAssertEqual(workspaces.map(\.id), ["workspace-personal", "workspace-team"])
        XCTAssertEqual(workspaces[1].role, .admin)
        XCTAssertEqual(workspaces[1].colorHex, "#5E5CE6")
        XCTAssertEqual(workspaces[1].version, 2)

        let projectsJSON = """
        {
          "workspace_id": "workspace-team",
          "projects": [
            {
              "id": "project-restricted",
              "workspace_id": "workspace-team",
              "name": "Archive",
              "time_zone": "Asia/Shanghai",
              "current_revision": 1,
              "role": null
            },
            {
              "id": "project-admin",
              "workspace_id": "workspace-team",
              "name": "Roadmap",
              "time_zone": "Asia/Shanghai",
              "current_revision": 3,
              "role": "admin"
            }
          ]
        }
        """
        let projects = try RustClient.decodeWorkspaceProjects(Data(projectsJSON.utf8))
        XCTAssertEqual(projects.map(\.id), ["project-restricted", "project-admin"])
        XCTAssertEqual(projects[0].workspaceID, "workspace-team")
        XCTAssertNil(projects[0].role)
        XCTAssertEqual(projects[1].role, .admin)
    }

    func testWorkspaceSnapshotCandidatesAndCommandResultDecodeContractJSON() throws {
        let snapshotJSON = """
        {
          "schema_version": "1",
          "workspace": {
            "id": "workspace-team",
            "name": "Launch Team",
            "kind": "team",
            "color_hex": "#5E5CE6",
            "version": 4,
            "created_at": "2026-12-18T00:00:00Z",
            "updated_at": "2026-12-18T00:04:00Z"
          },
          "actor_role": "admin",
          "users": [{"id": "user-1", "display_name": "Mia Chen"}],
          "members": [{"user_id": "user-1", "role": "owner"}],
          "generated_at": "2026-12-18T00:05:00Z"
        }
        """
        let snapshot = try RustClient.decodeWorkspaceSnapshot(Data(snapshotJSON.utf8))
        XCTAssertEqual(snapshot.schemaVersion, "1")
        XCTAssertEqual(snapshot.actorRole, .admin)
        XCTAssertEqual(snapshot.workspace.version, 4)
        XCTAssertEqual(snapshot.memberSummaries.map(\.displayName), ["Mia Chen"])
        XCTAssertEqual(snapshot.memberSummaries.map(\.role), [.owner])

        let candidatesJSON = """
        {
          "candidates": [
            {"id": "user-2", "display_name": "Noah Li"}
          ]
        }
        """
        let candidates = try RustClient.decodeWorkspaceCandidates(Data(candidatesJSON.utf8))
        XCTAssertEqual(candidates.map(\.displayName), ["Noah Li"])

        let resultJSON = """
        {
          "command_id": "cmd-1",
          "workspace_version": 5,
          "workspace": {
            "id": "workspace-team",
            "name": "Launch Team 2",
            "kind": "team",
            "color_hex": "#5E5CE6",
            "version": 5,
            "created_at": "2026-12-18T00:00:00Z",
            "updated_at": "2026-12-18T00:05:00Z"
          },
          "removed_user_id": "user-2"
        }
        """
        let result = try RustClient.decodeWorkspaceCommandResult(Data(resultJSON.utf8))
        XCTAssertEqual(result.workspaceVersion, 5)
        XCTAssertEqual(result.removedUserID, "user-2")
        XCTAssertNil(result.member)
    }

    func testWorkspaceCommandEncodingUsesStrictSnakeCaseEnvelopeAndOmitsNilFields() throws {
        let createData = try RustClient.encodeWorkspaceCommand(
            clientID: "client-1",
            commandID: "command-1",
            request: WorkspaceCommandRequest(
                workspaceID: "workspace-new",
                expectedWorkspaceVersion: nil,
                command: .createWorkspace(name: "Launch Team", colorHex: "#5E5CE6")
            )
        )
        let createObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: createData) as? [String: Any]
        )
        XCTAssertEqual(createObject["client_id"] as? String, "client-1")
        XCTAssertEqual(createObject["command_id"] as? String, "command-1")
        XCTAssertEqual(createObject["workspace_id"] as? String, "workspace-new")
        XCTAssertNil(createObject["expected_workspace_version"])
        let createCommand = try XCTUnwrap(createObject["command"] as? [String: Any])
        XCTAssertEqual(createCommand["type"] as? String, "create_workspace")
        let createValue = try XCTUnwrap(createCommand["value"] as? [String: Any])
        XCTAssertEqual(createValue["name"] as? String, "Launch Team")
        XCTAssertEqual(createValue["color_hex"] as? String, "#5E5CE6")

        let updateData = try RustClient.encodeWorkspaceCommand(
            clientID: "client-1",
            commandID: "command-2",
            request: WorkspaceCommandRequest(
                workspaceID: "workspace-team",
                expectedWorkspaceVersion: 4,
                command: .updateWorkspace(name: "Renamed", colorHex: nil)
            )
        )
        let updateObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: updateData) as? [String: Any]
        )
        XCTAssertEqual(updateObject["expected_workspace_version"] as? Int, 4)
        let updateCommand = try XCTUnwrap(updateObject["command"] as? [String: Any])
        XCTAssertEqual(updateCommand["type"] as? String, "update_workspace")
        let updateValue = try XCTUnwrap(updateCommand["value"] as? [String: Any])
        XCTAssertEqual(updateValue["name"] as? String, "Renamed")
        XCTAssertNil(updateValue["color_hex"])
    }

    func testWorkspaceInputValidationMatchesContractBounds() {
        XCTAssertEqual(WorkspaceInputValidation.normalizedName("  Launch  "), "Launch")
        XCTAssertNil(WorkspaceInputValidation.normalizedName("   "))
        XCTAssertNotNil(WorkspaceInputValidation.normalizedName(String(repeating: "a", count: 120)))
        XCTAssertNil(WorkspaceInputValidation.normalizedName(String(repeating: "a", count: 121)))
        XCTAssertEqual(WorkspaceInputValidation.normalizedColorHex("#aabbcc"), "#AABBCC")
        XCTAssertNil(WorkspaceInputValidation.normalizedColorHex("#ABCDE"))
        XCTAssertNil(WorkspaceInputValidation.normalizedColorHex("AABBCC"))
        XCTAssertNil(WorkspaceInputValidation.normalizedColorHex("#GGGGGG"))
    }

    func testWorkspaceConflictErrorCarriesCurrentVersionToUserFacingMessage() {
        let error = KshiftClientError.remote(
            KshiftRemoteError(
                code: "workspace_conflict",
                message: "stale",
                workspaceID: "workspace-team",
                currentWorkspaceVersion: 9
            )
        )
        XCTAssertTrue(error.localizedDescription.contains("版本冲突"))
        XCTAssertTrue(error.localizedDescription.contains("9"))
    }
}
