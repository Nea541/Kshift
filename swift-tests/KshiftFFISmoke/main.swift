import Foundation

enum SmokeError: Error {
    case failed(String)
}

func argument(_ name: String) -> String? {
    guard let index = CommandLine.arguments.firstIndex(of: name),
          CommandLine.arguments.indices.contains(index + 1)
    else {
        return nil
    }
    return CommandLine.arguments[index + 1]
}

func main() throws {
    guard let endpoint = argument("--endpoint"),
          let caPath = argument("--ca")
    else {
        throw SmokeError.failed("usage: KshiftFFISmoke --endpoint URL --ca PATH")
    }
    let ca = try Data(contentsOf: URL(fileURLWithPath: caPath))
    let client = try KshiftClient(
        endpoint: endpoint,
        caPEM: ca,
        tlsDomain: "localhost",
        defaultDeadlineMilliseconds: 2_000
    )
    try client.updateToken("smoke-token")

    let projects = try client.listProjects()
    let projectJSON = try JSONSerialization.jsonObject(with: projects) as? [[String: Any]]
    guard projectJSON?.count == 1 else {
        throw SmokeError.failed("list_projects did not return one project")
    }

    let projectID = "11111111-2222-4333-8444-555555555555"
    let snapshot = try client.snapshot(projectID: projectID)
    guard String(data: snapshot, encoding: .utf8)?.contains("\"current_revision\":1") == true else {
        throw SmokeError.failed("snapshot JSON is missing revision 1")
    }

    let commandJSON = """
    {
      "client_id": "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
      "command_id": "99999999-8888-4777-8666-555555555555",
      "project_id": "\(projectID)",
      "expected_project_revision": 1,
      "command": {
        "type": "create_task",
        "value": {
          "title": "Swift smoke task",
          "description_markdown": "Created through the C ABI",
          "status": "todo",
          "priority": "medium",
          "assignee_ids": [],
          "planned_on": "2026-11-13",
          "due_on": "2026-11-20",
          "tags": ["smoke"],
          "dependency_task_ids": []
        }
      }
    }
    """
    let outcome = try client.executeCommand(Data(commandJSON.utf8))
    guard String(data: outcome, encoding: .utf8)?.contains("\"task_updated\"") == true else {
        throw SmokeError.failed("execute_command did not return a task event")
    }

    let teamWorkspaceID = "44444444-4444-4444-8444-444444444444"
    let inviteCommandID = "22222222-2222-4222-8222-222222222222"
    let inviteCreateJSON = """
    {
      "client_id": "11111111-1111-4111-8111-111111111111",
      "command_id": "\(inviteCommandID)",
      "workspace_id": "\(teamWorkspaceID)",
      "expected_workspace_version": 3,
      "role": "member"
    }
    """
    let createdInviteData = try client.createWorkspaceInviteLink(Data(inviteCreateJSON.utf8))
    guard
        let createdInvite = try JSONSerialization.jsonObject(with: createdInviteData) as? [String: Any],
        let invite = createdInvite["invite"] as? [String: Any],
        let inviteID = invite["id"] as? String,
        let inviteURL = createdInvite["invite_url"] as? String,
        inviteURL.contains("fixture-invite-\(inviteCommandID)")
    else {
        throw SmokeError.failed("create workspace invite did not return one-time URL metadata")
    }
    let listedInvitesData = try client.listWorkspaceInviteLinks(workspaceID: teamWorkspaceID)
    guard
        let listedInvites = try JSONSerialization.jsonObject(with: listedInvitesData) as? [[String: Any]],
        !listedInvites.isEmpty,
        !String(decoding: listedInvitesData, as: UTF8.self).contains("invite_url")
    else {
        throw SmokeError.failed("invite list exposed unexpected fields")
    }
    let revokeInviteJSON = """
    {
      "client_id": "11111111-1111-4111-8111-111111111111",
      "command_id": "44444444-4444-4444-8444-444444444444",
      "workspace_id": "\(teamWorkspaceID)",
      "invite_link_id": "\(inviteID)",
      "expected_workspace_version": 3
    }
    """
    let revokedInviteData = try client.revokeWorkspaceInviteLink(Data(revokeInviteJSON.utf8))
    guard
        let revokedInvite = try JSONSerialization.jsonObject(with: revokedInviteData) as? [String: Any],
        (revokedInvite["invite"] as? [String: Any])?["status"] as? String == "revoked"
    else {
        throw SmokeError.failed("revoke workspace invite did not return revoked metadata")
    }
    let acceptInviteJSON = """
    {
      "client_id": "11111111-1111-4111-8111-111111111111",
      "command_id": "55555555-5555-4555-8555-555555555555",
      "invite_token": "fixture-invite-\(inviteCommandID)"
    }
    """
    let acceptedInviteData = try client.acceptWorkspaceInviteLink(Data(acceptInviteJSON.utf8))
    guard
        let acceptedInvite = try JSONSerialization.jsonObject(with: acceptedInviteData) as? [String: Any],
        acceptedInvite["workspace_id"] as? String == teamWorkspaceID,
        (acceptedInvite["member"] as? [String: Any])?["role"] as? String == "member"
    else {
        throw SmokeError.failed("accept workspace invite did not return authoritative membership")
    }

    let appleSignInJSON = """
    {
      "identity_token": "fixture.identity.token",
      "authorization_code": "fixture-authorization-code",
      "nonce": "fixture-nonce",
      "device_name": "Swift smoke Mac",
      "platform": "macos",
      "link_to_authenticated_user": false
    }
    """
    let appleData = try client.signInWithApple(Data(appleSignInJSON.utf8))
    guard
        let apple = try JSONSerialization.jsonObject(with: appleData) as? [String: Any],
        let appleSession = apple["session"] as? [String: Any],
        appleSession["access_token"] as? String == "mock-access-token",
        apple["account_created"] as? Bool == true
    else {
        throw SmokeError.failed("Sign in with Apple FFI response is incomplete")
    }

    let planDepth = try client.planDepthSnapshot(projectID: projectID)
    guard
        let planSession = try JSONSerialization.jsonObject(with: planDepth) as? [String: Any],
        let planSnapshot = planSession["snapshot"] as? [String: Any],
        let planRevision = (planSnapshot["project"] as? [String: Any])?["revision"] as? NSNumber,
        let planTasks = planSnapshot["tasks"] as? [[String: Any]],
        let planTaskID = planTasks.first?["id"] as? String,
        let planVersion = planTasks.first?["version"] as? NSNumber
    else {
        throw SmokeError.failed("plan-depth snapshot JSON is incomplete")
    }
    let planCommandJSON = """
    {
      "request_id": "77777777-6666-4555-8444-333333333333",
      "project_id": "\(projectID)",
      "expected_revision": \(planRevision),
      "command": {
        "type": "set_task_status",
        "value": {
          "task_id": "\(planTaskID)",
          "status": "done",
          "expected_version": \(planVersion)
        }
      }
    }
    """
    let planUpdate = try client.executePlanDepthCommand(Data(planCommandJSON.utf8))
    guard
        let updateSession = try JSONSerialization.jsonObject(with: planUpdate) as? [String: Any],
        let updatedSnapshot = updateSession["snapshot"] as? [String: Any],
        let updatedProject = updatedSnapshot["project"] as? [String: Any],
        let updatedRevision = updatedProject["revision"] as? NSNumber
    else {
        throw SmokeError.failed("plan-depth command JSON is incomplete")
    }
    let planReport = try client.planDepthReport(
        projectID: projectID,
        startsOn: "2026-11-13",
        endsOn: "2026-11-14",
        today: "2026-11-14"
    )
    guard
        let report = try JSONSerialization.jsonObject(with: planReport) as? [String: Any],
        (report["source_revision"] as? NSNumber) == updatedRevision,
        (report["html"] as? String)?.contains("R3 smoke task") == true
    else {
        throw SmokeError.failed("plan-depth report does not match the updated revision")
    }

    let cancel = try KshiftCancelToken()
    let subscription = try client.watchProject(projectID: projectID, cancel: cancel)
    var sawSnapshot = false
    for _ in 0..<5 {
        let event = try subscription.next(timeoutMilliseconds: 2_000)
        guard let text = String(data: event, encoding: .utf8) else {
            throw SmokeError.failed("subscription event is not UTF-8")
        }
        if text.contains("\"kind\":\"snapshot\"") {
            sawSnapshot = true
            break
        }
    }
    guard sawSnapshot else {
        throw SmokeError.failed("subscription did not deliver a snapshot")
    }
    cancel.cancel()
    print("KSHIFT_SWIFT_FFI_SMOKE_OK projects=1 snapshot_bytes=\(snapshot.count) outcome_bytes=\(outcome.count) invite_create_bytes=\(createdInviteData.count) invite_list_bytes=\(listedInvitesData.count) apple_bytes=\(appleData.count) plan_depth_bytes=\(planDepth.count) plan_update_bytes=\(planUpdate.count) plan_report_bytes=\(planReport.count)")
}

do {
    try main()
} catch {
    fputs("KSHIFT_SWIFT_FFI_SMOKE_FAILED: \(error)\n", stderr)
    exit(1)
}
