import Foundation
import Testing
@testable import KshiftCore

struct InviteAppleContractTests {
    private func fixture(_ file: String) throws -> Data {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { root.deleteLastPathComponent() }
        return try Data(contentsOf: root.appendingPathComponent("capabilities/fixtures/\(file).json"))
    }

    @Test func checkedInInviteAndAppleFixturesDecodeWithExactKeyContracts() throws {
        let created = try JSONDecoder().decode(
            WorkspaceInviteCreateResult.self,
            from: fixture("workspace.invite_link.create.ffi.output")
        )
        #expect(created.invite.id == "invite-01")
        #expect(created.invite.workspaceID == "33333333-3333-4333-8333-333333333333")
        #expect(created.invite.role == .member)
        #expect(created.invite.status == .pending)
        #expect(created.workspaceVersion == 4)
        #expect(!String(describing: created).contains(created.inviteURL))

        let links = try JSONDecoder().decode(
            [WorkspaceInviteLink].self,
            from: fixture("workspace.invite_link.list.ffi.output")
        )
        #expect(links.map(\.status) == [.pending, .expired])
        #expect(!String(decoding: try fixture("workspace.invite_link.list.ffi.output"), as: UTF8.self).contains("invite_url"))

        let accepted = try JSONDecoder().decode(
            WorkspaceInviteAcceptResult.self,
            from: fixture("workspace.invite_link.accept.ffi.output")
        )
        #expect(accepted.workspaceID == accepted.workspace.id)
        #expect(accepted.member.role == .member)
        #expect(accepted.inviteLinkID == "invite-01")

        let apple = try JSONDecoder().decode(
            AppleSignInResponse.self,
            from: fixture("identity.apple.sign_in.ffi.output")
        )
        #expect(apple.accountCreated)
        #expect(!apple.appleIdentityLinked)
        #expect(apple.session.accessToken == "fixture-access-token-not-a-secret")
        #expect(!String(describing: apple.session).contains(apple.session.accessToken))
    }

    @Test func requestAndRemoteErrorDescriptionsNeverEchoInviteOrAppleSecrets() {
        let accept = WorkspaceInviteAcceptRequest(inviteToken: "fixture-invite-secret")
        #expect(!String(describing: accept).contains("fixture-invite-secret"))

        let login = AppleSignInRequest(
            identityToken: "fixture-identity-secret",
            authorizationCode: "fixture-authorization-secret",
            nonce: "fixture-nonce-secret",
            deviceName: "Nea's Mac",
            platform: .macos
        )
        let loginDescription = String(describing: login)
        #expect(!loginDescription.contains("fixture-identity-secret"))
        #expect(!loginDescription.contains("fixture-authorization-secret"))
        #expect(!loginDescription.contains("fixture-nonce-secret"))

        let expired = KshiftRemoteError(
            code: "workspace_invite",
            message: "workspace invite has expired",
            workspaceInviteError: WorkspaceInviteErrorCode.expired.rawValue
        )
        #expect(expired.localizedDescription.contains("过期"))

        let conflict = KshiftRemoteError(
            code: "workspace_invite",
            message: "apple subject already linked",
            workspaceInviteError: WorkspaceInviteErrorCode.alreadyAccepted.rawValue
        )
        #expect(conflict.localizedDescription.contains("已被接受"))
    }
}
