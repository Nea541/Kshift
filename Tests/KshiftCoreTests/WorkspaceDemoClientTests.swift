import XCTest
@testable import KshiftCore

final class WorkspaceDemoClientTests: XCTestCase {
    func testDemoClientExposesPersonalFirstAndIsolatesProjectLists() async throws {
        let client = DemoKshiftClient()
        let workspaces = try await client.listWorkspaces()
        XCTAssertEqual(workspaces.first?.kind, .personal)
        XCTAssertEqual(workspaces.first?.role, .owner)
        XCTAssertEqual(
            workspaces.map(\.name),
            ["个人空间", "Client Review", "Launch Team"]
        )

        let personalProjects = try await client.listWorkspaceProjects(
            workspaceID: DemoKshiftClient.personalWorkspaceID
        )
        XCTAssertEqual(personalProjects.map(\.id), ["project-focus", "project-customer"])
        XCTAssertTrue(personalProjects.allSatisfy {
            $0.workspaceID == DemoKshiftClient.personalWorkspaceID && $0.role == .admin
        })

        let teamProjects = try await client.listWorkspaceProjects(
            workspaceID: DemoKshiftClient.teamWorkspaceID
        )
        XCTAssertEqual(
            teamProjects.map(\.id),
            ["project-team-roadmap", "project-team-website", "project-team-archive"]
        )
        XCTAssertEqual(teamProjects.last?.role, nil)
        XCTAssertEqual(teamProjects.first?.role, .admin)

        let memberProjects = try await client.listWorkspaceProjects(
            workspaceID: DemoKshiftClient.memberWorkspaceID
        )
        XCTAssertEqual(memberProjects.map(\.id), ["project-client-review"])
        XCTAssertEqual(memberProjects.first?.role, .viewer)
    }

    func testDemoCustomActorHasDefaultPersonalWorkspaceProjectsAndSnapshotAccess() async throws {
        let actorID = "11111111-1111-4111-8111-111111111111"
        let client = DemoKshiftClient(actorID: actorID)

        let workspaces = try await client.listWorkspaces()
        let personal = try XCTUnwrap(
            workspaces.first(where: { $0.id == DemoKshiftClient.personalWorkspaceID })
        )
        XCTAssertEqual(personal.kind, .personal)
        XCTAssertEqual(personal.role, .owner)

        let projects = try await client.listWorkspaceProjects(
            workspaceID: DemoKshiftClient.personalWorkspaceID
        )
        XCTAssertEqual(projects.map(\.id), ["project-focus", "project-customer"])
        XCTAssertTrue(projects.allSatisfy { $0.role == .admin })

        let workspaceSnapshot = try await client.getWorkspaceSnapshot(
            workspaceID: DemoKshiftClient.personalWorkspaceID
        )
        XCTAssertEqual(workspaceSnapshot.members.map(\.userID), [actorID])
        XCTAssertEqual(workspaceSnapshot.members.map(\.role), [.owner])

        let snapshot = try await client.snapshot(projectID: "project-focus")
        XCTAssertEqual(snapshot.project.workspaceID, DemoKshiftClient.personalWorkspaceID)
        XCTAssertEqual(snapshot.project.role, .admin)
        XCTAssertEqual(snapshot.project.memberIDs, [actorID])
        XCTAssertEqual(snapshot.people.map(\.id), [actorID])
        XCTAssertFalse(snapshot.tasks.contains { $0.assigneeIDs.contains("person-noah") })
    }

    func testDemoPersonalWorkspaceExposesOnlyOwnerAndNeverInfersMembersFromAssignees() async throws {
        let client = DemoKshiftClient()
        let personalWorkspaceID = DemoKshiftClient.personalWorkspaceID

        let workspaceSnapshot = try await client.getWorkspaceSnapshot(
            workspaceID: personalWorkspaceID
        )
        XCTAssertEqual(workspaceSnapshot.workspace.kind, .personal)
        XCTAssertEqual(workspaceSnapshot.members.map(\.userID), ["person-mia"])
        XCTAssertEqual(workspaceSnapshot.users.map(\.id), ["person-mia"])

        let projects = try await client.listWorkspaceProjects(workspaceID: personalWorkspaceID)
        XCTAssertEqual(projects.map(\.id), ["project-focus", "project-customer"])
        for project in projects {
            XCTAssertEqual(project.memberIDs, ["person-mia"])
            let snapshot = try await client.snapshot(projectID: project.id)
            XCTAssertEqual(snapshot.people.map(\.id), ["person-mia"])
            XCTAssertTrue(snapshot.tasks.allSatisfy { task in
                task.assigneeIDs.allSatisfy { $0 == "person-mia" }
            })
        }
    }

    func testDemoRejectsAssigneesOutsideWorkspaceAndProjectMembership() async throws {
        let client = DemoKshiftClient()

        let personalCommand = CommandEnvelope(
            expectedRevision: 8,
            actorID: "person-mia",
            command: .create(
                CreateTaskCommand(
                    title: "Invalid personal assignment",
                    notes: "",
                    status: .todo,
                    priority: .medium,
                    assigneeIDs: ["person-noah"],
                    dueDate: "2026-12-25"
                )
            )
        )
        do {
            _ = try await client.execute(projectID: "project-focus", envelope: personalCommand)
            XCTFail("Personal workspace must reject non-owner assignees")
        } catch let KshiftClientError.remote(remote) {
            XCTAssertEqual(remote.code, "invalid_argument")
        }

        let teamInvalidCommand = CommandEnvelope(
            expectedRevision: 2,
            actorID: "person-mia",
            command: .create(
                CreateTaskCommand(
                    title: "Invalid team assignment",
                    notes: "",
                    status: .todo,
                    priority: .medium,
                    assigneeIDs: ["person-lin"],
                    dueDate: "2026-12-25"
                )
            )
        )
        do {
            _ = try await client.execute(
                projectID: "project-team-roadmap",
                envelope: teamInvalidCommand
            )
            XCTFail("Project must reject an assignee who is not a workspace/project member")
        } catch let KshiftClientError.remote(remote) {
            XCTAssertEqual(remote.code, "invalid_argument")
        }

        let teamValidCommand = CommandEnvelope(
            expectedRevision: 2,
            actorID: "person-mia",
            command: .create(
                CreateTaskCommand(
                    title: "Valid team assignment",
                    notes: "",
                    status: .todo,
                    priority: .medium,
                    assigneeIDs: ["person-noah"],
                    dueDate: "2026-12-25"
                )
            )
        )
        let created = try await client.execute(
            projectID: "project-team-roadmap",
            envelope: teamValidCommand
        )
        let createdSnapshot = try XCTUnwrap(created.snapshot)
        XCTAssertEqual(createdSnapshot.tasks.last?.title, "Valid team assignment")
        XCTAssertEqual(createdSnapshot.tasks.last?.assigneeIDs, ["person-noah"])
    }

    func testDemoWorkspaceCommandsEnforceVersionAndMemberPreconditions() async throws {
        let client = DemoKshiftClient()
        let workspaces = try await client.listWorkspaces()
        let team = try XCTUnwrap(
            workspaces.first(where: { $0.id == DemoKshiftClient.teamWorkspaceID })
        )
        XCTAssertEqual(team.version, 2)

        do {
            _ = try await client.executeWorkspaceCommand(
                WorkspaceCommandRequest(
                    workspaceID: team.id,
                    expectedWorkspaceVersion: 1,
                    command: .updateWorkspace(name: "Stale", colorHex: nil)
                )
            )
            XCTFail("Stale workspace version must fail")
        } catch let KshiftClientError.remote(remote) {
            XCTAssertEqual(remote.code, "workspace_conflict")
            XCTAssertEqual(remote.workspaceID, team.id)
            XCTAssertEqual(remote.currentWorkspaceVersion, 2)
        }

        let updated = try await client.executeWorkspaceCommand(
            WorkspaceCommandRequest(
                workspaceID: team.id,
                expectedWorkspaceVersion: 2,
                command: .updateWorkspace(name: "Launch Team 2", colorHex: "#abcdef")
            )
        )
        XCTAssertEqual(updated.workspaceVersion, 3)
        XCTAssertEqual(updated.workspace.name, "Launch Team 2")
        XCTAssertEqual(updated.workspace.colorHex, "#ABCDEF")

        let createdID = "44444444-4444-4444-8444-444444444444"
        let created = try await client.executeWorkspaceCommand(
            WorkspaceCommandRequest(
                workspaceID: createdID,
                expectedWorkspaceVersion: nil,
                command: .createWorkspace(name: "Design Review", colorHex: "#ff9f0a")
            )
        )
        XCTAssertEqual(created.workspace.kind, .team)
        XCTAssertEqual(created.workspace.colorHex, "#FF9F0A")

        let added = try await client.executeWorkspaceCommand(
            WorkspaceCommandRequest(
                workspaceID: team.id,
                expectedWorkspaceVersion: 3,
                command: .upsertWorkspaceMember(userID: "person-lin", role: .member)
            )
        )
        XCTAssertEqual(added.member?.role, .member)
        XCTAssertEqual(added.workspaceVersion, 4)
        let snapshotAfterAdd = try await client.getWorkspaceSnapshot(workspaceID: team.id)
        XCTAssertEqual(
            snapshotAfterAdd.members.first(where: { $0.userID == "person-lin" })?.role,
            .member
        )

        do {
            _ = try await client.executeWorkspaceCommand(
                WorkspaceCommandRequest(
                    workspaceID: team.id,
                    expectedWorkspaceVersion: 4,
                    command: .removeWorkspaceMember(userID: "person-noah")
                )
            )
            XCTFail("A member with active task assignments must not be removed")
        } catch let KshiftClientError.remote(remote) {
            XCTAssertEqual(remote.code, "failed_precondition")
            XCTAssertTrue(remote.message.contains("活跃任务"))
        }

        let snapshotAfterRejectedRemoval = try await client.getWorkspaceSnapshot(workspaceID: team.id)
        XCTAssertTrue(snapshotAfterRejectedRemoval.members.contains(where: { $0.userID == "person-noah" }))

        do {
            _ = try await client.executeWorkspaceCommand(
                WorkspaceCommandRequest(
                    workspaceID: team.id,
                    expectedWorkspaceVersion: 4,
                    command: .removeWorkspaceMember(userID: "person-mia")
                )
            )
            XCTFail("The last owner must not be removed")
        } catch let KshiftClientError.remote(remote) {
            XCTAssertEqual(remote.code, "failed_precondition")
            XCTAssertTrue(remote.message.contains("所有者"))
        }

        do {
            _ = try await client.executeWorkspaceCommand(
                WorkspaceCommandRequest(
                    workspaceID: team.id,
                    expectedWorkspaceVersion: 4,
                    command: .upsertWorkspaceMember(userID: "person-mia", role: .admin)
                )
            )
            XCTFail("The last owner must not be downgraded")
        } catch let KshiftClientError.remote(remote) {
            XCTAssertEqual(remote.code, "failed_precondition")
        }

        let removed = try await client.executeWorkspaceCommand(
            WorkspaceCommandRequest(
                workspaceID: team.id,
                expectedWorkspaceVersion: 4,
                command: .removeWorkspaceMember(userID: "person-ada")
            )
        )
        XCTAssertEqual(removed.removedUserID, "person-ada")
        let snapshotAfterRemoval = try await client.getWorkspaceSnapshot(workspaceID: team.id)
        XCTAssertFalse(snapshotAfterRemoval.members.contains(where: { $0.userID == "person-ada" }))
    }

    func testDemoMemberWorkspaceIsReadOnlyAndWritesAreRejected() async throws {
        let client = DemoKshiftClient()
        let snapshot = try await client.getWorkspaceSnapshot(
            workspaceID: DemoKshiftClient.memberWorkspaceID
        )
        XCTAssertEqual(snapshot.actorRole, .member)
        XCTAssertTrue(snapshot.users.isEmpty)
        XCTAssertTrue(snapshot.members.isEmpty)

        do {
            _ = try await client.executeWorkspaceCommand(
                WorkspaceCommandRequest(
                    workspaceID: DemoKshiftClient.memberWorkspaceID,
                    expectedWorkspaceVersion: snapshot.workspace.version,
                    command: .updateWorkspace(name: "Nope", colorHex: nil)
                )
            )
            XCTFail("Member role must not update the workspace")
        } catch let KshiftClientError.remote(remote) {
            XCTAssertEqual(remote.code, "permission_denied")
        }
    }

    func testDemoProjectCreationBindsToSelectedWorkspace() async throws {
        let client = DemoKshiftClient()
        let project = try await client.createProject(
            name: "Team-only Project",
            timeZone: "Asia/Shanghai",
            workspaceID: DemoKshiftClient.teamWorkspaceID
        )
        XCTAssertEqual(project.workspaceID, DemoKshiftClient.teamWorkspaceID)
        XCTAssertEqual(project.role, .admin)

        let teamProjects = try await client.listWorkspaceProjects(
            workspaceID: DemoKshiftClient.teamWorkspaceID
        )
        XCTAssertTrue(teamProjects.contains(where: { $0.id == project.id }))
        let personalProjects = try await client.listWorkspaceProjects(
            workspaceID: DemoKshiftClient.personalWorkspaceID
        )
        XCTAssertFalse(personalProjects.contains(where: { $0.id == project.id }))
    }
}
